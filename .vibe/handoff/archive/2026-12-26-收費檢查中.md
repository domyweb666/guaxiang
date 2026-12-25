# Handoff: 收費改成「完整版含 10 題、沒買不能問、題包另外買」，等雲端編

> 產出時間：2026-12-25。分支 `feat-20261225-paywall`（從 `support-consent` e4b755d 開），工作區 `E:/瓜相/guaxiang/.claude/worktrees/paywall`。已推，沒合併，沒打包
> 畫布：https://claude.ai/artifact/3eSHHK1cieWbLJheDUPhZY 。定案和計畫：`E:/瓜相/.vibe/收費畫面-1224/收費定案與動工計畫.md`
> 上一版交接（掃描蓋印、開卷、更新提示、支援對話的真機清單，還有效）：`.vibe/handoff/archive/2026-12-20-掃描蓋印與開卷.md`

## ✅ 這次完成了什麼

- 6ff80b2：接 StoreKit 2 買斷、鎖分區、購買頁（目錄）、設定頁購買區、掃描前講價格、開發工具的收費測試開關、自動測試
- d658034：照另一個代理的審查修 11 條

- 4d9fe52：修測試檔 `Measurement` 撞名（兩個子代理各自抓到同一個，修掉前整包測試編不過）

規則、題數、引擎在 Linux 編過，115 條 0 紅（run 51696945651，Apple 的東西用替身）。iOS 也編過了：iOS CI run 51697129310 綠，160 條 0 紅、1 條略過（真的買一次那支，只在收費檢查裡跑）。畫面還沒看過。

12/25 下午多米改了題數規則，這一輪改的（acb7fed。收費檢查 run 51760001780：編譯過、PaywallTests 20 條 0 紅、正式版設定編得過、test4 三種外觀都過；iOS CI 51760001866 沒分到機器，整包單元測試這一輪沒跑）：

- 免費 0 題、完整版含 10 題、題包一包 10 題（`org.domyweb.guaxiang.questions10`，消耗型）
- `Paywall.swift` 多了 `PackLedger`：題包記在鑰匙圈，記的是 Apple 交易編號。這是暫時的，帳本之後搬中繼站
- `Purchases.swift` 多了 `buyPack()`、`loadPackPrice()`、`take()`（題包先記帳才跟 Apple 說收到）
- 問古書頁：沒買的看到「自己打字問在完整版裡」，買了用完的看到「題數用完了」和「再買 10 題」
- 設定頁沒有放「再買 10 題」，只有題數用完那張卡有

12/25 22:15 之後（866d1a0）。**先看這段，跟下面衝突的以這段為準。**

- 題數帳本的 app 端在 Linux 編過、單元測試過（run 51798083735，SwiftUI 的畫面檔不在裡面）。要再用：本機分支 `ci-paywall-linux`（895a7cf），把 `linux/` 和 `linux.yml` 搬到新的暫時分支推上去，一分鐘出結果，看完刪遠端
- 退款過的題包再送舊憑證會進 `rejected`，app 會收掉、不再重送（中繼站測試 54 條過）
- 最大字級的問古書：小籤改成直排放在對話裡，下面只留輸入框；問完對齊那一則的開頭。還沒看過畫面
- 走查改用假商店：Debug 版啟動參數 `-shotShop ok／down／owned`（`App/Shots.swift`、`Purchases.swift` 的 `#if DEBUG`）。正式版檢查會確認沒混進去。真的買一次那一步從流程拿掉了
- 為什麼測試商店買不了：模擬器上讀到 $4.99、按購買跳 Apple 登入，像是連到 Apple 真的沙盒。真是這樣的話，`org.domyweb.guaxiang.full` 在 App Store Connect 已經建了。只是推論，要多米看一眼後台
- 在等：iOS CI 51798285188、收費檢查 51798285204（test1–test6 三種外觀）

12/25 晚上（22:15 以前）：中繼站帳本寫了（多米說做）。

- 2484618 中繼站（`worker/receipt.js` 驗 StoreKit 2 的 JWS、`worker/ledger.js` 帳本、`worker.js` 接上）。`node worker/worker.test.mjs` 38 條過。預設不啟用（`REQUIRE_ENTITLEMENT` 沒開），沒碰 Cloudflare
- 032e3e2 app 端（帶憑證、`Quota`／`QuotaStore`／`PackAcks`、`Purchases.syncQuota()`、題包等中繼站認帳才 finish、`QuotaTests.swift`）。**寫的人編不了，還沒編過**：看 iOS CI run 51792433682、收費檢查 51792433727。編譯錯就修
- 對話格式寫在 `worker/README.md` 的「題數帳本」
- 獨立審查做完，不用多米決定的都修了：52ff0a2（中繼站測試 54 條過；app 端**還沒編過**，看 iOS CI run 51793841759、收費檢查 51793841604，編譯錯就修）。`quota` 多一格 `rejected`
- 審查留下沒修的：退款過的題包再送舊憑證不會進 `rejected`，app 那包會一直留著重送；StoreKit 那幾段（take、book、finishRejected、syncQuota）沒有測試，只能真機沙盒驗；KV 沒有交易，同時幾題仍可能少扣
- Bitrise 額度 12/25 用完了（觸發回 not enough credits），純編譯暫時只能等 GitHub
- 53d668f 的 iOS CI（51771511933）整包單元測試是綠的

要問多米的（都還沒問到答案）：
1. （已解決）Apple Root CA - G3 的指紋 12/25 多米同意下載，核對過跟 `receipt.js` 的值一樣
2. 網頁版（domyweb666.github.io）走同一個中繼站、沒有購買憑證。現在只有 app 要憑證，網頁照舊免費問。要不要擋
3. TestFlight 和審查都算沙盒，沙盒購買不用錢，中繼站照樣給題數。要不要限制
4. 跑題、閒聊、健康那幾種回答也扣一題（中繼站成功回就扣）
5. 上線要動 Cloudflare：建 KV、貼 id、打開 `REQUIRE_ENTITLEMENT`、放 `ANTHROPIC_API_KEY`、deploy，然後把網址填進 `AskConfig.endpoint`。每一步都先問
6. Bitrise 額度要不要補
7. 中繼站多存一種鍵 `refund:{環境}:{題包編號}`（退款的題包換帳號也記不回來），代理自己加的，多米還不知道

## 🚧 還沒做完

- 中繼站的帳本：沒動。計畫在 `E:/瓜相/.vibe/收費畫面-1224/收費定案與動工計畫.md` 的「中繼站」。會動到 Cloudflare 帳號，先問多米
- 模擬器上買不了：run 51706203198 按購買之後跳出「Sign in to Apple Account」，測試商店沒有接上 app（紀錄裡有 SKInternalErrorDomain 3）。test2、test5 因此失敗，單元測試那支真的買一次也卡到 20 分鐘上限。現在問不到商品就略過。購買流程目前只能靠多米在 TestFlight 用沙盒帳號驗。51760001780 一樣：掃描前的價格顯示 $4.99 不是 150，表示 app 讀到的不是 Full.storekit，test1、test2、test5 紅的都是這個原因，別先改 app
- 問古書空白頁那張卡的按鈕被小籤列切掉一半：53d668f 改成不能問的時候卡片排最上面、不放「想問哪裡／直接打就好」。Bitrise 編過（build 1）。收費檢查 run 51771511891：淺色、深色按鈕整顆看得到。最大字級時小籤和輸入框把半高的視窗佔滿，卡片完全看不到，要把視窗往上拉才有，這個還沒處理（截圖 large-4-ask-out）
- 只看編不編得過用 Bitrise（多米 12/25）：瓜相 app 4b2e74b4-0858-4842-9db6-1cb6a7ca217d，workflow `compile`，設定存在 Bitrise 上不在 repo，一次約一分半

- 模擬器走查：「收費檢查（暫時）」run 51706203198（74d775d，改用 macos-26-intel；前一個 51697129236 沒分到機器，不是程式錯）
- 真機沒驗

## 📌 關鍵決策

- 多米定的：買斷（11/21）、購買頁用甲目錄（12/25）、NT$150、完整版含 10 題、沒買不能問 AI、題數用完另外買、帳本放中繼站（都是 12/25）
- 照建議先走，多米沒反對、也沒逐項點頭：免費看臉形和五官、流年跟運勢一起鎖、題包 NT$30 一包 10 題、不做點數
- `Paywall.live` 刻意是 false。要等內購項目建好、中繼站架好才改 true，同時拿掉 `project.yml` 的 DEVTOOLS（`node ios/tools/release-check.mjs` 會檢查）
- 自己決定的其他小事在 `.vibe/代決清單.md` 199–214

## 📂 最重要的檔案

- `ios/Guaxiang/Store/`：`Paywall.swift`（規則、題數、目錄內容）、`Purchases.swift`（買賣）、`PaywallView.swift`
- `ios/Guaxiang/Engine/`：`Pack.swift`、`LocalAnswer.swift`、`Report.swift`（`locks`）
- `ios/Guaxiang/Report/`：`FacePage.swift`、`ReportSections.swift`（`LockedSection`、`LockedSegment`）
- `ios/Guaxiang/Ask/`：`AskChat.swift`（`shown`、`hides`）、`AskView.swift`
- `ios/GuaxiangTests/PaywallTests.swift`、`Full.storekit`
- 暫時的檢查：`.github/paywall-shots.swift`、`.github/workflows/paywall-check.yml`

## ⏭️ 下一步從哪繼續

1. 看走查的結果：`gh run view 51706203198`
2. 編譯錯就修，推上去會自動重跑。GitHub 的 macOS 名額 12/25 早上被 Radish-Travel 佔滿，別取消別人的。Codemagic 12 月查得到的已用約 254 分鐘（免費 250），超過會不會扣錢沒查到，先別開
3. 照下面的工作包做

## 🧩 剩下的工作

- [x] A：編過、單元測試全綠｜iOS CI 綠｜Swift 檔｜無
- [ ] B：模擬器走查｜test1–test5 三種外觀全過，下載 `shots` 逐張看過，跟畫布比｜Swift 檔、`.github/paywall-shots.swift`｜依賴 A
- [ ] C：刪掉兩個暫時的檢查檔，更新這份交接，把截圖給多米看｜CI 還是綠的｜`.github/`、`.vibe/`｜依賴 B

看截圖時特別注意：
- 分段鈕上的小鎖是畫成圖的（系統分段鈕一格只能放字或圖）。深色看不看得到、旁白念不念得出「在完整版裡」、買完鎖有沒有消失
- 購買頁在最大字級時，底部按鈕有沒有把目錄擠掉
- SKTestSession 從介面測試能不能影響到 app。不行的話 test2 會停在「正在讀價格」，那是測試方法的問題，要換做法，別先改 app
- 單元測試裡真的買一次那支，有的機器會一直等，流程設了 12 分鐘上限

## 🙋 要多米做的

- App Store Connect 建內購項目 `org.domyweb.guaxiang.full`（非消耗型，NT$150，家人共享先不要開）和 `org.domyweb.guaxiang.questions10`（消耗型，NT$30）；確認付費 App 合約有效
- 決定什麼時候架中繼站。`AskConfig.endpoint` 還是空的，一般人不能自己打題目問；沒架好之前購買頁不列「問古書 10 題」。架的時候一起打開每日上限（`worker/wrangler.toml` 的 DAILY_LIMIT 和 KV 還是註解），這會動到 Cloudflare 帳號，先問
- 說了才打包 TestFlight。打包後用沙盒帳號買一次、恢復一次。TestFlight 版要先到 設定 → 開發工具 → 打開收費

## 🗑️ 別重做

- 本機跑 `check-prompt.mjs` 會說找不到 system，是 Windows 換行的關係，提示詞沒改過
