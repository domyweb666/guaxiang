// 驗 App Store 的購買憑證（StoreKit 2 的 signed transaction，JWS 格式，ES256）。
// 只用 Workers 內建的 WebCrypto，不裝套件。做三件事：
// 1. 憑證鏈：JWS 標頭帶三張憑證（leaf、intermediate、root），一張簽一張，root 要是 Apple 的那一張
// 2. 簽章：用 leaf 的公鑰驗 JWS
// 3. 內容：簽的當時三張憑證都在有效期內、是不是瓜相的、是不是預期的商品、是正式還是沙盒
// 任何一步不對都丟同一句話的錯誤（code 是 bad_receipt），不告訴對方錯在哪。

// Apple Root CA - G3 整張憑證（DER）的 SHA-256。
// 2026-12-25 下載 https://www.apple.com/certificateauthority/AppleRootCA-G3.cer 算過 SHA-256，一樣。這張憑證到 2039-04-30
export const APPLE_ROOT_G3_SHA256 = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";
export const APPLE_ROOTS = [APPLE_ROOT_G3_SHA256];
export const DEFAULT_BUNDLE_ID = "org.domyweb.guaxiang";
export const BAD_RECEIPT = "購買憑證驗不過。請按「恢復購買」再試一次。";

// why 只留在錯誤物件上給測試和 log 看，不會送給用戶端
export function badReceipt(why) {
  const e = new Error(BAD_RECEIPT);
  e.code = "bad_receipt";
  e.detail = why;
  return e;
}
const fail = why => { throw badReceipt(why); };

// ---------- 小工具 ----------

const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
const ascii = bytes => String.fromCharCode(...bytes);
const sameBytes = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);

function fromBase64(s) {
  if (typeof s !== "string" || !s) fail("base64");
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function fromBase64url(s) {
  if (typeof s !== "string" || !/^[A-Za-z0-9_-]+$/.test(s)) fail("base64url");
  return fromBase64(s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - s.length % 4) % 4));
}

const jsonPart = s => JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(fromBase64url(s)));

// ---------- 最小的 DER／X.509 解析 ----------
// 只認這裡用得到的：長度最多 4 個位元組、標籤只有一個位元組。其他寫法一律當成壞的。

function tlv(buf, at, end = buf.length) {
  if (at + 2 > end) fail("der: 太短");
  const tag = buf[at];
  if ((tag & 0x1f) === 0x1f) fail("der: 不支援的標籤");
  let len = buf[at + 1], p = at + 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n < 1 || n > 4 || p + n > end) fail("der: 長度");
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + buf[p++];
  }
  if (p + len > end) fail("der: 超出範圍");
  return { tag, at, start: p, end: p + len };
}

function children(buf, node) {
  const out = [];
  for (let p = node.start; p < node.end;) {
    const c = tlv(buf, p, node.end);
    out.push(c);
    p = c.end;
  }
  return out;
}

const whole = (buf, node) => buf.subarray(node.at, node.end);
const inner = (buf, node) => buf.subarray(node.start, node.end);

// 用得到的 OID（DER 內容的十六進位）
const SIG_HASH = {
  "2a8648ce3d040302": "SHA-256",   // ecdsa-with-SHA256
  "2a8648ce3d040303": "SHA-384"    // ecdsa-with-SHA384
};
const EC_PUBLIC_KEY = "2a8648ce3d0201";
const CURVES = {
  "2a8648ce3d030107": { name: "P-256", size: 32 },
  "2b81040022": { name: "P-384", size: 48 }
};
// Apple 放在憑證裡的標記
const OID_APPLE_LEAF = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x0b, 0x01];          // 1.2.840.113635.100.6.11.1
const OID_APPLE_INTERMEDIATE = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x02, 0x01];  // 1.2.840.113635.100.6.2.1

// 憑證上的時間。UTCTime（兩位數年份）和 GeneralizedTime（四位數年份）都只收到秒、結尾是 Z 的寫法
export function derTime(tag, text) {
  let m, year;
  if (tag === 0x17 && (m = /^(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text))) year = Number(m[1]) + (Number(m[1]) < 50 ? 2000 : 1900);
  else if (tag === 0x18 && (m = /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text))) year = Number(m[1]);
  else fail("der: 時間格式");
  return Date.UTC(year, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
}

// DER 的整數 → 固定長度（前面補零）。WebCrypto 的 ECDSA 簽章要 r、s 各一段接起來
function fixedInt(buf, node, size) {
  if (node.tag !== 0x02) fail("der: 簽章不是整數");
  let v = inner(buf, node);
  while (v.length > 1 && v[0] === 0) v = v.subarray(1);
  if (v.length > size) fail("der: 簽章太長");
  const out = new Uint8Array(size);
  out.set(v, size - v.length);
  return out;
}

// 從一張憑證取出驗章要用的幾樣東西
export function parseCert(der) {
  const cert = tlv(der, 0);
  if (cert.tag !== 0x30 || cert.end !== der.length) fail("cert: 外層");
  const top = children(der, cert);
  if (top.length !== 3 || top[0].tag !== 0x30 || top[1].tag !== 0x30 || top[2].tag !== 0x03) fail("cert: 三段");
  const [tbs, alg, sig] = top;

  // tbsCertificate：版本（可能沒有）、序號、簽章演算法、發行者、有效期、主體、公鑰……
  const f = children(der, tbs);
  const i = f[0]?.tag === 0xa0 ? 1 : 0;
  if (f.length < i + 6) fail("cert: 欄位不夠");
  const [, innerAlg, issuer, validity, subject, spki] = f.slice(i);
  if (!sameBytes(whole(der, alg), whole(der, innerAlg))) fail("cert: 裡外的演算法不一樣");

  const algOID = children(der, alg)[0];
  const hash = algOID?.tag === 0x06 ? SIG_HASH[hex(inner(der, algOID))] : null;
  if (!hash) fail("cert: 不支援的簽章演算法");

  // 簽章是 BIT STRING，第一個位元組是 0，後面包著 SEQUENCE { r, s }
  if (sig.end - sig.start < 3 || der[sig.start] !== 0) fail("cert: 簽章");
  const rs = tlv(der, sig.start + 1, sig.end);
  const pair = children(der, rs);
  if (rs.tag !== 0x30 || rs.end !== sig.end || pair.length !== 2) fail("cert: 簽章內容");

  // 公鑰：只收橢圓曲線 P-256 和 P-384
  const keyParts = children(der, spki);
  const keyAlg = keyParts[0] ? children(der, keyParts[0]) : [];
  if (spki.tag !== 0x30 || keyParts.length !== 2 || keyAlg.length !== 2 || hex(inner(der, keyAlg[0])) !== EC_PUBLIC_KEY) fail("cert: 公鑰種類");
  const curve = CURVES[hex(inner(der, keyAlg[1]))];
  if (!curve) fail("cert: 不支援的曲線");

  const times = children(der, validity);
  if (validity.tag !== 0x30 || times.length !== 2) fail("cert: 有效期");

  return {
    der, hash, curve,
    tbs: whole(der, tbs),
    spki: whole(der, spki),
    issuer: whole(der, issuer),
    subject: whole(der, subject),
    notBefore: derTime(times[0].tag, ascii(inner(der, times[0]))),
    notAfter: derTime(times[1].tag, ascii(inner(der, times[1]))),
    // 簽這張憑證的人用哪條曲線，r、s 就是那個長度；驗的時候才知道，所以先留著原樣
    signature: size => { const out = new Uint8Array(size * 2); out.set(fixedInt(der, pair[0], size)); out.set(fixedInt(der, pair[1], size), size); return out; }
  };
}

const importKey = cert => crypto.subtle.importKey("spki", cert.spki, { name: "ECDSA", namedCurve: cert.curve.name }, false, ["verify"]);

// child 是不是 parent 簽的
async function signedBy(child, parent) {
  if (!sameBytes(child.issuer, parent.subject)) return false;
  return crypto.subtle.verify({ name: "ECDSA", hash: child.hash }, await importKey(parent), child.signature(parent.curve.size), child.tbs);
}

// 在憑證內容裡找某個 OID 的編碼（06、長度、內容）
function hasOID(bytes, oid) {
  const needle = [0x06, oid.length, ...oid];
  outer: for (let i = 0; i + needle.length <= bytes.length; i++) {
    for (let j = 0; j < needle.length; j++) if (bytes[i + j] !== needle[j]) continue outer;
    return true;
  }
  return false;
}

const cleanPrint = s => String(s).toLowerCase().replace(/[^0-9a-f]/g, "");

// 驗憑證鏈，回傳三張憑證 [leaf, intermediate, root]。x5c 是三個 base64 字串，順序一樣。
// 有效期不在這裡看，等簽章驗過、知道憑證是哪一天簽的再看（下面的 verify）
async function verifyChain(x5c, { trustedRoots, requireAppleOIDs }) {
  if (!Array.isArray(x5c) || x5c.length !== 3) fail("x5c 要剛好三張");
  const [leaf, mid, root] = x5c.map(s => parseCert(fromBase64(s)));

  const print = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", root.der)));
  if (!trustedRoots.map(cleanPrint).includes(print)) fail("root 不在信任清單");

  if (!await signedBy(mid, root)) fail("intermediate 不是 root 簽的");
  if (!await signedBy(leaf, mid)) fail("leaf 不是 intermediate 簽的");

  if (requireAppleOIDs) {
    if (!hasOID(leaf.tbs, OID_APPLE_LEAF)) fail("leaf 沒有 Apple 的標記");
    if (!hasOID(mid.tbs, OID_APPLE_INTERMEDIATE)) fail("intermediate 沒有 Apple 的標記");
  }
  return [leaf, mid, root];
}

// signedDate 最多可以比現在晚多久（兩邊時鐘有點誤差）
const SIGNED_DATE_SLACK = 24 * 3600 * 1000;

const idText = v => (typeof v === "string" && v) || (typeof v === "number" && Number.isFinite(v)) ? String(v) : fail("交易編號");

async function verify(jws, { bundleId = DEFAULT_BUNDLE_ID, productId, trustedRoots = APPLE_ROOTS, now = Date.now(), requireAppleOIDs = true }) {
  if (typeof jws !== "string") fail("不是字串");
  const parts = jws.split(".");
  if (parts.length !== 3) fail("不是三段");
  const header = jsonPart(parts[0]);
  if (!header || header.alg !== "ES256") fail("alg 不是 ES256");

  const chain = await verifyChain(header.x5c, { trustedRoots, requireAppleOIDs });
  const leaf = chain[0];
  if (leaf.curve.name !== "P-256") fail("leaf 不是 P-256");
  const sig = fromBase64url(parts[2]);
  if (sig.length !== 64) fail("簽章長度");
  const signed = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  if (!await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, await importKey(leaf), sig, signed)) fail("簽章不對");

  const p = jsonPart(parts[1]);
  if (!p || typeof p !== "object") fail("內容");
  // 憑證有效期照「簽這張購買憑證的那一刻」（signedDate，毫秒）來看，不照現在。
  // 買斷是一輩子的，手機上那張可能是一兩年前簽的，到今天 leaf 憑證早就過期了，但簽的當時是有效的
  const signedAt = p.signedDate;
  if (typeof signedAt !== "number" || !Number.isFinite(signedAt) || signedAt <= 0) fail("signedDate 不是合理的數字");
  if (signedAt > now + SIGNED_DATE_SLACK) fail("signedDate 在未來");
  for (const c of chain) if (signedAt < c.notBefore || signedAt > c.notAfter) fail("簽的時候憑證不在有效期內");
  if (p.bundleId !== bundleId) fail("bundleId 不對");
  const wanted = Array.isArray(productId) ? productId : [productId];
  if (typeof p.productId !== "string" || !wanted.includes(p.productId)) fail("productId 不對");
  // Xcode 是本機測試用的假購買，誰都簽得出來，不收
  if (p.environment !== "Production" && p.environment !== "Sandbox") fail("environment 不收");
  return {
    transactionId: idText(p.transactionId),
    originalTransactionId: idText(p.originalTransactionId),
    productId: p.productId,
    environment: p.environment,
    revoked: p.revocationDate != null
  };
}

// 驗一張購買憑證。過了回 { transactionId, originalTransactionId, productId, environment, revoked }，
// 不過就丟 code 是 bad_receipt 的錯誤。
// options：bundleId、productId（一個字串或一串）、trustedRoots（root 指紋清單）、requireAppleOIDs、
// now（毫秒，只用來擋 signedDate 寫在未來的憑證）
export async function verifyTransaction(jws, options = {}) {
  try {
    return await verify(jws, options);
  } catch (e) {
    throw e?.code === "bad_receipt" ? e : badReceipt(String(e?.message || e));
  }
}

// 不驗章，只看裡面寫的交易編號和有沒有退款。只能拿來決定「要不要花力氣驗」，不能當成真的。
// 看不懂就回 null
export function peekTransaction(jws) {
  try {
    const p = jsonPart(String(jws).split(".")[1]);
    return { transactionId: idText(p.transactionId), revoked: p.revocationDate != null };
  } catch {
    return null;
  }
}
