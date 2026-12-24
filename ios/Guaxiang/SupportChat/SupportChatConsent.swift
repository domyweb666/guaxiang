import SwiftUI

/// 第一次按傳送前要使用者同意：訊息文字會交給第三方 AI（Claude）自動分類。
/// App Store 審查準則 5.1.2(i)：個人資料交給第三方 AI 前要講清楚給誰、送什麼，並取得同意；只寫在隱私權政策不夠。
/// 同意只記在這支手機，問過一次就不再問；沒同意就不送，打好的字留在輸入框
struct SupportChatConsent {
    let appSlug: String
    var defaults: UserDefaults = .standard

    static func storageKey(appSlug: String) -> String {
        "supportChat.aiConsent.\(appSlug)"
    }

    var given: Bool {
        defaults.bool(forKey: Self.storageKey(appSlug: appSlug))
    }

    func give() {
        defaults.set(true, forKey: Self.storageKey(appSlug: appSlug))
    }
}

/// 同意框：用系統 alert，VoiceOver、字級放大都照系統的
struct SupportChatConsentAlert: ViewModifier {
    @Binding var asking: Bool
    let onAgree: () -> Void

    func body(content: Content) -> some View {
        content.alert(SupportChatText.consentTitle, isPresented: $asking) {
            Button(SupportChatText.consentNo, role: .cancel) {}
            Button(SupportChatText.consentYes, action: onAgree)
        } message: {
            Text(SupportChatText.consentBody)
        }
    }
}
