import SwiftUI
import UIKit

/// 這次掃的照片，疊上標註。跟自拍一樣左右相反（跟網頁版的標註圖相同）。
/// 標註跟線描臉（LineFace）同一套畫法：三停朱色虛線＋上停、中停、下停小字，部位朱點拉線到朱色膠囊（多米 12/09）。
/// 兩種用法：報告上半部滿版（給 fill），和標註圖那一頁的卡片（不給 fill）。
/// 沒有照片（舊資料沒留、照片刪掉、範例）時畫線描臉，標同樣的部位，下面一句說明。
struct AnnotatedPhoto: View {
    /// 現在要亮哪一區的標註
    enum Mode: Equatable {
        case overview, officials, santing, palaces
    }

    /// 滿版要多大、上下各有多少會被蓋住
    struct Fill: Equatable {
        var size: CGSize
        /// 返回鈕和瀏海那一段
        var top: CGFloat
        /// 從螢幕底往上，被視窗蓋住的那一段（含貼著視窗上緣留的一點空）
        var bottom: CGFloat
        /// 從最上面算起，照片本身至少要鋪到這裡。再往下照片不夠長，就淡成底色
        var cover: CGFloat
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let photo: FacePhoto?
    var mode: Mode
    var palaces: [PalaceResult]
    var fill: Fill?
    /// 沒有照片時線描臉下面那一句。nil 用 noPhotoNote
    var note: String?
    /// 標籤畫在 Canvas 裡，字的大小自己算好再給，不靠 Canvas 解析字型時看不看字級
    @ScaledMetric(relativeTo: .caption) var tagText: CGFloat = Theme.markText

    init(
        photo: FacePhoto?, mode: Mode = .overview, palaces: [PalaceResult] = [], fill: Fill? = nil,
        note: String? = nil
    ) {
        self.photo = photo
        self.mode = mode
        self.palaces = palaces
        self.fill = fill
        self.note = note
    }

    static let noPhotoNote = "這份報告沒有留照片，這張是示意臉。再掃一次，照片和標註會放在這裡。"

    var body: some View {
        if let photo {
            if let fill {
                layers(photo, Self.crop(photo, fill: fill))
                    .frame(width: fill.size.width, height: fill.size.height)
                    .clipped()
            } else {
                card(photo)
            }
        } else if let fill {
            sketch
                .padding(.horizontal, Theme.screenMargin)
                .padding(.top, fill.top)
                .padding(.bottom, fill.bottom)
                .frame(width: fill.size.width, height: fill.size.height)
        } else {
            sketch
                .padding(Theme.cardPad)
                .frame(maxWidth: .infinity)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
    }

    private func card(_ photo: FacePhoto) -> some View {
        let crop = Self.crop(photo)
        return VStack(alignment: .leading, spacing: 0) {
            layers(photo, crop)
                .aspectRatio(crop.width / max(1, crop.height), contentMode: .fit)
                .frame(maxWidth: .infinity)
            // 確認標註頁手動調過的點，照片上畫的是調過的位置
            if let adjusted = adjustedLine(photo) {
                Note(adjusted)
                    .padding(.horizontal, Theme.cardPad)
                    .padding(.vertical, Theme.rowPadV)
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// 照片一層、每一區的標註各一層，換區時只改透明度
    private func layers(_ photo: FacePhoto, _ crop: CGRect) -> some View {
        ZStack {
            PhotoLayer(image: photo.image, crop: crop)
            marks(.zones, photo, crop).opacity(zonesOn ? 1 : 0)
            marks(.officials, photo, crop).opacity(officialsOn ? 1 : 0)
            marks(.palaces, photo, crop).opacity(palacesOn ? 1 : 0)
        }
        .animation(reduceMotion ? nil : Theme.transition, value: mode)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(adjustedLine(photo).map { label(photo) + "。" + $0 } ?? label(photo))
    }

    private func marks(_ kind: MarkLayer.Kind, _ photo: FacePhoto, _ crop: CGRect) -> MarkLayer {
        MarkLayer(
            kind: kind, marks: photo.marks, image: photo.image.size, crop: crop,
            palaces: kind == .palaces ? palaces : [], textSize: min(tagText, Theme.markTextMax), top: fill?.top ?? 0,
            bottom: fill?.bottom ?? 0)
    }

    /// 沒有照片：線描臉標同樣的部位。換區時整張淡入淡出
    private var sketch: some View {
        VStack(spacing: Theme.item) {
            ZStack {
                LineFace(callouts: sketchCallouts, showZones: zonesOn)
                    .id(mode)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : Theme.transition, value: mode)
            Note(note ?? Self.noPhotoNote)
                .multilineTextAlignment(.center)
        }
    }

    private var sketchCallouts: [LineFace.Callout] {
        if palacesOn { return LineFace.Callout.palaces(palaces) }
        if officialsOn { return LineFace.Callout.officials }
        return []
    }

    // MARK: 哪一區亮哪幾層

    /// 運勢裡這次有看、臉上有位置的那幾件
    private var labeledPalaces: [PalaceResult] {
        palaces.filter { $0.status != .unjudged && LineFace.Part(palace: $0.id) != nil }
    }

    /// 總覽跟範例線描臉一樣標運勢；運勢鎖住、或一件都沒看，就標五官
    private var palacesInOverview: Bool {
        !ReportSection.palaces.locked && !labeledPalaces.isEmpty
    }

    private var zonesOn: Bool { mode == .overview || mode == .santing }
    private var officialsOn: Bool { mode == .officials || (mode == .overview && !palacesInOverview) }
    private var palacesOn: Bool { mode == .palaces || (mode == .overview && palacesInOverview) }

    private func label(_ photo: FacePhoto) -> String {
        let zones =
            photo.marks.hairY == nil
            ? "中停、下停（臉的中段、下段）的分界" : "上停、中停、下停（臉的上、中、下三段）的分界"
        let officials = LineFace.Callout.officials.map(\.label).joined(separator: "、")
        let topics = labeledPalaces.map(\.palace.topic).joined(separator: "、")
        switch mode {
        case .overview:
            if palacesInOverview { return "你的照片，標出\(zones)，和運勢看的位置：" + topics }
            return "你的照片，標出\(officials)，和\(zones)"
        case .officials:
            return "你的照片，標出\(officials)"
        case .santing:
            return "你的照片，標出\(zones)"
        case .palaces:
            guard !labeledPalaces.isEmpty else { return "你的照片，運勢這次都沒看" }
            return "你的照片，標出運勢看的位置：" + topics
        }
    }

    /// 「你手動調了 N 個點」。沒調、或之前版本掃的就沒有這一句
    private func adjustedLine(_ photo: FacePhoto) -> String? {
        let n = photo.marks.adjustedCount
        return n > 0 ? "你手動調了 \(n) 個點" : nil
    }

    // MARK: 裁切

    /// 包住所有量測點和髮際線的範圍（照片像素），四周照比例再留一點
    private static func faceBox(_ photo: FacePhoto, padX: CGFloat, padY: CGFloat) -> CGRect? {
        let w = photo.image.size.width, h = photo.image.size.height
        let all = photo.marks.all
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(), var minY = all.map(\.y).min(),
            let maxY = all.map(\.y).max(), maxX > minX, maxY > minY
        else { return nil }
        if let hair = photo.marks.hairY { minY = min(minY, hair) }
        let width = CGFloat(maxX - minX) * w, height = CGFloat(maxY - minY) * h
        guard width > 1, height > 1 else { return nil }
        return CGRect(
            x: CGFloat(minX) * w - width * padX, y: CGFloat(minY) * h - height * padY, width: width * (1 + padX * 2),
            height: height * (1 + padY * 2))
    }

    /// 卡片用法：照片上要留的範圍（像素），長寬比跟著臉走
    static func crop(_ photo: FacePhoto) -> CGRect {
        let full = CGRect(origin: .zero, size: photo.image.size)
        guard let box = faceBox(photo, padX: 0.28, padY: 0.14) else { return full }
        let cut = box.intersection(full)
        return cut.isNull || cut.width < 1 || cut.height < 1 ? full : cut
    }

    /// 滿版用法：臉放在沒被蓋住的那一段，左右鋪滿，往下至少鋪到 cover。
    /// 畫面再高也不放大照片，所以回傳的範圍可能超出照片下緣，超出的部分由 PhotoLayer 接
    static func crop(_ photo: FacePhoto, fill: Fill) -> CGRect {
        let full = CGRect(origin: .zero, size: photo.image.size)
        let size = fill.size
        guard size.width > 1, size.height > 1, full.width > 1, full.height > 1 else { return full }
        let face = faceBox(photo, padX: 0.28, padY: 0.06) ?? full
        let clear = max(1, size.height - fill.top - fill.bottom)
        // 照片一個像素在畫面上畫多大
        let wanted = min(size.width / face.width, clear / face.height)
        let cover = min(max(1, fill.cover), size.height)
        let scale = max(wanted, size.width / full.width, cover / full.height)
        let w = size.width / scale, h = size.height / scale
        let x = face.midX - w / 2
        let y = face.midY - (fill.top + clear / 2) / scale
        return CGRect(
            x: min(max(0, x), max(0, full.width - w)), y: min(max(0, y), max(0, full.height - cover / scale)), width: w,
            height: h)
    }
}

/// 照片那一層：裁到 crop 的範圍，左右相反。照片下面不夠長的地方淡成底色，
/// 不拉長像素（QC-0009：拉長的直條紋看起來像壞掉）
private struct PhotoLayer: View {
    let image: UIImage
    let crop: CGRect

    var body: some View {
        Canvas { context, size in
            let scale = size.width / max(1, crop.width)
            var flipped = context
            flipped.translateBy(x: size.width, y: 0)
            flipped.scaleBy(x: -1, y: 1)
            let frame = CGRect(
                x: -crop.minX * scale, y: -crop.minY * scale, width: image.size.width * scale,
                height: image.size.height * scale)
            flipped.draw(Image(uiImage: image), in: frame)
            guard frame.maxY < size.height else { return }
            let fade = CGRect(
                x: 0, y: frame.maxY - Theme.photoFade, width: size.width, height: Theme.photoFade + Theme.hairline)
            context.fill(
                Path(fade),
                with: .linearGradient(
                    Gradient(colors: [Theme.canvas.opacity(0), Theme.canvas]),
                    startPoint: CGPoint(x: 0, y: fade.minY), endPoint: CGPoint(x: 0, y: frame.maxY)))
        }
    }
}

/// 一區的標註，畫法在 FaceMarkup（LineFace.swift），跟線描臉同一套
private struct MarkLayer: View {
    enum Kind {
        case zones, officials, palaces
    }

    let kind: Kind
    let marks: PhotoMarks
    /// 照片的大小（像素）
    let image: CGSize
    let crop: CGRect
    let palaces: [PalaceResult]
    /// 標籤的字多大
    let textSize: CGFloat
    /// 上下被返回列和視窗蓋住的高度，標籤不放進去
    let top: CGFloat
    let bottom: CGFloat

    var body: some View {
        Canvas { context, size in
            let style = FaceMarkup.Style.photo(textSize: textSize)
            let area = CGRect(
                x: Theme.tight, y: top + Theme.tight, width: max(1, size.width - Theme.tight * 2),
                height: max(1, size.height - top - bottom - Theme.tight * 2))
            let face = faceSpan(size)
            let zoneFrom = max(Theme.group, face.lowerBound - Theme.section)
            let zoneTo = min(size.width - Theme.group, face.upperBound + Theme.section)
            let lines = zoneLines(size)
            switch kind {
            case .zones:
                FaceMarkup.drawZones(context, lines: lines, from: zoneFrom, to: zoneTo, area: area, style: style)
            case .officials, .palaces:
                // 不管三停那一層現在亮不亮，標籤都閃開三停的小字，換區時標籤不跳位置
                let avoid = FaceMarkup.zoneLabels(context, lines: lines, to: zoneTo, area: area, style: style).map(\.box)
                drawParts(context, size, face: face, area: area, avoid: avoid, style: style)
            }
        }
    }

    // MARK: 位置

    /// 照片上的位置 → 畫面上的位置。左右相反：照片的右邊畫在左邊
    private func place(_ uv: UV, _ size: CGSize) -> CGPoint {
        let scale = size.width / max(1, crop.width)
        return CGPoint(
            x: size.width - (CGFloat(uv.x) * image.width - crop.minX) * scale,
            y: (CGFloat(uv.y) * image.height - crop.minY) * scale)
    }

    private func place(_ lm: LM, _ size: CGSize) -> CGPoint? {
        marks[lm].map { place($0, size) }
    }

    private func place(_ list: [UV], _ size: CGSize) -> [CGPoint] {
        list.map { place($0, size) }
    }

    /// 三停四條線的高度：髮際（使用者拉的）、眉心、鼻底、下巴。沒有的是 nil
    private func zoneLines(_ size: CGSize) -> [CGFloat?] {
        let ys: [Double?] = [marks.hairY, marks[.glabella]?.y, marks[.subnasale]?.y, marks[.chin]?.y]
        return ys.map { y in y.map { place(UV(x: 0, y: $0), size).y } }
    }

    /// 臉在畫面上的左右範圍，標籤放在這外面
    private func faceSpan(_ size: CGSize) -> ClosedRange<CGFloat> {
        let edges: [LM] = [.cheekR, .cheekL, .jawR, .jawL, .templeR, .templeL]
        let outline: [CGPoint] = (marks.brows + marks.eyes).flatMap { place($0, size) }
        let xs: [CGFloat] = edges.compactMap { place($0, size)?.x } + outline.map(\.x)
        guard let lo = xs.min(), let hi = xs.max(), hi > lo else { return (size.width / 4)...(size.width * 3 / 4) }
        return lo...hi
    }

    // MARK: 五官、運勢

    private func drawParts(
        _ context: GraphicsContext, _ size: CGSize, face: ClosedRange<CGFloat>, area: CGRect, avoid: [CGRect],
        style: FaceMarkup.Style
    ) {
        var items: [FaceMarkup.Item] = []
        // 運勢裡這次沒看的：只畫白色小點，不寫字
        var plain: [CGPoint] = []
        switch kind {
        case .officials:
            for c in LineFace.Callout.officials {
                let spots = self.spots(c.part, size)
                if !spots.isEmpty { items.append(FaceMarkup.Item(spots: spots, text: c.label)) }
            }
        case .palaces:
            for x in palaces {
                guard let part = LineFace.Part(palace: x.id) else { continue }
                let spots = self.spots(part, size)
                guard !spots.isEmpty else { continue }
                if x.status == .unjudged {
                    plain += spots
                } else {
                    items.append(FaceMarkup.Item(spots: spots, text: x.palace.topic))
                }
            }
        case .zones:
            return
        }
        for p in plain { FaceMarkup.dot(context, p, fill: .white, edge: Theme.markShade) }
        FaceMarkup.drawCallouts(context, items, face: face, area: area, avoid: avoid, style: style)
    }

    /// 每個部位在畫面上的點，由左到右。量不到那個點就不畫。
    /// 線描臉（LineFace.Part.sketchSpots）照同樣的規則擺點
    private func spots(_ part: LineFace.Part, _ size: CGSize) -> [CGPoint] {
        let eyes = marks.eyes.compactMap { bounds(place($0, size)) }
        let found: [CGPoint]
        switch part {
        case .browCenter:
            found = [place(.glabella, size)].compactMap { $0 }
        case .nose:
            found = [place(.noseTip, size)].compactMap { $0 }
        case .noseRoot:
            found = [place(.noseRoot, size)].compactMap { $0 }
        case .brow:
            found = marks.brows.compactMap { bounds(place($0, size)) }.map { CGPoint(x: $0.midX, y: $0.midY) }
        case .eye:
            // 規則庫只寫「兩隻眼睛」。點放在上眼瞼上方一點，不壓在瞳孔上
            found = eyes.map { CGPoint(x: $0.midX, y: $0.minY - Theme.item) }
        case .underEye:
            found = eyes.map { CGPoint(x: $0.midX, y: $0.maxY + $0.width * 0.35) }
        case .eyeTail:
            guard eyes.count == 2 else { return [] }
            let middle = (eyes[0].midX + eyes[1].midX) / 2
            found = eyes.map { eye in
                let out = eye.width * 0.35
                return CGPoint(x: eye.midX < middle ? eye.minX - out : eye.maxX + out, y: eye.midY)
            }
        case .forehead:
            guard let g = place(.glabella, size), let top = place(.top, size) else { return [] }
            found = [CGPoint(x: (g.x + top.x) / 2, y: (g.y + top.y) / 2)]
        case .temple:
            found = [place(.templeR, size), place(.templeL, size)].compactMap { $0 }
        case .chin:
            guard let chin = place(.chin, size), let nose = place(.subnasale, size) else { return [] }
            found = [CGPoint(x: chin.x + (nose.x - chin.x) * 0.2, y: chin.y + (nose.y - chin.y) * 0.2)]
        case .mouth:
            if let lips = bounds(place(marks.lips, size)) {
                found = [CGPoint(x: lips.midX, y: lips.midY)]
            } else if let r = place(.mouthR, size), let l = place(.mouthL, size) {
                found = [CGPoint(x: (r.x + l.x) / 2, y: (r.y + l.y) / 2)]
            } else {
                found = []
            }
        }
        return found.sorted { $0.x < $1.x }
    }

    private func bounds(_ points: [CGPoint]) -> CGRect? {
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(), let minY = points.map(\.y).min(),
            let maxY = points.map(\.y).max()
        else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
