import SwiftUI
import UIKit

/// 視窗底部的分頁列：面相、問古書、設定。
/// 多米 2026-12-11：「綜覽和面相合在一起，設定放進來」。總覽的封面和面相的分區合成一頁「面相」，設定回到分頁列
enum ReportTab: String, Hashable, CaseIterable {
    case face, ask, settings
}

/// 報告下方的懸浮視窗：系統的分頁列，一頁一個導覽。
/// 這裡面的提示和推入頁都掛在視窗自己身上；掛在報告頁會被視窗擋住、跳不出來
struct ReportWindow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var shop = Purchases.shared
    @Environment(\.colorScheme) private var scheme
    let report: Report
    @Binding var tab: ReportTab
    /// 「面相」那一頁現在看哪一區，照片跟著亮
    @Binding var section: ReportSection
    @Binding var detent: PresentationDetent
    /// 有沒有推入的頁，給外層決定要不要停掉左緣返回
    @Binding var pushed: Bool
    @State private var path: [ReportSection] = []

    var body: some View {
        TabView(selection: selection) {
            stack(model.isSample ? "範例報告" : "你的報告", path: $path) { reading }
                .tabItem { Label("面相", systemImage: "face.smiling") }
                .tag(ReportTab.face)
            stack("問古書") { ask }
                .tabItem { Label("問古書", systemImage: "book.closed") }
                .tag(ReportTab.ask)
            stack("設定") { SettingsView(embedded: true) }
                .tabItem { Label("設定", systemImage: "gearshape") }
                .tag(ReportTab.settings)
        }
        .tint(Theme.accent)
        .background(Theme.canvas.ignoresSafeArea())
        .background(
            WindowPull(expanded: expanded, onResize: resize)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
        .overlay(alignment: .top) { heightControl }
        .onChange(of: holdsBack) { _, on in pushed = on }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            // 半高放不下鍵盤
            detent = .large
        }
    }

    /// 視窗裡有上一頁可以回：面相那一頁往右推入了一頁
    private var holdsBack: Bool { tab == .face && !path.isEmpty }

    /// 再按一次面相：推入的頁面退回來
    private var selection: Binding<ReportTab> {
        Binding(
            get: { tab },
            set: { next in
                if next == tab, next == .face { path = [] }
                tab = next
            })
    }

    private func stack<Content: View>(
        _ title: String, path: Binding<[ReportSection]> = .constant([]), @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Theme.canvas, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                // 不寫死的話，紅色按鈕捲到標題底下時系統會把標題換成白字，在米白底上看不見
                .toolbarColorScheme(scheme, for: .navigationBar)
                .toolbar {
                    // 整頁時照片上的返回鈕被視窗蓋住了，回首頁的鈕放進視窗左上（改版第 3 項）。
                    // 只掛在每一格的第一頁；推入的頁左上是系統的返回，回視窗裡的上一頁
                    if expanded {
                        ToolbarItem(placement: .topBarLeading) { homeButton }
                    }
                }
                .navigationDestination(for: ReportSection.self) { section in
                    ReportSectionView(section: section, report: report)
                }
                // 視窗不能關，旁白的返回手勢改成回上一頁
                .accessibilityAction(.escape) { model.closeReport() }
        }
    }

    /// 回首頁：跟照片上的返回鈕一樣，把報告這一頁退掉
    private var homeButton: some View {
        Button {
            model.closeReport()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: Theme.touchIcon, weight: .semibold))
                .foregroundStyle(Theme.ink)
        }
        .accessibilityLabel("回首頁")
    }

    private var expanded: Bool { detent == .large }

    private func resize(_ expand: Bool) {
        let target: PresentationDetent = expand ? .large : Theme.windowHalf
        if detent != target { detent = target }
    }

    /// 旁白用的橫條：點兩下切換，上下滑調整。手指碰不到它，拉和點由 WindowPull 管
    private var heightControl: some View {
        Color.clear
            .frame(width: Theme.windowTapWidth, height: Theme.group)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("報告視窗高度")
            .accessibilityValue(expanded ? "整頁" : "半頁")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { resize(!expanded) }
            .accessibilityAdjustableAction { direction in resize(direction == .increment) }
            .accessibilitySortPriority(1)
    }

    @ViewBuilder private var ask: some View {
        if model.isSample {
            Page {
                Card {
                    CardBlock(divider: false) {
                        Text("範例報告不能問古書").font(.headline)
                        Note("掃過自己的臉之後就能問。")
                    }
                }
                .padding(.top, Theme.item)
            }
        } else {
            AskView(report: report, embedded: true, active: tab == .ask)
        }
    }

    // MARK: 面相：封面、分區（運勢｜五官｜三段）、其他

    /// 原本「總覽」和「面相」兩頁合成這一頁（多米 2026-12-11）。封面放臉形結論，下面直接接分區，最後是其他古書說法和附錄
    private var reading: some View {
        Page {
            cover.padding(.top, Theme.item)
            if !report.measurement.gaps.isEmpty { gaps }
            FacePage(report: report, section: $section)
                .padding(.top, Theme.section - Theme.group)
            moreHeader
            toc
            Note(Disclaimer.text)
                .padding(.top, Theme.section - Theme.group)
                .padding(.horizontal, Theme.tight)
        }
    }

    // MARK: 封面

    /// 朱絲欄雙框的封面：範例小條、印章、哪一形、結論、長相和對上幾條。點了看臉形那一頁
    private var cover: some View {
        NavigationLink(value: ReportSection.wuxing) {
            VStack(spacing: Theme.item) {
                if model.isSample {
                    Text("範例・數字是假的，不是你的臉")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.bad)
                        .padding(.horizontal, Theme.item)
                        .padding(.vertical, Theme.tight / 2)
                        .background(Theme.badSoft)
                        .clipShape(Capsule())
                } else {
                    Note(report.measurement.when.formatted(date: .long, time: .omitted) + "掃的")
                }
                if let wx = report.wuxing {
                    Seal(text: wx.host)
                        .padding(.vertical, Theme.tight)
                        // 藏起來的成就「蓋章」：長按這枚印章
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: Theme.sealHold).onEnded { _ in
                                Achievements.mark(AchievementCatalog.Counter.seal)
                            })
                }
                Text(report.wuxing == nil ? "你的相書" : "你的相書・\(report.shapeName)")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                Text(report.wuxing == nil ? "臉形這次沒看" : report.shapeGood)
                    .font(Theme.conclusion)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = coverLine {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.screenMargin)
            .padding(.top, Theme.section)
            .padding(.bottom, Theme.screenMargin)
            .ruledCard()
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityHint("看臉形的細節")
        }
        .buttonStyle(PressStyle())
    }

    /// 封面最下面那一行：長相・古書對上幾條。
    /// 長相只在結論是古書寫的好處時才放（沒寫好處的形，結論那一行已經是長相）；一條都沒對上就不寫條數
    private var coverLine: String? {
        var parts: [String] = []
        if let wx = report.wuxing, let type = report.rules.wuxing.types[wx.host], type.good != nil {
            parts.append(type.plainShape)
        }
        let count = report.shownHighlights.count
        if count > 0 { parts.append("古書對上 \(count) 條") }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }

    private var gaps: some View {
        Card {
            CardBlock(divider: false) {
                Text("這次沒看到的").font(.headline)
                ForEach(report.measurement.gaps, id: \.self) { Note($0, warn: true) }
            }
        }
    }

    // MARK: 其他：往右推入的幾頁

    private var moreHeader: some View {
        Text("還有")
            .font(Theme.sectionTitle)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.section - Theme.group)
            .padding(.horizontal, Theme.tight)
    }

    /// 附 其他古書說法、這次沒看的、標註圖。編號右邊一條朱色直線貫穿整張卡
    private var toc: some View {
        VStack(spacing: 0) {
            plainEntry(.others, number: "附", appendix: true, value: othersValue)
            TocDivider()
            plainEntry(.cannotSee, number: "附", appendix: true, value: "\(unseenCount) 項")
            TocDivider()
            plainEntry(.diagram, number: "附", appendix: true, value: nil)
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

    /// 鎖著的時候右邊只放「完整版」小標
    private var othersValue: String? {
        if report.locks(.others) { return nil }
        return report.others.isEmpty ? "沒有對上" : "\(report.others.count) 條"
    }

    /// 「這次沒看的」那一頁列了幾項：古書寫了但掃不到的、十二件事裡看不到的、你選了不看的
    private var unseenCount: Int {
        report.rules.cannotSee.count + report.unseenTopics.count
            + ReportSectionView.skippedList(report.measurement).count
    }

    /// 一列：點了在視窗裡往右推入
    private func entry<RowLabel: View>(
        _ s: ReportSection, number: String?, appendix: Bool = false, @ViewBuilder label: () -> RowLabel
    ) -> some View {
        Button {
            path.append(s)
        } label: {
            TocRow(number: number, appendix: appendix, locked: report.locks(s), label: label)
        }
        .buttonStyle(.plain)
    }

    /// 一行的一列：名稱，右邊狀態
    private func plainEntry(_ s: ReportSection, number: String, appendix: Bool = false, value: String?) -> some View {
        entry(s, number: number, appendix: appendix) {
            TocTitle(title: s.title, value: value)
        }
    }
}

/// 目錄的尺寸。Theme 沒有對應的名字，照設計稿 OverviewBook 先放這裡
enum TocMetrics {
    /// 左邊放編號的那一欄，直線畫在它右邊
    static let numberWidth: CGFloat = 50
}

/// 目錄的一列：左邊一欄放編號（一、二、三是大號墨色宋體，附是小字），右邊放內容和箭頭
private struct TocRow<RowLabel: View>: View {
    var number: String?
    var appendix = false
    /// 照片上現在亮的是這一列：淡朱底
    var lit = false
    var locked = false
    var chevron = true
    var minHeight = Theme.rowHeight
    @ViewBuilder var label: RowLabel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // 字放到最大時小標放到名稱下面，不然名稱會被擠成一字一行
        let badgeBelow = locked && typeSize.isAccessibilitySize
        HStack(spacing: 0) {
            // 沒有編號的列（運勢底下那幾件）也留這一欄，內容才對得齊
            Text(number ?? "")
                .font(appendix ? Theme.quoteSmall : Theme.tocNumber)
                .foregroundStyle(appendix ? Theme.secondary : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                // 編號那一欄寬度固定，字放到最大會擠出去
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: TocMetrics.numberWidth)
                .accessibilityHidden(true)
            HStack(spacing: Theme.item) {
                VStack(alignment: .leading, spacing: Theme.tight) {
                    label
                    if badgeBelow { LockBadge("完整版") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if locked, !badgeBelow {
                    LockBadge("完整版")
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Theme.cardPad)
        }
        .padding(.vertical, Theme.item)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(lit ? Theme.accentSoft : Color.clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 一行的一列：名稱，右邊狀態。最大字級時改上下排
private struct TocTitle: View {
    let title: String
    let value: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize, let value {
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                Text(title).font(.body).foregroundStyle(Theme.ink)
                Text(value).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: Theme.item) {
                Text(title).font(.body).foregroundStyle(Theme.ink)
                Spacer(minLength: Theme.item)
                if let value {
                    Text(value).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

/// 目錄裡一組和一組之間的細線，橫過整張卡
private struct TocDivider: View {
    var body: some View {
        Rectangle().fill(Theme.tocDivider).frame(height: Theme.hairline)
    }
}

/// 印章：朱底白字宋體，裡面一圈白細線。報告封面、臉形那一頁、掃描收滿那一下用
struct Seal: View {
    let text: String
    /// 多大。其他的照比例跟著變，不給就是 64
    var size: CGFloat = Seal.side

    var body: some View {
        let k = size / Self.side
        Text(text)
            .font(k == 1 ? Theme.mark : Theme.serifBold(Self.fontSize * k, relativeTo: .largeTitle))
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: size, height: size)
            .background(Theme.accent)
            .overlay {
                RoundedRectangle(cornerRadius: (Self.radius - Self.inset) * k, style: .continuous)
                    .strokeBorder(Theme.onAccent.opacity(Self.ringOpacity), lineWidth: Self.ring * k)
                    .padding(Self.inset * k)
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius * k, style: .continuous))
            .accessibilityHidden(true)
    }

    /// 設計稿 OverviewBook：64 點見方、圓角 10，裡面離邊 3 點畫一圈 2 點的白線（55%）。
    /// Theme 沒有對應的名字，先放這裡
    static let side: CGFloat = 64
    /// 跟 Theme.mark 的字一樣大
    private static let fontSize: CGFloat = 36
    private static let radius: CGFloat = 10
    private static let inset: CGFloat = 3
    private static let ring: CGFloat = 2
    private static let ringOpacity: Double = 0.55
}

