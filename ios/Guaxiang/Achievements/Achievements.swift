import Foundation

/// 成就的存檔。只存計數的記號和拿到的日期，存在這支手機的 UserDefaults，不會傳出去。
/// 每個 app 在 AchievementCatalog 放自己的清單，這裡不用改。
/// 什麼時候算：記一筆的時候順便算。新拿到的發 didUnlock（上面滑下一條），畫面讀 didChange 重畫
enum Achievements {
    /// 拿到的、看過的有變：設定頁那一列、成就頁重讀
    static let didChange = Notification.Name("Achievements.didChange")
    /// 這次新拿到了。userInfo[newIDsKey] 是代號陣列
    static let didUnlock = Notification.Name("Achievements.didUnlock")
    static let newIDsKey = "ids"

    /// 代號 → 拿到那天
    private static let unlockedKey = "achievements.unlocked"
    /// 拿到了還沒點開看過的代號（設定頁那一列的小紅點、格子上的「新」）
    private static let freshKey = "achievements.fresh"
    /// 計數 → 記號
    private static let logKey = "achievements.log"

    private static var defaults: UserDefaults { .standard }
    private static let lock = NSLock()

    static var list: [Achievement] { AchievementCatalog.all }

    // MARK: 記一筆

    /// 多一次：第幾次就是記號
    static func count(_ counter: String) {
        change { log in
            var set = log[counter] ?? []
            set.insert(String(set.count + 1))
            log[counter] = set
        }
    }

    /// 記一個東西（同一個記十次只算一次）：例如看過哪一區
    static func mark(_ counter: String, _ token: String = "1") {
        change { log in log[counter, default: []].insert(token) }
    }

    /// 記今天（數的是做過幾天，不是連續幾天）
    static func day(_ counter: String, now: Date = Date()) {
        mark(counter, dayKey(now))
    }

    static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: 讀

    static var counts: [String: Int] { loadLog().mapValues(\.count) }

    static var unlocked: [String: Date] {
        (defaults.dictionary(forKey: unlockedKey) as? [String: Date]) ?? [:]
    }

    static var fresh: Set<String> {
        Set(defaults.stringArray(forKey: freshKey) ?? [])
    }

    static func date(_ a: Achievement) -> Date? { unlocked[a.id] }

    // MARK: 看過、清除

    /// 點開看過：拿掉「新」
    static func markSeen(_ ids: [String]) {
        lock.lock()
        let before = fresh
        let after = before.subtracting(ids)
        if after != before { defaults.set(Array(after), forKey: freshKey) }
        lock.unlock()
        if after != before { post(didChange) }
    }

    /// 清除所有資料時一起清
    static func clearAll() {
        lock.lock()
        defaults.removeObject(forKey: unlockedKey)
        defaults.removeObject(forKey: freshKey)
        defaults.removeObject(forKey: logKey)
        lock.unlock()
        post(didChange)
    }

    // MARK: 存、算

    private static func change(_ edit: (inout [String: Set<String>]) -> Void) {
        lock.lock()
        var log = loadLog()
        let before = log
        edit(&log)
        guard log != before else {
            lock.unlock()
            return
        }
        defaults.set(log.mapValues { Array($0) }, forKey: logKey)
        let result = AchievementRules.unlocking(
            list, counts: log.mapValues(\.count), unlocked: unlocked, at: Date())
        if !result.newly.isEmpty {
            defaults.set(result.unlocked, forKey: unlockedKey)
            defaults.set(Array(fresh.union(result.newly.map(\.id))), forKey: freshKey)
        }
        lock.unlock()
        post(didChange)
        if !result.newly.isEmpty {
            post(didUnlock, info: [newIDsKey: result.newly.map(\.id)])
        }
    }

    private static func loadLog() -> [String: Set<String>] {
        let raw = (defaults.dictionary(forKey: logKey) as? [String: [String]]) ?? [:]
        return raw.mapValues(Set.init)
    }

    private static func post(_ name: Notification.Name, info: [String: Any]? = nil) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: name, object: nil, userInfo: info)
        }
    }
}
