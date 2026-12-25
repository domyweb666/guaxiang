# Handoff: 收費接上 StoreKit，程式寫完，還沒編過

> 產出時間：2026-12-25。分支 `feat-20261225-paywall`（從 `support-consent` e4b755d 開），工作區 `E:/瓜相/guaxiang/.claude/worktrees/paywall`。已推，沒合併，沒打包
> 畫布：https://claude.ai/artifact/3eSHHK1cieWbLJheDUPhZY 。定案和計畫：`E:/瓜相/.vibe/收費畫面-1224/收費定案與動工計畫.md`
> 上一版交接（掃描蓋印、開卷、更新提示、支援對話的真機清單，還有效）：`.vibe/handoff/archive/2026-12-20-掃描蓋印與開卷.md`

## ✅ 這次完成了什麼

- 6ff80b2：接 StoreKit 2 買斷、鎖分區、購買頁（目錄）、設定頁購買區、掃描前講價格、開發工具的收費測試開關、自動測試
- d658034：照另一個代理的審查修 11 條

- 4d9fe52：修測試檔 `Measurement` 撞名（兩個子代理各自抓到同一個，修掉前整包測試編不過）

規則、題數、引擎在 Linux 編過，115 條 0 紅（run 51696945651，Apple 的東西用替身）。**iOS 還沒有任何一次編譯通過的紀錄**，畫面檔只有人工核對過。

## 🚧 還沒做完

- 編譯和單元測試：iOS CI run 51697129310（4d9fe52），還在排隊
- 模擬器走查：「收費檢查（暫時）」run 51697129236（4d9fe52），還在排隊
- 真機沒驗

## 📌 關鍵決策

- 多米定的：買斷（11/21）、免費 5 題是總數、買了再加 10 題（11/26）、購買頁用甲目錄（12/25）
- 照建議先走，多米沒反對、也沒逐項點頭：NT$150、免費看臉形和五官、流年跟運勢一起鎖、題包 1.0 不賣
- `Paywall.live` 刻意是 false。要等內購項目建好、中繼站架好才改 true，同時拿掉 `project.yml` 的 DEVTOOLS（`node ios/tools/release-check.mjs` 會檢查）
- 自己決定的其他小事在 `.vibe/代決清單.md` 199–208

## 📂 最重要的檔案

- `ios/Guaxiang/Store/`：`Paywall.swift`（規則、題數、目錄內容）、`Purchases.swift`（買賣）、`PaywallView.swift`
- `ios/Guaxiang/Engine/`：`Pack.swift`、`LocalAnswer.swift`、`Report.swift`（`locks`）
- `ios/Guaxiang/Report/`：`FacePage.swift`、`ReportSections.swift`（`LockedSection`、`LockedSegment`）
- `ios/Guaxiang/Ask/`：`AskChat.swift`（`shown`、`hides`）、`AskView.swift`
- `ios/GuaxiangTests/PaywallTests.swift`、`Full.storekit`
- 暫時的檢查：`.github/paywall-shots.swift`、`.github/workflows/paywall-check.yml`

## ⏭️ 下一步從哪繼續

1. 看兩個 run 的結果：`gh run view 51697129310`、`gh run view 51697129236`
2. 編譯錯就修，推上去會自動重跑。GitHub 的 macOS 名額 12/25 早上被 Radish-Travel 佔滿，別取消別人的。Codemagic 12 月查得到的已用約 254 分鐘（免費 250），超過會不會扣錢沒查到，先別開
3. 照下面的工作包做

## 🧩 剩下的工作

- [ ] A：編過、單元測試全綠｜iOS CI 綠｜Swift 檔｜無
- [ ] B：模擬器走查｜test1–test5 三種外觀全過，下載 `shots` 逐張看過，跟畫布比｜Swift 檔、`.github/paywall-shots.swift`｜依賴 A
- [ ] C：刪掉兩個暫時的檢查檔，更新這份交接，把截圖給多米看｜CI 還是綠的｜`.github/`、`.vibe/`｜依賴 B

看截圖時特別注意：
- 分段鈕上的小鎖是畫成圖的（系統分段鈕一格只能放字或圖）。深色看不看得到、旁白念不念得出「在完整版裡」、買完鎖有沒有消失
- 購買頁在最大字級時，底部按鈕有沒有把目錄擠掉
- SKTestSession 從介面測試能不能影響到 app。不行的話 test2 會停在「正在讀價格」，那是測試方法的問題，要換做法，別先改 app
- 單元測試裡真的買一次那支，有的機器會一直等，流程設了 12 分鐘上限

## 🙋 要多米做的

- App Store Connect 建內購項目 `org.domyweb.guaxiang.full`（非消耗型）並設價格；確認付費 App 合約有效
- 決定什麼時候架中繼站。`AskConfig.endpoint` 還是空的，一般人不能自己打題目問；沒架好之前購買頁不列「問古書 10 題」。架的時候一起打開每日上限（`worker/wrangler.toml` 的 DAILY_LIMIT 和 KV 還是註解），這會動到 Cloudflare 帳號，先問
- 說了才打包 TestFlight。打包後用沙盒帳號買一次、恢復一次。TestFlight 版要先到 設定 → 開發工具 → 打開收費

## 🗑️ 別重做

- 本機跑 `check-prompt.mjs` 會說找不到 system，是 Windows 換行的關係，提示詞沒改過
