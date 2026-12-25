import SwiftUI

/// 報告的每一區。運勢、五官、三段是「面相」那一頁的分段鈕，其他從那一頁往右推入
enum ReportSection: String, Hashable, CaseIterable {
    case wuxing, officials, santing, palaces, liunian, others, cannotSee, diagram

    /// 「面相」那一頁由上到下
    static let onFacePage: [ReportSection] = [.palaces, .officials, .santing, .liunian]

    var title: String {
        switch self {
        case .wuxing: return "臉形"
        case .officials: return "五官"
        case .santing: return "三段"
        case .palaces: return "運勢"
        case .liunian: return "流年"
        case .others: return "其他古書說法"
        case .cannotSee: return "這次沒看的"
        case .diagram: return "標註圖"
        }
    }

    /// 沒買完整版也看得到的區：臉形、五官、這次沒看的、標註圖（.vibe/代決清單.md）
    var isFree: Bool {
        switch self {
        case .santing, .palaces, .liunian, .others: return false
        case .wuxing, .officials, .cannotSee, .diagram: return true
        }
    }

    /// 照片上要亮哪一區
    var mode: AnnotatedPhoto.Mode {
        switch self {
        case .officials: return .officials
        case .santing: return .santing
        case .palaces: return .palaces
        default: return .overview
        }
    }
}

/// 報告：上半部照片滿版、不捲動，下半部是一直在的懸浮視窗（QC-0006 第 3 筆，多米 2026-11-24 選 A）。
struct ReportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// 買了、退款了，照片上的標註跟著換
    @ObservedObject private var shop = Purchases.shared
    /// 不播開卷：減少動態效果，或開著旁白（封面旁白碰不到，也就跳不過）
    private var still: Bool { reduceMotion || voiceOver }
    let report: Report
    @State private var tab = ReportTab.face
    /// 「面相」那一頁捲到哪一區
    @State private var section = ReportSection.palaces
    @State private var detent = Theme.windowHalf
    /// 這一頁在不在畫面上（推入完成到開始返回之間）
    @State private var pageOn = false
    @State private var windowUp = false
    /// 視窗裡有推入的頁
    @State private var pushed = false
    /// 相書開卷：播到哪裡、墨線和虛線各畫到幾成
    @State private var opening: BookOpening
    /// 這一頁有沒有封面。進來時就定了，播完留著但看不見
    @State private var hasCover: Bool
    @State private var ink: CGFloat = 0
    @State private var zones: CGFloat = 0
    @State private var openingTask: Task<Void, Never>?

    init(report: Report, openAt: ReportSection? = nil, opening: Bool = false) {
        self.report = report
        _opening = State(initialValue: BookOpening(plays: opening))
        _hasCover = State(initialValue: opening)
        // 指定了運勢、五官、三段、流年的哪一區：分段鈕先停在那一區
        if let openAt, ReportSection.onFacePage.contains(openAt) {
            _section = State(initialValue: openAt)
        } else if report.locks(.palaces) {
            // 沒買的先停在看得到內容的五官
            _section = State(initialValue: .officials)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let stage = Stage(size: geo.size, top: geo.safeAreaInsets.top, bottom: geo.safeAreaInsets.bottom)
            ZStack(alignment: .top) {
                Theme.canvas
                top(stage)
                    .frame(width: stage.fill.size.width, height: stage.fill.size.height)
                // 蓋在照片上面：淡掉就接到這份報告平常的樣子。返回鈕在導覽列，蓋不到
                // 用透明度淡掉，不用拿掉畫面的轉場：轉場在這裡不會動，會硬切成照片（錄影看到的）
                if hasCover {
                    OpeningCover(when: report.measurement.when, fill: stage.fill, ink: ink, zones: zones)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: skipOpening)
                        .opacity(opening.covered && !still ? 1 : 0)
                        .allowsHitTesting(opening.covered && !still)
                }
            }
            .ignoresSafeArea()
        }
        // 鍵盤是視窗裡的事，照片不跟著縮
        .ignoresSafeArea(.keyboard)
        .background(
            PageLifecycle(
                // 視窗左邊露出的那一條滑下去是外層的返回。視窗裡還有上一頁可以回時先停掉，不然整份報告會被關掉
                blocksBack: pushed && windowUp,
                onShow: pageShown,
                onLeave: pageLeft,
                onBackDrag: backDragged
            )
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        )
        // 正常離開由 pageLeft 收尾。這裡接住「還沒滑完就退回去」，不然新印章那一條會一直等不到放行
        .onDisappear {
            openingTask?.cancel()
            AchievementBannerCenter.shared.release()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $windowUp, onDismiss: reopen) {
            ReportWindow(report: report, tab: $tab, section: $section, detent: $detent, pushed: $pushed)
                .presentationDetents([Theme.windowHalf, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: Theme.windowHalf))
                // 捲內容就是捲內容，要拉高拉低拖上面的橫條和標題列
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(Theme.windowRadius)
                .presentationBackground { WindowBackground() }
                .interactiveDismissDisabled()
        }
    }

    // MARK: 進來、離開、相書開卷

    private func pageShown() {
        pageOn = true
        model.reportShown()
        if opening.pageShown(still: still) { playOpening() } else { showWindow() }
        if !model.isSample { Achievements.day(AchievementCatalog.Counter.reportDays) }
    }

    private func pageLeft() {
        // 先停掉開卷，視窗才不會在離開之後冒出來。封面不動，跟著這一頁滑出去
        openingTask?.cancel()
        pageOn = false
        windowUp = false
        pushed = false
        shop.notice = nil
        AchievementBannerCenter.shared.release()
    }

    /// 開卷播到一半從左緣往回滑：先停住。滑回來取消就直接看報告，真的離開由 pageLeft 收尾
    private func backDragged(_ dragging: Bool) {
        if dragging { openingTask?.cancel() } else { skipOpening() }
    }

    /// 報告視窗只從這裡升起來，人不在這一頁就不升
    private func showWindow() {
        guard pageOn else { return }
        windowUp = true
        AchievementBannerCenter.shared.release()
    }

    /// 畫臉 → 拉虛線 → 封面淡掉 → 視窗升起來。中間被取消就停在原地，後面的都不做
    private func playOpening() {
        openingTask?.cancel()
        openingTask = Task { @MainActor in
            withAnimation(.easeInOut(duration: Theme.openingInk)) { ink = 1 }
            guard await Beat.rest(Theme.openingInk) else { return }
            withAnimation(.easeOut(duration: Theme.openingZones)) { zones = 1 }
            guard await Beat.rest(Theme.openingZones + Beat.linger) else { return }
            withAnimation(.easeInOut(duration: Theme.openingFade)) { opening.reveal() }
            guard await Beat.rest(Theme.openingFade) else { return }
            opening.finish()
            showWindow()
        }
    }

    /// 點一下封面：馬上跳到最後。這一頁還在滑進來就先收封面，視窗等 pageShown 升
    private func skipOpening() {
        guard opening.stage != .done else { return }
        openingTask?.cancel()
        withAnimation(.easeOut(duration: Theme.openingSkip)) { opening.finish() }
        showWindow()
    }

    /// 還在這一頁，視窗卻被系統收掉：再升起來，不然這一頁就沒東西可看
    private func reopen() {
        // 重升的視窗從頭來，裡面沒有推入的頁
        pushed = false
        if pageOn { windowUp = true }
    }

    /// 上半部：這次掃的照片。範例、舊報告沒有照片時放線描臉，標註畫法一樣（多米 12/09）
    @ViewBuilder private func top(_ stage: Stage) -> some View {
        // 鎖住的區不亮，運勢鎖著也不標運勢看的位置
        let mode: AnnotatedPhoto.Mode = tab == .face && !report.locks(section) ? section.mode : .overview
        let palaces = report.locks(.palaces) ? [] : report.fortunes
        if model.isSample {
            AnnotatedPhoto(
                photo: nil, mode: mode, palaces: palaces, fill: stage.fill,
                note: "範例：古書插圖風的示意臉，真的報告放你的照片")
        } else if let photo = model.photo {
            AnnotatedPhoto(photo: photo, mode: mode, palaces: palaces, fill: stage.fill)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [Theme.canvas.opacity(Theme.scrimOpacity), Theme.canvas.opacity(0)], startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: stage.fill.top)
                    .allowsHitTesting(false)
                }
        } else {
            // 沒照片的說明句 AnnotatedPhoto 自己會放
            AnnotatedPhoto(photo: nil, mode: mode, palaces: palaces, fill: stage.fill)
        }
    }

    /// 照片鋪滿整個螢幕，臉放在視窗上面那一段。視窗半高是「螢幕扣掉狀態列和底部之後的一半，再加底部」，照這個估視窗的上緣
    private struct Stage {
        let fill: AnnotatedPhoto.Fill

        init(size: CGSize, top: CGFloat, bottom: CGFloat) {
            let full = size.height + top + bottom
            let statusBar = max(0, top - Theme.touch)
            let windowTop = full - (max(0, full - statusBar - bottom) * Theme.windowFraction + bottom)
            fill = AnnotatedPhoto.Fill(
                size: CGSize(width: size.width, height: max(1, full)), top: top, bottom: full - windowTop + Theme.group,
                cover: windowTop + Theme.windowOverlap)
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}

/// 視窗底色。深色時視窗和後面都是黑的，沿著視窗邊描一圈淡線，才看得出視窗在哪（模擬器 2026-11-26）
private struct WindowBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Theme.canvas
            .overlay {
                if scheme == .dark {
                    RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
                        .ignoresSafeArea()
                }
            }
    }
}
