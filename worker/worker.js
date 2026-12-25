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

async function callClaude(env, system, messages) {
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "content-type": "application/json", "x-api-key": env.ANTHROPIC_API_KEY, "anthropic-version": "2023-06-01" },
    body: JSON.stringify({ model: env.MODEL || "claude-sonnet-5-5", max_tokens: 1500, system, messages })
  }).catch(() => null);
  if (!r || !r.ok) throw new Error("AI 服務暫時無法回答");
  const data = await r.json().catch(() => ({}));
  return (data.content || []).filter(c => c.type === "text").map(c => c.text).join("\n");
}

// 次數限制：同一個網路位址（IP）算一個人。不收裝置編號，免得多一項要申報的資料。
// 兩層，都是有綁才生效，沒綁就照舊放行（本機開發、還沒設定時不會壞）：
// 1. ASK_BURST：Cloudflare 內建的限速（wrangler.toml 的 [[ratelimits]]），擋短時間連發
// 2. ASK_KV：每天的題數，存在 KV。上限看 DAILY_LIMIT，台灣時間半夜十二點換日
export function clientKey(req) {
  return req.headers.get("cf-connecting-ip") || req.headers.get("x-forwarded-for")?.split(",")[0].trim() || "unknown";
}

export function taipeiDay(now = Date.now()) {
  return new Date(now + 8 * 3600 * 1000).toISOString().slice(0, 10);
}

// 只看第一層（每分鐘）。查題數的請求用這個，不吃每天的題數
export async function checkBurst(env, key) {
  if (env.ASK_BURST) {
    const { success } = await env.ASK_BURST.limit({ key });
    if (!success) return { status: 429, error: "問得太快了，等一分鐘再問。" };
  }
  return null;
}

export async function checkLimits(env, key, now = Date.now()) {
  const fast = await checkBurst(env, key);
  if (fast) return fast;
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

export default {
  async fetch(req, env) {
    const origin = req.headers.get("origin") || "";
    const allowed = (env.ALLOWED_ORIGINS || "https://domyweb666.github.io").split(",").map(s => s.trim());
    // iOS app 不是瀏覽器，不會帶 origin；改認 app 自己帶的標頭。
    // 這個標頭誰都能假造，擋不了有心人，所以靠下面 checkLimits 的次數限制兜底（HANDOFF 第八節）。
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
    // 驗憑證、查帳。回 { account } 或 { reply }（要直接回給對方的錯誤）
    const open = async () => {
      if (!env.ASK_KV) return { reply: json({ error: "中繼站還沒設定好。" }, 503, origin) };
      try {
        return { account: await openAccount(env, body.entitlement) };
      } catch (e) {
        if (e.code === "no_entitlement" || e.code === "bad_receipt") return { reply: json({ error: e.message, code: e.code }, 402, origin) };
        throw e;
      }
    };

    // 只查題數：不叫 AI、不扣題數、不吃每天的上限，只吃每分鐘的限速
    if (body && body.balance === true) {
      const fast = await checkBurst(env, clientKey(req));
      if (fast) return json({ error: fast.error }, fast.status, origin);
      if (!needReceipt) return json({ quota: null }, 200, origin);
      const { account, reply } = await open();
      return reply || json({ quota: account.quota }, 200, origin);
    }

    const wrong = checkBody(body);
    if (wrong) return json({ error: wrong }, 400, origin);

    // 格式對了才算一題，打錯格式的不扣次數
    const limited = await checkLimits(env, clientKey(req));
    if (limited) return json({ error: limited.error }, limited.status, origin);

    let account = null;
    if (needReceipt) {
      const got = await open();
      if (got.reply) return got.reply;
      account = got.account;
      if (account.quota.left <= 0) return json({ error: OUT_OF_QUESTIONS, code: "out_of_questions", quota: account.quota }, 402, origin);
    }

    // 回 {kind, answer}：已經檢查過的結構，跑題和健康那幾種不帶模型寫的字（prompt.js 的 askOnce）
    let answer;
    try {
      answer = await askOnce(body, (system, messages) => callClaude(env, system, messages));
    } catch (e) {
      // AI 沒答出來，不扣題數
      return json({ error: e.message }, 502, origin);
    }
    // 答出來了才扣一題
    return json(account ? { ...answer, quota: await spendOne(env, account) } : answer, 200, origin);
  }
};
