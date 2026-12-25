// 中繼站的本機測試：次數限制、驗購買憑證、題數帳本。用法：node worker/worker.test.mjs
// 不連網、不呼叫 AI：AI 呼叫用假的 fetch 接住。購買憑證用 test-fixtures 裡的假憑證自己簽
import assert from "node:assert/strict";
import nodeCrypto from "node:crypto";
import { readFileSync } from "node:fs";
import worker, { checkLimits, clientKey, taipeiDay } from "./worker.js";
import { APPLE_ROOTS, BAD_RECEIPT, derTime, peekTransaction, verifyTransaction } from "./receipt.js";
import { PRODUCT_FULL, PRODUCT_PACK } from "./ledger.js";

const fakeKV = () => {
  const m = new Map();
  return { m, get: async k => m.get(k) ?? null, put: async (k, v) => { m.set(k, v); }, delete: async k => { m.delete(k); } };
};
const fakeBurst = max => {
  const n = new Map();
  return { limit: async ({ key }) => { n.set(key, (n.get(key) || 0) + 1); return { success: n.get(key) <= max }; } };
};

let pass = 0;
const test = async (name, fn) => { await fn(); pass++; console.log("ok", name); };

await test("沒綁任何限制就放行", async () => {
  assert.equal(await checkLimits({}, "1.2.3.4"), null);
});

await test("每分鐘超過就擋", async () => {
  const env = { ASK_BURST: fakeBurst(2) };
  assert.equal(await checkLimits(env, "a"), null);
  assert.equal(await checkLimits(env, "a"), null);
  assert.equal((await checkLimits(env, "a")).status, 429);
  assert.equal(await checkLimits(env, "b"), null, "別人不受影響");
});

await test("每天題數到了就擋，隔天重算", async () => {
  const env = { ASK_KV: fakeKV(), DAILY_LIMIT: "3" };
  const day1 = Date.UTC(2026, 10, 26, 3);
  for (let i = 0; i < 3; i++) assert.equal(await checkLimits(env, "a", day1), null);
  const no = await checkLimits(env, "a", day1);
  assert.equal(no.status, 429);
  assert.match(no.error, /3 題/);
  assert.equal(await checkLimits(env, "a", day1 + 24 * 3600 * 1000), null);
});

await test("有 KV 但沒設 DAILY_LIMIT 就不限", async () => {
  const env = { ASK_KV: fakeKV() };
  for (let i = 0; i < 50; i++) assert.equal(await checkLimits(env, "a"), null);
  assert.equal(env.ASK_KV.m.size, 0);
});

await test("換日照台灣時間", async () => {
  assert.equal(taipeiDay(Date.UTC(2026, 10, 25, 15, 59)), "2026-11-25");
  assert.equal(taipeiDay(Date.UTC(2026, 10, 25, 16, 0)), "2026-11-26");
});

await test("認 IP 的順序", async () => {
  const h = o => ({ headers: new Headers(o) });
  assert.equal(clientKey(h({ "cf-connecting-ip": "9.9.9.9", "x-forwarded-for": "1.1.1.1" })), "9.9.9.9");
  assert.equal(clientKey(h({ "x-forwarded-for": "1.1.1.1, 2.2.2.2" })), "1.1.1.1");
  assert.equal(clientKey(h({})), "unknown");
});

await test("整條路：格式錯不扣次數；次數用完回 429，不叫 AI", async () => {
  const env = { ALLOW_APP: "1", ASK_KV: fakeKV(), DAILY_LIMIT: "1", ANTHROPIC_API_KEY: "test" };
  const post = body => new Request("https://x/", {
    method: "POST", body, headers: { "x-guaxiang-client": "ios/0.1.0", "cf-connecting-ip": "5.5.5.5" } });
  let aiCalls = 0;
  globalThis.fetch = async () => { aiCalls++; return new Response("{}", { status: 500 }); };
  assert.equal((await worker.fetch(post("not json"), env)).status, 400);
  assert.equal(env.ASK_KV.m.size, 0, "格式錯不算一題");
  const good = JSON.stringify({ pack: [{ id: "E1", text: "鼻樑直" }], profile: {}, question: "我的財運怎樣？" });
  const first = await worker.fetch(post(good), env);
  assert.notEqual(first.status, 429);
  const second = await worker.fetch(post(good), env);
  assert.equal(second.status, 429);
  const callsBefore = aiCalls;
  await worker.fetch(post(good), env);
  assert.equal(aiCalls, callsBefore, "被擋的不叫 AI");
});

// ---------- 購買憑證（receipt.js） ----------
// test-fixtures 裡是自己用 openssl 產的假憑證，三條鏈：a（跟 Apple 同組合）、b（另一種演算法）、c（沒帶 Apple 標記）

const fixture = name => readFileSync(new URL(`./test-fixtures/${name}`, import.meta.url), "utf8");
// PEM 檔第一行是中文說明，取 BEGIN 和 END 中間那段
const pemBody = pem => pem.split("-----")[2].replace(/\s+/g, "");
const loadChain = n => {
  const keyPem = fixture(`${n}-leaf-key.pem`);
  const x5c = ["leaf", "int", "root"].map(part => pemBody(fixture(`${n}-${part}.pem`)));
  return {
    x5c,
    key: nodeCrypto.createPrivateKey(keyPem.slice(keyPem.indexOf("-----BEGIN"))),
    root: nodeCrypto.createHash("sha256").update(Buffer.from(x5c[2], "base64")).digest("hex")
  };
};
const A = loadChain("a"), B = loadChain("b"), C = loadChain("c");

const b64u = v => Buffer.from(v).toString("base64url");
// 簽一張假的購買憑證。簽章要 r、s 接起來的格式（ieee-p1363），跟 Apple 的一樣
function sign(payload, { alg = "ES256", x5c = A.x5c, key = A.key } = {}) {
  const head = b64u(JSON.stringify({ alg, x5c })), body = b64u(JSON.stringify(payload));
  const sig = nodeCrypto.sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" });
  return `${head}.${body}.${b64u(sig)}`;
}
const tx = (over = {}) => ({
  bundleId: "org.domyweb.guaxiang", productId: PRODUCT_FULL, environment: "Production",
  transactionId: "1000", originalTransactionId: "1000", type: "Non-Consumable", purchaseDate: 1798000000000, ...over });
const trustA = { productId: PRODUCT_FULL, trustedRoots: [A.root] };
const rejected = (jws, options = trustA) =>
  assert.rejects(verifyTransaction(jws, options), e => e.code === "bad_receipt" && e.message === BAD_RECEIPT);

await test("憑證：正確的鏈驗得過，編號轉成字串", async () => {
  const got = await verifyTransaction(sign(tx({ transactionId: 2000001, originalTransactionId: 2000001 })), trustA);
  assert.deepEqual(got, { transactionId: "2000001", originalTransactionId: "2000001", productId: PRODUCT_FULL, environment: "Production", revoked: false });
  const sandbox = await verifyTransaction(sign(tx({ environment: "Sandbox", revocationDate: 1798000001000 })), trustA);
  assert.equal(sandbox.environment, "Sandbox");
  assert.equal(sandbox.revoked, true);
});

await test("憑證：另一種簽章演算法（P-256、SHA-256）的鏈也驗得過", async () => {
  const got = await verifyTransaction(sign(tx(), B), { productId: PRODUCT_FULL, trustedRoots: [B.root] });
  assert.equal(got.transactionId, "1000");
});

await test("憑證：內容被改過就拒絕", async () => {
  const [head, , sig] = sign(tx()).split(".");
  await rejected(`${head}.${b64u(JSON.stringify(tx({ transactionId: "9999", originalTransactionId: "9999" })))}.${sig}`);
  await rejected(sign(tx(), { key: B.key }), trustA);
});

await test("憑證：root 不在信任清單就拒絕（預設只信 Apple）", async () => {
  assert.equal(APPLE_ROOTS.length, 1);
  await rejected(sign(tx()), { productId: PRODUCT_FULL });
  await rejected(sign(tx()), { productId: PRODUCT_FULL, trustedRoots: [B.root] });
});

await test("憑證：鏈接不起來就拒絕（換掉 root 或 intermediate）", async () => {
  const trustB = { productId: PRODUCT_FULL, trustedRoots: [A.root, B.root] };
  await rejected(sign(tx(), { x5c: [A.x5c[0], A.x5c[1], B.x5c[2]] }), trustB);
  await rejected(sign(tx(), { x5c: [A.x5c[0], B.x5c[1], B.x5c[2]] }), trustB);
});

await test("憑證：少一張或多一張都拒絕", async () => {
  await rejected(sign(tx(), { x5c: A.x5c.slice(0, 2) }));
  await rejected(sign(tx(), { x5c: [A.x5c[0], A.x5c[2]] }));
  await rejected(sign(tx(), { x5c: [...A.x5c, A.x5c[2]] }));
  await rejected(sign(tx(), { x5c: null }));
});

await test("憑證：過期、還沒生效都拒絕", async () => {
  await rejected(sign(tx()), { ...trustA, now: Date.UTC(2050, 0, 1) });
  await rejected(sign(tx()), { ...trustA, now: Date.UTC(2020, 0, 1) });
});

await test("憑證：bundleId、商品、環境不對都拒絕", async () => {
  await rejected(sign(tx({ bundleId: "org.domyweb.other" })));
  await rejected(sign(tx()), { ...trustA, bundleId: "org.domyweb.other" });
  await rejected(sign(tx({ productId: PRODUCT_PACK })));
  await rejected(sign(tx({ environment: "Xcode" })));
  await rejected(sign(tx({ environment: "LocalTesting" })));
  await rejected(sign(tx({ environment: undefined })));
  await rejected(sign(tx({ transactionId: undefined })));
});

await test("憑證：alg 不是 ES256 就拒絕", async () => {
  await rejected(sign(tx(), { alg: "ES384" }));
  await rejected(sign(tx(), { alg: "none" }));
});

await test("憑證：沒帶 Apple 標記的憑證被擋；關掉檢查才過", async () => {
  const trustC = { productId: PRODUCT_FULL, trustedRoots: [C.root] };
  await rejected(sign(tx(), C), trustC);
  const got = await verifyTransaction(sign(tx(), C), { ...trustC, requireAppleOIDs: false });
  assert.equal(got.transactionId, "1000");
});

await test("憑證：亂七八糟的東西都拒絕，訊息固定一句", async () => {
  for (const junk of ["", "abc", "a.b.c", "a.b", 123, null, {}, sign(tx()) + "x", "." + sign(tx())]) await rejected(junk);
});

await test("憑證：兩種時間寫法", async () => {
  assert.equal(derTime(0x17, "490101000000Z"), Date.UTC(2049, 0, 1));
  assert.equal(derTime(0x17, "500101000000Z"), Date.UTC(1950, 0, 1));
  assert.equal(derTime(0x18, "20500102030405Z"), Date.UTC(2050, 0, 2, 3, 4, 5));
  assert.throws(() => derTime(0x17, "20500102030405Z"));
  assert.throws(() => derTime(0x18, "2050010203Z"));
  assert.throws(() => derTime(0x17, "490101000000+0800"));
});

await test("憑證：不驗章只偷看編號", async () => {
  assert.deepEqual(peekTransaction(sign(tx({ transactionId: 77 }))), { transactionId: "77", revoked: false });
  assert.equal(peekTransaction("亂寫"), null);
  assert.equal(peekTransaction(null), null);
});

// ---------- 題數帳本（整條路） ----------

let aiCalls = 0, aiDown = false;
const useFakeAI = () => {
  aiCalls = 0; aiDown = false;
  globalThis.fetch = async () => {
    aiCalls++;
    if (aiDown) return new Response("{}", { status: 500 });
    return new Response(JSON.stringify({ content: [{ type: "text", text: '{"kind":"answer","answer":"鼻樑直［E1］"}' }] }), { status: 200 });
  };
};
const shop = (over = {}) => ({
  ALLOW_APP: "1", REQUIRE_ENTITLEMENT: "1", ASK_KV: fakeKV(), ANTHROPIC_API_KEY: "test", TRUSTED_ROOTS: A.root, ...over });
const appPost = (env, body) => worker.fetch(new Request("https://x/", {
  method: "POST", body: JSON.stringify(body), headers: { "x-guaxiang-client": "ios/0.2.0", "cf-connecting-ip": "6.6.6.6" } }), env);
const QUESTION = { pack: [{ id: "E1", text: "鼻樑直" }], profile: {}, question: "我的財運怎樣？" };
const ask = (env, entitlement) => appPost(env, entitlement === undefined ? QUESTION : { ...QUESTION, entitlement });
const balance = (env, entitlement) => appPost(env, { balance: true, entitlement });
const fullOf = (id = "1000", over = {}) => sign(tx({ transactionId: id, originalTransactionId: id, ...over }));
const packOf = (id, over = {}) => sign(tx({ productId: PRODUCT_PACK, type: "Consumable", transactionId: id, originalTransactionId: id, ...over }));
const read = async res => ({ status: res.status, ...(await res.json()) });

await test("帳本：沒買回 402 no_entitlement，不叫 AI", async () => {
  useFakeAI();
  const env = shop();
  for (const ent of [undefined, {}, { packs: [packOf("p1")] }, { full: "" }, "亂寫"]) {
    const r = await read(await ask(env, ent));
    assert.equal(r.status, 402);
    assert.equal(r.code, "no_entitlement");
    assert.ok(r.error);
  }
  assert.equal((await read(await balance(env, {}))).code, "no_entitlement");
  assert.equal(aiCalls, 0);
});

await test("帳本：憑證壞掉回 402 bad_receipt，不叫 AI", async () => {
  useFakeAI();
  const env = shop();
  for (const full of ["亂寫", sign(tx(), B), fullOf("1000", { environment: "Xcode" }), packOf("p1")]) {
    const r = await read(await ask(env, { full }));
    assert.equal(r.status, 402);
    assert.equal(r.code, "bad_receipt");
    assert.equal(r.error, BAD_RECEIPT);
  }
  assert.equal(aiCalls, 0);
});

await test("帳本：買了有 10 題，問一題剩 9", async () => {
  useFakeAI();
  const env = shop(), ent = { full: fullOf() };
  assert.deepEqual(await read(await balance(env, ent)), { status: 200, quota: { left: 10, allowance: 10, used: 0, packs: [] } });
  const r = await read(await ask(env, ent));
  assert.equal(r.status, 200);
  assert.equal(r.kind, "answer");
  assert.equal(r.answer, "鼻樑直［E1］");
  assert.deepEqual(r.quota, { left: 9, allowance: 10, used: 1, packs: [] });
  assert.equal(aiCalls, 1);
  assert.deepEqual(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")), { used: 1, packs: [] });
});

await test("帳本：重裝或換手機，同一筆買斷拿到同一個帳", async () => {
  useFakeAI();
  const env = shop();
  await ask(env, { full: fullOf("1000") });
  // 恢復購買拿到的是新簽的憑證，transactionId 可能不同，originalTransactionId 一樣
  const restored = sign(tx({ transactionId: "1555", originalTransactionId: "1000" }));
  assert.deepEqual((await read(await balance(env, { full: restored }))).quota, { left: 9, allowance: 10, used: 1, packs: [] });
});

await test("帳本：AI 失敗回 502，不扣題數", async () => {
  useFakeAI();
  const env = shop(), ent = { full: fullOf() };
  aiDown = true;
  assert.equal((await ask(env, ent)).status, 502);
  assert.ok(aiCalls > 0);
  assert.equal((await read(await balance(env, ent))).quota.left, 10);
});

await test("帳本：用完回 402 out_of_questions，不叫 AI", async () => {
  useFakeAI();
  const env = shop({ INCLUDED_QUESTIONS: "2" }), ent = { full: fullOf() };
  assert.equal((await read(await ask(env, ent))).quota.left, 1);
  assert.equal((await read(await ask(env, ent))).quota.left, 0);
  const before = aiCalls;
  const r = await read(await ask(env, ent));
  assert.equal(r.status, 402);
  assert.equal(r.code, "out_of_questions");
  assert.equal(r.error, "題數用完了。再買 10 題可以繼續問。");
  assert.deepEqual(r.quota, { left: 0, allowance: 2, used: 2, packs: [] });
  assert.equal(aiCalls, before);
});

await test("帳本：加一包題包變 20；同一包送兩次不重複加", async () => {
  useFakeAI();
  const env = shop(), ent = { full: fullOf(), packs: [packOf("p1"), packOf("p1")] };
  assert.deepEqual((await read(await balance(env, ent))).quota, { left: 20, allowance: 20, used: 0, packs: ["p1"] });
  assert.deepEqual((await read(await balance(env, ent))).quota, { left: 20, allowance: 20, used: 0, packs: ["p1"] });
  assert.equal(env.ASK_KV.m.get("pack:Production:p1"), "1000");
  // 之後不帶題包憑證，帳上的還在
  assert.equal((await read(await balance(env, { full: fullOf() }))).quota.allowance, 20);
  const r = await read(await ask(env, { full: fullOf(), packs: [packOf("p2")] }));
  assert.deepEqual(r.quota, { left: 29, allowance: 30, used: 1, packs: ["p1", "p2"] });
});

await test("帳本：同一包被第二個帳號送來，不會加到第二個帳號", async () => {
  useFakeAI();
  const env = shop();
  await balance(env, { full: fullOf("1000"), packs: [packOf("p1")] });
  const other = await read(await balance(env, { full: fullOf("2000"), packs: [packOf("p1")] }));
  assert.deepEqual(other, { status: 200, quota: { left: 10, allowance: 10, used: 0, packs: [] } });
  assert.equal(env.ASK_KV.m.get("pack:Production:p1"), "1000");
});

await test("帳本：壞掉的題包只略過那一包；商品不對、環境不同的也略過", async () => {
  useFakeAI();
  const env = shop();
  const packs = ["亂寫", 123, sign(tx({ productId: PRODUCT_PACK, transactionId: "pB" }), B), fullOf("p9"),
    packOf("pS", { environment: "Sandbox" }), packOf("pX", { bundleId: "org.domyweb.other" }), packOf("p1")];
  const r = await read(await balance(env, { full: fullOf(), packs }));
  assert.deepEqual(r, { status: 200, quota: { left: 20, allowance: 20, used: 0, packs: ["p1"] } });
});

await test("帳本：一次最多看 20 個題包", async () => {
  useFakeAI();
  const env = shop();
  const packs = Array.from({ length: 23 }, (_, i) => packOf(`p${i + 1}`));
  const r = await read(await balance(env, { full: fullOf(), packs }));
  assert.equal(r.status, 200);
  assert.equal(r.quota.packs.length, 20);
  assert.equal(r.quota.allowance, 210);
  // 剩下的下一次再送就記得上
  const again = await read(await balance(env, { full: fullOf(), packs: packs.slice(20) }));
  assert.equal(again.quota.packs.length, 23);
});

await test("帳本：題包退款後拿掉", async () => {
  useFakeAI();
  const env = shop(), full = fullOf();
  await balance(env, { full, packs: [packOf("p1"), packOf("p2")] });
  const r = await read(await balance(env, { full, packs: [packOf("p1", { revocationDate: 1798000001000 }), packOf("p2")] }));
  assert.deepEqual(r.quota, { left: 20, allowance: 20, used: 0, packs: ["p2"] });
  assert.equal(env.ASK_KV.m.has("pack:Production:p1"), false);
  // 一開始就是退款的題包不會記上去
  const never = await read(await balance(env, { full, packs: [packOf("p3", { revocationDate: 1798000001000 })] }));
  assert.deepEqual(never.quota.packs, ["p2"]);
});

await test("帳本：買斷退款後只剩題包的題數", async () => {
  useFakeAI();
  const env = shop();
  await ask(env, { full: fullOf(), packs: [packOf("p1")] });
  const refunded = fullOf("1000", { revocationDate: 1798000001000 });
  assert.deepEqual((await read(await balance(env, { full: refunded }))).quota, { left: 9, allowance: 10, used: 1, packs: ["p1"] });
  // 沒有題包的人退款：帳還在，題數是 0
  const r = await read(await ask(env, { full: fullOf("3000", { revocationDate: 1798000001000 }) }));
  assert.equal(r.status, 402);
  assert.equal(r.code, "out_of_questions");
  assert.deepEqual(r.quota, { left: 0, allowance: 0, used: 0, packs: [] });
});

await test("帳本：查題數不扣題數、不叫 AI、不吃每天的上限，但吃每分鐘限速", async () => {
  useFakeAI();
  const env = shop({ DAILY_LIMIT: "1", ASK_BURST: fakeBurst(4) }), ent = { full: fullOf() };
  for (let i = 0; i < 3; i++) assert.equal((await read(await balance(env, ent))).quota.left, 10);
  assert.equal(aiCalls, 0);
  assert.equal([...env.ASK_KV.m.keys()].some(k => k.startsWith("day:")), false);
  assert.equal((await ask(env, ent)).status, 200, "每天的上限沒被查題數吃掉");
  assert.equal((await balance(env, ent)).status, 429, "第五次被每分鐘限速擋");
});

await test("帳本：Sandbox 和 Production 的帳分開", async () => {
  useFakeAI();
  const env = shop();
  const prod = { full: fullOf("1000") }, sand = { full: fullOf("1000", { environment: "Sandbox" }) };
  await ask(env, prod);
  await balance(env, { ...sand, packs: [packOf("p1", { environment: "Sandbox" })] });
  assert.deepEqual((await read(await balance(env, prod))).quota, { left: 9, allowance: 10, used: 1, packs: [] });
  assert.deepEqual((await read(await balance(env, sand))).quota, { left: 20, allowance: 20, used: 0, packs: ["p1"] });
  // 同一個編號的題包，在另一邊是另一包
  assert.deepEqual((await read(await balance(env, { ...prod, packs: [packOf("p1")] }))).quota.packs, ["p1"]);
});

await test("帳本：要憑證但 KV 沒綁回 503", async () => {
  useFakeAI();
  const env = shop({ ASK_KV: undefined });
  const r = await read(await ask(env, { full: fullOf() }));
  assert.deepEqual(r, { status: 503, error: "中繼站還沒設定好。" });
  assert.equal((await balance(env, { full: fullOf() })).status, 503);
  assert.equal(aiCalls, 0);
});

await test("帳本：REQUIRE_ENTITLEMENT 沒開，行為跟以前一樣", async () => {
  useFakeAI();
  const env = shop({ REQUIRE_ENTITLEMENT: undefined });
  const r = await read(await ask(env));
  assert.deepEqual(r, { status: 200, kind: "answer", answer: "鼻樑直［E1］" });
  // 帶了憑證也不看、不記帳
  assert.deepEqual(await read(await ask(env, { full: "亂寫" })), { status: 200, kind: "answer", answer: "鼻樑直［E1］" });
  assert.equal(env.ASK_KV.m.size, 0);
  assert.deepEqual(await read(await balance(env, {})), { status: 200, quota: null });
});

await test("帳本：網頁來源在 REQUIRE_ENTITLEMENT 開著時不受影響", async () => {
  useFakeAI();
  const env = shop();
  const res = await worker.fetch(new Request("https://x/", {
    method: "POST", body: JSON.stringify(QUESTION), headers: { origin: "https://domyweb666.github.io", "cf-connecting-ip": "7.7.7.7" } }), env);
  assert.deepEqual(await read(res), { status: 200, kind: "answer", answer: "鼻樑直［E1］" });
  assert.equal(env.ASK_KV.m.size, 0);
});

await test("帳本：帶 21 張憑證的請求放得進來", async () => {
  useFakeAI();
  const env = shop();
  // 真的憑證一張大約 4–6 千字，這裡把假憑證墊到 6 千字再算
  const bulky = { ...QUESTION, entitlement: { full: fullOf(), packs: Array.from({ length: 20 }, (_, i) => packOf(`p${i}`, { padding: "x".repeat(4000) })) } };
  assert.ok(JSON.stringify(bulky).length > 100000);
  assert.equal((await appPost(env, bulky)).status, 200);
  assert.equal((await appPost(env, { balance: true, filler: "x".repeat(200000) })).status, 413);
});

console.log(`全部 ${pass} 條過了`);
