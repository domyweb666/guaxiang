// 中繼站的本機測試：次數限制、驗購買憑證、題數帳本。用法：node worker/worker.test.mjs
// 不連網、不呼叫 AI：AI 呼叫用假的 fetch 接住。購買憑證用 test-fixtures 裡的假憑證自己簽
import assert from "node:assert/strict";
import nodeCrypto from "node:crypto";
import { readFileSync } from "node:fs";
import worker, { AI_TIMEOUT_MS, callClaude, checkLimits, clientKey, taipeiDay } from "./worker.js";
import { APPLE_ROOTS, BAD_RECEIPT, derTime, peekTransaction, verifyTransaction } from "./receipt.js";
import { PRODUCT_FULL, PRODUCT_PACK, openAccount, spendOne } from "./ledger.js";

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
    // 三張憑證都生效的最早時間
    from: Math.max(...x5c.map(c => Date.parse(new nodeCrypto.X509Certificate(Buffer.from(c, "base64")).validFrom))),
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
const DAY = 24 * 3600 * 1000;
// 假憑證是哪一刻簽的：三條鏈的憑證都生效之後一分鐘（憑證有效期 20 年）
const SIGNED = Math.max(A.from, B.from, C.from) + 60 * 1000;
const tx = (over = {}) => ({
  bundleId: "org.domyweb.guaxiang", productId: PRODUCT_FULL, environment: "Production",
  transactionId: "1000", originalTransactionId: "1000", type: "Non-Consumable", purchaseDate: 1798000000000,
  signedDate: SIGNED, ...over });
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

await test("憑證：簽的時候憑證過期或還沒生效都拒絕", async () => {
  const late = { ...trustA, now: Date.UTC(2060, 0, 1) };
  await rejected(sign(tx({ signedDate: Date.UTC(2050, 0, 1) })), late);
  await rejected(sign(tx({ signedDate: Date.UTC(2020, 0, 1) })), late);
  await rejected(sign(tx({ signedDate: A.from - 1000 })), late);
});

await test("憑證：簽的時候有效，過了很多年、憑證過期了再拿來驗也過", async () => {
  const got = await verifyTransaction(sign(tx()), { ...trustA, now: Date.UTC(2060, 0, 1) });
  assert.equal(got.transactionId, "1000");
});

await test("憑證：signedDate 比現在晚超過一天就拒絕，一天內放行", async () => {
  const at = { ...trustA, now: SIGNED };
  assert.equal((await verifyTransaction(sign(tx({ signedDate: SIGNED + DAY - 1000 })), at)).transactionId, "1000");
  await rejected(sign(tx({ signedDate: SIGNED + DAY + 1000 })), at);
  await rejected(sign(tx({ signedDate: SIGNED + 400 * DAY })), at);
});

await test("憑證：signedDate 沒有或不是合理的數字就拒絕", async () => {
  for (const signedDate of [undefined, null, "", String(SIGNED), 0, -1, "亂寫", {}, true]) await rejected(sign(tx({ signedDate })));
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
// TRUSTED_ROOTS 要配 ALLOW_TEST_ROOTS 才有用，兩個都只給測試
const shop = (over = {}) => ({
  ALLOW_APP: "1", REQUIRE_ENTITLEMENT: "1", ASK_KV: fakeKV(), ANTHROPIC_API_KEY: "test",
  ALLOW_TEST_ROOTS: "1", TRUSTED_ROOTS: A.root, ...over });
const appPost = (env, body, ip = "6.6.6.6") => worker.fetch(new Request("https://x/", {
  method: "POST", body: JSON.stringify(body), headers: { "x-guaxiang-client": "ios/0.2.0", "cf-connecting-ip": ip } }), env);
const QUESTION = { pack: [{ id: "E1", text: "鼻樑直" }], profile: {}, question: "我的財運怎樣？" };
const ask = (env, entitlement, ip) => appPost(env, entitlement === undefined ? QUESTION : { ...QUESTION, entitlement }, ip);
const balance = (env, entitlement, ip) => appPost(env, { balance: true, entitlement }, ip);
// 題數長什麼樣
const quota = (left, allowance, used, packs = [], rejected = []) => ({ left, allowance, used, packs, rejected });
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
  assert.deepEqual(await read(await balance(env, ent)), { status: 200, quota: quota(10, 10, 0) });
  const r = await read(await ask(env, ent));
  assert.equal(r.status, 200);
  assert.equal(r.kind, "answer");
  assert.equal(r.answer, "鼻樑直［E1］");
  assert.deepEqual(r.quota, quota(9, 10, 1));
  assert.equal(aiCalls, 1);
  assert.deepEqual(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")), { used: 1, packs: [] });
});

await test("帳本：重裝或換手機，同一筆買斷拿到同一個帳", async () => {
  useFakeAI();
  const env = shop();
  await ask(env, { full: fullOf("1000") });
  // 恢復購買拿到的是新簽的憑證，transactionId 可能不同，originalTransactionId 一樣
  const restored = sign(tx({ transactionId: "1555", originalTransactionId: "1000" }));
  assert.deepEqual((await read(await balance(env, { full: restored }))).quota, quota(9, 10, 1));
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
  assert.deepEqual(r.quota, quota(0, 2, 2));
  assert.equal(aiCalls, before);
});

await test("帳本：加一包題包變 20；同一包送兩次不重複加", async () => {
  useFakeAI();
  const env = shop(), ent = { full: fullOf(), packs: [packOf("p1"), packOf("p1")] };
  assert.deepEqual((await read(await balance(env, ent))).quota, quota(20, 20, 0, ["p1"]));
  assert.deepEqual((await read(await balance(env, ent))).quota, quota(20, 20, 0, ["p1"]));
  assert.equal(env.ASK_KV.m.get("pack:Production:p1"), "1000");
  // 之後不帶題包憑證，帳上的還在
  assert.equal((await read(await balance(env, { full: fullOf() }))).quota.allowance, 20);
  const r = await read(await ask(env, { full: fullOf(), packs: [packOf("p2")] }));
  assert.deepEqual(r.quota, quota(29, 30, 1, ["p1", "p2"]));
});

await test("帳本：同一包被第二個帳號送來，不會加到第二個帳號，編號放進 rejected", async () => {
  useFakeAI();
  const env = shop();
  await balance(env, { full: fullOf("1000"), packs: [packOf("p1")] });
  const other = await read(await balance(env, { full: fullOf("2000"), packs: [packOf("p1"), packOf("p1")] }));
  assert.deepEqual(other, { status: 200, quota: quota(10, 10, 0, [], ["p1"]) });
  assert.equal(env.ASK_KV.m.get("pack:Production:p1"), "1000");
  // 問問題的回應也帶 rejected；自己的題包照記
  const r = await read(await ask(env, { full: fullOf("2000"), packs: [packOf("p1"), packOf("p2")] }));
  assert.deepEqual(r.quota, quota(19, 20, 1, ["p2"], ["p1"]));
  // 題數用完的回應也帶
  const empty = shop({ INCLUDED_QUESTIONS: "0", ASK_KV: env.ASK_KV });
  const out = await read(await ask(empty, { full: fullOf("3000"), packs: [packOf("p1")] }));
  assert.equal(out.code, "out_of_questions");
  assert.deepEqual(out.quota, quota(0, 0, 0, [], ["p1"]));
  // 沒送那一包的請求，rejected 是空的；原本的帳號送自己的那包也是空的
  assert.deepEqual((await read(await balance(env, { full: fullOf("2000") }))).quota.rejected, []);
  assert.deepEqual((await read(await balance(env, { full: fullOf("1000"), packs: [packOf("p1")] }))).quota, quota(20, 20, 0, ["p1"]));
});

await test("帳本：驗章失敗的題包不放進 rejected", async () => {
  useFakeAI();
  const env = shop();
  await balance(env, { full: fullOf("1000"), packs: [packOf("p1")] });
  // p1 已經記在 1000 上，但這裡送來的是別人簽的、壞掉的、別的環境的
  const packs = [sign(tx({ productId: PRODUCT_PACK, transactionId: "p1" }), B), "亂寫", packOf("p1", { environment: "Sandbox" })];
  const r = await read(await balance(env, { full: fullOf("2000"), packs }));
  assert.deepEqual(r.quota, quota(10, 10, 0));
});

await test("帳本：壞掉的題包只略過那一包；商品不對、環境不同的也略過", async () => {
  useFakeAI();
  const env = shop();
  const packs = ["亂寫", 123, sign(tx({ productId: PRODUCT_PACK, transactionId: "pB" }), B), fullOf("p9"),
    packOf("pS", { environment: "Sandbox" }), packOf("pX", { bundleId: "org.domyweb.other" }), packOf("p1")];
  const r = await read(await balance(env, { full: fullOf(), packs }));
  assert.deepEqual(r, { status: 200, quota: quota(20, 20, 0, ["p1"]) });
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
  assert.deepEqual(r.quota, quota(20, 20, 0, ["p2"]));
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
  assert.deepEqual((await read(await balance(env, { full: refunded }))).quota, quota(9, 10, 1, ["p1"]));
  // 沒有題包的人退款：帳還在，題數是 0
  const r = await read(await ask(env, { full: fullOf("3000", { revocationDate: 1798000001000 }) }));
  assert.equal(r.status, 402);
  assert.equal(r.code, "out_of_questions");
  assert.deepEqual(r.quota, quota(0, 0, 0));
});

await test("帳本：買斷退款會記住，再送退款前的舊憑證題數也不會回來", async () => {
  useFakeAI();
  const env = shop(), old = fullOf(), refunded = fullOf("1000", { revocationDate: 1798000001000 });
  assert.equal((await read(await balance(env, { full: old }))).quota.left, 10);
  assert.deepEqual((await read(await balance(env, { full: refunded }))).quota, quota(0, 0, 0));
  assert.deepEqual(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")), { used: 0, packs: [], fullRevoked: true });
  assert.deepEqual((await read(await balance(env, { full: old }))).quota, quota(0, 0, 0));
  const r = await read(await ask(env, { full: old }));
  assert.equal(r.code, "out_of_questions");
  assert.equal(aiCalls, 0);
  // 題包的題數還是算，扣題之後退款的記號還在
  assert.deepEqual((await read(await ask(env, { full: old, packs: [packOf("p1")] }))).quota, quota(9, 10, 1, ["p1"]));
  assert.equal(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")).fullRevoked, true);
});

await test("帳本：題包退款會記住，再送退款前的舊憑證不會記回來，別的帳號也記不上", async () => {
  useFakeAI();
  const env = shop(), full = fullOf(), old = packOf("p1"), refunded = packOf("p1", { revocationDate: 1798000001000 });
  assert.deepEqual((await read(await balance(env, { full, packs: [old] }))).quota.packs, ["p1"]);
  assert.deepEqual((await read(await balance(env, { full, packs: [refunded] }))).quota, quota(10, 10, 0));
  assert.deepEqual(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")), { used: 0, packs: [], revokedPacks: ["p1"] });
  // 舊憑證的編號放進 rejected，app 才會把那包收掉、不再重送
  assert.deepEqual((await read(await balance(env, { full, packs: [old] }))).quota, quota(10, 10, 0, [], ["p1"]));
  // 新舊一起送、順序反過來也一樣
  assert.deepEqual((await read(await balance(env, { full, packs: [old, refunded, old] }))).quota, quota(10, 10, 0, [], ["p1"]));
  assert.deepEqual((await read(await balance(env, { full: fullOf("2000"), packs: [old] }))).quota, quota(10, 10, 0, [], ["p1"]));
  // 只送退款後的憑證不算拒收：app 照退款那條路收掉
  assert.deepEqual((await read(await balance(env, { full, packs: [refunded] }))).quota, quota(10, 10, 0));
  // 從沒記上帳的題包，先看到退款的憑證也會記住
  await balance(env, { full, packs: [packOf("p7", { revocationDate: 1798000001000 })] });
  assert.deepEqual((await read(await balance(env, { full, packs: [packOf("p7")] }))).quota, quota(10, 10, 0, [], ["p7"]));
  // 沒退款的題包照常
  assert.deepEqual((await read(await balance(env, { full, packs: [packOf("p2")] }))).quota, quota(20, 20, 0, ["p2"]));
});

await test("帳本：查題數不扣題數、不叫 AI、不吃每天的上限，也不吃每分鐘限速", async () => {
  useFakeAI();
  const env = shop({ DAILY_LIMIT: "1", ASK_BURST: fakeBurst(2) }), ent = { full: fullOf() };
  for (let i = 0; i < 8; i++) assert.equal((await read(await balance(env, ent))).quota.left, 10);
  assert.equal(aiCalls, 0);
  assert.equal([...env.ASK_KV.m.keys()].some(k => k.startsWith("day:")), false);
  assert.equal((await ask(env, ent)).status, 200, "限速和每天的上限都沒被查題數吃掉");
  // 帳本沒開的查題數也不吃限速
  const open = shop({ REQUIRE_ENTITLEMENT: undefined, ASK_BURST: fakeBurst(1) });
  for (let i = 0; i < 4; i++) assert.deepEqual(await read(await balance(open, {})), { status: 200, quota: null });
});

await test("限流：帶憑證的照帳號算，同一個 IP 的別人不受影響，換 IP 也躲不掉", async () => {
  useFakeAI();
  const env = shop({ ASK_BURST: fakeBurst(2), DAILY_LIMIT: "3" });
  const mine = { full: fullOf("1000") }, yours = { full: fullOf("2000") };
  assert.equal((await ask(env, mine, "1.1.1.1")).status, 200);
  assert.equal((await ask(env, mine, "2.2.2.2")).status, 200);
  const calls = aiCalls;
  const r = await read(await ask(env, mine, "3.3.3.3"));
  assert.equal(r.status, 429);
  assert.match(r.error, /太快/);
  assert.equal(aiCalls, calls, "被擋的不叫 AI");
  assert.equal((await ask(env, yours, "1.1.1.1")).status, 200, "同一個 IP 的另一個帳號照常");
  // 每天的題數也記在帳號上
  const today = taipeiDay();
  assert.equal(env.ASK_KV.m.get(`day:${today}:acct:Production:1000`), "2");
  assert.equal(env.ASK_KV.m.get(`day:${today}:acct:Production:2000`), "1");
  assert.equal([...env.ASK_KV.m.keys()].some(k => /^day:[^:]+:\d+\./.test(k)), false, "沒有用 IP 記");
});

await test("限流：帶憑證的每天上限照帳號算；題數用完的不算進去", async () => {
  useFakeAI();
  const env = shop({ DAILY_LIMIT: "2", INCLUDED_QUESTIONS: "5" });
  const mine = { full: fullOf("1000") };
  assert.equal((await ask(env, mine, "1.1.1.1")).status, 200);
  assert.equal((await ask(env, mine, "2.2.2.2")).status, 200);
  const r = await read(await ask(env, mine, "3.3.3.3"));
  assert.equal(r.status, 429);
  assert.match(r.error, /2 題/);
  assert.equal((await ask(env, { full: fullOf("2000") }, "1.1.1.1")).status, 200);
  const none = shop({ DAILY_LIMIT: "2", INCLUDED_QUESTIONS: "0" });
  for (let i = 0; i < 4; i++) assert.equal((await read(await ask(none, mine))).code, "out_of_questions");
  assert.equal([...none.ASK_KV.m.keys()].some(k => k.startsWith("day:")), false);
});

await test("限流：憑證驗不過的照 IP 吃每分鐘限速，不拖累同一個 IP 上付費的人", async () => {
  useFakeAI();
  const env = shop({ ASK_BURST: fakeBurst(2) }), bad = { full: sign(tx(), B) };
  assert.equal((await read(await ask(env, bad))).code, "bad_receipt");
  assert.equal((await read(await balance(env, bad))).code, "bad_receipt");
  assert.equal((await ask(env, bad)).status, 429);
  assert.equal((await balance(env, bad)).status, 429);
  assert.equal((await read(await ask(env, bad, "8.8.8.8"))).code, "bad_receipt", "別的 IP 不受影響");
  // 同一個 IP 上有憑證的人照常問、照常查
  assert.equal((await ask(env, { full: fullOf() })).status, 200);
  assert.equal((await balance(env, { full: fullOf() })).status, 200);
  // 沒帶憑證（還沒買）不吃限速
  for (let i = 0; i < 4; i++) assert.equal((await read(await balance(env, {}, "9.9.9.9"))).code, "no_entitlement");
  assert.equal(aiCalls, 1);
});

await test("限流：不要憑證的請求照舊用 IP", async () => {
  useFakeAI();
  const env = shop({ REQUIRE_ENTITLEMENT: undefined, ASK_BURST: fakeBurst(1), DAILY_LIMIT: "5" });
  assert.equal((await ask(env, undefined, "4.4.4.4")).status, 200);
  assert.equal((await ask(env, undefined, "4.4.4.4")).status, 429);
  assert.equal((await ask(env, undefined, "4.4.4.5")).status, 200);
  assert.equal(env.ASK_KV.m.get(`day:${taipeiDay()}:4.4.4.4`), "1");
});

await test("帳本：等 AI 的時候加進來的題包，扣題不會把它蓋掉", async () => {
  useFakeAI();
  const env = shop(), full = fullOf();
  const answer = globalThis.fetch;
  // A 請求讀完帳、正在等 AI；這時候 B 請求（剛買完題包）把 p1 記上帳
  globalThis.fetch = async (...a) => { await balance(env, { full, packs: [packOf("p1")] }); return answer(...a); };
  const r = await read(await ask(env, { full }));
  assert.deepEqual(r.quota, quota(19, 20, 1, ["p1"]));
  assert.deepEqual(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")), { used: 1, packs: ["p1"] });
  assert.equal(env.ASK_KV.m.get("pack:Production:p1"), "1000");
  // 等 AI 的時候另一題先扣了：兩題都算到
  globalThis.fetch = async (...a) => { globalThis.fetch = answer; await ask(env, { full }); return answer(...a); };
  assert.deepEqual((await read(await ask(env, { full }))).quota, quota(17, 20, 3, ["p1"]));
  // 等 AI 的時候買斷退款了：退款的記號不會被扣題蓋掉
  globalThis.fetch = async (...a) => { await balance(env, { full: fullOf("1000", { revocationDate: 1798000001000 }) }); return answer(...a); };
  assert.deepEqual((await read(await ask(env, { full }))).quota, quota(6, 10, 4, ["p1"]));
  assert.equal(JSON.parse(env.ASK_KV.m.get("acct:Production:1000")).fullRevoked, true);
});

await test("帳本：直接叫帳本也一樣，舊的帳不會整份寫回去", async () => {
  const env = shop(), full = fullOf();
  const a = await openAccount(env, { full });
  await openAccount(env, { full, packs: [packOf("p1")] });
  assert.deepEqual(await spendOne(env, a), quota(19, 20, 1, ["p1"]));
  // 反過來：記題包的請求讀完帳之後，別的請求扣了一題。記題包不會把那一題蓋掉
  const kv = env.ASK_KV, put = kv.put;
  kv.put = async (k, v) => {
    if (k === "pack:Production:p2") { kv.put = put; await spendOne(env, await openAccount(env, { full })); }
    return put(k, v);
  };
  assert.deepEqual((await openAccount(env, { full, packs: [packOf("p2")] })).quota, quota(28, 30, 2, ["p1", "p2"]));
  // 拿掉題包也一樣
  const del = kv.delete;
  kv.delete = async k => { kv.delete = del; await spendOne(env, await openAccount(env, { full })); return del(k); };
  const gone = await openAccount(env, { full, packs: [packOf("p2", { revocationDate: 1798000001000 })] });
  assert.deepEqual(gone.quota, quota(17, 20, 3, ["p1"]));
  assert.deepEqual(JSON.parse(kv.m.get("acct:Production:1000")), { used: 3, packs: ["p1"], revokedPacks: ["p2"] });
});

await test("帳本：答案出來了，扣題寫不進帳本也照樣回答案", async () => {
  useFakeAI();
  const env = shop(), ent = { full: fullOf(), packs: [packOf("p1")] };
  await balance(env, ent);
  const kv = env.ASK_KV, put = kv.put, logged = [], error = console.error;
  kv.put = async (k, v) => { if (k.startsWith("acct:")) throw new Error("KV 寫入額度用完"); return put(k, v); };
  console.error = (...a) => { logged.push(a.join(" ")); };
  let r;
  try { r = await read(await ask(env, ent)); } finally { console.error = error; kv.put = put; }
  assert.equal(r.status, 200);
  assert.equal(r.answer, "鼻樑直［E1］");
  assert.deepEqual(r.quota, quota(19, 20, 1, ["p1"]));
  assert.equal(logged.length, 1);
  assert.match(logged[0], /acct:Production:1000/);
  assert.match(logged[0], /KV 寫入額度用完/);
  // 帳本讀不到也一樣
  const get = kv.get;
  let reads = 0;
  kv.get = async k => { if (k.startsWith("acct:") && ++reads > 1) throw new Error("KV 讀不到"); return get(k); };
  console.error = () => {};
  try { r = await read(await ask(env, { full: fullOf() })); } finally { console.error = error; kv.get = get; }
  assert.equal(r.status, 200);
  assert.deepEqual(r.quota, quota(19, 20, 1, ["p1"]));
});

await test("AI 逾時：時間到就放棄，算 AI 失敗", async () => {
  assert.equal(AI_TIMEOUT_MS, 22000);
  assert.ok(AI_TIMEOUT_MS * 2 < 60000, "最多問兩次，加起來要比 app 等的 60 秒短");
  // 假的 AI 一直不回，只有被中斷才結束
  let aborted = 0;
  globalThis.fetch = (url, init) => new Promise((_, reject) => {
    init.signal.addEventListener("abort", () => { aborted++; reject(new Error("aborted")); });
  });
  const started = Date.now();
  await assert.rejects(callClaude({ ANTHROPIC_API_KEY: "test" }, "s", [], 30), /AI 服務暫時無法回答/);
  assert.equal(aborted, 1);
  assert.ok(Date.now() - started < 5000);
  // 回答讀到一半時間到，也算失敗
  globalThis.fetch = async (url, init) => ({ ok: true, json: () => new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(new Error("aborted")))) });
  await assert.rejects(callClaude({ ANTHROPIC_API_KEY: "test" }, "s", [], 30), /AI 服務暫時無法回答/);
  // 來得及回的照常
  useFakeAI();
  assert.match(await callClaude({ ANTHROPIC_API_KEY: "test" }, "s", [], 30), /鼻樑直/);
});

await test("AI 逾時：整條路回 502，不扣題數", async () => {
  const env = shop(), ent = { full: fullOf() };
  // 假的 AI 一收到就說被中斷了（跟時間到的時候 fetch 丟出來的一樣）
  let calls = 0;
  globalThis.fetch = async () => { calls++; const e = new Error("The operation was aborted"); e.name = "AbortError"; throw e; };
  const r = await read(await ask(env, ent));
  assert.equal(r.status, 502);
  assert.equal(r.error, "AI 服務暫時無法回答");
  assert.equal(calls, 1);
  useFakeAI();
  assert.deepEqual((await read(await balance(env, ent))).quota, quota(10, 10, 0));
});

await test("帳本：TRUSTED_ROOTS 沒配 ALLOW_TEST_ROOTS 就不看，只信 Apple 的", async () => {
  useFakeAI();
  for (const flag of [undefined, "", "0", "true", 1]) {
    const env = shop({ ALLOW_TEST_ROOTS: flag });
    assert.equal((await read(await ask(env, { full: fullOf() }))).code, "bad_receipt");
    assert.equal((await read(await balance(env, { full: fullOf() }))).code, "bad_receipt");
  }
  assert.equal(aiCalls, 0);
  // 開了旗標但沒給清單，也是只信 Apple 的
  assert.equal((await read(await balance(shop({ TRUSTED_ROOTS: undefined }), { full: fullOf() }))).code, "bad_receipt");
  assert.equal((await balance(shop(), { full: fullOf() })).status, 200);
});

await test("帳本：Sandbox 和 Production 的帳分開", async () => {
  useFakeAI();
  const env = shop();
  const prod = { full: fullOf("1000") }, sand = { full: fullOf("1000", { environment: "Sandbox" }) };
  await ask(env, prod);
  await balance(env, { ...sand, packs: [packOf("p1", { environment: "Sandbox" })] });
  assert.deepEqual((await read(await balance(env, prod))).quota, quota(9, 10, 1));
  assert.deepEqual((await read(await balance(env, sand))).quota, quota(20, 20, 0, ["p1"]));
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
