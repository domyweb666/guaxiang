# Handoff: 瓜相收費，程式和畫面檢查做完，等多米決定上線的事

> 產出時間：2026-12-26。分支 `feat-20261225-paywall`，工作區 `E:/瓜相/guaxiang/.claude/worktrees/paywall`。已推，沒合併，沒打包，沒動 Cloudflare
> 多米說「開始接」，授權到功能做完、測完。打包、合併、送審都沒說
> 畫布：https://claude.ai/artifact/3eSHHK1cieWbLJheDUPhZY 。定案：`E:/瓜相/.vibe/收費畫面-1224/收費定案與動工計畫.md`
> 前面的過程：`.vibe/handoff/archive/2026-12-26-收費檢查中.md`。掃描蓋印那一版的真機清單還有效：`.vibe/handoff/archive/2026-12-20-掃描蓋印與開卷.md`

## ⛔ 2026-12-26 先看這段：線上已經有一台 guaxiang-ask，不要從這裡部署

- `https://guaxiang-ask.domyweb.org` 是 `E:/app-servers/apps/guaxiang-ask`（多米 12/24 在另一個對話做的七台之一），health 200，金鑰多米貼好了。有 App Attest、D1、每日每月花費上限、Apple 退款通知
- 這個 repo 的 `worker/` 取了同一個名字，`wrangler deploy` 會蓋掉它
- 那台的規則是舊的：免費 5 題、買斷加 10 題、不收題包、不收網頁。要改成免費 0 題、收題包 `questions10`
- app 端現在照 `worker/` 的格式寫，要改接那台得加 App Attest、換欄位。說明在 `E:/app-servers/apps/guaxiang-ask/README.md` 和 `docs/手機要接的.md` 的「瓜相」
- **12/26 多米選「接已上線那台」**。進行中：
  - 伺服器：**12/26 多米點頭，已部署**，版本 36c69adb-9d3f-4da7-bbce-761a20859225（e138129）。要退回舊版：94fd8389-abf4-462d-919b-82afe3642d7b。health、challenge 200，沒簽名的 401。沒有真手機問過
  - 伺服器程式在 `E:/app-servers-wt-guaxiang`，分支 `work/guaxiang-packs`，已推 GitHub（私人 repo），沒併回 main。main 本機比 GitHub 新，是別的對話的，沒動。從 main 部署瓜相會退回舊規則，要先併
  - 規則：沒買不能問、完整版 10 題、題包 10 題；一人一天 1.5 美元、全站一天 3、一個月 30。98 條測試過，獨立審查過
  - 開賣前：App Store Connect 填退款通知網址 `https://guaxiang-ask.domyweb.org/v1/apple/notifications`（第 2 版）、調高 `DAILY_USD`
  - app：這個工作區。子代理在改連線（App Attest、新網址、一次最多送 2 包題包）、刪 `worker/`、補隱私說明。改完推上去看 iOS CI，再派獨立審查
- 內購項目 12/26 多米說建好了。TestFlight 0.2.0 (43) 是 run 51872273124（tag tf-8）
- `E:/app-servers` 主目錄停在別的對話的分支 `work/radish-plan-1225`，要改就另開 worktree

## ✅ 現在的狀態

- 買斷 NT$150 含問古書 10 題、沒買不能問 AI、題包 NT$30 一包 10 題，app 和中繼站的程式都寫完
- iOS CI 51849429494（9be8014，最新的程式）綠。同一套單元測試 183 條 0 紅，2 條略過（要真的 App Store 才跑得了）
- 中繼站 `node worker/worker.test.mjs`：54 條過
- 模擬器走查 test1–test6：淺色、深色、最大字級都過（run 51819626799 加補跑 51836206149），截圖逐張看過
- 正式版（Release）編得過，走查用的假商店沒混進去
- 最大字級修了四處：問古書小籤改直排、設定的價格放到名稱下面、「完整版」小標放到名稱下面、購買鈕的價格換到下一行
- 9be8014 修一個真的問題：紅色按鈕捲到標題底下，「你的報告」會變白字、看不見。收費檢查 51849429450 綠：最大字級同一個位置，標題已經是黑字。淺色和深色沒拍到按鈕剛好經過標題的那一刻，三種外觀是同一行程式
- 截圖：`E:/瓜相/.vibe/收費畫面-1224/截圖-1226/`（淺色、深色、最大字級各一張長圖）
- 暫時的檢查檔已刪。要再用，從 9be8014 拿回 `.github/paywall-shots.swift` 和 `.github/workflows/paywall-check.yml`

## ⏭️ 下一步從哪繼續

等多米回答下面那幾題，再照答案做。程式這邊沒有欠的

## 🙋 要多米決定或做的

1. App Store Connect 建內購項目：`org.domyweb.guaxiang.full`（非消耗型，NT$150，家人共享先不開）、`org.domyweb.guaxiang.questions10`（消耗型，NT$30），付費 App 合約要有效。完整版可能已經建了（模擬器讀到過 $4.99、跳 Apple 登入），只是推論
2. 什麼時候架中繼站。要建 KV、貼 id、放 `ANTHROPIC_API_KEY`、打開 `REQUIRE_ENTITLEMENT` 和每日上限、deploy、把網址填進 `AskConfig.endpoint`。每一步先問
3. 要不要打包 TestFlight。真的付款只能在那裡用沙盒帳號驗，要先到 設定 → 開發工具 → 打開收費
4. 網頁版走同一個中繼站、不用憑證，照舊免費問。要不要擋
5. 沙盒購買（TestFlight、審查）不用錢，中繼站照樣給題數。要不要限制
6. 跑題、閒聊、健康類的回答也扣一題，行不行
7. 告知：中繼站多存一種鍵 `refund:{環境}:{題包編號}`，退款的題包換帳號也記不回來
8. Bitrise 額度 12/25 用完，要不要補

## 沒驗到的

- 真的付款、恢復購買、退款：StoreKit 的 `take`、`book`、`finishRejected`、`syncQuota` 只能真機沙盒驗
- Cloudflare 的 KV 沒有交易，同一個人同時問幾題可能少扣
- 真機一次都沒看過

## 📌 別忘了

- `Paywall.live` 刻意是 false。內購項目建好、中繼站架好才改 true，同時拿掉 `project.yml` 的 DEVTOOLS（`node ios/tools/release-check.mjs` 會檢查）
- 沒架中繼站之前，購買頁不列「問古書 10 題」
- commit 訊息帶 `[testflight]` 會自動打包
- repo 是公開的。別取消別人的 GitHub 工作。不開 limrun
- macOS 排不到就改用 `macos-26-intel`。只驗規則和題數，用本機分支 `ci-paywall-linux`（895a7cf）的 `linux/` 和 `linux.yml` 推到暫時分支，一分鐘出結果，看完刪遠端
- 雲端模擬器剛開機很慢，點一下會變成按住，走查前先等三分鐘
- 本機跑 `check-prompt.mjs` 說找不到 system 是換行的關係，提示詞沒改過
- 自己決定的小事在 `.vibe/代決清單.md` 199–221

## 📂 最重要的檔案

- `ios/Guaxiang/Store/`：`Paywall.swift`（規則、題數、目錄）、`Purchases.swift`（買賣）、`PaywallView.swift`
- `ios/Guaxiang/Report/`：`ReportWindow.swift`、`FacePage.swift`、`ReportSections.swift`
- `ios/Guaxiang/Ask/`：`AskChat.swift`、`AskView.swift`
- `worker/`：`receipt.js`（驗憑證）、`ledger.js`（帳本）、`README.md`（對話格式）
- 假商店：Debug 版啟動參數 `-shotShop ok／down／owned`
