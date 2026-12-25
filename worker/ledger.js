// 題數帳本。存在 KV（綁定 ASK_KV，跟每日上限同一個）。
// 帳號＝買斷「完整版」那筆交易的編號（originalTransactionId）。重裝、換手機只要恢復購買，拿到的是同一個編號，題數就回來。
// 存三種鍵：
//   acct:{環境}:{買斷交易編號} → { used: 用了幾題, packs: [記在這個帳上的題包交易編號],
//                                  fullRevoked: true（買斷退款過才有）, revokedPacks: [退款過的題包交易編號]（有才存） }
//   pack:{環境}:{題包交易編號} → 這包記在哪個帳號上（同一包只能記到一個帳號）
//   refund:{環境}:{題包交易編號} → 這包退款過（哪個帳號都不能再記）
// 環境是 Production 或 Sandbox，兩邊的帳分開。
// 不存 Apple 帳號、不存裝置編號、不存問答內容。
import { DEFAULT_BUNDLE_ID, peekTransaction, verifyTransaction } from "./receipt.js";

export const PRODUCT_FULL = "org.domyweb.guaxiang.full";
export const PRODUCT_PACK = "org.domyweb.guaxiang.questions10";
// 一次請求最多看幾個題包憑證，多的不理
export const MAX_PACKS_PER_REQUEST = 20;
export const NO_ENTITLEMENT = "要先買完整版才能問古書。買過的話，請按「恢復購買」。";
export const OUT_OF_QUESTIONS = "題數用完了。再買 10 題可以繼續問。";

function noEntitlement() {
  const e = new Error(NO_ENTITLEMENT);
  e.code = "no_entitlement";
  return e;
}

// 環境變數的數字。沒設或亂填就用預設值
const count = (v, fallback) => (v == null || v === "" || !Number.isFinite(Number(v)) || Number(v) < 0 ? fallback : Math.floor(Number(v)));

// 買斷送幾題（INCLUDED_QUESTIONS）、一包題包幾題（PACK_QUESTIONS），預設都是 10。
// 買斷退款過（acct.fullRevoked）就不算送的那幾題，只算題包。
// rejected：這次請求送來、但不能用的題包編號（記在別的帳號上，或退款過）。app 看到會把那包收掉
export function quotaOf(env, acct, rejected = []) {
  const allowance = (acct.fullRevoked ? 0 : count(env.INCLUDED_QUESTIONS, 10)) + count(env.PACK_QUESTIONS, 10) * acct.packs.length;
  return { left: Math.max(0, allowance - acct.used), allowance, used: acct.used, packs: [...acct.packs], rejected: [...rejected] };
}

const idList = v => (Array.isArray(v) ? [...new Set(v.filter(x => typeof x === "string" && x))] : []);

function readAccount(raw) {
  let o = null;
  try { o = JSON.parse(raw); } catch { /* 沒有這個帳，或存壞了：當成新帳 */ }
  return {
    used: Number.isFinite(o?.used) && o.used > 0 ? Math.floor(o.used) : 0,
    packs: idList(o?.packs),
    fullRevoked: o?.fullRevoked === true,
    revokedPacks: idList(o?.revokedPacks)
  };
}

// 退款的兩個欄位有東西才存，沒退過款的帳長得跟以前一樣
const writeAccount = a => JSON.stringify({
  used: a.used, packs: a.packs,
  ...(a.fullRevoked ? { fullRevoked: true } : {}),
  ...(a.revokedPacks.length ? { revokedPacks: a.revokedPacks } : {})
});

// 改帳都走這裡：寫之前重讀一次最新的帳，只動 change 要動的欄位，其他照重讀到的寫回去。
// 讀帳和寫帳中間可能隔很久（等 AI 回答要幾十秒），這段時間別的請求可能加了題包或扣了題，不能拿舊的整份蓋回去。
// KV 沒有交易，重讀到寫入這一小段還是可能撞到，同時送出的幾題可能少扣一兩題；擋一般使用夠了
async function amend(kv, key, change) {
  const fresh = readAccount(await kv.get(key));
  change(fresh);
  await kv.put(key, writeAccount(fresh));
  return fresh;
}

const receiptOptions = (env, now) => ({
  bundleId: env.BUNDLE_ID || DEFAULT_BUNDLE_ID,
  // TRUSTED_ROOTS 只給測試用（換成測試的 root），而且要 ALLOW_TEST_ROOTS 是 "1" 才讀。
  // 正式環境兩個都不要設，沒設就只信 Apple 的
  ...(env.ALLOW_TEST_ROOTS === "1" && env.TRUSTED_ROOTS
    ? { trustedRoots: String(env.TRUSTED_ROOTS).split(",").map(s => s.trim()).filter(Boolean) } : {}),
  ...(now == null ? {} : { now })
});

// 驗憑證、把這次帶來的題包記到帳上，回傳帳號 { key, acct, rejected, quota }。
// 沒給買斷憑證丟 no_entitlement；買斷憑證驗不過丟 bad_receipt。題包驗不過只略過那一包。
export async function openAccount(env, entitlement, now) {
  const full = entitlement && typeof entitlement === "object" ? entitlement.full : null;
  if (typeof full !== "string" || !full) throw noEntitlement();
  const options = receiptOptions(env, now);
  const tx = await verifyTransaction(full, { ...options, productId: PRODUCT_FULL });

  const kv = env.ASK_KV, owner = tx.originalTransactionId, where = tx.environment;
  const key = `acct:${where}:${owner}`;
  let acct = readAccount(await kv.get(key));

  // 先照讀到的帳算出這次要加哪幾包、拿掉哪幾包，最後一次改帳
  const onBook = new Set(acct.packs), refunded = new Set(acct.revokedPacks);
  const add = new Set(), drop = new Set(), rejected = new Set();

  const list = Array.isArray(entitlement.packs) ? entitlement.packs.slice(0, MAX_PACKS_PER_REQUEST) : [];
  for (const jws of list) {
    // 省工：先不驗章，看一眼交易編號。已經知道結果的就不用再驗：
    // 沒退款的憑證，那包已經在帳上、或帳上記著它退款過；退款的憑證，帳上已經記著它退款過
    const peek = peekTransaction(jws);
    if (!peek) continue;
    if (peek.revoked ? refunded.has(peek.transactionId) && !onBook.has(peek.transactionId)
      : onBook.has(peek.transactionId)) continue;
    // 退款前的舊憑證：這包再也不能用，告訴 app 收掉，不然它每次都會重送
    if (!peek.revoked && refunded.has(peek.transactionId)) { rejected.add(peek.transactionId); continue; }

    let pack;
    try { pack = await verifyTransaction(jws, { ...options, productId: PRODUCT_PACK }); } catch { continue; }
    if (pack.environment !== where) continue;
    const id = pack.transactionId;
    const packKey = `pack:${where}:${id}`, refundKey = `refund:${where}:${id}`;

    if (pack.revoked) {
      // 題包退款了：從帳上拿掉，並且記住它退款過。之後再送退款前的舊憑證也不會記回來
      if (onBook.has(id)) await kv.delete(packKey);
      await kv.put(refundKey, "1");
      onBook.delete(id); add.delete(id);
      refunded.add(id); drop.add(id);
      continue;
    }
    if (onBook.has(id)) continue;
    // 在別的帳號退款過的也不收
    if (await kv.get(refundKey)) { rejected.add(id); continue; }
    // 已經被別的帳號記走的：不加題數，把編號放進 rejected 告訴 app
    const takenBy = await kv.get(packKey);
    if (takenBy && takenBy !== owner) { rejected.add(id); continue; }
    if (!takenBy) await kv.put(packKey, owner);
    onBook.add(id); add.add(id);
  }

  // 買斷退款：看過一次就記在帳上。之後再送退款前的舊憑證，也不算送的那幾題
  if (add.size || drop.size || (tx.revoked && !acct.fullRevoked)) {
    acct = await amend(kv, key, a => {
      a.packs = [...a.packs.filter(id => !drop.has(id)), ...[...add].filter(id => !a.packs.includes(id))];
      a.revokedPacks = [...new Set([...a.revokedPacks, ...drop])];
      if (tx.revoked) a.fullRevoked = true;
    });
  }
  return { key, acct, rejected: [...rejected], quota: quotaOf(env, acct, [...rejected]) };
}

// 扣一題，回傳新的題數。重讀最新的帳只把 used 加一，中途加進來的題包不會被蓋掉
export async function spendOne(env, account) {
  account.acct = await amend(env.ASK_KV, account.key, a => { a.used += 1; });
  return quotaOf(env, account.acct, account.rejected);
}
