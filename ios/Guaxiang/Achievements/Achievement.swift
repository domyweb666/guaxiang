import Foundation

/// 一個成就（印章）。只放規則，不放畫面，Foundation 就夠，之後要搬進 VeggieKit 給其他蔬菜 app 用也搬得動。
///
/// 做法照豆鍵那一套（多米 2026-12-11：「加上成就」，想在很多 app 用，風格要一致）：
/// - 紀念型：記下你做過什麼，不催你。沒有連續天數、沒有隨機獎勵、不發通知、字裡不誇人、不用驚嘆號。
/// - 每個成就看一個「計數」到了沒：計數是一組不重複的記號（第幾次、哪一天、哪一區），數有幾個。
///   同一件事做十次只算一次的，就用同一個記號；要數幾天的，記號就是日期。
struct Achievement: Identifiable, Hashable {
    /// 存檔用的代號，改名不改代號
    let id: String
    /// 印章上那一個字
    let mark: String
    let name: String
    /// 怎麼拿到，寫成做過的事：「掃過一次自己的臉」
    let how: String
    /// 拿到以後詳細頁多一句，紀念用，不誇人
    let memo: String
    let category: String
    /// 看哪一個計數
    let counter: String
    /// 計數到幾算拿到
    let goal: Int
    /// 還沒拿到時藏起來：名稱寫「？？？」，條件寫「先不說。碰到了就知道。」
    let secret: Bool

    init(
        _ id: String, mark: String, name: String, how: String, memo: String, category: String, counter: String,
        goal: Int = 1, secret: Bool = false
    ) {
        self.id = id
        self.mark = mark
        self.name = name
        self.how = how
        self.memo = memo
        self.category = category
        self.counter = counter
        self.goal = max(1, goal)
        self.secret = secret
    }
}

/// 判斷誰該拿到。純函式，測試直接餵數字
enum AchievementRules {
    /// 計數 → 已經拿到的 → 這次新拿到的（照清單順序）
    static func unlocking(
        _ list: [Achievement], counts: [String: Int], unlocked: [String: Date], at now: Date
    ) -> (unlocked: [String: Date], newly: [Achievement]) {
        var all = unlocked
        var newly: [Achievement] = []
        for a in list where all[a.id] == nil && (counts[a.counter] ?? 0) >= a.goal {
            all[a.id] = now
            newly.append(a)
        }
        return (all, newly)
    }

    /// 進度 0...1，給還沒拿到的那一圈用
    static func progress(_ a: Achievement, counts: [String: Int]) -> Double {
        min(1, Double(counts[a.counter] ?? 0) / Double(a.goal))
    }
}
