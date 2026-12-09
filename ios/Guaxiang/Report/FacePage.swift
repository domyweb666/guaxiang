import SwiftUI

/// 「面相」：標題下一排分段鈕，運勢、五官、三段一次看一區，點了照片跟著亮那一區
/// （QC-0009；多米 2026-11-26 選設計 A，參考他截圖的「腿｜推｜拉」）。
/// 先講好處，再講你的長相；怎麼看的、怎麼算的不寫。原文在小圓鈕，一張卡只有一顆。
/// 改版 2026-12-09：分段鈕下面不再放大標（導覽列、分段鈕、大標重複三層），
/// 每一區直接從「這一區看什麼、這次量了幾樣」那一句開始；好處改墨色宋體，朱只留給古書。
struct FacePage: View {
    @EnvironmentObject private var model: AppModel
    let report: Report
    /// 現在看哪一區，照片跟著亮
    @Binding var section: ReportSection

    var body: some View {
        VStack(spacing: 0) {
            Picker("面相分區", selection: $section) {
                ForEach(ReportSection.onFacePage, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.screenMargin)
            .padding(.vertical, Theme.item)
            Page {
                if model.isSample {
                    Note("範例報告：數字是假的，不是你的臉。", warn: true)
                        .padding(.horizontal, Theme.tight)
                        // 不要緊貼分段鈕
                        .padding(.top, Theme.item)
                }
                if section.locked {
                    LockedSection(section: section)
                } else {
                    switch section {
                    case .officials: officials
                    case .santing: santing
                    default: fortunes
                    }
                }
            }
            // 換區從最上面看起
            .id(section)
        }
        .background(Theme.canvas.ignoresSafeArea())
    }

    /// 每一區最上面那一句：這一區看什麼、這次量了幾樣。
    /// 這一區的古書原文那顆小圓鈕沒有別的地方放時（note 不是 nil），就跟在這一句後面
    private func intro(_ text: String, subject: String, note: (() -> BookNote?)?) -> some View {
        HStack(alignment: .top, spacing: Theme.tight) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                // 畫面上拿掉了大標（不重複三層），旁白照樣有這一區的標題可以跳（多米 12/09）
                .accessibilityLabel("\(subject)。\(text)")
                .accessibilityAddTraits(.isHeader)
            if let note { InfoButton(subject: subject, note: note) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.tight)
        // 不要緊貼分段鈕（範例報告那一行已經留了）
        .padding(.top, model.isSample ? 0 : Theme.item)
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
            intro(report.fortunesIntro, subject: ReportSection.palaces.title, note: { report.fortunesNote })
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
            // 有好處時，五官原文的小圓鈕跟在好處後面；沒有好處就跟在最上面那一句後面，不弄丟
            intro(report.officialsIntro, subject: ReportSection.officials.title, note: officialsNoteOnIntro)
            if let names = report.goodOfficials {
                VStack(alignment: .leading, spacing: Theme.tight) {
                    HStack(alignment: .top, spacing: Theme.tight) {
                        good(report.rules.wuxing.guanGood)
                        InfoButton(subject: ReportSection.officials.title) { report.officialsNote }
                        Spacer(minLength: 0)
                    }
                    Text("你的\(names)，長成古書寫的樣子。").fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.tight)
            }
            // 圖例放一次，在第一張卡上面
            if hasRuler { RulerLegend().padding(.horizontal, Theme.tight) }
            ForEach(report.shownOfficials) { x in officialCard(x) }
        }
    }

    /// 沒有好處那一行時，五官原文的小圓鈕放在最上面那一句後面
    private var officialsNoteOnIntro: (() -> BookNote?)? {
        guard report.goodOfficials == nil else { return nil }
        return { report.officialsNote }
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
                // 五官那句好處，這一官算不算
                if let verdict = x.verdictLine(report.rules.wuxing.guanGood) {
                    Text(verdict)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.tight)
                }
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
            intro(report.santingIntro, subject: ReportSection.santing.title, note: { report.santingNote })
            Card {
                CardBlock(divider: false) {
                    if let head = report.santingGood { good(head) }
                    Text(report.santingFront).fixedSize(horizontal: false, vertical: true)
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
}
