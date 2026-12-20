import SwiftUI
import VeggieKit

/// 瓜相接上更新提示（UpdateNotice/）的地方：bundle id、國家、瓜相的顏色、字型、按鈕。
/// 更新提示那一包不碰瓜相的型別，瓜相的值都從這裡傳進去
@MainActor
enum UpdateNoticeSetup {
    static let notice = UpdateNotice(
        config: UpdateNoticeConfig(
            appName: VeggieConfig.app.name,
            bundleID: "org.domyweb.guaxiang",
            country: "tw",
            keyPrefix: "updateNotice",
            // 只有測試開關「模擬有新版本」用。瓜相還沒有 Apple ID 時先開 App Store 首頁；
            // 上架後在 VeggieConfig.app 填 appStoreID，這裡就會自己換成瓜相那一頁
            appStoreURL: VeggieConfig.app.appStoreURL ?? URL(string: "itms-apps://apps.apple.com/tw"),
            releases: WhatsNew.releases,
            versionBeforeModule: versionBeforeModule
        ))

    /// 顏色照 Theme；字型照設定頁其他列用的系統字級（宋體只給古書，不用在這裡）
    static let style = UpdateNoticeStyle(
        canvas: Theme.canvas,
        surface: Theme.card,
        separator: Theme.separator,
        accent: Theme.accent,
        textPrimary: Theme.ink,
        textSecondary: Theme.secondary,
        titleFont: .title2.bold(),
        headlineFont: .headline,
        bodyFont: .body,
        cardRadius: Theme.cardRadius,
        shadowColor: .black.opacity(Theme.bannerShadow),
        shadowRadius: Theme.group,
        shadowY: Theme.tight,
        rowHeight: Theme.rowHeight,
        primaryButton: { title, action in
            AnyView(Button(action: action) { label(title) }.buttonStyle(.primary))
        },
        secondaryButton: { title, action in
            AnyView(Button(action: action) { label(title) }.buttonStyle(.ghost))
        }
    )

    /// 兩顆並排時一樣高；次要那顆照字的寬度收，左右要自己留空
    private static func label(_ title: String) -> some View {
        Text(title)
            .padding(.horizontal, Theme.cardPad)
            .frame(minHeight: Theme.primaryHeight)
    }

    /// 這個模組是 0.2.0 加的。之前就在用的人沒有「上次開的版本」，
    /// 手機裡有報告、簡介、成就紀錄的就當作從 0.1.0 更新上來；都沒有就是全新安裝
    private static func versionBeforeModule() -> String? {
        let used =
            !Achievements.counts.isEmpty
            || Storage.shared.data(.measurement) != nil
            || Storage.shared.data(.profile) != nil
        return used ? "0.1.0" : nil
    }
}
