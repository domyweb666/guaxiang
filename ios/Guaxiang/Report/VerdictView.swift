import SwiftUI

/// 「跟古書寫的相符、不同、在交界上、這次沒看」在畫面上長什麼樣，全部集中在這個檔。
/// 要換樣式（形狀、顏色、排法）只改這裡，其他畫面只呼叫，不自己畫。
/// 多米 2026-11-25 選 B 刻度尺：看得到的畫尺，一段是古書寫的樣子，圓點是你的位置。
/// 不用對錯的符號和顏色，旁邊一定有字，旁白唸字。沒有尺的（沒看、量不到）才用小標籤。

/// 小圓點：相符＝實心、不同＝空心圈、在交界上＝左半邊實心、沒看＝虛線圈
struct VerdictDot: View {
    let status: Status
    @ScaledMetric(relativeTo: .footnote) var side: CGFloat = Theme.markDot

    var body: some View {
        shape
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var shape: some View {
        switch status {
        case .pass:
            Circle().fill(Theme.accent)
        case .fail:
            Circle().strokeBorder(Theme.accent, lineWidth: Theme.markWidth)
        case .edge:
            Circle().strokeBorder(Theme.accent, lineWidth: Theme.markWidth)
                .background(Circle().trim(from: 0.25, to: 0.75).fill(Theme.accent))
        case .unjudged:
            Circle().strokeBorder(Theme.secondary, style: StrokeStyle(lineWidth: Theme.hairline, dash: Theme.verdictDash))
        }
    }
}

/// 卡片右上角的標籤
struct VerdictTag: View {
    let status: Status

    var body: some View {
        HStack(spacing: Theme.tight) {
            VerdictDot(status: status)
            Text(status.tagWord)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(status == .unjudged ? Theme.secondary : Color.primary)
        }
        .padding(.horizontal, Theme.item)
        .padding(.vertical, Theme.tight / 2)
        .background(Theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.tagRadius, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.tagWord)
    }
}

/// 刻度尺（改版 2026-12-09 多米拍板，設計稿「刻度尺放大版」）：
/// 分界線上方寫「古書」兩字（朱），古書寫的那一段是淡朱，分界線是朱色短豎線，「你」是墨色點。
/// 每一條對上沒有，句子裡已經講了（11/28 文案），尺旁邊不再寫相符、不同。
/// 這一條沒看、但這次量得到的（例如勾了紋眉，兩眉中間那條），尺照畫、不放「你」的點（學 Oura 資料不夠時的樣子）。
struct RulerView: View {
    let ruler: Ruler
    let status: Status

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.tight / 2) {
            // 「古書」在尺的上面、兩端的字在尺的下面，字放到最大也不會疊在一起
            TickLabel(edge: ruler.edge) {
                Text("古書")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
            }
            bar
            HStack(alignment: .firstTextBaseline) {
                endWord(ruler.left)
                Spacer(minLength: Theme.item)
                endWord(ruler.right).multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Theme.tight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("刻度尺，從\(ruler.left)到\(ruler.right)，古書寫的樣子在\(ruler.bandOnRight ? ruler.right : ruler.left)那一邊")
        .accessibilityValue(spoken)
    }

    /// 尺兩端的字
    private func endWord(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var spoken: String {
        switch status {
        case .pass: return "你的位置在古書寫的那一段裡面"
        case .fail: return "你的位置在古書寫的那一段外面"
        case .edge: return "你的位置介於中間"
        case .unjudged: return "這一條這次沒看，尺上沒有標你的位置"
        }
    }

    private var bar: some View {
        GeometryReader { geo in bar(width: geo.size.width) }
            .frame(height: Theme.rulerDot)
    }

    /// 「你」。在交界上的改空心墨色圈，裡面看得到分界線和交界那一小段。
    /// 實心的外面一圈用卡片底色：淺色是白圈；深色時墨是淺色，外圈是深色卡片底，壓在淡朱那一段上一樣分得開
    @ViewBuilder private var marker: some View {
        if status == .edge {
            Circle().strokeBorder(Theme.ink, lineWidth: Theme.rulerRing)
        } else {
            Circle()
                .fill(Theme.ink)
                .padding(Theme.rulerRing)
                .background(Circle().fill(Theme.card))
        }
    }

    private func bar(width: CGFloat) -> some View {
        let edge = Self.x(ruler.edge, in: width)
        let start = ruler.bandOnRight ? edge : 0
        let end = ruler.bandOnRight ? width : edge
        // 交界那一小段：先用底色蓋掉，再鋪一層淡的
        let low = Self.x(ruler.buffer.lowerBound, in: width)
        let high = Self.x(ruler.buffer.upperBound, in: width)
        return ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Theme.fill
                Theme.rulerBand.frame(width: max(0, end - start)).offset(x: start)
                Theme.rulerBuffer.frame(width: max(0, high - low)).offset(x: low)
            }
            .frame(height: Theme.rulerTrack)
            .clipShape(Capsule())
            Capsule()
                .fill(Theme.accent)
                .frame(width: Theme.markWidth, height: Theme.rulerTick)
                .offset(x: edge - Theme.markWidth / 2)
            // 這次沒看的不放點
            if status != .unjudged {
                marker
                    .frame(width: Theme.rulerDot, height: Theme.rulerDot)
                    .offset(x: Self.x(ruler.position, in: width) - Theme.rulerDot / 2)
            }
        }
        .frame(width: width, height: Theme.rulerDot, alignment: .leading)
    }

    /// 尺上 0～1 的位置換成點數。圓點的中心能走的範圍兩邊各縮半顆。
    /// 分界線、「古書」兩字、圓點都用這一個換算，圓點在哪一邊不會看錯
    static func x(_ t: Double, in width: CGFloat) -> CGFloat {
        Theme.rulerDot / 2 + CGFloat(t) * max(0, width - Theme.rulerDot)
    }
}

/// 「古書」兩字：左緣對齊分界線；分界線太靠右、字放大後放不下時往左挪，不超出尺
private struct TickLabel: Layout {
    /// 分界線在尺上的位置（0～1）
    let edge: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let size = label.sizeThatFits(.unspecified)
        let tick = RulerView.x(edge, in: bounds.width) - Theme.markWidth / 2
        let x = max(0, min(tick, bounds.width - size.width))
        label.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY), proposal: ProposedViewSize(size))
    }
}

/// 刻度尺的圖例：有尺的那一區最上面放一次。淡朱那一段＝古書寫的樣子，墨色點＝你
struct RulerLegend: View {
    @ScaledMetric(relativeTo: .footnote) private var swatch: CGFloat = RulerLegend.swatchWidth
    @ScaledMetric(relativeTo: .footnote) private var dot: CGFloat = Theme.markDot

    /// 圖例裡淡朱那一小段的長度（設計稿 28）。Theme 沒有對應的名字，先放這裡
    private static let swatchWidth: CGFloat = 28

    var body: some View {
        // 字放大、一排放不下時改成上下兩排
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.cardPad) { book; you }
            VStack(alignment: .leading, spacing: Theme.tight) { book; you }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("刻度尺怎麼看：尺上標「古書」的那一段是古書寫的樣子，圓點是你的位置")
    }

    private var book: some View {
        HStack(spacing: Theme.item) {
            Capsule().fill(Theme.rulerBand).frame(width: swatch, height: Theme.rulerTrack)
            Text("古書寫的樣子")
        }
    }

    private var you: some View {
        HStack(spacing: Theme.item) {
            Circle().fill(Theme.ink).frame(width: dot, height: dot)
            Text("你")
        }
    }
}

/// 標籤上的字：「在交界上」寫成白話
extension Status {
    var tagWord: String { self == .edge ? "介於中間" : word }
}
