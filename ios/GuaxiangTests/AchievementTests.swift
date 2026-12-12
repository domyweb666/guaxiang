import XCTest

@testable import Guaxiang

/// 成就的判斷和清單。紀念型：不數連續天數、字裡不誇人
final class AchievementTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testUnlocksWhenCountReachesGoal() {
        let list = AchievementCatalog.all
        let first = AchievementRules.unlocking(list, counts: [AchievementCatalog.Counter.scans: 1], unlocked: [:], at: now)
        XCTAssertEqual(first.newly.map(\.id), ["first-scan"])
        XCTAssertEqual(first.unlocked["first-scan"], now)

        // 已經拿到的不會再算一次新的
        let again = AchievementRules.unlocking(
            list, counts: [AchievementCatalog.Counter.scans: 5], unlocked: first.unlocked, at: now)
        XCTAssertTrue(again.newly.isEmpty)
    }

    func testGoalNotReachedStaysLocked() {
        let result = AchievementRules.unlocking(
            AchievementCatalog.all, counts: [AchievementCatalog.Counter.sections: 2], unlocked: [:], at: now)
        XCTAssertNil(result.unlocked["sections"])
        let sections = AchievementCatalog.all.first { $0.id == "sections" }!
        XCTAssertEqual(
            AchievementRules.progress(sections, counts: [AchievementCatalog.Counter.sections: 2]), 2.0 / 3.0,
            accuracy: 0.0001)
    }

    func testCatalogIsWellFormed() {
        let list = AchievementCatalog.all
        XCTAssertEqual(Set(list.map(\.id)).count, list.count, "代號不能重複")
        for a in list {
            XCTAssertEqual(a.mark.count, 1, "\(a.id) 的印章只放一個字")
            XCTAssertTrue(AchievementCatalog.categories.contains(a.category), a.id)
            // 紀念型：不催、不誇、不比連續
            for text in [a.name, a.how, a.memo] {
                XCTAssertFalse(text.contains("！") || text.contains("!"), "\(a.id) 不用驚嘆號")
                for word in ["連續", "厲害", "太棒", "恭喜", "棒"] {
                    XCTAssertFalse(text.contains(word) && !text.contains("不用連續"), "\(a.id)：\(word)")
                }
            }
        }
    }

    func testDayKeyIsCalendarDay() {
        XCTAssertEqual(Achievements.dayKey(now).count, 10)
    }
}
