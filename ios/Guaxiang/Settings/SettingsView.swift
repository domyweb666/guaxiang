import SwiftUI
import VeggieKit

extension VeggieConfig {
    /// 瓜相在蔬菜家族裡的那一份設定。回饋信箱和隱私權政策網址等多米給了再填（.vibe/代決清單.md）
    static let app = VeggieConfig(
        name: "瓜相",
        slug: "guaxiang",
        tagline: "掃一次臉，看古書怎麼說你",
        appStoreID: nil,
        supportEmail: nil,
        privacyURL: nil
    )
}

/// 設定頁。區塊順序照蔬菜家族固定順序（準則 3-3）：app 專屬 → 一般 → 資料 → 購買 → 支援 → 關於 → 頁尾。
/// 只放現在能用的列（3-4）：沒有報告就不放匯出；收費開關（Paywall）沒開就不放購買那一區。
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var shop = Purchases.shared
    @State private var restored: String?
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system.rawValue
    @AppStorage(VeggieHaptics.storageKey) private var haptics = true
    /// 多米回了幾則還沒讀，所有回報加起來（App 回到前景時問官網、清單頁撈到時加總，SupportChatUnread 存的）
    @AppStorage(SupportChatSetup.unreadKey) private var supportUnread = 0
    @State private var confirmErase = false
    @State private var confirmEraseAgain = false
    @State private var showPaywall = false
    @State private var toast: String?
    @State private var filled = 0
    /// 放在報告視窗的「設定」分頁裡（多米 2026-12-11：「設定放進來」）：外面已經有導覽，不再包一層，也不放「完成」
    var embedded = false

    private let config = VeggieConfig.app

    private var style: VeggieStyle {
        VeggieStyle(
            textPrimary: .primary, textSecondary: Theme.secondary, textTertiary: Theme.tertiary,
            accent: Theme.accent, destructive: Theme.danger, canvas: Theme.canvas, surface: Theme.card, body: .body,
            headline: .headline, subheadline: .subheadline, footnote: .footnote, rowHeight: Theme.rowHeight)
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack {
                content.toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() }.fontWeight(.semibold) }
                }
            }
        }
    }

    private var content: some View {
        Page {
            if !embedded { PageTitle(title: "設定", pushed: true) }
            // 成就放最上面一區（照豆鍵的做法，多米 2026-12-11：「加上成就」）
            group(nil) {
                NavigationLink {
                    AchievementsView()
                } label: {
                    AchievementsRow()
                }
            }

            group("關於你") {
                NavigationLink {
                    Deferred { ProfileView() }
                } label: {
                    VeggieRow(
                        icon: "person", title: "簡介", value: filled == 0 ? "還沒填" : "填了 \(filled) 項", accessory: .push)
                }
            }

            group(nil) {
                NavigationLink {
                    PrivacyNoteView()
                } label: {
                    VeggieRow(icon: "lock", title: "你的資料去了哪裡", accessory: .push)
                }
            }

            group(VeggieText.general) {
                Menu {
                    Picker(VeggieText.appearance, selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    VeggieRow(
                        icon: "circle.lefthalf.filled", title: VeggieText.appearance,
                        value: (Appearance(rawValue: appearance) ?? .system).title)
                }
                divider
                VeggieToggleRow(icon: "iphone.radiowaves.left.and.right", title: VeggieText.haptics, isOn: $haptics)
                divider
                UpdateNoticeToggleRow(notice: UpdateNoticeSetup.notice, style: UpdateNoticeSetup.style)
            }
            Note(UpdateNoticeText.settingsFooter).padding(.horizontal, Theme.cardPad)

            group(VeggieText.data) {
                if let saved = model.saved {
                    ShareLink(item: exportJSON(saved.measurement), preview: SharePreview("瓜相量測數字")) {
                        VeggieRow(icon: "square.and.arrow.up", title: VeggieText.exportData, value: "只有數字")
                    }
                    divider
                }
                Button {
                    confirmErase = true
                } label: {
                    VeggieRow(icon: "trash", title: VeggieText.eraseAll, destructive: true)
                }
            }

            if Paywall.enforced {
                group(VeggieText.purchase) {
                    if shop.full {
                        PurchaseRow(icon: "book.closed", title: "完整版", value: "已購買")
                            .accessibilityElement(children: .combine)
                        if AskClient.isReady, let left = Paywall.questionsLeft {
                            divider
                            PurchaseRow(
                                icon: "bubble.left.and.text.bubble.right", title: "問古書", value: "還能問 \(left) 題")
                                .accessibilityElement(children: .combine)
                        }
                    } else {
                        Button {
                            showPaywall = true
                        } label: {
                            PurchaseRow(icon: "book.closed", title: "完整版", value: shop.price, push: true)
                        }
                    }
                    divider
                    Button(action: restore) {
                        VeggieRow(
                            icon: "arrow.clockwise", title: VeggieText.restore, value: shop.busy ? "處理中" : nil)
                    }
                    .disabled(shop.busy)
                }
            }

            group(VeggieText.support) {
                // 支援對話放支援區第一列：點進去是「我的回報」清單，再點一張（或「回報新問題」）才是對話頁。
                // 瓜相沒有自己畫的浮動分頁列，onChatVisible 不用接
                if let chat = SupportChatSetup.config {
                    NavigationLink {
                        SupportChatListView(config: chat, style: SupportChatSetup.style)
                    } label: {
                        VeggieRow(
                            icon: "bubble.left", title: SupportChatText.title,
                            value: supportUnread > 0 ? SupportChatText.unreadBadge(supportUnread) : nil,
                            accessory: .push)
                    }
                    divider
                }
                ShareLink(item: config.shareText) {
                    VeggieRow(icon: "square.and.arrow.up", title: VeggieText.share)
                }
            }

            group(VeggieText.about) {
                NavigationLink {
                    VeggieFamilyView(config: config)
                } label: {
                    VeggieRow(icon: "leaf", title: VeggieText.family, accessory: .push)
                }
            }

            #if DEVTOOLS
                group("開發工具（上架前會拿掉）") {
                    NavigationLink {
                        Deferred { DevToolsView() }
                    } label: {
                        VeggieRow(icon: "wrench.and.screwdriver", title: "範例報告、連電腦、金鑰", accessory: .push)
                    }
                }
            #endif

            // 正式版（App Store 下載的）沒有這一區
            if UpdateNotice.showsTestTools {
                group(UpdateNoticeText.testTitle) {
                    UpdateNoticeTestRows(
                        notice: UpdateNoticeSetup.notice, style: UpdateNoticeSetup.style, simulate: backHomeThen
                    ) {
                        toast = UpdateNoticeText.testCleared
                    }
                }
                Note(UpdateNoticeText.testFooter).padding(.horizontal, Theme.cardPad)
            }

            VeggieFooter(config: config, logo: Image("Logo")) { toast = $0 }
                .padding(.top, Theme.footerTop - Theme.section - Theme.group)
            if let toast { Note(toast).frame(maxWidth: .infinity) }
        }
        .buttonStyle(.plain)
        .veggieStyle(style)
        // 從簡介頁回來也會叫到
        .onAppear {
            filled = Storage.shared.load(Profile.self, from: .profile)?.filledCount ?? 0
            if filled > 0 { Achievements.mark(AchievementCatalog.Counter.profile) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: appearance) { _, value in (Appearance(rawValue: value) ?? .system).apply() }
        // 清除問兩次，兩次的按鈕字不同（準則 3-3、5-26）。購買紀錄不動
        .confirmationDialog(
            model.saved == nil
                ? "要清除報告、照片、簡介和問答紀錄嗎？"
                : "要清除報告、照片、簡介和問答紀錄嗎？想留數字的話，先用上面的「匯出資料」。",
            isPresented: $confirmErase, titleVisibility: .visible
        ) {
            Button("繼續清除", role: .destructive) { confirmEraseAgain = true }
        }
        .alert("清掉就救不回來", isPresented: $confirmEraseAgain) {
            Button("永久刪除", role: .destructive) {
                model.eraseAll()
                // 在報告視窗裡的話，eraseAll 會自己離開報告
                if !embedded { dismiss() }
            }
            Button("先不用", role: .cancel) {}
        } message: {
            Text("手機裡的報告、照片、簡介、問答紀錄和拿到的印章會全部刪掉，app 回到第一次打開的樣子。"
                    + (Paywall.enforced ? "已經買的完整版不受影響，問古書用掉的題數也不會重算。" : "已經買的完整版不受影響。"))
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .alert(restored ?? "", isPresented: Binding(get: { restored != nil }, set: { if !$0 { restored = nil } })) {
            Button("好", role: .cancel) {}
        }
        .onAppear { shop.loadPrice() }
    }

    private func restore() {
        Task { restored = await shop.restore().message }
    }

    /// 更新提示掛在首頁：先離開設定（在報告裡就離開報告），等視窗真的收完再做。
    /// 還在收的時候就要跳下一頁，系統會把它丟掉，所以不等固定秒數
    private func backHomeThen(_ action: @escaping () -> Void) {
        if embedded { model.closeReport() } else { dismiss() }
        Task { @MainActor in
            var tries = 0
            repeat {
                try? await Task.sleep(for: .milliseconds(100))
                tries += 1
            } while Self.somethingPresented && tries < 100
            // 報告那一頁還要滑回首頁
            try? await Task.sleep(for: .milliseconds(600))
            action()
        }
    }

    /// 首頁上面還有沒有跳出來的視窗（設定、報告視窗），收到一半也算有
    private static var somethingPresented: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    private var divider: some View {
        Rectangle().fill(Theme.separator).frame(height: Theme.hairline).padding(.leading, Theme.touch)
    }

    private func group<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.item) {
            if let title {
                Text(title).font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, Theme.cardPad)
            }
            VStack(spacing: 0) { content() }
                .padding(.horizontal, Theme.cardPad)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .padding(.top, Theme.section - Theme.group)
    }

    private func exportJSON(_ m: Measurement) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(m) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// 你的資料去了哪裡。上架時的隱私權政策會照這一頁的內容寫（HANDOFF 第九節）
struct PrivacyNoteView: View {
    @AppStorage(Storage.Keys.aiConsent) private var consent = false

    var body: some View {
        Page {
            PageTitle(title: "你的資料去了哪裡", pushed: true)
            Card {
                CardBlock(divider: false) {
                    Text("只在這支手機上").font(.headline)
                    Text("相機畫面、臉部網格、深度資料只在掃描當下用來算比例，算完就丟。只留最正的那一張照片和上面的標註位置，放在報告最上面。")
                }
                CardBlock {
                    Text("存在手機裡的").font(.headline)
                    Text("上一次的照片和標註位置、量測數字、你填的簡介（含生日）、問答紀錄。照片鎖機的時候讀不到，也不會跟著 iCloud 備份走。按「清除所有資料」會全部刪掉。")
                }
                CardBlock {
                    Text("會離開手機的").font(.headline)
                    Text("「問古書」：你同意、按下送出之後，問題、前幾題的問答、簡介和這次量測結果的文字整理會先送到多米的伺服器，再轉給 Anthropic 的 Claude 產生回答。生日只換算成年紀。照片和臉部座標不在裡面。")
                    if consent {
                        Button("撤回同意") { consent = false }.buttonStyle(.ghost)
                        Note("撤回之後，下次問古書會再問你一次。已經傳出去的收不回來。")
                    } else {
                        Note("你現在沒有同意，問題和報告都不會傳出去。第一次問的時候會問你。")
                    }
                    Text("「查還能問幾題」：買了完整版或題包，app 會把購買紀錄、一個隨機編號和這支手機的驗證編號送到同一台伺服器對帳。這時候不會傳你的問題和報告。")
                    Text("「支援對話」：你寫訊息給多米時，寫的字、附上的截圖、App 版本、iOS 版本、機型代號和手機語言會送到多米的網站 domyweb.org。臉的照片和量測結果不會跟著送。")
                }
                CardBlock {
                    Text("伺服器上會存的").font(.headline)
                    Text("隨機編號、手機的驗證編號、購買的交易編號、問過幾題、問 Claude 花了多少錢。問題、回答和你的 IP 位址不存。")
                    Note("按「清除所有資料」只清手機裡的，伺服器上這幾樣會留著，買過的題數才對得起來。")
                }
                CardBlock {
                    Text("不做的事").font(.headline)
                    Text("不拿臉部資料打廣告、不做使用者分析、不接受上傳照片。")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// NavigationLink 的目的頁在設定頁每次重畫時就會建一次；這兩頁一建就讀檔、讀鑰匙圈，包起來等真的推進去才建
private struct Deferred<Content: View>: View {
    let make: () -> Content

    var body: some View { make() }
}

/// 購買那一區的列。平常就是 VeggieRow；字放到最大時價格改放到名稱下面，不然「NT$150」會斷成兩行
private struct PurchaseRow: View {
    let icon: String
    let title: String
    let value: String?
    var push = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 跟 VeggieRow 一樣，圖示欄跟著字級變寬
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        if typeSize.isAccessibilitySize, let value {
            HStack(spacing: Theme.item) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(Theme.accent)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.tight / 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(value).foregroundStyle(Theme.secondary)
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                if push {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: Theme.rowHeight)
            .contentShape(Rectangle())
        } else {
            VeggieRow(icon: icon, title: title, value: value, accessory: push ? .push : .none)
        }
    }
}
