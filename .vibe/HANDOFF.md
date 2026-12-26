# Handoff: 問古書接上線上的伺服器，等 iPhone 版編譯測試，然後問多米要不要打包

> 產出時間：2026-12-26。分支 `feat-20261225-paywall`，工作區 `E:/瓜相/guaxiang/.claude/worktrees/paywall`
> 定案：`E:/瓜相/.vibe/收費畫面-1224/收費定案與動工計畫.md`。前面的過程：`.vibe/handoff/archive/2026-12-26-接上伺服器前.md`

## ✅ 這次完成了什麼

- 收費畫面三種外觀走查過，修了大字排版和標題變白字。截圖：`E:/瓜相/.vibe/收費畫面-1224/截圖-1226/`
- TestFlight 0.2.0 (43) 上傳成功（tag tf-8，程式 9be8014）。那版還沒接伺服器，不要試題包。清單：`E:/瓜相/.vibe/收費真機清單-0.2.0-43.md`
- 線上伺服器 `https://guaxiang-ask.domyweb.org` 更新成新規則：沒買不能問、完整版 10 題、題包 10 題。12/26 多米點頭才部署，版本 36c69adb-9d3f-4da7-bbce-761a20859225。退回舊版用 94fd8389-abf4-462d-919b-82afe3642d7b。health、challenge 200，沒簽名 401
- app 改接那台（App Attest、排隊、重送、題包一次送兩包），刪掉 `worker/`，補隱私說明。獨立審查抓到 6 個問題，修在 e1f62e4，每個都有測試。Linux run 51879867136：171 條 0 紅

## 🚧 還沒做完

- iOS CI 51880228758（e1f62e4）在排 `macos-26`。SwiftUI 的檔只重讀過，沒編過。原本有子代理在等它，換對話就要自己看
- 沒有真手機問過一題。App Attest、StoreKit 只能真機驗

## ⏭️ 下一步從哪繼續

1. `gh run view 51880228758`。紅了就修，推上去會自動重跑。排超過 3 小時沒機器，改用 `macos-26-intel` 跑一次（暫時的 workflow，看完刪）
2. 綠了問多米：要不要打包 TestFlight。點頭就打 tag `tf-9`，推之前確認那個 commit 的訊息沒有 `[skip ci]`，有的話 tag 不會觸發打包
3. 打包後寫一份真機清單給多米（下面「真機要試的」）

## 真機要試的

先開 設定 → 開發工具 → 打開收費。沒開的話問古書顯示還沒開通，這是故意的。手機有連電腦或貼過自己的金鑰，會先走那兩條，要先斷開、刪掉。

1. 第一次問一題（會註冊手機），題數變 9
2. 問到一半關掉 app，再打開按重試，題數不能多扣
3. 沙盒買題包，題數加 10；連買三包都要加到
4. 刪掉重裝、恢復購買，題數還在
5. 沙盒退款完整版，剩下的題包還能不能用（`Transaction.latest(for:)` 會不會給退款過的買斷，沒查證）
6. 手機時間調快一小時還能問

## 🙋 開賣前要多米做的

- App Store Connect 填退款通知網址 `https://guaxiang-ask.domyweb.org/v1/apple/notifications`，選第 2 版
- 調高 `DAILY_USD`。現在全站一天 3 美元，大約 80 題，滿了付錢的人也不能問
- Cloudflare 升級付費版後，把 `crons` 改回來
- 隱私權政策草稿裡伺服器的保存期限還是【待定】，App Store 隱私標籤要加購買紀錄和使用者 ID

## 📌 關鍵決策，別再爭論

- 多米定的：NT$150 買斷含 10 題、沒買不能問 AI、題包另外買、購買頁用甲、接已上線那台伺服器
- 沒反對、沒逐項點頭：題包 NT$30、跑題閒聊健康類也扣一題、沙盒購買照給題數
- 網頁版不接伺服器。`index.html` 的 `ASK_ENDPOINT` 保持空的
- `Paywall.live` 刻意是 false。真機驗過、開賣前才改 true，同時拿掉 `project.yml` 的 DEVTOOLS（`node ios/tools/release-check.mjs` 會檢查）

## 📂 最重要的檔案

- app：`ios/Guaxiang/Ask/AskServer.swift`、`AskRetry.swift`、`AppAttest.swift`、`AskClient.swift`、`AskChat.swift`，`ios/Guaxiang/Store/Purchases.swift`、`PackSync.swift`、`Paywall.swift`
- 測試：`ios/GuaxiangTests/AskServerTests.swift`、`QuotaTests.swift`、`QuestionRescueTests`
- 伺服器：`E:/app-servers-wt-guaxiang`，分支 `work/guaxiang-packs`（已推，私人 repo）。先讀 `apps/guaxiang-ask/README.md`、`docs/手機要接的.md`
- `.vibe/代決清單.md`

## ⛔ 別踩

- 伺服器分支還沒併回 `app-servers` 的 main。**從 main 部署瓜相會退回舊規則**。main 本機比 GitHub 新，是別的對話的，別動 `E:/app-servers`
- 再部署伺服器、打包、合併、送審都要先問
- commit 訊息帶 `[testflight]` 會自動打包。瓜相 repo 是公開的。別取消別人的 GitHub 工作。不開 limrun
- 只驗規則和題數：本機分支 `ci-paywall-linux-2` 有 Linux 編譯用的檔，推到暫時分支一分鐘出結果，看完刪遠端
- 看收費畫面：從 9be8014 拿回 `.github/paywall-shots.swift` 和 `paywall-check.yml`，用 Debug 啟動參數 `-shotShop ok／down／owned`
