import SwiftUI
import VeggieKit

/// 瓜相接上支援對話（SupportChat/）的地方：app 代號、官網網址、瓜相的顏色和字型。
/// 支援對話那一包不碰瓜相的型別，瓜相的值都從這裡傳進去
enum SupportChatSetup {
    /// 網址寫錯時是 nil，設定頁就不出現那一列
    static let config = URL(string: "https://domyweb.org").map {
        SupportChatConfig(appSlug: VeggieConfig.app.slug, baseURL: $0, appName: VeggieConfig.app.name)
    }

    /// 顏色照 Theme；字型照設定頁其他列用的系統字級（宋體只給古書，不用在這裡）
    static let style = SupportChatStyle(
        canvas: Theme.canvas,
        surface: Theme.card,
        surfaceMuted: Theme.fill,
        separator: Theme.separator,
        fieldBorder: Theme.fieldBorder,
        accent: Theme.accent,
        onAccent: Theme.onAccent,
        textPrimary: Theme.ink,
        textSecondary: Theme.secondary,
        textDisabled: Theme.tertiary,
        destructive: Theme.danger,
        titleFont: .title2.bold(),
        bodyFont: .body,
        footnoteFont: .footnote
    )

    /// 設定頁那一列讀的未讀數
    static let unreadKey = SupportChatUnread.storageKey(appSlug: VeggieConfig.app.slug)

    /// App 打開、回到前景時問一次有沒有新回覆；還沒送過訊息就不連網，失敗就算了
    @MainActor
    static func refreshUnread() async {
        guard let config else { return }
        await SupportChatUnread.refresh(config: config)
    }
}
