# 更新提示（UpdateNotice）

App Store 有新版本時，app 裡跳一張可以關掉的卡片。更新完第一次打開，顯示這一版的新功能。

這個資料夾自成一包，不用 app 自己的型別。bundle id、國家、顏色、字型、按鈕都由外面傳進來，所以可以整個資料夾複製到別款 app。只放主 app，不要放進小工具、鍵盤這類擴充。

## 檔案

| 檔案 | 內容 |
|---|---|
| `UpdateNotice.swift` | 規則：什麼時候查、要不要提示、要不要顯示新功能、測試開關 |
| `UpdateNoticeVersion.swift` | 版本號逐段比較 |
| `UpdateNoticeLookup.swift` | 問 App Store、讀回應 |
| `UpdateNoticeConfig.swift` | 設定、顏色字型、間距、畫面上的字 |
| `UpdateNoticeViews.swift` | 提示卡、新功能頁、設定頁的開關和測試區 |

單元測試在 `ios/GuaxiangTests/UpdateNoticeTests.swift`。

從豆鍵 1.4.0 的 `App/UpdateNotice/` 搬過來（2026-12-20）。瓜相版改了四處，都在 `UpdateNoticeViews.swift`，搬回豆鍵也能用：

- 查詢改用獨立的工作跑。瓜相掛在首頁，首頁會被推走，用 `.task` 會查到一半被取消。
- 圖示欄跟著字級變寬，大字時跟 VeggieKit 的設定列對齊。
- 提示卡描一圈淡線。深色時後面是同色的卡片，沒有線看不出邊。
- `UpdateNoticeTestRows` 多一個 `simulate` 參數。瓜相的設定頁是跳出來的視窗，要先收掉才看得到提示。

## 規則

- 掛著的那一頁出現時查（瓜相是首頁），一天最多一次，成功失敗都算。沒網路、逾時（10 秒）、格式不對，都當沒事。
- 網址是 `https://itunes.apple.com/lookup?bundleId=…&country=…`，只帶 bundle id 和國家。
- App Store 的版本比較新才提示。同一個版本只提示一次，卡片出現就算提示過。
- 「產品更新」關掉就完全不查。新功能頁不受這個開關影響。
- 全新安裝不顯示新功能。這一版沒寫新功能也不顯示。
- 剛更新完、正在看新功能的那次不查。
- 測試區只在 Debug 和 TestFlight 出現，看收據檔名是不是 `sandboxReceipt`。**App Review 的審查人員用的也是 sandbox 環境，他們看得到這一區。**
- 測試區的兩個「模擬」不寫紀錄，真的出那一版時照樣會提示。

存在 `UserDefaults.standard`，前綴由 `keyPrefix` 決定：`.enabled`、`.lastCheck`、`.promptedVersion`、`.lastOpenedVersion`。

## 搬到別款 app

1. 複製整個 `UpdateNotice/`。用 XcodeGen 的話，把 `UpdateNotice/README.md` 排除。
2. 寫一個像瓜相 `Settings/UpdateNoticeSetup.swift` 的檔：改 bundle id、顏色、字型、按鈕。那款 app 以前有沒有存過東西可以分辨舊使用者，寫在 `versionBeforeModule`；分不出來就不填，加進這個模組的那一版舊使用者不會看到新功能頁。
3. app 啟動時呼叫 `notice.recordLaunch()`。
4. 最外層畫面（或首頁）加 `.updateNotice(_:style:bottomInset:isHidden:)`。
5. 設定頁放 `UpdateNoticeToggleRow`，最下面照 `UpdateNotice.showsTestTools` 放 `UpdateNoticeTestRows`；設定頁是跳出來的視窗就給 `simulate`。
6. 複製單元測試。

## 每次發版

- 升版本號（瓜相是 `ios/project.yml` 的 `MARKETING_VERSION`）。
- 想讓使用者更新後看到新功能，就在新功能檔最上面加這一版的字（瓜相是 `ios/Guaxiang/App/WhatsNew.swift`）。小修正不用寫。
