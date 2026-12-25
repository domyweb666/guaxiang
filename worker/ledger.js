// 題數帳本。存在 KV（綁定 ASK_KV，跟每日上限同一個）。
// 帳號＝買斷「完整版」那筆交易的編號（originalTransactionId）。重裝、換手機只要恢復購買，拿到的是同一個編號，題數就回來。
// 存兩種鍵：
//   acct:{環境}:{買斷交易編號} → { used: 用了幾題, packs: [記在這個帳上的題包交易編號] }
//   pack:{環境}:{題包交易編號} → 這包記在哪個帳號上（同一包只能記到一個帳號）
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
// 買斷退款了就不算送的那幾題，只算題包。
export function quotaOf(env, acct, fullRevoked) {
  const allowance = (fullRevoked ? 0 : count(env.INCLUDED_QUESTIONS, 10)) + count(env.PACK_QUESTIONS, 10) * acct.packs.length;
  return { left: Math.max(0, allowance - acct.used), allowance, used: acct.used, packs: [...acct.packs] };
}

function readAccount(raw) {
  let o = null;
  try { o = JSON.parse(raw); } catch { /* 沒有這個帳，或存壞了：當成新帳 */ }
  return {
    used: Number.isFinite(o?.used) && o.used > 0 ? Math.floor(o.used) : 0,
    packs: Array.isArray(o?.packs) ? [...new Set(o.packs.filter(x => typeof x === "string" && x))] : []
  };
}

const receiptOptions = (env, now) => ({
  bundleId: env.BUNDLE_ID || DEFAULT_BUNDLE_ID,
  // TRUSTED_ROOTS 只給測試用（換成測試的 root）。正式環境不要設，沒設就只信 Apple 的
  ...(env.TRUSTED_ROOTS ? { trustedRoots: String(env.TRUSTED_ROOTS).split(",").map(s => s.trim()).filter(Boolean) } : {}),
  ...(now == null ? {} : { now })
});

// 驗憑證、把這次帶來的題包記到帳上，回傳帳號。
// 沒給買斷憑證丟 no_entitlement；買斷憑證驗不過丟 bad_receipt。題包驗不過只略過那一包。
export async function openAccount(env, entitlement, now) {
  const full = entitlement && typeof entitlement === "object" ? entitlement.full : null;
  if (typeof full !== "string" || !full) throw noEntitlement();
  const options = receiptOptions(env, now);
  const tx = await verifyTransaction(full, { ...options, productId: PRODUCT_FULL });

  const kv = env.ASK_KV, owner = tx.originalTransactionId, where = tx.environment;
  const key = `acct:${where}:${owner}`;
  const acct = readAccount(await kv.get(key));
  let changed = false;

  const list = Array.isArray(entitlement.packs) ? entitlement.packs.slice(0, MAX_PACKS_PER_REQUEST) : [];
  for (const jws of list) {
    // 省工：先不驗章，看一眼交易編號。已經在帳上而且沒退款的，不用再驗；不在帳上又已經退款的，也不用驗
    const peek = peekTransaction(jws);
    if (!peek || acct.packs.includes(peek.transactionId) !== peek.revoked) continue;

    let pack;
    try { pack = await verifyTransaction(jws, { ...options, productId: PRODUCT_PACK }); } catch { continue; }
    if (pack.environment !== where) continue;
    const packKey = `pack:${where}:${pack.transactionId}`;
    const onBook = acct.packs.includes(pack.transactionId);

    if (pack.revoked) {
      // 題包退款了：從帳上拿掉
      if (!onBook) continue;
      acct.packs = acct.packs.filter(id => id !== pack.transactionId);
      await kv.delete(packKey);
      changed = true;
      continue;
    }
    if (onBook) continue;
    // 已經被別的帳號記走的就略過，不算錯
    const takenBy = await kv.get(packKey);
    if (takenBy && takenBy !== owner) continue;
    if (!takenBy) await kv.put(packKey, owner);
    acct.packs.push(pack.transactionId);
    changed = true;
  }

  if (changed) await kv.put(key, JSON.stringify(acct));
  return { key, acct, fullRevoked: tx.revoked, quota: quotaOf(env, acct, tx.revoked) };
}

// 扣一題，回傳新的題數。
// KV 不是即時一致，同時送出的幾題可能少扣一兩題；擋一般使用夠了
export async function spendOne(env, account) {
  account.acct.used += 1;
  await env.ASK_KV.put(account.key, JSON.stringify(account.acct));
  return quotaOf(env, account.acct, account.fullRevoked);
}
