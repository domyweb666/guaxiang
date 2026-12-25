# 瓜相「問古書」中繼站

網頁不能放 AI 金鑰（任何人都看得到），所以要有一個小中繼站：網頁把文字送過來，中繼站加上金鑰轉給 Anthropic，再把回答送回去。

## 第一次部署（Windows 也可以）

1. 申請 Anthropic API 金鑰：https://console.anthropic.com → API Keys
2. 申請 Cloudflare 帳號（免費方案就夠）：https://dash.cloudflare.com
3. 在這個資料夾打開終端機：
   ```
   npx wrangler login
   npx wrangler secret put ANTHROPIC_API_KEY
   npx wrangler deploy
   ```
4. 部署完會顯示網址，像 `https://guaxiang-ask.你的帳號.workers.dev`
5. 把這個網址貼到 `index.html` 最上面的 `ASK_ENDPOINT`，推上 GitHub

## 會傳什麼

只傳文字：這次量測的結果整理（相符、不同、在交界上、沒看、古書條文）、使用者填的簡介（只有年紀，沒有生日）、問題、前幾輪的問答。
不傳照片，不傳臉部座標。
app 另外會傳購買憑證，用來算還剩幾題，細節在下面「題數帳本」。

## 回傳什麼

`{"kind":"answer","answer":"……［E3］"}`。`kind` 有五種：`answer`、`nodata`（沒講到）、`offtopic`（跑題）、`health`（健康）、`chat`（閒聊）。後四種不帶模型寫的字，畫面顯示 `prompt.js` 的 `FIXED`。模型回的格式不對會自動再問一次。

## 費用

每問一題大約幾千個 token。實際價格看 Anthropic 官網。
想省錢可以把 `wrangler.toml` 的 `MODEL` 改成 `claude-haiku-5-5`。

## 次數限制

同一個網路位址（IP）算一個人，不收裝置編號。兩層：

1. **每分鐘**：`wrangler.toml` 的 `[[ratelimits]]`，現在是每分鐘 5 題。部署就生效，不用先建東西
2. **每天**：要先建一個 KV，步驟寫在 `wrangler.toml` 最下面。題數 `DAILY_LIMIT` 還沒定，沒設就不限

被擋時回 429，app 直接顯示「問得太快了」或「今天已經問了 N 題」。格式錯的請求不扣次數。

本機測試：`node worker/worker.test.mjs`（不連網、不呼叫 AI）

## 題數帳本

app 買了「完整版」才能問，買斷送 10 題。用完可以買題包，一包加 10 題。還剩幾題記在中繼站，重裝或換手機只要按「恢復購買」，題數就回來。

這一段只管 app。網頁來的請求照舊，不看憑證也不記帳。

### 收什麼

Apple 簽過的購買憑證（StoreKit 2 的 signed transaction）。買斷一張，題包一包一張。中繼站會驗三件事：憑證是 Apple 簽的、買的是瓜相的商品、環境是正式或沙盒。Xcode 本機測試的假購買不收。

### 存什麼

存在 KV（`ASK_KV`，跟每天題數同一個）：

- 買斷那筆交易的編號，當作帳號
- 這個帳號用了幾題
- 記在這個帳號上的題包交易編號

不存 Apple 帳號，不存裝置編號，不存問答內容。憑證本身驗完就丟。

### 對話格式

app 在原本的內容外多帶一個 `entitlement`：

```
{ "pack": [...], "profile": {...}, "question": "...", "history": [...],
  "entitlement": { "full": "買斷的憑證", "packs": ["題包的憑證", ...] } }
```

`packs` 可以不給。一次最多看 20 張，多的下一次再送。已經記在帳上的題包不用每次都帶。

只查還剩幾題（不叫 AI、不扣題數、不吃每天的上限）：

```
{ "balance": true, "entitlement": { ... } }
```

回應：

| 狀況 | 狀態碼 | 內容 |
| --- | --- | --- |
| 問成功 | 200 | `{ kind, answer, quota }` |
| 查題數 | 200 | `{ quota }` |
| 沒帶買斷憑證 | 402 | `{ error, code: "no_entitlement" }` |
| 買斷憑證驗不過 | 402 | `{ error, code: "bad_receipt" }` |
| 題數用完 | 402 | `{ error, code: "out_of_questions", quota }` |
| 帳本開了但 KV 沒綁 | 503 | `{ error }` |

`quota` 長這樣：`{ "left": 9, "allowance": 10, "used": 1, "packs": ["題包交易編號"] }`。`left` 是還剩幾題，`allowance` 是總共幾題，`packs` 是已經記在這個帳號上的題包。帳本沒開的時候，查題數回 `{ "quota": null }`。

幾條規則：

- AI 有回答才扣一題。AI 沒答出來（502）不扣
- 同一包題包只能記到一個帳號。別的帳號再送同一包，那一包會被略過
- 題包憑證壞掉只略過那一包，其他照算
- 題包退款：app 把退款後的憑證送來，那一包就從帳上拿掉
- 買斷退款：帳號還在，但不算送的 10 題，只算題包
- 正式和沙盒的帳分開

### 上線步驟

1. 核對 Apple 根憑證的指紋。`receipt.js` 最上面那串 `APPLE_ROOT_G3_SHA256` 是憑記憶寫的，要下載 https://www.apple.com/certificateauthority/AppleRootCA-G3.cer 算一次 SHA-256 比對。對不上的話，所有真的購買都會驗不過
2. 建 KV：`npx wrangler kv namespace create ASK_KV`
3. 把印出來的 id 貼到 `wrangler.toml` 最下面，把那段的井號拿掉
4. 把 `wrangler.toml` 裡 `REQUIRE_ENTITLEMENT = "1"` 那行的井號拿掉
5. `npx wrangler deploy`

順序要注意：`REQUIRE_ENTITLEMENT` 一打開，沒帶憑證的 app 就問不了。舊版 app 不會帶憑證，所以要等新版上架後再開。

`TRUSTED_ROOTS` 這個變數只給本機測試用（把信任的根憑證換成測試用的假憑證）。正式環境不要設，設了等於別人簽的憑證也收。

### 還沒做的

- 還沒拿真的 Apple 憑證驗過。現在的測試用的是 `test-fixtures` 裡自己產的假憑證
- 退款只有 app 把新憑證送來才知道。改過的 app 可以一直送退款前的舊憑證。要補這個洞得接 App Store Server Notifications，讓 Apple 直接通知中繼站
- 沒查憑證有沒有被 Apple 撤銷（OCSP）
- 沙盒的購買不用錢（TestFlight 也算沙盒），現在一樣給題數。要不要限制還沒決定
- 跑題、閒聊那幾種回答現在也扣一題
- KV 不是即時一致，同時送出的幾題可能少扣一兩題
- KV 免費方案每天能寫入的次數有上限，每問一題會寫一次。用量大了要看 Cloudflare 官網的額度

## 還沒做的

- App Attest：確認請求真的來自瓜相 app，不是有人照著標頭假造。IP 限制擋得住一般濫用，擋不住換 IP 的人
