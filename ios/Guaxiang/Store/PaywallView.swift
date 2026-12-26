import SwiftUI
import VeggieKit

/// 完整版的購買頁：整本相書的目錄（畫布「瓜相 收費畫面」的甲，多米 2026-12-25 選的）。
/// 只從鎖住的那一區、題數問完、設定頁進來，沒有常駐的升級橫幅（準則 6-17）。
/// 一打開就看得到關閉鍵；拒絕寫「先不用」；按鈕寫「購買」不寫「解鎖」（6-16）；價格用 App Store 傳回來的字（6-13）。
/// 不做倒數、限時、預先勾選、晚出現的關閉鍵。
struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var shop = Purchases.shared
    /// 按鈕上面那一句：沒買成的原因、恢復的結果
    @State private var message: String?

    /// 目錄照自己的報告寫。範例報告不算
    private var offer: PaywallOffer {
        PaywallOffer(report: model.isSample ? model.saved : model.report ?? model.saved, asks: AskClient.isReady)
    }

    var body: some View {
        let offer = offer
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.group) {
                    head
                    if let warning = offer.warning {
                        Text(warning)
                            .font(.subheadline)
                            .foregroundStyle(Theme.bad)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Theme.cardPad)
                            .padding(.vertical, Theme.group)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.badSoft)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
                    }
                    contents(offer.chapters)
                    Note("內容是古書怎麼說你的臉，有相符的，也會有不同的。").padding(.horizontal, Theme.tight)
                    // 字放到最大時底部只留兩顆鈕，免得把目錄擠掉
                    if typeSize.isAccessibilitySize { restoreButton }
                }
                .padding(.horizontal, Theme.screenMargin)
                .padding(.top, Theme.section)
                .padding(.bottom, Theme.section)
            }
            bar
        }
        .background(Theme.canvas.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.windowRadius)
        // 正在付款時不要一滑就關掉，結果才有地方講
        .interactiveDismissDisabled(shop.busy)
        .onAppear { shop.loadPrice() }
        // 別處買好了（家長同意、另一台手機）：這頁沒事做了
        .onChange(of: shop.full) { _, full in if full { dismiss() } }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: Theme.item) {
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                Text("完整版")
                    .font(Theme.dailyLine)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("一次付清，這個 Apple 帳號之後都能用。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Theme.tight)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: Theme.touchIcon, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: Theme.touch, height: Theme.touch)
                    .background(Theme.fill)
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("關閉")
        }
    }

    // MARK: 目錄

    private func contents(_ chapters: [PaywallOffer.Chapter]) -> some View {
        VStack(spacing: 0) {
            ForEach(chapters) { c in
                if c != chapters.first { Rectangle().fill(Theme.tocDivider).frame(height: Theme.hairline) }
                row(c)
            }
        }
        .background(alignment: .leading) {
            Rectangle()
                .fill(Theme.tocLine)
                .frame(width: Theme.hairline)
                .padding(.leading, TocMetrics.numberWidth)
                .accessibilityHidden(true)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func row(_ c: PaywallOffer.Chapter) -> some View {
        HStack(spacing: 0) {
            Text(c.number)
                .font(c.number == "加" ? Theme.quoteSmall : Theme.tocNumber)
                .foregroundStyle(c.free || c.number == "加" ? Theme.secondary : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: TocMetrics.numberWidth)
                .accessibilityHidden(true)
            // 一行放得下就把右邊的字排在旁邊，放不下（字放大）就排到下面
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.item) {
                    title(c).fixedSize()
                    Spacer(minLength: Theme.item)
                    side(c)
                }
                VStack(alignment: .leading, spacing: Theme.tight) {
                    title(c)
                    side(c)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Theme.cardPad)
        }
        .padding(.vertical, Theme.item)
        .frame(maxWidth: .infinity, minHeight: c.free ? Theme.touch : Theme.rowHeight)
        .accessibilityElement(children: .combine)
    }

    private func title(_ c: PaywallOffer.Chapter) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(c.title)
                .font(c.free ? .body : .body.weight(.semibold))
                .foregroundStyle(c.free ? Theme.secondary : Theme.ink)
            if let detail = c.detail {
                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private func side(_ c: PaywallOffer.Chapter) -> some View {
        if c.free {
            Text("已經看得到").font(.footnote).foregroundStyle(Theme.secondary).fixedSize()
        } else if let badge = c.badge {
            LockBadge(badge)
        }
    }

    // MARK: 底部

    private var bar: some View {
        BottomBar {
            if let line {
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            main
            VStack(spacing: 0) {
                Button { dismiss() } label: {
                    Text("先不用")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: Theme.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                if !typeSize.isAccessibilitySize { restoreButton }
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.separator).frame(height: Theme.hairline) }
    }

    private var line: String? {
        if let message { return message }
        if shop.stalled { return "還沒收到 App Store 的結果。等一下按「恢復購買」，不會重複扣款。" }
        return shop.priceFailed ? "App Store 沒有回應，價格還沒讀到。" : nil
    }

    /// 價格讀到了才能買；正在讀寫「正在讀價格」；讀不到換成重試
    @ViewBuilder private var main: some View {
        if shop.busy {
            Button("處理中") {}.buttonStyle(.primary).disabled(true)
        } else if let price = shop.price {
            Button(priced("購買完整版", price, typeSize)) { buy() }.buttonStyle(.primary)
        } else if shop.priceFailed {
            Button {
                message = nil
                shop.loadPrice()
            } label: {
                Label("點一下重試", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.ghost)
        } else {
            Button("正在讀價格") {}.buttonStyle(.primary).disabled(true)
        }
    }

    private var restoreButton: some View {
        Button { restore() } label: {
            Text(VeggieText.restore)
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, minHeight: Theme.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(shop.busy)
    }

    private func buy() {
        message = nil
        // 手機本來就記著買過（伺服器說沒有才來的）：full 沒有變，上面的 onChange 不會收頁
        let had = shop.full
        Task {
            let result = await shop.buy()
            // 買好了由上面的 onChange 收頁
            if result == .ok {
                if had { dismiss() }
                AccessibilityNotification.Announcement(Purchases.boughtNotice).post()
            } else {
                say(result.message)
            }
        }
    }

    private func restore() {
        message = nil
        Task {
            let result = await shop.restore()
            say(result.message)
        }
    }

    private func say(_ text: String?) {
        message = text
        if let text { AccessibilityNotification.Announcement(text).post() }
    }
}

extension RestoreResult {
    /// 恢復購買之後講的那一句（蔬菜家族共用的字）。取消不用講
    var message: String? {
        switch self {
        case .ok: return VeggieText.restored
        case .none: return VeggieText.restoreNothing
        case .offline, .unverified: return VeggieText.restoreFailed
        case .busy, .cancel: return nil
        }
    }
}

/// 琥珀色小標：「完整版」「3 件有 1 件」
struct LockBadge: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.bad)
            .padding(.horizontal, Theme.item)
            .padding(.vertical, Theme.tight / 2)
            .background(Theme.badSoft)
            .clipShape(Capsule())
            .fixedSize()
    }
}

/// 按鈕上的「名稱　價格」。字放到最大時價格換到下一行，不然名稱會從中間斷開
private func priced(_ title: String, _ price: String, _ size: DynamicTypeSize) -> String {
    title + (size.isAccessibilitySize ? "\n" : "　") + price
}

/// 「看完整版有什麼」：打開購買頁的那顆鈕。價格讀到了就放在右邊。
/// 購買頁由外面那一頁掛：這顆鈕買完就跟著鎖住的那張卡一起不見，掛在它身上會收不好
struct PaywallButton: View {
    @ObservedObject private var shop = Purchases.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    let open: () -> Void

    var body: some View {
        Button(shop.price.map { priced("看完整版有什麼", $0, typeSize) } ?? "看完整版有什麼", action: open)
            .buttonStyle(.primary)
            .onAppear { shop.loadPrice() }
    }
}

/// 「再買 10 題」：題數用完時那顆鈕。按了直接出 Apple 的付款視窗，價格讀到了就放在右邊。
/// 沒買成的原因交給外面那張卡顯示
struct PackButton: View {
    @ObservedObject private var shop = Purchases.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    let say: (String?) -> Void

    var body: some View {
        Button(shop.busy ? "處理中" : shop.packPrice.map { priced(title, $0, typeSize) } ?? title) { buy() }
            .buttonStyle(.primary)
            .disabled(shop.busy)
            .onAppear { shop.loadPackPrice() }
    }

    private var title: String { "再買 \(Paywall.packQuestions) 題" }

    private func buy() {
        say(nil)
        Task {
            let result = await shop.buyPack()
            let text = result == .ok ? "買好了，多了 \(Paywall.packQuestions) 題。" : result.packMessage
            // 買好了這張卡會收掉，只念給旁白聽
            say(result == .ok ? nil : text)
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }
}

/// 剛買好、剛恢復的那一句，放在報告的分段鈕上面
struct PurchaseNotice: View {
    @ObservedObject private var shop = Purchases.shared

    var body: some View {
        if let notice = shop.notice {
            HStack(spacing: Theme.item) {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).accessibilityHidden(true)
                Text(line(notice)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, Theme.cardPad)
            .padding(.vertical, Theme.group)
            .background(Theme.fill)
            .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
        }
    }

    private func line(_ notice: String) -> String {
        guard AskClient.isReady, let left = Paywall.questionsLeft else { return notice + "。" }
        return notice + "，問古書還能問 \(left) 題。"
    }
}
