import Foundation

/// 問古書的回答檢查。跟 prompt.js 的 parseReply、sanitizeReply、suggestQuestions 一樣，
/// 標準答案測試（AskTests）會拿 JS 的輸出逐條比對
struct AskReply: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case answer, nodata, offtopic, health, chat
    }

    var kind: Kind
    var answer: String

    /// 這四種一律顯示寫死的字，模型寫的不顯示
    static let fixed: [Kind: String] = [
        .nodata: "這次量到的跟古書條文裡沒有講到。",
        .offtopic: "這裡只回答你的報告和面相古書的事。可以換成下面這幾題。",
        .health: "身體、壽命、意外這些，這個 app 不看。身體不舒服請找醫生；心裡很難受的時候，可以打 1925 安心專線，24 小時都有人接。",
        .chat: "好。報告裡有哪一項想問，直接打就好。"
    ]

    static let badFormat = "這次的回答格式不對，請再試一次。"

    /// 從模型的原文裡取出 {kind, answer}。取不到就是 nil
    static func parse(_ raw: String) -> AskReply? {
        guard let from = raw.firstIndex(of: "{"), let to = raw.lastIndex(of: "}"), from < to else { return nil }
        let data = Data(raw[from...to].utf8)
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let word = object["kind"] as? String, let kind = Kind(rawValue: word)
        else { return nil }
        guard let value = object["answer"], !(value is NSNull) else { return AskReply(kind: kind, answer: "") }
        guard let answer = value as? String else { return nil }
        return AskReply(kind: kind, answer: answer)
    }

    /// 收拾成要顯示的樣子。answer 拿掉不存在的編號，一個有效編號都沒有就當成 nodata；
    /// nodata 只留有效編號（最多三個）；其他三種不留模型寫的任何字
    func sanitized(validIDs: Set<String>) -> AskReply {
        let found = Citations.parse(answer, validIDs: validIDs).pieces
        var cites: [String] = []
        var body = ""
        for piece in found {
            switch piece {
            case .text(let text):
                body += text
            case .cite(let id):
                body += "［\(id)］"
                if !cites.contains(id) { cites.append(id) }
            }
        }
        switch kind {
        case .answer:
            guard !cites.isEmpty else { return AskReply(kind: .nodata, answer: "") }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return AskReply(kind: .answer, answer: Prompt.clip(trimmed, Prompt.Limits.answerChars))
        case .nodata:
            return AskReply(kind: .nodata, answer: cites.prefix(3).map { "［\($0)］" }.joined())
        case .offtopic, .health, .chat:
            return AskReply(kind: kind, answer: "")
        }
    }

    /// 畫面上要排的內容：寫死的那幾種先放寫死的字，再放依據標籤
    func pieces(validIDs: Set<String>) -> [AnswerPiece] {
        let clean = sanitized(validIDs: validIDs)
        let body = Citations.parse(clean.answer, validIDs: validIDs).pieces
        guard let line = Self.fixed[clean.kind] else { return body }
        return [.text(line)] + body
    }

    /// 同一段連續幾句根據同一條，標籤只放在最後一句，讀起來不會一直被打斷
    static func collapsed(_ pieces: [AnswerPiece]) -> [AnswerPiece] {
        var out: [AnswerPiece] = []
        for (i, piece) in pieces.enumerated() {
            if case .cite(let id) = piece, repeats(id, after: i, in: pieces) { continue }
            out.append(piece)
        }
        return out
    }

    /// 下一個標籤是不是同一條，而且中間沒有換行
    private static func repeats(_ id: String, after index: Int, in pieces: [AnswerPiece]) -> Bool {
        for piece in pieces[(index + 1)...] {
            switch piece {
            case .text(let text):
                if text.contains("\n") { return false }
            case .cite(let next):
                return next == id
            }
        }
        return false
    }

    /// 複製出去的純文字，不帶依據標籤
    func plainText(validIDs: Set<String>) -> String {
        var out = ""
        for piece in pieces(validIDs: validIDs) {
            if case .text(let text) = piece { out += text }
        }
        return out
    }

    // MARK: 上標 ①② 和出處小卡（只管排版，不改哪些編號算數：編號檢查還是 pieces(validIDs:)）

    /// 句尾的標點。上標放在這些字後面，讀到句尾才看到，不打斷句子
    private static let closing: Set<Character> = [
        "。", "，", "、", "；", "：", "！", "？", "…", "）", "」", "』", "】", "〉", "》",
        ".", ",", ";", ":", "!", "?", ")"
    ]

    /// 標籤後面緊接的標點搬到標籤前面：「出眾［E2］。」排成「出眾。①」
    static func punctuationFirst(_ pieces: [AnswerPiece]) -> [AnswerPiece] {
        var out: [AnswerPiece] = []
        for piece in pieces {
            guard case .text(let text) = piece else {
                out.append(piece)
                continue
            }
            // 前面連著的那一串標籤從哪裡開始
            var start = out.count
            while start > 0, case .cite = out[start - 1] { start -= 1 }
            let run = String(text.prefix(while: { closing.contains($0) }))
            if start < out.count, !run.isEmpty {
                out.insert(.text(run), at: start)
                let rest = String(text.dropFirst(run.count))
                if !rest.isEmpty { out.append(.text(rest)) }
            } else {
                out.append(piece)
            }
        }
        return merged(out)
    }

    /// 相鄰的兩段文字併成一段
    private static func merged(_ pieces: [AnswerPiece]) -> [AnswerPiece] {
        var out: [AnswerPiece] = []
        for piece in pieces {
            if case .text(let text) = piece, case .text(let last)? = out.last {
                out[out.count - 1] = .text(last + text)
            } else {
                out.append(piece)
            }
        }
        return out
    }

    /// 回答用到的依據，照第一次出現的順序。上標和出處小卡都照這個順序編 ①②
    static func citeOrder(_ pieces: [AnswerPiece]) -> [String] {
        var out: [String] = []
        for piece in pieces {
            if case .cite(let id) = piece, !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// 第幾個依據的上標：①到⑳，再多寫 (21)
    static func mark(_ number: Int) -> String {
        guard (1...20).contains(number), let scalar = Unicode.Scalar(UInt32(0x2460 + number - 1)) else {
            return "(\(number))"
        }
        return String(Character(scalar))
    }

    /// 旁白念的數字：一、二……九十九
    static func spoken(_ number: Int) -> String {
        let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        guard (1...99).contains(number) else { return String(number) }
        let tens = number / 10, ones = number % 10
        if tens == 0 { return digits[ones] }
        return (tens == 1 ? "" : digits[tens]) + "十" + digits[ones]
    }
}

extension Evidence {
    /// 點開依據看的內容：白話放前面，古書原文和出處放後面
    var readable: (plain: [String], original: [String]) {
        var plain: [String] = []
        var original: [String] = []
        for line in text.components(separatedBy: "\n") where !line.isEmpty {
            if line.hasPrefix("出處：") {
                original.append(line)
            } else if line.hasPrefix("古書：") {
                // 「古書：原文（白話：翻譯）」拆成兩行
                if let mark = line.range(of: "（白話：", options: .backwards), line.hasSuffix("）") {
                    plain.append("白話：" + String(line[mark.upperBound...].dropLast()))
                    original.append(String(line[..<mark.lowerBound]))
                } else {
                    original.append(line)
                }
            } else {
                plain.append(line)
            }
        }
        return (plain, original)
    }

    /// 書名：rules.json 那一條的 source（Pack 寫在「出處：」那一行）。沒有就是 nil，不准編
    var bookSource: String? {
        guard let line = text.components(separatedBy: "\n").last(where: { $0.hasPrefix("出處：") }) else {
            return nil
        }
        let source = String(line.dropFirst("出處：".count)).trimmingCharacters(in: .whitespaces)
        return source.isEmpty ? nil : source
    }

    /// 出處小卡的第一行：有書名寫書名；沒有書名的，量出來的寫「你的量測」，
    /// 「這次沒看到的東西」「五官怎麼算」這兩條是報告自己的說明，寫「你的報告」
    var cardSource: String {
        if let bookSource { return bookSource }
        return ["cannot", "guan", Pack.lockedKey].contains(key) ? "你的報告" : "你的量測"
    }

    /// 出處小卡的第二行，短短的：拿掉括號裡的術語；有「・」的拿掉冒號後面的判讀，沒有的冒號換成「・」。
    /// 「五官・鼻子（審辨官）：量得到的條件都相符」→「五官・鼻子」，「臉形：木形人（瘦長）」→「臉形・木形人」
    var cardTitle: String {
        var out = title.replacingOccurrences(of: "（[^（）]*）", with: "", options: .regularExpression)
        if let colon = out.range(of: "：") {
            if out.contains("・") {
                out = String(out[..<colon.lowerBound])
            } else {
                out.replaceSubrange(colon, with: "・")
            }
        }
        return out.isEmpty ? title : out
    }
}

/// 建議問題：固定清單，照這份報告挑，不讓 AI 產生。跑題的時候給的也是這一份
enum AskSuggestions {
    static let byTopic: [String: String] = [
        "錢財": "古書怎麼看我的財運？",
        "工作": "工作事業那一項，古書看臉上哪裡？",
        "感情": "感情方面古書怎麼說？",
        "家人": "子女和兄弟姊妹，古書看臉上哪裡？",
        "朋友": "朋友那一項，古書怎麼說？",
        "搬家出國": "出外搬家，古書看臉上哪裡？",
        "整體": "整體運勢那一項，古書怎麼說？"
    ]

    static let liunian = "我今年運勢怎樣？"
    static let guan = "我的五官，哪幾項跟古書寫的相符？"
    static let santing = "我的臉三段長短，古書怎麼說？"
    static let unseen = "這次有哪些沒看？為什麼？"

    static func host(_ host: String) -> String {
        "我是\(host)形人是什麼意思？"
    }

    /// allows：這一題能不能放。沒買完整版時，答案鎖著的那幾題不放
    static func list(
        host: String?, hasAge: Bool, hasSanting: Bool, topics: [String],
        allows: (String) -> Bool = { _ in true }
    ) -> [String] {
        var all: [String] = []
        for topic in topics {
            if all.count < 2, let question = byTopic[topic] { all.append(question) }
        }
        if hasAge { all.append(liunian) }
        if let host { all.append(Self.host(host)) }
        all.append(guan)
        all.append("古書怎麼看我的財運？")
        if hasSanting { all.append(santing) }
        all.append("感情方面古書怎麼說？")
        all.append(unseen)
        var unique: [String] = []
        for question in all where !unique.contains(question) && allows(question) { unique.append(question) }
        return Array(unique.prefix(4))
    }

    static func list(report: Report, profile: Profile) -> [String] {
        list(
            host: report.wuxing?.host, hasAge: profile.currentAge() != nil, hasSanting: report.segments != nil,
            topics: profile.topics, allows: { !LocalAnswer.isLocked($0, report: report) })
    }

    // MARK: 追問

    /// 十二宮的 topic（rules.json）對到上面 byTopic 的哪幾題
    static let palaceTopics: [String: [String]] = [
        "錢財": ["錢財"], "感情婚姻": ["感情"], "工作事業": ["工作"], "整體運勢": ["整體"], "整體格局": ["整體"],
        "子女": ["家人"], "兄弟朋友": ["朋友", "家人"], "出外搬家": ["搬家出國"]
    ]

    /// 回答完的追問：照這則回答用到的依據（evidence 的 key），從上面同一份清單挑相關的題。
    /// 不讓 AI 產生、不另外編題目；已經問過的不再出現；挑不到就是空的，畫面照舊放起手題
    static func followUps(
        cited keys: [String], host: String?, hasAge: Bool, hasSanting: Bool, palaceTopics topics: [String: String],
        asked: [String], limit: Int = 3, allows: (String) -> Bool = { _ in true }
    ) -> [String] {
        var out: [String] = []
        let add: (String) -> Void = { question in
            if !asked.contains(question), !out.contains(question) { out.append(question) }
        }
        for key in keys {
            if key == "wuxing" {
                if let host { add(Self.host(host)) }
            } else if key == "guan" || key.hasPrefix("guan-") {
                add(guan)
            } else if key == "santing" {
                if hasSanting { add(santing) }
            } else if key == "cannot" {
                add(unseen)
            } else if key == "liunian" {
                if hasAge { add(liunian) }
            } else if let topic = topics[key] {
                for name in palaceTopics[topic] ?? [] {
                    if let question = byTopic[name] { add(question) }
                }
            }
        }
        return Array(out.filter(allows).prefix(limit))
    }

    static func followUps(cited keys: [String], report: Report, profile: Profile, asked: [String]) -> [String] {
        var topics: [String: String] = [:]
        for x in report.palaces { topics["gong-" + x.palace.id] = x.palace.topic }
        return followUps(
            cited: keys, host: report.wuxing?.host, hasAge: profile.currentAge() != nil,
            hasSanting: report.segments != nil, palaceTopics: topics, asked: asked,
            allows: { !LocalAnswer.isLocked($0, report: report) })
    }
}

/// 這一題是不是在問流年。沒填生日的人問到，回答下面附一顆「去填生日」
enum LiunianQuestion {
    private static let words = ["今年", "明年", "流年", "這一年", "虛歲", "運勢"]

    static func matches(_ question: String) -> Bool {
        words.contains { question.contains($0) }
    }
}
