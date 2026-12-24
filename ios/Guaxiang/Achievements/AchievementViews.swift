import SwiftUI

/// 成就的字。名稱和條件在 AchievementCatalog；這裡是畫面上的其他字
enum AchievementText {
    static let title = "成就"
    static let unit = "個"
    static let secretName = "？？？"
    static let secretHow = "先不說。碰到了就知道。"
    static let newTag = "新"
    static let notYet = "還沒拿到"
    static let rowHint = "拿到的印章都在這裡"
    static let note = "做過的事會蓋一個章，留作紀念。不用每天來，也不算連續幾天。這些只存在這支手機裡。"

    static func score(_ got: Int, of total: Int) -> String { "\(got)／\(total) \(unit)" }

    static func name(_ a: Achievement, got: Bool) -> String { a.secret && !got ? secretName : a.name }

    static func how(_ a: Achievement, got: Bool) -> String { a.secret && !got ? secretHow : a.how }

    static func banner(_ list: [Achievement]) -> String {
        if list.count == 1, let one = list.first { return "拿到新印章：\(one.name)" }
        return "拿到 \(list.count) 個新印章"
    }

    static func got(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day()) + "拿到"
    }

    static func progress(_ a: Achievement, count: Int) -> String? {
        guard a.goal > 1, !a.secret else { return nil }
        return "\(min(count, a.goal))／\(a.goal)"
    }
}

/// 成就頁和畫面讀的那一份。收到 didChange 就重讀
@MainActor
final class AchievementModel: ObservableObject {
    @Published private(set) var unlocked: [String: Date] = [:]
    @Published private(set) var fresh: Set<String> = []
    @Published private(set) var counts: [String: Int] = [:]
    private var token: NSObjectProtocol?

    init() {
        reload()
        token = NotificationCenter.default.addObserver(
            forName: Achievements.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }

    func reload() {
        unlocked = Achievements.unlocked
        fresh = Achievements.fresh
        counts = Achievements.counts
    }

    var total: Int { Achievements.list.count }
    var gotCount: Int { Achievements.list.filter { unlocked[$0.id] != nil }.count }
}

/// 印章：拿到的是朱底白字，裡面一圈白細線（跟報告封面的印章同一個樣子）；
/// 還沒拿到的是淡灰框，外面一圈朱色細線畫到進度那裡。秘密的還沒拿到寫「？」
struct AchievementSeal: View {
    let achievement: Achievement
    let got: Bool
    var size: CGFloat = Theme.badge
    var progress: Double = 0

    var body: some View {
        let radius = size * Theme.badgeCornerRatio
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Text(achievement.secret && !got ? "？" : achievement.mark)
            .font(Theme.serifBold(size * Theme.badgeTextRatio, relativeTo: .title))
            .dynamicTypeSize(.large)
            .foregroundStyle(got ? Theme.onAccent : Theme.tertiary)
            .frame(width: size, height: size)
            .background(got ? Theme.accent : Theme.fill)
            .overlay {
                if got {
                    RoundedRectangle(cornerRadius: max(0, radius - Theme.badgeInset), style: .continuous)
                        .strokeBorder(Theme.onAccent.opacity(Theme.badgeLineOpacity), lineWidth: Theme.badgeRing)
                        .padding(Theme.badgeInset)
                } else {
                    shape.strokeBorder(Theme.separator, lineWidth: Theme.badgeRing)
                    if progress > 0 {
                        shape
                            .trim(from: 0, to: progress)
                            .stroke(Theme.accent, lineWidth: Theme.badgeProgress)
                            .padding(Theme.badgeProgress / 2)
                    }
                }
            }
            .clipShape(shape)
            .rotationEffect(.degrees(got ? Theme.badgeTilt : 0))
            .accessibilityHidden(true)
    }
}

/// 設定頁最上面那一列：小印章、「成就」、拿到幾枚、有新的時一顆小紅點
struct AchievementsRow: View {
    @StateObject private var model = AchievementModel()

    var body: some View {
        HStack(spacing: Theme.group) {
            AchievementSeal(achievement: latest, got: model.gotCount > 0, size: Theme.badgeSmall)
            VStack(alignment: .leading, spacing: Theme.tight / 2) {
                Text(AchievementText.title).font(.body).foregroundStyle(Theme.ink)
                Text(AchievementText.rowHint).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: Theme.item)
            if !model.fresh.isEmpty {
                Circle().fill(Theme.accent).frame(width: Theme.markDot, height: Theme.markDot)
                    .accessibilityHidden(true)
            }
            Text(AchievementText.score(model.gotCount, of: model.total))
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.item)
        .frame(minHeight: Theme.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(AchievementText.title)，\(AchievementText.score(model.gotCount, of: model.total))"
                + (model.fresh.isEmpty ? "" : "，有新的"))
    }

    /// 那一列的小印章：最近拿到的那一枚；一枚都沒有就放第一枚（灰的）
    private var latest: Achievement {
        let got = Achievements.list.filter { model.unlocked[$0.id] != nil }
        return got.max { (model.unlocked[$0.id] ?? .distantPast) < (model.unlocked[$1.id] ?? .distantPast) }
            ?? Achievements.list[0]
    }
}

/// 所有成就：拿到幾枚、分類格子。點一枚看詳細
struct AchievementsView: View {
    @StateObject private var model = AchievementModel()
    @State private var detail: Achievement?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Page {
            score.padding(.top, Theme.item)
            ForEach(AchievementCatalog.categories, id: \.self) { category in
                section(category)
            }
            Note(AchievementText.note)
                .padding(.top, Theme.section - Theme.group)
                .padding(.horizontal, Theme.tight)
        }
        .navigationTitle(AchievementText.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { a in
            AchievementDetailView(achievement: a, date: model.unlocked[a.id], count: model.counts[a.counter] ?? 0)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var score: some View {
        VStack(alignment: .leading, spacing: Theme.tight) {
            Text(AchievementText.score(model.gotCount, of: model.total))
                .font(Theme.homeTitle)
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, Theme.tight)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func section(_ category: String) -> some View {
        // 藏起來的也排進格子，寫「？？？」
        let items = Achievements.list.filter { $0.category == category }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.item) {
                Text(category)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, Theme.tight)
                    .accessibilityAddTraits(.isHeader)
                let columns = typeSize.isAccessibilitySize ? 2 : 3
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Theme.item, alignment: .top), count: columns),
                    spacing: Theme.item
                ) {
                    ForEach(items) { cell($0) }
                }
            }
            .padding(.top, Theme.section - Theme.group)
        }
    }

    private func cell(_ a: Achievement) -> some View {
        let date = model.unlocked[a.id]
        let fresh = model.fresh.contains(a.id)
        return Button {
            detail = a
            Achievements.markSeen([a.id])
        } label: {
            VStack(spacing: Theme.item) {
                AchievementSeal(
                    achievement: a, got: date != nil,
                    progress: AchievementRules.progress(a, counts: model.counts))
                Text(AchievementText.name(a, got: date != nil))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(date != nil ? Theme.ink : Theme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Theme.cardPad)
            .padding(.horizontal, Theme.item)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if fresh { NewTag().padding(Theme.item) }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(spoken(a, date: date))
        .accessibilityValue(fresh ? AchievementText.newTag : "")
    }

    private func spoken(_ a: Achievement, date: Date?) -> String {
        let name = AchievementText.name(a, got: date != nil)
        let how = AchievementText.how(a, got: date != nil)
        if let date { return "\(name)，\(AchievementText.got(date))。\(how)" }
        return "\(name)，\(AchievementText.notYet)。\(how)"
    }
}

/// 格子右上角的「新」
private struct NewTag: View {
    var body: some View {
        Text(AchievementText.newTag)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.tight + Theme.tight / 2)
            .padding(.vertical, Theme.tight / 2)
            .background(Theme.accent, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// 點一枚：大印章、名稱、怎麼拿到、哪天拿到或進度
struct AchievementDetailView: View {
    let achievement: Achievement
    let date: Date?
    let count: Int

    var body: some View {
        let got = date != nil
        VStack(spacing: Theme.group) {
            AchievementSeal(
                achievement: achievement, got: got, size: Theme.badgeLarge,
                progress: min(1, Double(count) / Double(achievement.goal)))
                .padding(.bottom, Theme.item)
            Text(AchievementText.name(achievement, got: got))
                .font(Theme.conclusion)
                .foregroundStyle(Theme.ink)
            Text(AchievementText.how(achievement, got: got))
                .font(.body)
                .foregroundStyle(Theme.ink)
            if let date {
                Text(achievement.memo).font(.subheadline).foregroundStyle(Theme.secondary)
                Note(AchievementText.got(date))
            } else if let progress = AchievementText.progress(achievement, count: count) {
                Note("\(AchievementText.notYet)・\(progress)")
            } else {
                Note(AchievementText.notYet)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.screenMargin)
        .padding(.top, Theme.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.canvas.ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }
}
