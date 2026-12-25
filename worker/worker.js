// 瓜相「問古書」的中繼站（Cloudflare Worker）。
// 只收文字：依據清單、簡介、問題。不收照片、不收臉部座標。金鑰放在 Cloudflare 的環境變數，不在網頁裡。
// app 另外會帶 Apple 簽過的購買憑證，用來算還剩幾題（receipt.js 驗憑證、ledger.js 記帳）。
import { askOnce, checkBody, LIMITS } from "../prompt.js";
import { openAccount, spendOne, OUT_OF_QUESTIONS } from "./ledger.js";

// 請求最大多少字。購買憑證一張大約 4–6 千字，要放得下 1 張買斷加 20 張題包
const MAX_BODY = LIMITS.packChars + 8000 + 150000;

const json = (obj, status, origin) => new Response(JSON.stringify(obj), {
  status, headers: { "content-type": "application/json; charset=utf-8", ...cors(origin) } });
const cors = origin => ({
  "access-control-allow-origin": origin || "*",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-allow-headers": "content-type",
  "vary": "origin" });

// 叫一次 AI 最多等多久。askOnce 格式不對會再問一次，兩次加起來 44 秒，比 app 等的 60 秒短
export const AI_TIMEOUT_MS = 22000;
const AI_DOWN = "AI 服務暫時無法回答";

// 逾時算 AI 沒答出來（丟錯誤），不扣題數
export async function callClaude(env, system, messages, timeoutMs = AI_TIMEOUT_MS) {
  const stop = new AbortController();
  const timer = setTimeout(() => stop.abort(), timeoutMs);
  try {
    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "content-type": "application/json", "x-api-key": env.ANTHROPIC_API_KEY, "anthropic-version": "2023-06-01" },
      body: JSON.stringify({ model: env.MODEL || "claude-sonnet-5-5", max_tokens: 1500, system, messages }),
      signal: stop.signal
    }).catch(() => null);
    if (!r || !r.ok) throw new Error(AI_DOWN);
    const data = await r.json().catch(() => ({}));
    // 回答讀到一半時間到了，也算逾時
    if (stop.signal.aborted) throw new Error(AI_DOWN);
    return (data.content || []).filter(c => c.type === "text").map(c => c.text).join("\n");
  } finally {
    clearTimeout(timer);
  }
}

// 次數限制。算誰的看請求要不要購買憑證：
// - 要憑證的（app、開了 REQUIRE_ENTITLEMENT）：憑證驗過之後，用帳號算（acct:環境:買斷交易編號）。
//   同一個 IP 後面的別人（公司、學校、行動網路）不會互相拖累
// - 不要憑證的（網頁、沒開 REQUIRE_ENTITLEMENT）：同一個網路位址（IP）算一個人
// - 憑證驗不過的：用 IP 吃每分鐘限速，免得有人拿壞憑證一直打
// 不收裝置編號，免得多一項要申報的資料。
// 兩層，都是有綁才生效，沒綁就照舊放行（本機開發、還沒設定時不會壞）：
// 1. ASK_BURST：Cloudflare 內建的限速（wrangler.toml 的 [[ratelimits]]），擋短時間連發
// 2. ASK_KV：每天的題數，存在 KV。上限看 DAILY_LIMIT，台灣時間半夜十二點換日
export function clientKey(req) {
  return req.headers.get("cf-connecting-ip") || req.headers.get("x-forwarded-for")?.split(",")[0].trim() || "unknown";
}

export function taipeiDay(now = Date.now()) {
  return new Date(now + 8 * 3600 * 1000).toISOString().slice(0, 10);
}

// 第一層（每分鐘）
export async function checkBurst(env, key) {
  if (env.ASK_BURST) {
    const { success } = await env.ASK_BURST.limit({ key });
    if (!success) return { status: 429, error: "問得太快了，等一分鐘再問。" };
  }
  return null;
}

// 第二層（每天）。沒超過就記一題
export async function checkDaily(env, key, now = Date.now()) {
  const daily = Number(env.DAILY_LIMIT || 0);
  if (env.ASK_KV && daily > 0) {
    const k = `day:${taipeiDay(now)}:${key}`;
    const used = Number(await env.ASK_KV.get(k)) || 0;
    if (used >= daily) return { status: 429, error: `今天已經問了 ${daily} 題，明天再來。` };
    // KV 不是即時一致，同時湧進來的幾題可能多算過一兩題；擋一般使用夠了
    await env.ASK_KV.put(k, String(used + 1), { expirationTtl: 2 * 24 * 3600 });
  }
  return null;
}

// 兩層一起看
export async function checkLimits(env, key, now = Date.now()) {
  return await checkBurst(env, key) || await checkDaily(env, key, now);
}

export default {
  async fetch(req, env) {
    const origin = req.headers.get("origin") || "";
    const allowed = (env.ALLOWED_ORIGINS || "https://domyweb666.github.io").split(",").map(s => s.trim());
    // iOS app 不是瀏覽器，不會帶 origin；改認 app 自己帶的標頭。
    // 這個標頭誰都能假造，擋不了有心人，所以靠下面的次數限制兜底（HANDOFF 第八節）。
    const fromApp = !origin && env.ALLOW_APP === "1" && /^ios\/[\d.]+$/.test(req.headers.get("x-guaxiang-client") || "");
    const ok = fromApp || allowed.includes(origin) || (env.ALLOW_LOCALHOST === "1" && /^http:\/\/localhost(:\d+)?$/.test(origin));
    if (req.method === "OPTIONS") return new Response(null, { status: ok ? 204 : 403, headers: ok ? cors(origin) : {} });
    if (req.method !== "POST") return json({ error: "只接受 POST" }, 405, origin);
    if (!ok) return json({ error: "來源不允許" }, 403, "");

    const raw = await req.text();
    if (raw.length > MAX_BODY) return json({ error: "內容太長" }, 413, origin);
    let body; try { body = JSON.parse(raw); } catch { return json({ error: "格式錯誤" }, 400, origin); }

    // 題數帳本只管 app：REQUIRE_ENTITLEMENT 開著、而且是 app 來的，才要購買憑證。網頁照舊
    const needReceipt = fromApp && env.REQUIRE_ENTITLEMENT === "1";
    const limitReply = hit => json({ error: hit.error }, hit.status, origin);
    // 驗憑證、查帳。回 { account } 或 { reply }（要直接回給對方的錯誤）
    const open = async () => {
      if (!env.ASK_KV) return { reply: json({ error: "中繼站還沒設定好。" }, 503, origin) };
      try {
        return { account: await openAccount(env, body.entitlement) };
      } catch (e) {
        if (e.code === "bad_receipt") {
          // 憑證驗不過：沒有帳號可以算，用 IP 吃每分鐘限速，免得被拿來狂打驗章
          const fast = await checkBurst(env, clientKey(req));
          if (fast) return { reply: limitReply(fast) };
        }
        if (e.code === "no_entitlement" || e.code === "bad_receipt") return { reply: json({ error: e.message, code: e.code }, 402, origin) };
        throw e;
      }
    };

    // 只查題數：不叫 AI、不扣題數、不吃每分鐘限速和每天的上限。
    // app 一打開、買完、恢復購買都會查，同一個 IP 後面人一多就會被限速誤擋，所以不限
    if (body && body.balance === true) {
      if (!needReceipt) return json({ quota: null }, 200, origin);
      const { account, reply } = await open();
      return reply || json({ quota: account.quota }, 200, origin);
    }

    const wrong = checkBody(body);
    if (wrong) return json({ error: wrong }, 400, origin);

    // 要憑證的先驗憑證開帳，之後的次數限制算在帳號上；不要憑證的算在 IP 上
    let account = null, limitKey = clientKey(req);
    if (needReceipt) {
      const got = await open();
      if (got.reply) return got.reply;
      account = got.account;
      limitKey = account.key;
    }

    const fast = await checkBurst(env, limitKey);
    if (fast) return limitReply(fast);
    // 題數用完的不算進每天的題數
    if (account && account.quota.left <= 0) return json({ error: OUT_OF_QUESTIONS, code: "out_of_questions", quota: account.quota }, 402, origin);
    // 格式對了才算一題，打錯格式的不扣次數
    const full = await checkDaily(env, limitKey);
    if (full) return limitReply(full);

    // 回 {kind, answer}：已經檢查過的結構，跑題和健康那幾種不帶模型寫的字（prompt.js 的 askOnce）
    let answer;
    try {
      answer = await askOnce(body, (system, messages) => callClaude(env, system, messages));
    } catch (e) {
      // AI 沒答出來（包含逾時），不扣題數
      return json({ error: e.message }, 502, origin);
    }
    if (!account) return json(answer, 200, origin);

    // 答出來了才扣一題。答案已經算出來了就一定要回：帳本寫不進去也照樣回答案，
    // 題數用扣題前算好的那份減一，並留一行紀錄
    let quota;
    try {
      quota = await spendOne(env, account);
    } catch (e) {
      console.error(`扣題沒寫進帳本 ${account.key}：${e?.message || e}`);
      quota = { ...account.quota, left: Math.max(0, account.quota.left - 1), used: account.quota.used + 1 };
    }
    return json({ ...answer, quota }, 200, origin);
  }
};
