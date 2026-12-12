import XCTest

@testable import Guaxiang

/// 流年那一區，和小籤常問問題直接從報告回答（改版 2026-12-12）
final class LiunianAndLocalAnswerTests: XCTestCase {
    private func loadRules() throws -> Rules {
        let bundle = Bundle(for: LiunianAndLocalAnswerTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))
        return try Rules.decode(Data(contentsOf: url))
    }

    private func sample(_ rules: Rules) -> Report {
        Report(measurement: Sample.measurement(rulesVersion: rules.version), rules: rules)
    }

    func testNoAgeNoLiunian() throws {
        let report = sample(try loadRules())
        XCTAssertNil(LiunianPlan.stops(report: report, age: nil, year: 2026))
    }

    /// 今年一段，後面同一個地方連著的年併成一段，十一年剛好排滿
    func testStopsCoverElevenYears() throws {
        let report = sample(try loadRules())
        let stops = try XCTUnwrap(LiunianPlan.stops(report: report, age: 30, year: 2026))
        XCTAssertTrue(stops[0].isNow)
        XCTAssertEqual(stops[0].firstYear, 2026)
        XCTAssertEqual(stops[0].firstAge, 31)
        XCTAssertEqual(stops.last?.lastYear, 2036)
        let years = stops.map { $0.lastYear - $0.firstYear + 1 }.reduce(0, +)
        XCTAssertEqual(years, LiunianPlan.span + 1)
        XCTAssertEqual(stops.filter(\.isNow).count, 1)
    }

    /// 表上沒有的年紀寫沒有；看健康那一格不判斷；不寫部位的古名
    func testLinesStayInBounds() throws {
        let rules = try loadRules()
        let report = sample(rules)
        let old = try XCTUnwrap(LiunianPlan.stops(report: report, age: 80, year: 2026))
        XCTAssertTrue(old.allSatisfy { $0.line.contains("只排到 75 歲") })
        let health = try XCTUnwrap(rules.liunian.table.first { $0.layer.contains("疾厄") })
        XCTAssertFalse(LiunianPlan.line(health, report: report, when: "今年").contains("健康"))
        for age in 15...80 {
            for s in LiunianPlan.stops(report: report, age: age, year: 2026) ?? [] {
                for word in ["印堂", "山根", "地閣", "宮", "壞", "災", "病", "死"] {
                    XCTAssertFalse(s.line.contains(word), "「\(s.line)」有「\(word)」")
                    XCTAssertFalse(s.place.contains(word) && word != "宮", "「\(s.place)」有「\(word)」")
                }
            }
        }
        XCTAssertEqual(LiunianPlan.topic(try XCTUnwrap(rules.liunian.table.first { $0.name == "日角" })), "父母")
        XCTAssertEqual(LiunianPlan.topic(try XCTUnwrap(rules.liunian.table.first { $0.name == "火星" })), "工作事業")
    }

    /// 小籤上的每一題都能直接從報告答，每一則都至少有一個有效的依據編號
    func testEverySuggestionAnswersLocally() throws {
        let rules = try loadRules()
        let report = sample(rules)
        var profile = Profile()
        profile.age = 30
        let pack = Pack.build(report, profile: profile)
        let ids = Set(pack.map(\.id))
        var questions = Array(AskSuggestions.byTopic.values)
        questions += [AskSuggestions.liunian, AskSuggestions.guan, AskSuggestions.santing, AskSuggestions.unseen]
        if let host = report.wuxing?.host { questions.append(AskSuggestions.host(host)) }
        for q in questions {
            XCTAssertTrue(LocalAnswer.covers(q, report: report, hasAge: true), q)
            let reply = try XCTUnwrap(LocalAnswer.reply(q, report: report, pack: pack, age: 30, year: 2026), q)
            XCTAssertEqual(reply.kind, .answer, q)
            XCTAssertEqual(reply.sanitized(validIDs: ids).kind, .answer, "\(q)：\(reply.answer)")
            for word in ["算在你身上", "壞", "災"] { XCTAssertFalse(reply.answer.contains(word), "\(q)：\(reply.answer)") }
        }
    }

    /// 自己打的題目、沒填生日問今年，都照舊問 AI
    func testOtherQuestionsGoToAI() throws {
        let report = sample(try loadRules())
        XCTAssertFalse(LocalAnswer.covers("我適合當老闆嗎？", report: report, hasAge: true))
        XCTAssertFalse(LocalAnswer.covers(AskSuggestions.liunian, report: report, hasAge: false))
    }
}
