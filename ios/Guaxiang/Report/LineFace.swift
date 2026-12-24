import SwiftUI
import UIKit

/// 古書相法插圖風的墨線臉：三段朱色虛線＋上段、中段、下段小字（多米 12/09 定跟報告文字統一用「段」），部位一顆朱點拉細線到朱色膠囊標籤。
/// 用在範例報告、第一次首頁預覽、照片刪掉或舊資料沒照片時、以後的分享圖（多米 12/09）。
/// 部位在臉上的位置跟照片標註（AnnotatedPhoto）用同一張表：`Part(palace:)`。
/// 沒有固定長寬比，鋪滿給它的大小、臉放在正中間；放在捲動區裡沒給高度時用設計稿的大小。
struct LineFace: View {
    /// 臉上的部位。左右成對的（眉毛、眼睛…）兩邊都點，線從標籤那一側拉
    enum Part: Hashable, CaseIterable {
        case forehead, browCenter, brow, eye, nose, mouth, chin
        case noseRoot, temple, eyeTail, underEye
    }

    struct Callout: Hashable {
        let part: Part
        let label: String

        init(part: Part, label: String) {
            self.part = part
            self.label = label
        }
    }

    let callouts: [Callout]
    let showZones: Bool
    let highlight: Part?
    /// 相書開卷用：墨線、三段虛線各畫到幾成。平常都是 1，畫法跟沒有這兩個一樣
    let inkDrawn: CGFloat
    let zonesDrawn: CGFloat
    /// 標籤畫在 Canvas 裡，字的大小自己算好再給。跟著字級放大，到 Theme.markTextMax 為止，不然會蓋住臉
    @ScaledMetric(relativeTo: .caption) private var tagText: CGFloat = Theme.markText

    init(
        callouts: [Callout] = [], showZones: Bool = true, highlight: Part? = nil, inkDrawn: CGFloat = 1,
        zonesDrawn: CGFloat = 1
    ) {
        self.callouts = callouts
        self.showZones = showZones
        self.highlight = highlight
        self.inkDrawn = inkDrawn
        self.zonesDrawn = zonesDrawn
    }

    var body: some View {
        Canvas { context, size in
            draw(context, size)
        }
        .frame(idealWidth: Sketch.board.width, idealHeight: Sketch.board.height)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(spoken)
    }

    /// 「臉部示意圖，畫出臉的上段、中段、下段：眉毛是兄弟朋友，鼻頭是錢財」
    private var spoken: String {
        var out = "一張畫出來的臉"
        if showZones { out += "，畫出臉的上段、中段、下段" }
        let parts = callouts.map { c in
            c.label == c.part.officialName ? c.label : "\(c.part.spokenName)是\(c.label)"
        }
        if !parts.isEmpty { out += "：" + parts.joined(separator: "，") }
        return out
    }

    // MARK: 畫

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let style = FaceMarkup.Style.paper(textSize: min(tagText, Theme.markTextMax))
        let gap = Theme.item
        // 兩側要留多寬：標籤最寬那個，和三停右邊的小字
        let widest = callouts.map { FaceMarkup.capsuleSize(context, $0.label, style).width }.max() ?? 0
        let calloutSide = widest > 0 ? widest + gap : 0
        let zoneText = showZones ? FaceMarkup.zoneTextWidth(context, style) + Theme.tight : 0
        func side(_ scale: CGFloat) -> CGFloat {
            max(calloutSide, showZones ? Sketch.zoneOverhang * scale + zoneText : 0)
        }
        func fit(_ room: CGFloat) -> CGFloat {
            min((size.width - room * 2) / Sketch.face.width, size.height / Sketch.face.height)
        }
        let fitted = fit(side(fit(calloutSide)))
        // 窄到兩側放不下膠囊（首頁縮圖 124×158）：照 HomeFirstAfter 設計稿，臉靠左，
        // 只畫朱點，細線拉到右緣，旁邊的卡片當標籤
        let compact = !callouts.isEmpty && fitted < Sketch.minScale
        let scale: CGFloat
        let centerX: CGFloat
        if compact {
            scale = max(
                Sketch.tinyScale,
                min((size.width - Sketch.compactLead) / Sketch.face.width, size.height / Sketch.face.height))
            centerX = Theme.tight + Sketch.face.width * scale / 2
        } else {
            // 連三停的小字都放不下：臉照樣畫滿
            scale = fitted > 0 ? fitted : min(size.width / Sketch.face.width, size.height / Sketch.face.height)
            centerX = size.width / 2
        }
        let top = (size.height - Sketch.face.height * scale) / 2
        let p: (CGFloat, CGFloat) -> CGPoint = { x, y in
            CGPoint(x: centerX + (x - Sketch.face.midX) * scale, y: top + (y - Sketch.face.minY) * scale)
        }

        drawInk(context, p, scale: scale)

        let area = CGRect(origin: .zero, size: size)
        let zoneFrom = p(Sketch.face.minX - Sketch.zoneOverhang, 0).x
        let zoneTo = p(Sketch.face.maxX + Sketch.zoneOverhang, 0).x
        let lines: [CGFloat?] = Sketch.zones.map { p(0, $0).y }
        var avoid: [CGRect] = []
        if showZones {
            FaceMarkup.drawZones(
                context, lines: lines, from: zoneFrom, to: zoneTo, area: area, style: style, drawn: zonesDrawn)
            avoid = FaceMarkup.zoneLabels(context, lines: lines, to: zoneTo, area: area, style: style).map(\.box)
        }

        if compact {
            // 由上到下，線的終點在右緣平均排開（設計稿兩張卡：約四分之一、四分之三高）
            let order = callouts.sorted { $0.part.sketchY < $1.part.sketchY }
            for (k, c) in order.enumerated() {
                guard let s = c.part.sketchSpots.last else { continue }
                let end = CGPoint(x: size.width, y: size.height * (CGFloat(k) + 0.5) / CGFloat(order.count))
                FaceMarkup.line(context, from: p(s.x, s.y), to: end, style: style)
            }
            // 縮圖只點拉線的那一邊（設計稿一個部位一顆點）
            for c in order {
                guard let s = c.part.sketchSpots.last else { continue }
                FaceMarkup.dot(context, p(s.x, s.y), emphasized: c.part == highlight, style: style)
            }
            return
        }

        let face: ClosedRange<CGFloat> = (p(Sketch.face.minX, 0).x)...(p(Sketch.face.maxX, 0).x)
        let items = callouts.map { c in
            FaceMarkup.Item(spots: c.part.sketchSpots.map { p($0.x, $0.y) }, text: c.label, emphasized: c.part == highlight)
        }
        FaceMarkup.drawCallouts(context, items, face: face, area: area, avoid: avoid, style: style)
        // 要亮的部位沒有標籤：只畫點和外圈
        if let highlight, !callouts.contains(where: { $0.part == highlight }) {
            for s in highlight.sketchSpots { FaceMarkup.dot(context, p(s.x, s.y), emphasized: true, style: style) }
        }
    }

    /// 墨線：照設計稿的 SVG 一筆一筆畫。線寬不跟著臉等比縮，縮小時只細一點（首頁縮圖跟設計稿一樣約 1.4）
    private func drawInk(_ context: GraphicsContext, _ p: @escaping (CGFloat, CGFloat) -> CGPoint, scale: CGFloat) {
        let weight = min(1, Sketch.minWeight + (1 - Sketch.minWeight) * scale)
        func path(_ strokes: [[CGFloat]], closed: Bool = false) -> Path {
            var path = Path()
            for a in strokes where a.count >= 2 {
                path.move(to: p(a[0], a[1]))
                var i = 2
                while i + 5 < a.count {
                    path.addCurve(
                        to: p(a[i + 4], a[i + 5]), control1: p(a[i], a[i + 1]), control2: p(a[i + 2], a[i + 3]))
                    i += 6
                }
                if closed { path.closeSubpath() }
            }
            return path
        }
        func pen(_ width: CGFloat) -> StrokeStyle {
            StrokeStyle(lineWidth: width * weight, lineCap: .round, lineJoin: .round)
        }
        let ink = GraphicsContext.Shading.color(Theme.ink)
        let r = max(Sketch.pupil * scale, Sketch.pupilMin)
        func pupil(_ c: CGPoint, _ r: CGFloat) {
            let o = p(c.x, c.y)
            context.fill(Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2)), with: ink)
        }
        if inkDrawn < 1 {
            // 開卷：同樣的筆畫照寫字的順序一筆一筆來，畫到一半的那幾筆只畫前面一段。瞳孔跟著那一隻眼睛一起出來
            var eye = 0
            for (k, s) in Sketch.writing.enumerated() {
                let part = CGFloat(BookOpening.stroke(k, of: Sketch.writing.count, at: Double(inkDrawn)))
                if part > 0 {
                    let line = path([s.points], closed: s.closed).trimmedPath(from: 0, to: part)
                    let color = Theme.ink.opacity(s.opacity)
                    context.stroke(line, with: .color(color), style: pen(s.width))
                    if s.closed, eye < Sketch.pupils.count { pupil(Sketch.pupils[eye], r * part) }
                }
                if s.closed { eye += 1 }
            }
            return
        }
        context.stroke(path(Sketch.hair), with: .color(Theme.ink.opacity(Sketch.hairOpacity)), style: pen(Sketch.inkFine))
        context.stroke(path(Sketch.outline), with: ink, style: pen(Sketch.inkLine))
        context.stroke(path(Sketch.eyes, closed: true), with: ink, style: pen(Sketch.inkLine))
        context.stroke(path(Sketch.brows), with: ink, style: pen(Sketch.inkBrow))
        context.stroke(path(Sketch.nostrils), with: ink, style: pen(Sketch.inkSmall))
        for c in Sketch.pupils { pupil(c, r) }
    }
}

// MARK: 部位

extension LineFace.Part {
    /// 十二宮看臉上哪裡。照片標註和線描臉都用這一張表，位置照 rules.json 每一宮的 place。
    /// 福德宮、相貌宮看的是整張臉，沒有一個位置可以點，回傳 nil
    init?(palace id: String) {
        switch id {
        case "ming": self = .browCenter // 兩眉中間
        case "caibo": self = .nose // 鼻子（點在鼻頭）
        case "jie": self = .noseRoot // 鼻根
        case "xiongdi": self = .brow // 兩道眉毛
        case "tianzhai": self = .eye // 兩隻眼睛（點在上眼瞼上方，不壓瞳孔）
        case "nannv": self = .underEye // 眼睛下面
        case "qiqie": self = .eyeTail // 眼尾兩側
        case "guanlu": self = .forehead // 額頭正中間
        case "qianyi": self = .temple // 眉尾上方、額頭兩側
        case "nupu": self = .chin // 下巴
        default: return nil
        }
    }

    /// 旁白念的部位名稱
    var spokenName: String {
        switch self {
        case .forehead: return "額頭正中間"
        case .browCenter: return "兩眉中間"
        case .brow: return "眉毛"
        case .eye: return "眼睛"
        case .nose: return "鼻頭"
        case .mouth: return "嘴巴"
        case .chin: return "下巴"
        case .noseRoot: return "鼻子最上面"
        case .temple: return "額頭兩邊"
        case .eyeTail: return "眼尾"
        case .underEye: return "眼睛下面"
        }
    }

    /// 五官的名字（rules.json officials 的 plain）。標籤就是五官名字時，旁白不再念「眉毛是眉毛」
    fileprivate var officialName: String? {
        switch self {
        case .brow: return "眉毛"
        case .eye: return "眼睛"
        case .nose: return "鼻子"
        case .mouth: return "嘴巴"
        default: return nil
        }
    }

    /// 在設計稿畫板上的點（左右成對的由左到右）。跟 AnnotatedPhoto 在照片上找點的規則對得上：
    /// 眉毛取眉的中間、眼睛點在上眼瞼上方、眼睛下面是下眼瞼往下眼寬的 0.35、眼尾往外眼寬的 0.35、
    /// 額頭正中間是眉心和額頂的中點、下巴從下巴往鼻底走 0.2
    fileprivate var sketchSpots: [CGPoint] {
        switch self {
        case .forehead: return [CGPoint(x: 201, y: 138)]
        case .browCenter: return [CGPoint(x: 201, y: 172)]
        case .brow: return [CGPoint(x: 169, y: 166), CGPoint(x: 233, y: 166)]
        case .eye: return [CGPoint(x: 169, y: 182), CGPoint(x: 233, y: 182)]
        case .nose: return [CGPoint(x: 201, y: 236)]
        case .mouth: return [CGPoint(x: 201, y: 278)]
        case .chin: return [CGPoint(x: 201, y: 312)]
        case .noseRoot: return [CGPoint(x: 201, y: 192)]
        case .temple: return [CGPoint(x: 138, y: 142), CGPoint(x: 264, y: 142)]
        case .eyeTail: return [CGPoint(x: 137, y: 194), CGPoint(x: 265, y: 194)]
        case .underEye: return [CGPoint(x: 169, y: 211), CGPoint(x: 233, y: 211)]
        }
    }

    /// 由上到下排標籤用
    fileprivate var sketchY: CGFloat {
        let spots = sketchSpots
        return spots.map(\.y).reduce(0, +) / CGFloat(max(1, spots.count))
    }
}

extension LineFace.Callout {
    /// 五官四樣（耳朵掃不到，不標）
    static let officials: [LineFace.Callout] = [
        LineFace.Callout(part: .brow, label: "眉毛"), LineFace.Callout(part: .eye, label: "眼睛"),
        LineFace.Callout(part: .nose, label: "鼻子"), LineFace.Callout(part: .mouth, label: "嘴巴")
    ]

    /// 運勢裡這次有看、臉上有位置的幾件，標籤寫是哪一件事（錢財、兄弟朋友…）。沒看的不標
    static func palaces(_ results: [PalaceResult]) -> [LineFace.Callout] {
        results.compactMap { x in
            guard x.status != .unjudged, let part = LineFace.Part(palace: x.id) else { return nil }
            return LineFace.Callout(part: part, label: x.palace.topic)
        }
    }
}

// MARK: 線描臉和照片標註共用的畫法

/// 三段：朱色虛線＋上段、中段、下段小字，小字放在線的右端。
/// 部位：朱點拉細線到朱色膠囊（白字），膠囊放臉的左右兩側，由上到下一左一右輪流，不壓到五官。
/// 疊在照片上時，線和字底下墊一層白、膠囊加深色陰影，照片亮暗都看得清楚。
enum FaceMarkup {
    struct Style {
        /// 朱
        let accent: Color
        /// 膠囊上的字
        let onAccent: Color
        /// 朱點外面那一圈
        let dotEdge: Color
        /// 線和字底下墊的那一層。紙上不用
        let halo: Color?
        /// 膠囊底下的陰影。紙上不用
        let shadow: Color?
        let zoneWidth: CGFloat
        let textSize: CGFloat

        /// 線描臉：朱跟著深淺色走，膠囊上的字用壓在主色上的字色（深色模式是深字）
        static func paper(textSize: CGFloat) -> Style {
            Style(
                accent: Theme.accent, onAccent: Theme.onAccent, dotEdge: Theme.card, halo: nil, shadow: nil,
                zoneWidth: Markup.zoneLine, textSize: textSize)
        }

        /// 照片：淺色深色都一樣，固定的朱紅白字（5.9:1）
        static func photo(textSize: CGFloat) -> Style {
            Style(
                accent: Theme.markPalace, onAccent: .white, dotEdge: .white, halo: Markup.photoHalo,
                shadow: Theme.markShade, zoneWidth: Theme.markWidth, textSize: textSize)
        }
    }

    /// 一個標籤：點在哪（由左到右）、寫什麼、要不要更醒目
    struct Item {
        var spots: [CGPoint]
        var text: String
        var emphasized = false
    }

    struct ZoneLabel {
        let text: GraphicsContext.ResolvedText
        let box: CGRect
    }

    static let zoneNames = ["上段", "中段", "下段"]

    // MARK: 三停

    /// 小字放在兩條線中間、線的右端外面。lines 從上到下是髮際、眉心、鼻底、下巴，沒有的給 nil
    static func zoneLabels(
        _ context: GraphicsContext, lines: [CGFloat?], to maxX: CGFloat, area: CGRect, style: Style
    ) -> [ZoneLabel] {
        var out: [ZoneLabel] = []
        for (i, name) in zoneNames.enumerated() where i + 1 < lines.count {
            guard let top = lines[i], let bottom = lines[i + 1] else { continue }
            let text = context.resolve(Text(name).font(serif(style.textSize)).foregroundColor(style.accent))
            let s = text.measure(in: area.size)
            let x = max(area.minX, min(maxX + Theme.tight, area.maxX - s.width))
            out.append(
                ZoneLabel(text: text, box: CGRect(x: x, y: (top + bottom) / 2 - s.height / 2, width: s.width, height: s.height)))
        }
        return out
    }

    static func zoneTextWidth(_ context: GraphicsContext, _ style: Style) -> CGFloat {
        zoneNames.map {
            context.resolve(Text($0).font(serif(style.textSize))).measure(in: CGSize(width: 1000, height: 1000)).width
        }.max() ?? 0
    }

    /// drawn 是虛線從左往右拉到幾成，小字跟著變深；平常是 1
    static func drawZones(
        _ context: GraphicsContext, lines: [CGFloat?], from minX: CGFloat, to maxX: CGFloat, area: CGRect, style: Style,
        drawn: CGFloat = 1
    ) {
        guard drawn > 0 else { return }
        var context = context
        let end = drawn >= 1 ? maxX : minX + (maxX - minX) * drawn
        for y in lines.compactMap({ $0 }) {
            var path = Path()
            path.move(to: CGPoint(x: minX, y: y))
            path.addLine(to: CGPoint(x: end, y: y))
            if let halo = style.halo {
                context.stroke(
                    path, with: .color(halo),
                    style: StrokeStyle(lineWidth: style.zoneWidth + Markup.halo * 2, lineCap: .round, dash: Markup.zoneDash))
            }
            context.stroke(
                path, with: .color(style.accent.opacity(Markup.zoneOpacity)),
                style: StrokeStyle(lineWidth: style.zoneWidth, dash: Markup.zoneDash))
        }
        if drawn < 1 { context.opacity = Double(drawn) }
        for label in zoneLabels(context, lines: lines, to: maxX, area: area, style: style) {
            let center = CGPoint(x: label.box.midX, y: label.box.midY)
            if let halo = style.halo {
                var glow = context
                glow.addFilter(.shadow(color: halo, radius: Markup.halo))
                // 疊兩次，白邊才夠厚
                glow.draw(label.text, at: center, anchor: .center)
                glow.draw(label.text, at: center, anchor: .center)
            }
            context.draw(label.text, at: center, anchor: .center)
        }
    }

    /// 宋體粗體、固定大小（上限已經在 textSize 算好）。理由同 Theme.serifBold：找不到粗體就用一般宋體，不加 weight
    private static func serif(_ size: CGFloat) -> Font {
        let bold = "STSongti-TC-Bold"
        if UIFont(name: bold, size: size) != nil { return Font.custom(bold, fixedSize: size) }
        return Font.custom("Songti TC", fixedSize: size)
    }

    // MARK: 部位

    static func capsuleSize(_ context: GraphicsContext, _ text: String, _ style: Style) -> CGSize {
        size(of: resolve(context, text, style))
    }

    private static func resolve(_ context: GraphicsContext, _ text: String, _ style: Style) -> GraphicsContext.ResolvedText {
        // 固定大小的字型不會再跟著字級放大，上限在 textSize 就算好了
        context.resolve(
            Text(text).font(.system(size: style.textSize, weight: .semibold)).foregroundColor(style.onAccent))
    }

    private static func size(of text: GraphicsContext.ResolvedText) -> CGSize {
        let s = text.measure(in: CGSize(width: 1000, height: 1000))
        return CGSize(width: s.width + Theme.item * 2, height: s.height + Theme.tight)
    }

    /// 先拉線，再畫膠囊，點最後畫：標籤再怎麼擠都蓋不到點
    static func drawCallouts(
        _ context: GraphicsContext, _ items: [Item], face: ClosedRange<CGFloat>, area: CGRect, avoid: [CGRect],
        style: Style
    ) {
        let placed = layout(context, items, face: face, area: area, avoid: avoid, style: style)
        for p in placed { leader(context, from: p.anchor, to: p.box, style: style) }
        for p in placed { capsule(context, p.text, in: p.box, emphasized: p.item.emphasized, style: style) }
        for p in placed {
            for s in p.item.spots { dot(context, s, emphasized: p.item.emphasized, style: style) }
        }
    }

    private struct Placed {
        let item: Item
        let text: GraphicsContext.ResolvedText
        let anchor: CGPoint
        let left: Bool
        var box: CGRect
    }

    /// 由上到下一左一右輪流。同一側擠在一起就往下推，推出下緣再從最下面往上推回來
    private static func layout(
        _ context: GraphicsContext, _ items: [Item], face: ClosedRange<CGFloat>, area: CGRect, avoid: [CGRect],
        style: Style
    ) -> [Placed] {
        let gap = Theme.item
        let order = items.indices.filter { !items[$0].spots.isEmpty }.sorted { middleY(items[$0]) < middleY(items[$1]) }
        var all: [Placed] = []
        for (k, i) in order.enumerated() {
            let item = items[i]
            let left = k % 2 == 0
            let text = resolve(context, item.text, style)
            let s = size(of: text)
            let anchor = (left ? item.spots.first : item.spots.last) ?? .zero
            let x = left ? max(area.minX, face.lowerBound - gap - s.width) : min(area.maxX - s.width, face.upperBound + gap)
            all.append(
                Placed(
                    item: item, text: text, anchor: anchor, left: left,
                    box: CGRect(x: x, y: anchor.y - s.height / 2, width: s.width, height: s.height)))
        }
        for side in [true, false] {
            let members = all.indices.filter { all[$0].left == side }
            var taken = avoid
            for i in members {
                var box = all[i].box
                var tries = 0
                while tries < 32, let hit = taken.first(where: { $0.insetBy(dx: 0, dy: -gap / 2).intersects(box) }) {
                    box.origin.y = hit.maxY + gap
                    tries += 1
                }
                all[i].box = box
                taken.append(box)
            }
            var limit = area.maxY
            for i in members.reversed() {
                if all[i].box.maxY > limit { all[i].box.origin.y = limit - all[i].box.height }
                all[i].box.origin.y = max(area.minY, all[i].box.origin.y)
                limit = all[i].box.minY - gap / 2
            }
        }
        return all
    }

    private static func middleY(_ item: Item) -> CGFloat {
        item.spots.map(\.y).reduce(0, +) / CGFloat(max(1, item.spots.count))
    }

    /// 細線從點拉到膠囊靠臉那一端的中間
    private static func leader(_ context: GraphicsContext, from p: CGPoint, to box: CGRect, style: Style) {
        let end: CGPoint
        if p.x > box.maxX {
            end = CGPoint(x: box.maxX, y: box.midY)
        } else if p.x < box.minX {
            end = CGPoint(x: box.minX, y: box.midY)
        } else {
            end = CGPoint(x: p.x, y: min(max(p.y, box.minY), box.maxY))
        }
        guard hypot(end.x - p.x, end.y - p.y) > Theme.markDot else { return }
        line(context, from: p, to: end, style: style)
    }

    /// 朱色細線。照片上底下先墊一層白
    static func line(_ context: GraphicsContext, from p: CGPoint, to end: CGPoint, style: Style) {
        var path = Path()
        path.move(to: p)
        path.addLine(to: end)
        if let halo = style.halo {
            context.stroke(
                path, with: .color(halo), style: StrokeStyle(lineWidth: Markup.leader + Markup.halo * 2, lineCap: .round))
        }
        context.stroke(path, with: .color(style.accent), style: StrokeStyle(lineWidth: Markup.leader, lineCap: .round))
    }

    private static func capsule(
        _ context: GraphicsContext, _ text: GraphicsContext.ResolvedText, in box: CGRect, emphasized: Bool, style: Style
    ) {
        let shape = Path(roundedRect: box, cornerRadius: box.height / 2)
        if let shadow = style.shadow {
            var lifted = context
            lifted.addFilter(.shadow(color: shadow, radius: Theme.tight / 2, y: Theme.hairline))
            lifted.fill(shape, with: .color(style.accent))
        } else {
            context.fill(shape, with: .color(style.accent))
        }
        if emphasized {
            let ring = box.insetBy(dx: -Markup.ringGap, dy: -Markup.ringGap)
            context.stroke(
                Path(roundedRect: ring, cornerRadius: ring.height / 2), with: .color(style.accent), lineWidth: Markup.ring)
        }
        context.draw(text, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    /// 一顆朱點，外面一圈白（紙上是卡片色）。醒目的再多一圈朱色外圈
    static func dot(_ context: GraphicsContext, _ p: CGPoint, emphasized: Bool, style: Style) {
        dot(context, p, fill: style.accent, edge: style.dotEdge)
        guard emphasized else { return }
        let r = Theme.markDot / 2 + Markup.ringGap
        context.stroke(
            Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(style.accent),
            lineWidth: Markup.ring)
    }

    static func dot(_ context: GraphicsContext, _ p: CGPoint, fill: Color, edge: Color) {
        let r = Theme.markDot / 2
        let path = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(edge), lineWidth: Markup.dotEdge)
    }
}

// MARK: Theme 沒有的數字（照設計稿 Main.dc.html、HomeFirstAfter.dc.html 的 SVG）。之後要進 Theme 再搬

private enum Markup {
    /// 三停虛線：紙上 1.3，照片上用 Theme.markWidth
    static let zoneLine: CGFloat = 1.3
    static let zoneDash: [CGFloat] = [4, 4]
    static let zoneOpacity = 0.85
    /// 點拉到膠囊的細線
    static let leader: CGFloat = 1.4
    /// 朱點外面那圈白
    static let dotEdge: CGFloat = 1.5
    /// 醒目的外圈：離點或膠囊多遠、多粗
    static let ringGap: CGFloat = 3
    static let ring: CGFloat = 1.5
    /// 照片上線和字底下墊的白邊有多寬、多白
    static let halo: CGFloat = 1.5
    static let photoHalo = Color.white.opacity(0.7)
}

/// 設計稿畫板（402×360）上的臉。座標直接抄 SVG，改形狀時對照 Main.dc.html
private enum Sketch {
    /// 放在捲動區裡沒給大小時用
    static let board = CGSize(width: 402, height: 360)
    /// 臉（含耳朵、脖子）在畫板上的範圍
    static let face = CGRect(x: 100, y: 40, width: 202, height: 320)
    /// 三停四條線：髮際、眉心、鼻底、下巴
    static let zones: [CGFloat] = [104, 172, 242, 330]
    /// 三停的線比臉左右各長這麼多
    static let zoneOverhang: CGFloat = 22
    static let inkLine: CGFloat = 2
    static let inkFine: CGFloat = 1.4
    static let inkBrow: CGFloat = 3.4
    static let inkSmall: CGFloat = 1.5
    /// 縮到很小時線寬最多細到幾成
    static let minWeight: CGFloat = 0.55
    /// 兩側留給膠囊之後，臉比設計稿的一半還小，就改縮圖畫法（只畫點和拉到右緣的線）
    static let minScale: CGFloat = 0.5
    static let tinyScale: CGFloat = 0.05
    /// 縮圖畫法：臉右邊至少留這麼寬給拉到右緣的線
    static let compactLead: CGFloat = 36
    static let pupil: CGFloat = 3.3
    static let pupilMin: CGFloat = 1.4
    static let hairOpacity = 0.7

    // 每一筆：起點 x, y，接著每 6 個數是一段曲線（控制點 1、控制點 2、終點）

    static let outline: [[CGFloat]] = [
        // 頭頂、髮際
        [118, 150, 104, 90, 148, 46, 201, 46, 254, 46, 298, 90, 284, 150],
        [118, 150, 130, 118, 160, 104, 201, 104, 242, 104, 272, 118, 284, 150],
        // 臉頰到下巴
        [118, 150, 114, 220, 140, 300, 201, 330, 262, 300, 288, 220, 284, 150],
        // 耳朵
        [118, 176, 104, 172, 100, 204, 116, 214],
        [284, 176, 298, 172, 302, 204, 286, 214],
        // 鼻子
        [199, 198, 197, 216, 195, 230, 191, 238, 195, 246, 207, 246, 212, 240],
        // 嘴
        [180, 276, 190, 272, 198, 274, 201, 276, 204, 274, 212, 272, 222, 276],
        [180, 277, 192, 281, 210, 281, 222, 277],
        [186, 281, 194, 289, 208, 289, 216, 281],
        // 脖子
        [170, 322, 172, 336, 172, 348, 170, 360],
        [232, 322, 230, 336, 230, 348, 232, 360]
    ]

    static let hair: [[CGFloat]] = [
        [146, 68, 160, 82, 170, 94, 174, 104],
        [201, 48, 204, 66, 204, 84, 201, 102],
        [256, 68, 242, 82, 232, 94, 228, 104],
        [128, 94, 134, 106, 138, 116, 140, 124],
        [274, 94, 268, 106, 264, 116, 262, 124]
    ]

    static let brows: [[CGFloat]] = [
        [146, 174, 160, 164, 178, 164, 190, 170],
        [212, 170, 224, 164, 242, 164, 256, 174]
    ]

    static let eyes: [[CGFloat]] = [
        [150, 194, 160, 186, 178, 186, 188, 194, 178, 200, 160, 200, 150, 194],
        [214, 194, 224, 186, 242, 186, 252, 194, 242, 200, 224, 200, 214, 194]
    ]

    static let nostrils: [[CGFloat]] = [
        [187, 238, 185, 242, 188, 246, 192, 245],
        [215, 238, 217, 242, 214, 246, 210, 245]
    ]

    static let pupils = [CGPoint(x: 169, y: 193), CGPoint(x: 233, y: 193)]

    /// 開卷時一筆一筆畫的順序：頭和臉、髮絲、耳朵、眉、眼、鼻、嘴、脖子。筆畫就是上面那些，沒有另外一份
    struct Stroke {
        let points: [CGFloat]
        let width: CGFloat
        var opacity: Double = 1
        var closed = false
    }

    static let writing: [Stroke] = {
        var out: [Stroke] = []
        for s in outline[0..<3] { out.append(Stroke(points: s, width: inkLine)) }
        for s in hair { out.append(Stroke(points: s, width: inkFine, opacity: hairOpacity)) }
        for s in outline[3..<5] { out.append(Stroke(points: s, width: inkLine)) }
        for s in brows { out.append(Stroke(points: s, width: inkBrow)) }
        for s in eyes { out.append(Stroke(points: s, width: inkLine, closed: true)) }
        out.append(Stroke(points: outline[5], width: inkLine))
        for s in nostrils { out.append(Stroke(points: s, width: inkSmall)) }
        for s in outline[6...] { out.append(Stroke(points: s, width: inkLine)) }
        return out
    }()
}
