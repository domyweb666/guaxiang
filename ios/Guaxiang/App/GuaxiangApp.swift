import SwiftUI
import VeggieKit

@main
struct GuaxiangApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 比對上次開的版本。要在任何成就、存檔之前，才分得出全新安裝和更新
        UpdateNoticeSetup.notice.recordLaunch()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Theme.accent)
                .foregroundStyle(Theme.ink)
                .onAppear {
                    Appearance.stored.apply()
                    AchievementBannerCenter.shared.start()
                    Purchases.shared.start()
                    #if DEBUG
                        Shots.run(model)
                    #endif
                }
                // 支援對話：打開 app 時問一次多米有沒有新回覆（還沒送過訊息就不連網）
                .task { await SupportChatSetup.refreshUnread() }
        }
        // 回到前景再問一次
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await SupportChatSetup.refreshUnread() }
                // 退款、家長同意、別台手機買的，回來時重問一次
                Task { await Purchases.shared.refresh() }
            }
        }
    }
}

/// 推入的每一頁。用系統的推入和返回，左緣滑回能用（附錄 E 第 2 項）
enum Route: Hashable {
    case consent, scan, hairline, report
}

/// 整個 app 的狀態：現在推到哪幾頁、手上的報告
@MainActor
final class AppModel: ObservableObject {
    @Published var path: [Route] = []
    /// 現在打開的報告（自己的或範例）
    @Published var report: Report?
    /// 現在打開的是範例報告：不存檔、不能問古書
    @Published var isSample = false
    /// 手機裡存的上一次報告，首頁拿來顯示摘要
    @Published var saved: Report?
    @Published var answers = Answers()
    /// 上一次報告的照片和標註。只存在這支手機
    @Published var photo: FacePhoto?
    /// 這次掃描收到的東西。只留在記憶體裡，關掉 app 就沒了
    @Published var capture: ScanCapture?
    /// 打開報告時先停在「面相」的這一區，用完就清掉
    var openAt: ReportSection?
    /// 這次打開的報告要不要播相書開卷。報告那一頁進來就清掉
    private(set) var opening = false
    /// 確認標註頁要用的東西，蓋印那半秒先在背景算好。沒有就到那一頁再算
    private(set) var readyMarks: MarkSetup?

    let rules: Rules?
    let storage: Storage
    private let openingLog = OpeningLog()

    var hasSaved: Bool { saved != nil }

    init(storage: Storage = .shared) {
        self.storage = storage
        rules = try? Rules.load()
        if let rules, let m = storage.load(Measurement.self, from: .measurement) {
            saved = Report(measurement: m, rules: rules)
            photo = storage.loadPhoto(when: m.when)
        }
    }

    /// 從首頁或報告按「開始掃描」「再掃一次」：回到最上層，推入掃描前
    func startOver() {
        capture = nil
        readyMarks = nil
        answers = Answers()
        path = [.consent]
    }

    func openCamera() {
        path.append(.scan)
    }

    func cancelScan() {
        if path.last == .scan { path.removeLast() }
    }

    func openSaved(at section: ReportSection? = nil) {
        guard let saved else { return }
        openAt = section
        // 平常是 false：掃完那一次就播過了。只有掃完、報告還沒出來 app 就被關掉的那一份，這裡才會補播
        opening = openingLog.isPending(saved.measurement.when)
        report = saved
        isSample = false
        path = [.report]
    }

    func openSample() {
        guard let rules else { return }
        openAt = nil
        opening = false
        report = Report.sample(rules)
        isSample = true
        path = [.report]
        Achievements.mark(AchievementCatalog.Counter.sample)
    }

    /// 報告那一頁進來了：開卷算播過，同一份不再播
    func reportShown() {
        opening = false
        if !isSample { openingLog.opened() }
    }

    /// 從報告回上一頁（旁白的返回手勢用）
    func closeReport() {
        if path.last == .report { path.removeLast() }
    }

    func scanFinished(_ result: ScanCapture, marks: MarkSetup? = nil) {
        // 已經離開掃描頁、或這次已經往下走過了：不再推頁
        guard path.last == .scan else { return }
        capture = result
        readyMarks = marks
        // 照片上找得到眉心和下巴才進確認標註頁（拉髮際線、拖點）；找不到就直接出報告（三段寫沒看）
        if result.best.image != nil, result.best.glabella != nil, result.best.chin != nil {
            path.append(.hairline)
        } else {
            finish(hairRatio: nil)
        }
    }

    /// 掃完、確認標註也看完（髮際線拉了或跳過、點調了或沒調）：套上調過的點、算特徵、取中位數、比對規則、存檔
    func finish(hairRatio: Double?, hairY: Double? = nil, edits: MarkEdits? = nil) {
        guard let rules, let capture else {
            path = []
            return
        }
        if hairRatio != nil { Achievements.mark(AchievementCatalog.Counter.hairline) }
        // 公尺制：眼高的下限給 0.1 公釐
        let F = ManualMarks.measure(capture.frames, edits: edits, hairRatio: hairRatio, eps: 0.0001, rules: rules)
        let adjusted = (edits?.adjusted ?? []).map(\.rawValue)
        let measurement = Measurement(
            when: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
            frames: capture.frames.count, light: Stats.median(capture.lights),
            hasHair: hairRatio != nil && F["santing_U"] != nil, answers: answers, F: F,
            rulesVersion: rules.version, gaps: capture.gaps, adjusted: adjusted.isEmpty ? nil : adjusted)
        show(measurement, photo: makePhoto(capture.best, measurement, hairY: hairY, edits: edits))
    }

    private func makePhoto(_ best: BestShot, _ measurement: Measurement, hairY: Double?, edits: MarkEdits?)
        -> FacePhoto?
    {
        guard let image = best.image else { return nil }
        var marks = best.marks
        // 照片上的標註畫在調過的位置
        if let edits { marks = marks.applying(edits) }
        marks.adjusted = measurement.adjusted
        marks.when = measurement.when
        marks.hairY = measurement.hasHair ? hairY : nil
        return FacePhoto(image: image, marks: marks)
    }

    func show(_ measurement: Measurement, photo newPhoto: FacePhoto?) {
        guard let rules else { return }
        storage.save(measurement, to: .measurement)
        if let newPhoto {
            storage.savePhotoLater(newPhoto)
        } else {
            storage.finishPhotoWrites()
            storage.removePhoto()
        }
        photo = newPhoto
        storage.remove(.chat)
        let r = Report(measurement: measurement, rules: rules)
        saved = r
        report = r
        isSample = false
        openingLog.scanned(measurement.when)
        opening = true
        // 「拿到新印章」等開卷播完再滑下來（ReportView 放行）
        AchievementBannerCenter.shared.hold()
        // 掃描那幾頁拿掉，返回直接回首頁
        path = [.report]
        Achievements.count(AchievementCatalog.Counter.scans)
        Achievements.day(AchievementCatalog.Counter.scanDays)
    }

    func eraseAll() {
        storage.eraseAll()
        Achievements.clearAll()
        saved = nil
        photo = nil
        capture = nil
        readyMarks = nil
        opening = false
        isSample = false
        guard path.contains(.report) else {
            report = nil
            path = []
            return
        }
        // 報告裡的設定頁也會清：先離開報告，那一頁滑出去的時候不能突然變空的
        path = []
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if self?.path.isEmpty == true { self?.report = nil }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack(path: $model.path) {
            Group {
                if model.rules == nil {
                    Page {
                        PageTitle(title: "瓜相", lead: "規則庫讀不到，請重新安裝 app。")
                    }
                } else {
                    HomeView()
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .consent: ConsentView()
                case .scan: ScanView()
                case .hairline: ConfirmMarksView()
                case .report:
                    if let report = model.report {
                        ReportView(report: report, openAt: model.openAt, opening: model.opening)
                    }
                }
            }
        }
    }
}

/// 主畫面（改版 12/09，畫板「改版・首頁」「改版・首頁 第一次」）。
/// 沒掃過：縮小的範例報告預覽＋一列三格承諾＋「開始掃描」。
/// 掃過：你的相書、問古書（今日一句拿掉，多米 2026-12-11），「再掃一次」照設計稿留在底部（要不要移進相書卡，多米還沒講）
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var shop = Purchases.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showAsk = false
    /// 點起手題打開問古書時帶進去的那一題
    @State private var askStarter: String?
    /// 起手問題照個人簡介挑（跟問古書同一份清單）
    @State private var profile = Profile()
    /// 標題旁的日期。過了半夜回到 app 會重算
    @State private var today = Date()
    /// 第一次首頁的報告預覽：範例報告算一次就好
    @State private var sample: Report?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.group) {
                if let saved = model.saved {
                    title(side: HomeView.dayText(today, now: today, weekday: true), inline: true)
                    bookCard(saved)
                    askCard(saved)
                    // 輔助字級時按鈕區太高，會把上面的卡擠到剩一小截：整區改放進捲動區最下面（模擬器 2026-11-26 最大字級）
                    if typeSize.isAccessibilitySize { rescan.padding(.top, Theme.group) }
                } else {
                    title(side: "掃一次臉，看古書怎麼說你。", inline: false)
                    if let sample { samplePreview(sample) }
                    promises
                    if typeSize.isAccessibilitySize {
                        Button("先看一份範例報告") { model.openSample() }.buttonStyle(.textOnly)
                        disclaimer
                    }
                }
            }
            .padding(.horizontal, Theme.screenMargin)
            .padding(.bottom, Theme.section)
        }
        .background(Theme.canvas.ignoresSafeArea())
        // 「有新版本」的卡片和更新後的「新功能」頁只掛在首頁：掃描、看報告時不打擾。
        // 寫在按鈕區前面，卡片才會停在「開始掃描」「再掃一次」上面，不蓋住它們
        .updateNotice(UpdateNoticeSetup.notice, style: UpdateNoticeSetup.style, bottomInset: Theme.group)
        // 按鈕區疊在捲動區下緣，捲到底最後一張卡會停在按鈕區上面，不會被蓋住（研究第二節問題 11、12）
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("設定")
            }
        }
        .onAppear(perform: refresh)
        // 過了半夜回到 app、改了生日（從設定回來）、再掃一次，都重挑
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .onChange(of: showSettings) { _, open in if !open { refresh() } }
        .onChange(of: model.saved?.measurement.when) { _, _ in refresh() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showAsk, onDismiss: { askStarter = nil }) {
            if let saved = model.saved { AskView(report: saved, initialQuestion: askStarter) }
        }
    }

    // MARK: 標題和底部

    /// 「瓜相」宋體。掃過的旁邊放今天日期；第一次放一句說明，排在下面
    @ViewBuilder private func title(side: String, inline: Bool) -> some View {
        let name = Text("瓜相").font(Theme.homeTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
        Group {
            if inline, !typeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                    name
                    Text(side).font(.subheadline).foregroundStyle(Theme.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: Theme.tight) {
                    name
                    Text(side)
                        .font(inline ? .subheadline : .body)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Theme.item)
        .padding(.bottom, Theme.tight)
        .padding(.horizontal, Theme.tight)
    }

    @ViewBuilder private var bottomBar: some View {
        if model.hasSaved {
            if !typeSize.isAccessibilitySize {
                BottomBar { rescan }.background(Theme.canvas.ignoresSafeArea(edges: .bottom))
            }
        } else {
            BottomBar {
                Button("開始掃描") { model.startOver() }.buttonStyle(.primary)
                // 輔助字級時只留主要按鈕，其他放進捲動區，免得把預覽卡擠掉
                if !typeSize.isAccessibilitySize {
                    Button("先看一份範例報告") { model.openSample() }.buttonStyle(.textOnly)
                    disclaimer.multilineTextAlignment(.center)
                }
            }
            .background(Theme.canvas.ignoresSafeArea(edges: .bottom))
        }
    }

    private var rescan: some View {
        VStack(spacing: Theme.item) {
            Button("再掃一次") { model.startOver() }.buttonStyle(.ghost)
            Note("再掃會換成新的報告，舊的問答會清掉。").multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var disclaimer: some View {
        Note(Disclaimer.text)
    }

    private func refresh() {
        today = Date()
        profile = model.storage.load(Profile.self, from: .profile) ?? Profile()
        if model.saved == nil {
            if sample == nil, let rules = model.rules {
                sample = Report.sample(rules)
            }
        }
    }

    /// 「11月28日 週六」。不是今年的加年份
    static func dayText(_ date: Date, now: Date = Date(), weekday: Bool) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.calendar = calendar
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        f.dateFormat = (sameYear ? "" : "y年") + "M月d日" + (weekday ? " EEE" : "")
        return f.string(from: date)
    }

    // MARK: 你的相書

    private func bookCard(_ r: Report) -> some View {
        Button { model.openSaved() } label: {
            VStack(alignment: .leading, spacing: Theme.group) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                    Text("你的相書").font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    Text(HomeView.dayText(r.measurement.when, now: today, weekday: false) + "掃的")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                shapeLine(r, withShape: true)
                let rows = Array(r.shownHighlights.prefix(3))
                if !rows.isEmpty {
                    Rectangle().fill(Theme.separator).frame(height: Theme.hairline)
                    highlightRows(rows)
                }
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.separator).frame(height: Theme.hairline)
                    Text("打開報告 ›")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: Theme.touch)
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Theme.cardPad)
            .padding(.top, Theme.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("打開報告")
    }

    /// 印章＋「木形人・臉偏長、偏瘦」＋結論（墨色宋體）。古書沒寫好處的形，結論那行就是長相，小字不再重複
    private func shapeLine(_ r: Report, withShape: Bool) -> some View {
        let type = r.wuxing.flatMap { r.rules.wuxing.types[$0.host] }
        let small = (withShape && type?.good != nil) ? "\(r.shapeName)・\(type?.plainShape ?? "")" : r.shapeName
        return HStack(spacing: Theme.group) {
            HomeSeal(text: r.wuxing?.host ?? "？")
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                Text(small).font(.footnote).foregroundStyle(Theme.secondary)
                Text(r.shapeGood).font(Theme.conclusion).foregroundStyle(Theme.ink)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    /// 三條「主題｜好處」。左欄寬度跟著最長的主題走，字放大也不會擠斷
    @ViewBuilder private func highlightRows(_ rows: [Highlight]) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.item) {
                ForEach(rows) { h in
                    VStack(alignment: .leading, spacing: Theme.tight / 2) {
                        Text(h.topic).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                        Text(h.good).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.group, verticalSpacing: Theme.item) {
                ForEach(rows) { h in
                    GridRow {
                        Text(h.topic).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                        Text(h.good)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: 問古書

    private func askCard(_ r: Report) -> some View {
        let questions = Array(AskSuggestions.list(report: r, profile: profile).prefix(2))
        return VStack(alignment: .leading, spacing: Theme.group) {
            Button { showAsk = true } label: {
                VStack(alignment: .leading, spacing: Theme.tight) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                        Image(systemName: "book.closed").foregroundStyle(Theme.accent).accessibilityHidden(true)
                        Text("問古書").font(.headline).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        if !typeSize.isAccessibilitySize, let note = Paywall.questionsNote {
                            Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                        }
                    }
                    if typeSize.isAccessibilitySize, let note = Paywall.questionsNote {
                        Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    Text("只根據你的報告回答")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityHint("打開問古書")
            if !questions.isEmpty {
                // 一排放得下就並排，放不下（字放大、題目長）就一題一行
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.item) {
                        ForEach(questions, id: \.self) { starter($0) }
                    }
                    VStack(alignment: .leading, spacing: Theme.item) {
                        ForEach(questions, id: \.self) { starter($0) }
                    }
                }
            }
        }
        .padding(Theme.cardPad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// 起手問題膠囊：點了打開問古書，題目先填進輸入框
    private func starter(_ question: String) -> some View {
        Button {
            askStarter = question
            showAsk = true
        } label: {
            Text(question)
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.group)
                .padding(.vertical, Theme.item)
                .frame(minHeight: Theme.touch)
                .background(Theme.canvas)
                .clipShape(RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
                }
                .contentShape(RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("打開問古書")
    }

    // MARK: 第一次：範例報告預覽

    /// 縮小的範例報告：印章和結論、線描臉拉線到兩張小卡（眉毛→兄弟朋友、鼻子→錢財）。
    /// 字全部從範例報告算出來（rules.json），對不上的那張就不放。點整張打開範例報告
    private func samplePreview(_ s: Report) -> some View {
        let notes = previewNotes(s)
        return Button { model.openSample() } label: {
            VStack(alignment: .leading, spacing: Theme.group) {
                HStack(alignment: .center, spacing: Theme.item) {
                    Text("你會拿到這樣一份報告").font(.caption).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 0)
                    Text("範例")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.bad)
                        .padding(.horizontal, Theme.item)
                        .padding(.vertical, Theme.tight / 2)
                        .background(Theme.badSoft)
                        .clipShape(Capsule())
                }
                shapeLine(s, withShape: false)
                if !notes.isEmpty {
                    Rectangle().fill(Theme.tocDivider).frame(height: Theme.hairline)
                    previewFace(notes)
                }
                Text("每一句都附古書原文").font(.caption).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Theme.screenMargin)
            .padding(.vertical, Theme.screenMargin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ruledCard()
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("打開範例報告")
    }

    private struct PreviewNote: Identifiable {
        let part: LineFace.Part
        let topic: String
        let good: String
        let quote: String?
        let source: String?
        var id: String { topic }
    }

    /// 範例報告裡對上的兄弟朋友和錢財。原文和書名只放第一張（照設計稿），沒對上的不放
    private func previewNotes(_ s: Report) -> [PreviewNote] {
        let wanted: [(id: String, part: LineFace.Part)] = [("xiongdi", .brow), ("caibo", .nose)]
        var out: [PreviewNote] = []
        for w in wanted {
            guard let x = s.fortunes.first(where: { $0.palace.id == w.id }), x.status == .pass,
                let say = x.palace.say
            else { continue }
            let first = out.isEmpty
            out.append(
                PreviewNote(
                    part: w.part, topic: x.palace.topic, good: say.good, quote: first ? x.palace.yuanwen : nil,
                    source: first && x.palace.yuanwen != nil ? x.palace.source : nil))
        }
        return out
    }

    @ViewBuilder private func previewFace(_ notes: [PreviewNote]) -> some View {
        let face = LineFace(callouts: notes.map { LineFace.Callout(part: $0.part, label: $0.topic) }, showZones: false)
            .frame(width: HomeStyle.previewFace.width, height: HomeStyle.previewFace.height)
            .accessibilityHidden(true)
        let cards = VStack(alignment: .leading, spacing: Theme.item) {
            ForEach(notes) { previewNote($0) }
        }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.group) {
                face.frame(maxWidth: .infinity)
                cards
            }
        } else {
            HStack(alignment: .top, spacing: Theme.item) {
                face
                cards
            }
        }
    }

    private func previewNote(_ n: PreviewNote) -> some View {
        VStack(alignment: .leading, spacing: Theme.tight / 2) {
            Text(n.topic).font(.caption).foregroundStyle(Theme.secondary)
            Text(n.good).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            if let quote = n.quote, !quote.isEmpty {
                Text("「\(quote)」")
                    .font(Theme.quoteSmall)
                    .foregroundStyle(Theme.secondary)
                    .padding(.top, Theme.tight / 2)
                if let source = n.source, !source.isEmpty { BookName(source) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.item)
        .padding(.vertical, Theme.item)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
        }
    }

    // MARK: 第一次：三個承諾

    private struct Promise: Hashable {
        let icon: String
        /// 照設計稿斷行；上下排時把換行拿掉
        let text: String
    }

    private static let promiseList = [
        Promise(icon: "lock", text: "照片不離開\n你的手機"),
        Promise(icon: "book.closed", text: "每一句都附\n古書出處"),
        Promise(icon: "minus.circle", text: "看不到的地方\n直接告訴你")
    ]

    /// 一列三格（圖示在上、字在下）；輔助字級改成上下三列
    @ViewBuilder private var promises: some View {
        if typeSize.isAccessibilitySize {
            Card {
                ForEach(HomeView.promiseList, id: \.self) { p in
                    VStack(spacing: 0) {
                        if p != HomeView.promiseList.first { RowDivider() }
                        HStack(spacing: Theme.group) {
                            Image(systemName: p.icon).foregroundStyle(Theme.accent).accessibilityHidden(true)
                            Text(p.text.replacingOccurrences(of: "\n", with: ""))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.cardPad)
                        .padding(.vertical, Theme.rowPadV)
                        .frame(minHeight: Theme.rowHeight)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: Theme.item) {
                ForEach(HomeView.promiseList, id: \.self) { p in
                    VStack(spacing: Theme.item) {
                        Image(systemName: p.icon).font(.title3).foregroundStyle(Theme.accent).accessibilityHidden(true)
                        Text(p.text)
                            .font(.footnote)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Theme.item)
                    .padding(.vertical, Theme.cardPad)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 首頁才用到的尺寸和字。Theme 還沒有對應的名字，先放這裡（回報給主對話，之後可以搬進 Theme）
private enum HomeStyle {
    /// 第一次首頁預覽裡的線描臉（設計稿 124×158）
    static let previewFace = CGSize(width: 124, height: 158)
    /// 首頁的陰刻印章 52，裡面一圈白線（設計稿：內縮 3、線寬 1.5、白 55%）
    static let seal: CGFloat = 52
    static let sealInset: CGFloat = 3
    static let sealLine: CGFloat = 1.5
    static let sealLineOpacity: Double = 0.55
}

/// 陰刻印章：朱底白字，裡面一圈細白線。大小固定，字不跟著系統字級放大，不然會撐出印章
private struct HomeSeal: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.dailyLine)
            .dynamicTypeSize(.large)
            .foregroundStyle(Theme.onAccent)
            .frame(width: HomeStyle.seal, height: HomeStyle.seal)
            .background(Theme.accent)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.tagRadius - HomeStyle.sealInset, style: .continuous)
                    .strokeBorder(Theme.onAccent.opacity(HomeStyle.sealLineOpacity), lineWidth: HomeStyle.sealLine)
                    .padding(HomeStyle.sealInset)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.tagRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 掃描前：兩項必勾（滿 18 歲而且掃自己、拿下眼鏡），兩項決定哪些部位不看。
/// 按鈕寫「繼續」，接著才跳系統的相機詢問（準則 3-31、12-19）
struct ConsentView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var shop = Purchases.shared
    @State private var adult = false
    @State private var noGlasses = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.group) {
                    PageTitle(title: "掃描前", lead: "上面兩項打勾才能開始。下面兩項決定哪些部位不看。", pushed: true)
                    // 範例報告那張線描臉（多米 2026-12-11：「畫得不錯，要放入掃描前」）：先看會量哪裡
                    Card {
                        CardBlock(divider: false) {
                            LineFace(callouts: LineFace.Callout.officials, showZones: true)
                                .frame(maxWidth: .infinity)
                                .frame(height: Theme.sketchHeight)
                            Note("等一下會量這些地方：臉的上中下三段，和眉毛、眼睛、鼻子、嘴巴。")
                        }
                    }
                    Card {
                        CardBlock(divider: false) {
                            CheckRow(title: "我已滿 18 歲，要掃的是我自己的臉", isOn: $adult)
                        }
                        CardBlock {
                            CheckRow(
                                title: "我已經拿下眼鏡",
                                detail: "鏡框會擋住眉尾和眼角，鏡片會讓眼睛看起來變大變小。隱形眼鏡可以戴。",
                                isOn: $noGlasses)
                        }
                    }
                    Note("有的話打開，那個部位就不看").padding(.top, Theme.section - Theme.group).padding(.horizontal, Theme.tight)
                    Card {
                        Toggle("紋眉、霧眉，或眉毛修過很多", isOn: $model.answers.browTattoo)
                            .padding(.horizontal, Theme.cardPad)
                            .frame(minHeight: Theme.rowHeight)
                        RowDivider()
                        Toggle("鼻子動過手術或打過填充", isOn: $model.answers.noseSurgery)
                            .padding(.horizontal, Theme.cardPad)
                            .frame(minHeight: Theme.rowHeight)
                    }
                    .tint(Theme.accent)
                    if Paywall.locksFull { cost }
                    Note("白天面向窗戶最好，不要背光。不用笑，自然放鬆。").padding(.horizontal, Theme.tight)
                }
                .padding(.horizontal, Theme.screenMargin)
                .padding(.bottom, Theme.section)
            }
            BottomBar {
                Button("繼續") {
                    model.answers.noGlasses = noGlasses
                    model.openCamera()
                }
                .buttonStyle(.primary)
                .disabled(!(adult && noGlasses))
                Note("接著手機會問你能不能用相機。畫面只在手機上處理。").multilineTextAlignment(.center)
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { shop.loadPrice() }
    }

    /// 掃描前就講哪些免費、哪些要錢。價格還沒讀到就寫「要付費」
    private var cost: some View {
        Card {
            CardBlock(divider: false) {
                costLine("掃臉、看臉形和五官", "免費").font(.body.weight(.semibold))
                costLine("運勢、三段、流年、其他古書說法", shop.price ?? "要付費")
                // 問古書開通了才講，沒開通不拿來賣
                if AskClient.isReady {
                    Note("買了可以自己打字問古書 \(Paywall.includedQuestions) 題，用完要另外買。")
                }
                Note("看完免費的再決定，一次付清。")
            }
        }
    }

    private func costLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
            Text(name).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.item)
            Text(value).fontWeight(.semibold).fixedSize()
        }
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .combine)
    }
}
