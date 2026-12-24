import Foundation

/// 流年的一段：哪幾年、虛歲幾歲、走到臉上哪裡、那個地方這份報告怎麼說
struct LiunianStop: Identifiable, Equatable {
    /// 西元年
    let firstYear: Int
    let lastYear: Int
    /// 虛歲
    let firstAge: Int
    let lastAge: Int
    /// 臉上哪裡（白話，不寫部位的古名）
    let place: String
    let line: String
    let isNow: Bool

    var id: Int { firstYear }
    var yearText: String { firstYear == lastYear ? "\(firstYear) 年" : "\(firstYear)–\(lastYear) 年" }
    var ageText: String { firstAge == lastAge ? "古書算 \(firstAge) 歲" : "古書算 \(firstAge)–\(lastAge) 歲" }
}

/// 流年：今年和接下來十年走到臉上哪裡（rules.json 的 liunian.table，〈流年運氣部位歌〉），
/// 再接上這份報告在那個地方量到的結論。只用流年表和報告裡已經有的結論，不另外編好壞；
/// 看健康的那一格不判斷，表上沒有的年紀寫沒有（改版 2026-12-12，多米：要有流年未來等等命運）
enum LiunianPlan {
    /// 今年之後再排幾年
    static let span = 10
    /// 範例報告沒有生日，拿這個年紀排給人看
    static let sampleAge = 30

    static func stops(report: Report, age: Int?, year: Int) -> [LiunianStop]? {
        guard let age, age > 0 else { return nil }
        let xu = age + 1
        let table = report.rules.liunian.table
        var out: [LiunianStop] = []
        var lastKey: String?
        for k in 0...span {
            let a = xu + k
            let row = table.first { a >= $0.from && a <= $0.to }
            let place = row?.place ?? "臉的外圈"
            let key = row.map { "\($0.from)-\($0.to)" } ?? "out"
            // 今年自己一段；後面同一個地方連著的幾年併成一段
            if k > 1, key == lastKey, let last = out.popLast() {
                out.append(
                    LiunianStop(
                        firstYear: last.firstYear, lastYear: year + k, firstAge: last.firstAge, lastAge: a,
                        place: last.place, line: line(row, report: report, when: "這幾年"), isNow: false))
            } else {
                out.append(
                    LiunianStop(
                        firstYear: year + k, lastYear: year + k, firstAge: a, lastAge: a,
                        place: place,
                        line: line(row, report: report, when: k == 0 ? "今年" : "這一年"), isNow: k == 0))
            }
            lastKey = key
        }
        return out
    }

    /// 那個地方管什麼的白話。「官祿宮附近（工作事業）」→「工作事業」，「父母（現代十二宮的父母宮）」→「父母」
    static func topic(_ row: LiunianRow) -> String {
        row.layer.components(separatedBy: "、").compactMap { raw -> String? in
            let item = raw.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { return nil }
            guard let open = item.firstIndex(of: "（"), let close = item.lastIndex(of: "）"), open < close else {
                return item
            }
            let inside = String(item[item.index(after: open)..<close])
            return inside.contains("宮") ? String(item[..<open]) : inside
        }.joined(separator: "、")
    }

    static func line(_ row: LiunianRow?, report: Report, when: String) -> String {
        guard let row else { return "古書的正面只排到 75 歲，後面走到臉的外圈，這裡沒有。" }
        // 看健康的那一格：這個 app 不判斷
        if row.layer.contains("疾厄") { return "\(when)走到這裡。這個地方，這個 app 不看。" }
        if let link = row.link {
            if let x = report.officials.first(where: { $0.official.id == link }) {
                let name = x.official.plain
                switch x.status {
                case .pass: return "\(when)走到\(name)。你的\(name)長成古書寫的樣子。"
                case .edge: return "\(when)走到\(name)。你的\(name)剛好在中間。"
                case .fail: return "\(when)走到\(name)。"
                case .unjudged: return "\(when)走到\(name)，\(name)這次沒看。"
                }
            }
            if let x = report.palaces.first(where: { "gong-" + $0.palace.id == link }) {
                let name = x.palace.topic
                switch x.status {
                case .pass:
                    let good = x.palace.say.map { "：\($0.good)" } ?? ""
                    return "\(when)走到管\(name)的地方。你這裡長成古書寫的樣子\(good)。"
                case .edge: return "\(when)走到管\(name)的地方。你這裡剛好在中間。"
                case .fail: return "\(when)走到管\(name)的地方。"
                case .unjudged: return "\(when)走到管\(name)的地方，這裡這次沒有量。"
                }
            }
        }
        let what = Self.topic(row)
        return what.isEmpty ? "\(when)走到這裡，這個地方這次沒有量。" : "\(when)走到管\(what)的地方，這裡這次沒有量。"
    }
}
