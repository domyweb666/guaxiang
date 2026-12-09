import SwiftUI
import UIKit

/// 視窗底部的分頁列。只放這份報告的東西：總覽、面相、問古書
/// （改版第 3 項，多米 2026-12-09：拿掉「設定」分頁，設定只留首頁右上那顆）
enum ReportTab: String, Hashable, CaseIterable {
    case overview, face, ask
}

/// 報告下方的懸浮視窗：系統的分頁列，一頁一個導覽。
/// 這裡面的提示和推入頁都掛在視窗自己身上；掛在報告頁會被視窗擋住、跳不出來
struct ReportWindow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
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
            stack(model.isSample ? "範例報告" : "你的報告", path: $path) { overview }
                .tabItem { Label("總覽", systemImage: "doc.text") }
                .tag(ReportTab.overview)
            stack("面相") { FacePage(report: report, section: $section) }
                .tabItem { Label("面相", systemImage: "face.smiling") }
                .tag(ReportTab.face)
            stack("問古書") { ask }
                .tabItem { Label("問古書", systemImage: "book.closed") }
                .tag(ReportTab.ask)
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

    /// 視窗裡有上一頁可以回：總覽往右推入了一頁
    private var holdsBack: Bool { tab == .overview && !path.isEmpty }

    /// 再按一次總覽：推入的頁面退回來
    private var selection: Binding<ReportTab> {
        Binding(
            get: { tab },
            set: { next in
                if next == tab, next == .overview { path = [] }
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

    // MARK: 總覽：你的相書（改版 B，多米 2026-12-09）。封面放臉形結論，下面是目錄，點一條看那一區

    private var overview: some View {
        Page {
            cover.padding(.top, Theme.item)
            if !report.measurement.gaps.isEmpty { gaps }
            tocHeader
            toc
            Note("古書的說法沒有人驗證過，報告也不評價人品。不要拿它替你或別人做重大決定。")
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
                    Seal(text: wx.host).padding(.vertical, Theme.tight)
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
        if !report.highlights.isEmpty { parts.append("古書對上 \(report.highlights.count) 條") }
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

    // MARK: 目錄

    @ViewBuilder private var tocHeader: some View {
        let title = Text("目錄").font(Theme.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
        let hint = Text("點一條，臉上那裡會亮").font(.footnote).foregroundStyle(Theme.secondary)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.tight) {
                    title
                    hint
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                    title
                    Spacer(minLength: Theme.item)
                    hint
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Theme.section - Theme.group)
        .padding(.horizontal, Theme.tight)
    }

    /// 一 運勢、二 五官、三 三段、四 其他古書說法，附 這次沒看的、標註圖。
    /// 編號右邊一條朱色直線貫穿整張卡；選中的那一列蓋過這條線
    private var toc: some View {
        VStack(spacing: 0) {
            fortunes
            TocDivider()
            officials
            TocDivider()
            santing
            TocDivider()
            plainEntry(.others, number: "四", value: report.others.isEmpty ? "沒有對上" : "\(report.others.count) 條")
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

    /// 一 運勢：下面一件一列（對上的才列）。一件都沒對上，就只留「運勢」這一列可以點
    @ViewBuilder private var fortunes: some View {
        let list = report.highlights.filter { $0.section == .palaces }
        let lit = isLit(.palaces)
        entry(.palaces, number: "一", lit: lit && list.isEmpty, chevron: list.isEmpty, minHeight: Theme.touch) {
            Text(ReportSection.palaces.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondary)
        }
        ForEach(list) { h in
            entry(.palaces, number: nil, lit: lit, minHeight: Theme.touch) {
                TocLine(topic: h.topic, good: h.good)
            }
        }
    }

    /// 二 五官：「五官・眉毛、鼻子相符」，下面是五官那句好處
    @ViewBuilder private var officials: some View {
        if let good = report.highlights.first(where: { $0.section == .officials })?.good,
            let names = report.goodOfficials
        {
            summaryEntry(.officials, number: "二", summary: "\(ReportSection.officials.title)・\(names)相符", good: good)
        } else {
            plainEntry(.officials, number: "二", value: nil)
        }
    }

    /// 三 三段：「三段・上中下差不多長」或「三段・中段最長」，下面是三段那句好處
    @ViewBuilder private var santing: some View {
        if let good = report.highlights.first(where: { $0.section == .santing })?.good {
            summaryEntry(.santing, number: "三", summary: santingSummary, good: good)
        } else {
            plainEntry(.santing, number: "三", value: nil)
        }
    }

    private var santingSummary: String {
        let title = ReportSection.santing.title
        if report.santingRule?.id == "santing-equal" { return "\(title)・上中下差不多長" }
        if let s = report.longestSegment { return "\(title)・\(s.k)最長" }
        return title
    }

    /// 「這次沒看的」那一頁列了幾項：古書寫了但掃不到的、十二件事裡看不到的、你選了不看的
    private var unseenCount: Int {
        report.rules.cannotSee.count + report.unseenTopics.count
            + ReportSectionView.skippedList(report.measurement).count
    }

    /// 照片上現在亮的那一區。「面相」那一頁看哪一區，照片就亮哪一區；鎖住的區不亮
    private func isLit(_ s: ReportSection) -> Bool {
        s == section && ReportSection.onFacePage.contains(s) && !s.locked
    }

    /// 目錄的一列。點了：運勢、五官、三段跳到「面相」那一區；其他在視窗裡往右推入
    private func entry<RowLabel: View>(
        _ s: ReportSection, number: String?, appendix: Bool = false, lit: Bool = false, chevron: Bool = true,
        minHeight: CGFloat = Theme.rowHeight, @ViewBuilder label: () -> RowLabel
    ) -> some View {
        Button {
            open(s)
        } label: {
            TocRow(
                number: number, appendix: appendix, lit: lit, locked: s.locked, chevron: chevron, minHeight: minHeight,
                label: label)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    /// 兩行的一列：上面小字摘要，下面好處
    private func summaryEntry(_ s: ReportSection, number: String, summary: String, good: String) -> some View {
        entry(s, number: number, lit: isLit(s)) {
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                Text(summary).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                Text(good).font(Theme.conclusionRow).foregroundStyle(Theme.ink)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 一行的一列：名稱，右邊狀態
    private func plainEntry(_ s: ReportSection, number: String, appendix: Bool = false, value: String?) -> some View {
        entry(s, number: number, appendix: appendix, lit: isLit(s)) {
            TocTitle(title: s.title, value: value)
        }
    }

    private func open(_ s: ReportSection) {
        guard ReportSection.onFacePage.contains(s) else {
            path.append(s)
            return
        }
        section = s
        tab = .face
    }
}

/// 目錄的尺寸。Theme 沒有對應的名字，照設計稿 OverviewBook 先放這裡
private enum TocMetrics {
    /// 左邊放編號的那一欄，直線畫在它右邊
    static let numberWidth: CGFloat = 50
    /// 運勢那幾列，左邊主題名那一欄（四個字放得下）
    static let topicWidth: CGFloat = 70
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

    var body: some View {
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
                label.frame(maxWidth: .infinity, alignment: .leading)
                if locked {
                    Text("完整版")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.bad)
                        .padding(.horizontal, Theme.item)
                        .padding(.vertical, Theme.tight / 2)
                        .background(Theme.badSoft)
                        .clipShape(Capsule())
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

/// 運勢的一件：主題名、好處。最大字級時改上下排
private struct TocLine: View {
    let topic: String
    let good: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var topicWidth = TocMetrics.topicWidth

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                topicText
                goodText
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                topicText.frame(width: topicWidth, alignment: .leading)
                goodText
            }
        }
    }

    private var topicText: some View {
        Text(topic).font(.footnote).foregroundStyle(Theme.secondary)
    }

    private var goodText: some View {
        Text(good)
            .font(Theme.conclusionRow)
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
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

/// 印章：朱底白字宋體，裡面一圈白細線。報告封面和臉形那一頁用
struct Seal: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.mark)
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: Self.size, height: Self.size)
            .background(Theme.accent)
            .overlay {
                RoundedRectangle(cornerRadius: Self.radius - Self.inset, style: .continuous)
                    .strokeBorder(Theme.onAccent.opacity(Self.ringOpacity), lineWidth: Self.ring)
                    .padding(Self.inset)
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .accessibilityHidden(true)
    }

    /// 設計稿 OverviewBook：64 點見方、圓角 10，裡面離邊 3 點畫一圈 2 點的白線（55%）。
    /// Theme 沒有對應的名字，先放這裡
    private static let size: CGFloat = 64
    private static let radius: CGFloat = 10
    private static let inset: CGFloat = 3
    private static let ring: CGFloat = 2
    private static let ringOpacity: Double = 0.55
}

/// 臉形的大字：印章、哪一形、好處。首頁「你的相書」卡在用
struct ShapeHead: View {
    let report: Report

    var body: some View {
        HStack(spacing: Theme.cardPad) {
            Text(report.wuxing?.host ?? "？")
                .font(Theme.mark)
                .foregroundStyle(Theme.accent)
                .frame(width: Theme.markSize, height: Theme.markSize)
                .background(Theme.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.tight) {
                Text(report.shapeName).font(.subheadline).foregroundStyle(Theme.secondary)
                Text(report.shapeGood)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
