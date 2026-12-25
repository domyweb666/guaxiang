import Foundation

/// 常問的那幾題（小籤上的起手題和追問）直接從報告回答：不連網、不用 AI、不算題數，也不用先同意送出資料。
/// 每一句都是報告畫面上本來就有的字（rules.json 和 Report 算好的結論），後面標上依據清單的編號，
/// 跟 AI 的回答一樣可以點開出處。自己打的題目、不在清單上的，照舊問 AI（改版 2026-12-12，
/// 多米：或許不用問 AI，就用 AI 調取常問的問題）
enum LocalAnswer {
    /// 這一題能不能直接從報告回答。流年要知道幾歲
    static func covers(_ question: String, report: Report, hasAge: Bool) -> Bool {
        if isLocked(question, report: report) { return true }
        if question == AskSuggestions.liunian { return hasAge }
        if let host = report.wuxing?.host, question == AskSuggestions.host(host) { return true }
        return [AskSuggestions.guan, AskSuggestions.santing, AskSuggestions.unseen].contains(question)
            || palaceTopics(for: question) != nil
    }

    /// 這一題的答案在完整版裡，而且還沒買。臉上看不到的（感情、工作……）和這次沒看的，買了也沒有，不算
    static func isLocked(_ question: String, report: Report) -> Bool {
        guard report.hasLocks else { return false }
        if question == AskSuggestions.liunian { return true }
        if question == AskSuggestions.santing { return report.segments != nil }
        guard let topics = palaceTopics(for: question) else { return false }
        return report.fortunes.contains { $0.status != .unjudged && topics.contains($0.palace.topic) }
    }

    static let lockedLine = "這部分在完整版裡。"

    /// 起手題對到十二件事的哪幾件（rules.json 的 topic）
    static func palaceTopics(for question: String) -> [String]? {
        var out: [String] = []
        for (topic, names) in AskSuggestions.palaceTopics.sorted(by: { $0.key < $1.key }) {
            if names.contains(where: { AskSuggestions.byTopic[$0] == question }) { out.append(topic) }
        }
        return out.isEmpty ? nil : out
    }

    /// 回答。答不了的是 nil，照舊問 AI
    static func reply(
        _ question: String, report: Report, pack: [Evidence], age: Int?, year: Int
    ) -> AskReply? {
        let cite: (String) -> String = { key in
            pack.first(where: { $0.key == key }).map { "［\($0.id)］" } ?? ""
        }
        if isLocked(question, report: report) {
            return AskReply(kind: .answer, answer: lockedLine + cite(Pack.lockedKey))
        }
        var lines: [String] = []

        if question == AskSuggestions.liunian {
            guard let stops = LiunianPlan.stops(report: report, age: age, year: year), let now = stops.first else {
                return nil
            }
            let tag = cite("liunian")
            lines.append("今年\(now.ageText)，在\(now.place)。\(now.line)\(tag)")
            if stops.count > 1 {
                let next = stops[1]
                lines.append("\(next.yearText)（\(next.ageText)），在\(next.place)。\(next.line)\(tag)")
            }
            lines.append("後面十年排在報告「面相」的「流年」那一區。古書看流年還要看氣色，這裡只看形狀。\(cite("cannot"))")
        } else if let host = report.wuxing?.host, question == AskSuggestions.host(host) {
            guard let wx = report.wuxing, let type = report.rules.wuxing.types[wx.host] else { return nil }
            var line = "你的臉形最接近\(wx.host)形：\(type.plainShape)。\(type.plainLine)"
            if let guest = wx.guest { line += "你也帶一點\(guest)形。" }
            lines.append(line + cite("wuxing"))
        } else if question == AskSuggestions.guan {
            if let names = report.goodOfficials {
                lines.append("你的\(names)，長成古書寫的樣子。\(report.rules.wuxing.guan)\(cite("guan"))")
            } else {
                lines.append("\(report.rules.wuxing.guan)\(cite("guan"))")
            }
            for x in report.shownOfficials {
                lines.append("\(x.official.plain)：\(x.status.word)。\(cite(x.official.id))")
            }
        } else if question == AskSuggestions.santing {
            guard report.segments != nil else { return nil }
            var line = report.santingFront
            if let good = report.santingGood { line = "\(good)。" + line }
            lines.append(line + cite("santing"))
        } else if question == AskSuggestions.unseen {
            let names = report.rules.cannotSee.map(\.plain).joined(separator: "、")
            lines.append("這份報告只看臉的形狀。\(names)，這次都沒看。古書的說法沒有人驗證過。\(cite("cannot"))")
        } else if let topics = palaceTopics(for: question) {
            // 鎖著的時候，量到了的（整體格局跟三段是同一個結果）不講
            for x in report.palaces
            where topics.contains(x.palace.topic) && (!report.hasLocks || x.status == .unjudged) {
                let tag = cite("gong-" + x.palace.id)
                if x.status == .unjudged {
                    lines.append("\(x.palace.topic)這一項這次沒看。\(x.palace.why ?? "")\(tag)")
                } else {
                    let good = x.status == .pass ? x.palace.say.map { "\($0.good)。" } ?? "" : ""
                    lines.append("\(x.palace.topic)：\(good)\(x.front)\(tag)")
                }
            }
        } else {
            return nil
        }
        guard !lines.isEmpty, lines.contains(where: { $0.contains("［") }) else { return nil }
        return AskReply(kind: .answer, answer: lines.joined(separator: "\n"))
    }
}
