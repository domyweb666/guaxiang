import SwiftUI

/// 相書開卷的規則，不碰畫面：這一頁進來要不要播、播到哪裡、視窗什麼時候可以升起來。
struct BookOpening: Equatable {
    enum Stage: Equatable {
        /// 蓋著封面，等這一頁滑進來
        case ready
        /// 正在畫臉、拉虛線
        case drawing
        /// 封面淡掉，露出這份報告平常的樣子
        case revealing
        /// 平常的樣子。不播的報告一開始就是這個
        case done
    }

    private(set) var stage: Stage

    init(plays: Bool) {
        stage = plays ? .ready : .done
    }

    /// 封面還蓋著
    var covered: Bool { stage == .ready || stage == .drawing }

    /// 這一頁進來了。true 就開始畫；false 就直接升視窗。
    /// 只有第一次進來會畫：畫到一半離開又回來、系統開著減少動態效果、進來之前就點掉了，都直接看報告
    mutating func pageShown(still: Bool) -> Bool {
        guard stage == .ready, !still else {
            stage = .done
            return false
        }
        stage = .drawing
        return true
    }

    /// 畫完了，封面開始淡掉
    mutating func reveal() {
        if stage == .drawing { stage = .revealing }
    }

    /// 播完或跳過
    mutating func finish() {
        stage = .done
    }

    /// 第 k 筆現在畫到幾成（0–1）。一筆接一筆，前後兩筆稍微重疊。t 是整張臉畫到幾成
    static func stroke(_ k: Int, of count: Int, at t: Double, span: Double = Theme.openingStrokeSpan) -> Double {
        guard count > 0, span > 0 else { return 1 }
        let start = count > 1 ? Double(k) / Double(count - 1) * (1 - span) : 0
        return min(1, max(0, (t - start) / span))
    }
}

/// 哪一份報告還沒開過卷。只記掃描時間，存在這支手機；清除所有資料時由 Storage.eraseAll 一起刪。
/// 掃完存檔時記下來，開卷一開始播就拿掉，所以同一份只播一次；以前掃的、範例報告都沒記，不會播
struct OpeningLog {
    var defaults: UserDefaults = .standard

    func scanned(_ when: Date) {
        defaults.set(when.timeIntervalSince1970, forKey: Storage.Keys.openingPending)
    }

    func isPending(_ when: Date) -> Bool {
        guard let saved = defaults.object(forKey: Storage.Keys.openingPending) as? Double else { return false }
        // 存檔的時間只到秒
        return abs(saved - when.timeIntervalSince1970) < 1
    }

    func opened() {
        defaults.removeObject(forKey: Storage.Keys.openingPending)
    }
}

/// 開卷的封面：上面是一筆一筆畫出來的線描臉，下面是書名和日期。蓋在報告的照片上，播完淡掉。
/// 臉放的位置跟沒照片的報告一樣（AnnotatedPhoto 的線描臉）
struct OpeningCover: View {
    let when: Date
    let fill: AnnotatedPhoto.Fill
    /// 墨線、虛線各畫到幾成（0–1）
    let ink: CGFloat
    let zones: CGFloat

    var body: some View {
        VStack(spacing: Theme.section) {
            OpeningFace(ink: ink, zones: zones)
                .padding(.horizontal, Theme.screenMargin)
                .padding(.top, fill.top)
                .frame(width: fill.size.width, height: max(1, fill.size.height - fill.bottom))
            VStack(spacing: Theme.item) {
                Text("你的報告書").font(Theme.homeTitle).foregroundStyle(Theme.ink)
                Note(when.formatted(date: .long, time: .omitted) + "掃的")
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.screenMargin)
            Spacer(minLength: 0)
        }
        .frame(width: fill.size.width, height: fill.size.height, alignment: .top)
        .background(Theme.canvas)
        // 裝飾，旁白不念。報告視窗升起來後焦點照舊落在視窗裡
        .accessibilityHidden(true)
    }
}

/// 讓線描臉跟著動畫一格一格畫。畫法全在 LineFace，這裡只給它「畫到幾成」
private struct OpeningFace: View, Animatable {
    var ink: CGFloat
    var zones: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ink, zones) }
        set {
            ink = newValue.first
            zones = newValue.second
        }
    }

    var body: some View {
        LineFace(showZones: true, inkDrawn: ink, zonesDrawn: zones)
    }
}
