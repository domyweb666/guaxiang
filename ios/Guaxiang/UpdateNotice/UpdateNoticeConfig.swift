import SwiftUI

// 更新提示：App Store 有新版本時跳一張可以關掉的卡片；更新完第一次打開，顯示這一版的新功能。
// 這個資料夾自成一包，不用 app 自己的型別：bundle id、國家、顏色、字型、按鈕都由外面傳進來。
// 搬到別款 app 的做法見同一層的 README.md

/// 一版的新功能。version 照 App Store 的版本號寫（1.4 和 1.4.0 一樣）
struct WhatsNewRelease: Identifiable {
    struct Point: Identifiable {
        /// SF Symbol 名稱
        let icon: String
        let text: String

        var id: String {
            text
        }
    }

    let version: String
    let points: [Point]

    var id: String {
        version
    }
}

/// 每款 app 一份
struct UpdateNoticeConfig {
    let appName: String
    let bundleID: String
    /// App Store 的國家代碼，例如 tw
    let country: String
    /// 存檔 key 的前綴，例如 updateNotice
    let keyPrefix: String
    /// App Store 頁面，只有測試開關「模擬有新版本」用（真的查到時用 App Store 回的網址）
    let appStoreURL: URL?
    /// 各版的新功能，新的在前
    let releases: [WhatsNewRelease]
    /// 裝這個模組之前就在用的人，上次開的是哪一版。分不出來就回 nil，當作全新安裝
    var versionBeforeModule: () -> String? = { nil }
}

/// 畫面用的顏色、字型和按鈕，由 app 從自己的設計代號傳進來
struct UpdateNoticeStyle {
    let canvas: Color
    let surface: Color
    let separator: Color
    let accent: Color
    let textPrimary: Color
    let textSecondary: Color
    /// 新功能頁的標題
    let titleFont: Font
    /// 提示卡的標題
    let headlineFont: Font
    let bodyFont: Font
    let cardRadius: CGFloat
    let shadowColor: Color
    let shadowRadius: CGFloat
    let shadowY: CGFloat
    /// 設定列的最小高度
    let rowHeight: CGFloat
    /// app 自己的主要、次要按鈕：字和按下去做的事
    let primaryButton: (String, @escaping () -> Void) -> AnyView
    let secondaryButton: (String, @escaping () -> Void) -> AnyView
}

/// 這包自己的間距。數值都落在全家的刻度上，觸控目標 44
enum UpdateNoticeMetric {
    static let touch: CGFloat = 44
    static let gapXS: CGFloat = 4
    static let gapS: CGFloat = 8
    static let gapM: CGFloat = 12
    static let gapL: CGFloat = 16
    static let gapXL: CGFloat = 20
    static let gapXXL: CGFloat = 24
    static let sheetTop: CGFloat = 32
    /// 圖示那一欄的寬
    static let icon: CGFloat = 24
    /// 提示卡滑進滑出（寫明秒數，不用預設的 0.5 秒）
    static let motion = Animation.smooth(duration: 0.25)
}

/// 這包畫面上的字
enum UpdateNoticeText {
    static let title = "有新版本"
    static let openStore = "前往 App Store"
    static let later = "之後再說"
    static let close = "關閉"
    static let done = "好"
    static let settingsTitle = "產品更新"
    static let settingsFooter = "App Store 有新版本時提醒你。每天最多查一次，關掉就不查。"

    static let testTitle = "測試"
    static let testFooter = "這一區只有測試版看得到，App Store 下載的版本沒有。"
    static let testNewVersion = "模擬有新版本"
    static let testJustUpdated = "模擬剛更新完"
    static let testClear = "清除更新提示紀錄"
    static let testCleared = "已清除，關掉 App 重開就會重來一次"
    /// 這一版還沒寫新功能時，「模擬剛更新完」用的示範文字
    static let testSample = "這是示範文字：這一版的新功能還沒寫。"

    static func body(appName: String, version: String) -> String {
        "\(appName) \(version) 可以更新了"
    }

    static func whatsNewTitle(appName: String, version: String) -> String {
        "\(appName) \(version) 新功能"
    }
}
