import Foundation

/// 依據清單的一條。AI 的每一句話都要標它用了哪一條（E1、E2…）
struct Evidence: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let text: String
    let key: String
}

/// 把報告整理成編號的依據清單。逐字照網頁版 index.html 的 buildPack()，
/// 標準答案測試（EngineParityTests）會拿網頁版的輸出逐條比對。
enum Pack {
    /// 實驗項目的附註，跟網頁版同一句
    static let experimentalNote = "這一項還在試，手機還量不準，看看就好。"

    static func build(_ report: Report, profile: Profile?) -> [Evidence] {
        let rules = report.rules
        let W = rules.wuxing
        let F = report.measurement.F
        var pack: [Evidence] = []
        let add: (String, String, String) -> Void = { title, text, key in
            pack.append(Evidence(id: "E\(pack.count + 1)", title: title, text: text, key: key))
        }
        let fixed: (Double?, Int) -> String = { value, digits in
            guard let value, value.isFinite else { return "—" }
            return String(format: "%.\(digits)f", value)
        }

        let unseen = rules.cannotSee.map { c -> String in
            let quote = c.yuanwen.map { "（古書：\($0)，意思是：\(c.baihua ?? "")）" } ?? ""
            return "\(c.plain)（\(c.name)）：\(c.why)" + quote
        }
        add(
            "這次沒看到的東西",
            "這份報告只看臉的形狀（長短、寬窄、斜不斜）。古書還要看的這些，這次都沒看：" + unseen.joined(separator: "；")
                + "。另外，古書說的，沒有人證明過是對的。",
            "cannot")

        if let wx = report.wuxing, let type = W.types[wx.host] {
            var text = "這次量到：臉的長是寬的 \(fixed(F["face_aspect"]?.v, 2)) 倍，"
            text += "額頭的寬是下巴兩邊的 \(fixed(F["fore_jaw"]?.v, 2)) 倍，下巴轉角是 \(fixed(F["jaw_angle"]?.v, 0)) 度。"
            text += "五種臉形裡最像\(wx.host)形（\(type.plainShape)）"
            if let guest = wx.guest { text += "，也帶一點\(guest)形" }
            if wx.weak { text += "，但是不太明顯" }
            text += "。怎麼算是哪一形，是這個 app 先定的；古書本來要看全身和皮膚的顏色，這裡只看臉，所以只是大概。"
            text += "\n古書：\(type.yuanwen)（意思是：\(type.plainLine)）"
            text += "\n\(W.notFaultPlain)\n\(W.terms)"
            if let rel = wx.relation { text += "\n帶到的那一形：" + rel.lines.joined(separator: " ") }
            text += "\n出處：\(W.source)"
            add("臉形：\(wx.host)形人（\(type.plainShape)）", text, "wuxing")
        } else {
            add("臉形：沒看", "這次量到的還不夠，沒有看臉形。", "wuxing")
        }

        add("五官怎麼算", W.guan + W.guanTerms + "「十年」只是大概的數字。沒看的、在中間的，都不能當成一樣，也不能當成不一樣。", "guan")

        for x in report.officials {
            let o = x.official
            let rows = x.rows.map { row in
                "\(row.status.word)：\(row.line)（古書的說法：\(row.condition.label ?? "")）"
            }.joined(separator: "；")
            let verdict = x.status == .pass ? "量得到的都一樣" : x.status.word
            var text = "\(o.name)：\(o.governs)。\n這次結果：" + (x.status == .unjudged ? "沒看，" + (x.why ?? "") : rows)
            if let notMeasured = o.notMeasured { text += "\n量不到的：" + notMeasured.joined(separator: "、") }
            text += "\n古書寫的樣子：\(o.baihua)\n\(o.terms)\n出處：\(o.source)"
            add("五官・\(o.plain)（\(o.name)）：\(verdict)", text, o.id)
        }

        if let segments = report.segments, let st = report.santingRule {
            let santing = report.santingOnEdge ? "剛好在中間" : st.id == "santing-equal" ? "差不多長" : "不一樣長"
            let parts = segments.map { "\($0.k)（\($0.part)，管\($0.life)）是平均的 \(fixed($0.v, 2)) 倍" }
            add(
                "臉的三段（三停）：" + santing,
                parts.joined(separator: "；")
                    + "。\n古書：\(st.yuanwen ?? "")\n意思是：\(st.baihua)\n\(st.terms)\n出處：\(st.source)",
                "santing")
        } else {
            add("臉的三段（三停）：沒看", "沒有拉頭髮線，量不到臉的上段。", "santing")
        }

        for r in report.others {
            var text = r.baihua
            if let yuanwen = r.yuanwen, !yuanwen.isEmpty { text += "\n古書：" + yuanwen }
            text += "\n" + r.terms
            if r.experimental == true { text += "\n" + experimentalNote }
            if let note = r.note, !note.isEmpty { text += "\n" + note }
            text += "\n出處：\(r.source)"
            add(r.headline ?? r.part, text, r.id)
        }

        for x in report.palaces {
            let g = x.palace
            let verdict: String
            switch x.status {
            case .pass: verdict = "量得到的部分一樣"
            case .fail: verdict = "量得到的部分不一樣"
            case .edge: verdict = "量得到的部分在中間"
            case .unjudged: verdict = "沒看"
            }
            let placeTerm = g.whereTerm.map { "（古書叫\($0)）" } ?? ""
            var text = "位置：\(g.place)\(placeTerm)。\n這次結果：\(x.line)"
            if let notMeasured = g.notMeasured, x.status != .unjudged { text += "\n" + notMeasured }
            if let yuanwen = g.yuanwen, !yuanwen.isEmpty { text += "\n古書：\(yuanwen)（意思是：\(g.baihua ?? "")）" }
            if let terms = g.terms { text += "\n" + terms }
            if let note = g.note, !note.isEmpty { text += "\n" + note }
            if let source = g.source, !source.isEmpty { text += "\n出處：" + source }
            add("十二件事（十二宮）・\(g.topic)（\(g.name)）：\(verdict)", text, "gong-" + g.id)
        }

        if let ln = Judge(rules: rules).liunian(age: profile?.age) {
            let snapshot = pack
            let describe: (LiunianRow?) -> String = { row in
                guard let row else { return "臉的外圈（〈流年運氣部位歌〉76 歲以後走到這裡），這次沒看" }
                var s = "\(row.name)（\(row.place)）"
                if !row.layer.isEmpty { s += "，屬於" + row.layer }
                if let link = row.link, let hit = snapshot.first(where: { $0.key == link }) {
                    s += "，這裡量到什麼，看［\(hit.id)］"
                } else {
                    s += "，這裡這次沒有量"
                }
                return s
            }
            var text = "\(rules.liunian.note)\n今年（虛歲 \(ln.xu)）走到：\(describe(ln.hit))。"
            text += "\n明年（虛歲 \(ln.xu + 1)）走到：\(describe(ln.next))。"
            if let gender = profile?.gender, !gender.isEmpty {
                text += "\n性別：\(gender)，古時候從\(gender == "男" ? "左" : "右")邊開始算。"
            }
            text += "\n出處：\(rules.liunian.source)"
            add("今年走到哪裡（流年）：虛歲 \(ln.xu) 歲", text, "liunian")
        }
        return pack
    }
}
