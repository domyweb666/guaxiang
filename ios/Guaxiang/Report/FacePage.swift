import SwiftUI

/// 「面相」那一頁封面下面的分區：一排分段鈕，運勢、五官、三段一次看一區，點了照片跟著亮那一區。
/// 改版 2026-12-11：總覽和面相合成一頁，這裡不再自己捲動，放在 ReportWindow 的 reading 裡
/// （QC-0009；多米 2026-11-26 選設計 A，參考他截圖的「腿｜推｜拉」）。
/// 先講好處，再講你的長相；怎麼看的、怎麼算的不寫。原文在小圓鈕，一張卡只有一顆。
/// 改版 2026-12-09：分段鈕下面不再放大標（導覽列、分段鈕、大標重複三層）；好處改墨色宋體，朱只留給古書。
/// 改版 2026-12-12：拿掉每一區開頭「這一區看什麼、這次量了幾樣」和卡片最下面「所以…算一份」那種解釋句；
/// 多了「流年」一區：今年和接下來十年走到臉上哪裡（多米：要有流年未來等等命運）。
struct FacePage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var shop = Purchases.shared
    @State private var showPaywall = false
    let report: Report
    /// 現在看哪一區，照片跟著亮
    @Binding var section: ReportSection
    /// 流年要幾歲。生日在「設定」分頁改，回到這一頁時重讀
    @State private var profile = Profile()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.group) {
            PurchaseNotice()
            Picker("面相分區", selection: $section) {
                ForEach(ReportSection.onFacePage, id: \.self) { segment($0).tag($0) }
            }
            .pickerStyle(.segmented)
            // 系統的分段鈕換不掉單一格的圖，買完要整條重建，鎖才會拿掉
            .id(report.hasLocks)
            if report.locks(section) {
                LockedSection(section: section, report: report) { showPaywall = true }
            } else {
                switch section {
                case .officials: officials
                case .santing: santing
                case .liunian: liunian
                default: fortunes
                }
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        // 成就「翻遍」：自己的報告三區都看過
        .onChange(of: section, initial: true) { _, s in
            if !model.isSample, !report.locks(s) { Achievements.mark(AchievementCatalog.Counter.sections, s.rawValue) }
            if s == .liunian { reloadProfile() }
        }
        .onAppear(perform: reloadProfile)
    }

    /// 分段鈕的一格。鎖著的在名稱旁邊加一把小鎖
    @ViewBuilder private func segment(_ s: ReportSection) -> some View {
        if report.locks(s) {
            Image(uiImage: LockedSegment.image(s.title)).accessibilityLabel("\(s.title)，在完整版裡")
        } else {
            Text(s.title)
        }
    }

    /// 一句話後面跟著古書原文的小圓鈕
    private func withNote(_ text: some View, subject: String, note: @escaping () -> BookNote?) -> some View {
        HStack(alignment: .top, spacing: Theme.tight) {
            text
            InfoButton(subject: subject, note: note)
            Spacer(minLength: 0)
        }
    }

    private func reloadProfile() {
        profile = Storage.shared.load(Profile.self, from: .profile) ?? Profile()
    }

    /// 好處：墨色宋體（結論）。朱只留給古書那一段和印章
    private func good(_ text: String) -> some View {
        Text(text)
            .font(Theme.conclusion)
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func shaky(_ unstable: Bool) -> some View {
        if unstable { Note("這一項不太穩，只當參考", warn: true) }
    }

    // MARK: 運勢

    private var fortunes: some View {
        Group {
            Card {
                ForEach(Array(report.fortunes.enumerated()), id: \.element.id) { i, x in
                    CardBlock(divider: i > 0) {
                        HStack(spacing: Theme.tight) {
                            Text(x.palace.topic).font(.headline)
                            InfoButton(subject: x.palace.topic) { report.note(palace: x) }
                            Spacer(minLength: 0)
                        }
                        if x.status == .pass, let say = x.palace.say { good(say.good) }
                        Text(x.front).fixedSize(horizontal: false, vertical: true)
                        shaky(x.unstable)
                    }
                }
            }
        }
    }

    // MARK: 五官

    private var officials: some View {
        Group {
            // 五官原文的小圓鈕跟在好處後面；沒有好處就跟在古書那句後面，不弄丟
            VStack(alignment: .leading, spacing: Theme.tight) {
                if let names = report.goodOfficials {
                    withNote(good(report.rules.wuxing.guanGood), subject: ReportSection.officials.title) {
                        report.officialsNote
                    }
                    Text("你的\(names)，長成古書寫的樣子。").fixedSize(horizontal: false, vertical: true)
                } else {
                    withNote(
                        Text(report.rules.wuxing.guan).fixedSize(horizontal: false, vertical: true),
                        subject: ReportSection.officials.title
                    ) { report.officialsNote }
                }
            }
            .padding(.horizontal, Theme.tight)
            // 圖例放一次，在第一張卡上面
            if hasRuler { RulerLegend().padding(.horizontal, Theme.tight) }
            ForEach(report.shownOfficials) { x in officialCard(x) }
        }
    }

    /// 這一區有沒有任何一條畫了尺
    private var hasRuler: Bool {
        report.shownOfficials.contains { official in
            official.rows.contains { row in report.ruler(row.condition) != nil }
        }
    }

    private func officialCard(_ x: OfficialResult) -> some View {
        Card(dashed: x.status == .unjudged) {
            CardBlock(divider: false) {
                HStack(spacing: Theme.item) {
                    if let color = markColor(x.official.id) {
                        // 跟照片上那一圈同一個顏色
                        Circle().fill(color).frame(width: Theme.markDot, height: Theme.markDot).accessibilityHidden(true)
                    }
                    Text(x.official.plain).font(.title3.weight(.semibold))
                    InfoButton(subject: x.official.plain) { report.note(official: x) }
                    Spacer(minLength: 0)
                    VerdictTag(status: x.status)
                }
                if x.status == .unjudged, let why = x.why { Note(why) }
                // 古書說這一官管什麼
                if let means = x.official.means { Text(means).fixedSize(horizontal: false, vertical: true) }
                ForEach(Array(x.rows.enumerated()), id: \.offset) { _, row in rowLine(row) }
            }
        }
    }

    private func rowLine(_ row: ConditionRow) -> some View {
        // 這次量得到的條件都畫尺。勾了「動過」而沒看的那一條，尺照畫、不放「你」的點（RulerView 看 status）；
        // 量不到的沒有數字，Ruler 是 nil，不畫
        let ruler = report.ruler(row.condition)
        return VStack(alignment: .leading, spacing: Theme.tight / 2) {
            Text(row.front).fixedSize(horizontal: false, vertical: true)
            if let ruler { RulerView(ruler: ruler, status: row.status) }
            shaky(row.result.unstable)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 兩條尺要分得開，上一條的「窄、寬」才不會看成下一條的
        .padding(.top, Theme.tight)
    }

    /// 這一官在照片上是什麼顏色。沒有照片就不放色點
    private func markColor(_ id: String) -> Color? {
        guard !model.isSample, model.photo != nil else { return nil }
        switch id {
        case "guan-brow": return Theme.markBrow
        case "guan-eye": return Theme.markEye
        case "guan-nose": return Theme.markNose
        case "guan-mouth": return Theme.markMouth
        default: return nil
        }
    }

    // MARK: 三段

    private var santing: some View {
        Group {
            Card {
                CardBlock(divider: false) {
                    if let head = report.santingGood {
                        withNote(good(head), subject: ReportSection.santing.title) { report.santingNote }
                        Text(report.santingFront).fixedSize(horizontal: false, vertical: true)
                    } else {
                        withNote(
                            Text(report.santingFront).fixedSize(horizontal: false, vertical: true),
                            subject: ReportSection.santing.title
                        ) { report.santingNote }
                    }
                }
                if let segments = report.segments, report.santingRule != nil {
                    CardBlock { ForEach(segments) { s in segmentLine(s, longest: s.k == report.longestSegment?.k) } }
                }
            }
        }
    }

    /// 三段各自的長短是你的長相，不是古書寫的樣子：最長那段用墨色，其他用淡灰，不用朱
    private func segmentLine(_ s: SantingSegment, longest: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.tight) {
            Text("\(s.k)・\(s.lifeWord)").font(.subheadline.weight(longest ? .semibold : .regular))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fill)
                    Capsule().fill(longest ? Theme.ink : Theme.tertiary)
                        .frame(width: geo.size.width * CGFloat(min(1, s.v / 1.4)))
                }
            }
            .frame(height: Theme.barHeight)
            .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.tight / 2)
    }

    // MARK: 流年

    /// 範例報告用固定的年紀排；自己的報告看「設定」裡填的生日
    private var liunianAge: Int? { model.isSample ? LiunianPlan.sampleAge : profile.currentAge() }

    @ViewBuilder private var liunian: some View {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        if let stops = LiunianPlan.stops(report: report, age: liunianAge, year: year), let now = stops.first {
            Card {
                CardBlock(divider: false) {
                    Text("今年・\(now.ageText)").font(.subheadline).foregroundStyle(Theme.secondary)
                    good(now.place)
                    Text(now.line).fixedSize(horizontal: false, vertical: true)
                }
            }
            SectionTitle("接下來十年")
            Card {
                ForEach(Array(stops.dropFirst().enumerated()), id: \.element.id) { i, s in
                    CardBlock(divider: i > 0) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
                            Text(s.yearText).font(.headline).monospacedDigit()
                            Text(s.ageText).font(.footnote).foregroundStyle(Theme.secondary)
                            Spacer(minLength: 0)
                        }
                        Text(s.place).font(.subheadline.weight(.semibold))
                        Text(s.line).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Note("古書看流年還要看氣色，這裡只看形狀。")
            if model.isSample { Note("範例用 \(LiunianPlan.sampleAge) 歲來排。") }
        } else {
            Card {
                CardBlock(divider: false) {
                    Text("填了生日，就能看今年和接下來十年走到臉上哪裡。").fixedSize(horizontal: false, vertical: true)
                    Note("在下面的「設定」分頁填。生日只留在這支手機。")
                }
            }
        }
    }
}
