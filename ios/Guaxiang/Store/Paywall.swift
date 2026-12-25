import Foundation

/// 收費的規則：買斷一次付清（多米 2026-11-21）；免費問 5 題是總數，買了再加 10 題（2026-11-26）；
/// 臉形、五官免費，運勢、三段、流年、其他古書說法在完整版（2026-12-25 照建議走）。題包 1.0 不賣。
/// 買賣本身在 Purchases，這裡只回答「鎖不鎖、還剩幾題」。
enum Paywall {
    static let fullReportProductID = "org.domyweb.guaxiang.full"
    static let freeQuestions = 5
    static let includedQuestions = 10

    /// 收費開關。false 是全部功能都開著，跟還沒接付款以前一樣。
    /// App Store Connect 建好內購項目、中繼站架好之後改成 true，同時拿掉 project.yml 的 DEVTOOLS
    /// （不然誰都能在開發工具裡關掉收費；ios/tools/release-check.mjs 會檢查）。
    static let live = false

    static var enforced: Bool {
        #if DEVTOOLS || DEBUG
            // 開發工具裡的測試開關（啟動參數 -paywall.test YES 也走這裡）
            if UserDefaults.standard.object(forKey: Storage.Keys.paywallTest) != nil {
                return UserDefaults.standard.bool(forKey: Storage.Keys.paywallTest)
            }
        #endif
        return live
    }

    /// 買了完整版沒有。這是 Purchases 上次問 Apple 記下來的，每次打開、回到前景都會重問
    static var purchased: Bool {
        UserDefaults.standard.bool(forKey: Storage.Keys.fullVersion)
    }

    /// 完整版的內容現在要不要鎖
    static var locksFull: Bool { enforced && !purchased }

    static var questionsAsked: Int { QuestionCount.value }

    /// 總共能問幾題：免費 5 題，買了完整版再加 10 題
    static func allowance(purchased: Bool) -> Int {
        freeQuestions + (purchased ? includedQuestions : 0)
    }

    /// 還剩幾題，不會小於 0
    static func left(asked: Int, purchased: Bool) -> Int {
        max(0, allowance(purchased: purchased) - asked)
    }

    /// 還能問幾題。nil 表示現在不限
    static var questionsLeft: Int? {
        enforced ? left(asked: questionsAsked, purchased: purchased) : nil
    }

    /// 免費的題數問完了，買完整版還能再問
    static var outOfFree: Bool { questionsLeft == 0 && !purchased }

    /// 題數用完時聊天裡顯示的那句。沒買的指向完整版，不寫價格
    static var outOfQuestions: String {
        purchased
            ? "這份報告附的題數用完了。"
            : "免費的 \(freeQuestions) 題問完了。買完整版可以再問 \(includedQuestions) 題。"
    }

    static func noteAsked() {
        // 收費還沒開之前問的不算，免得一打開就沒題數
        if enforced { QuestionCount.add() }
        Achievements.count(AchievementCatalog.Counter.questions)
    }
}

/// 問過幾題。鑰匙圈存一份，刪掉 app 重裝、清除所有資料都不會歸零；
/// 一般設定也存一份，鑰匙圈讀不到時還有得看。兩邊不一樣就用大的
enum QuestionCount {
    /// 每次重畫都會問，記在記憶體裡，不要每次都去讀鑰匙圈
    private static var cached: Int?

    static var value: Int {
        if let cached { return cached }
        let n = merged(
            keychain: Keychain.get(Storage.Keys.questionsAsked),
            defaults: UserDefaults.standard.integer(forKey: Storage.Keys.questionsAsked))
        cached = n
        return n
    }

    static func merged(keychain: String?, defaults: Int) -> Int {
        max(0, keychain.flatMap { Int($0) } ?? 0, defaults)
    }

    static func add() { set(value + 1) }

    static func set(_ n: Int) {
        cached = n
        UserDefaults.standard.set(n, forKey: Storage.Keys.questionsAsked)
        Keychain.set(String(n), for: Storage.Keys.questionsAsked)
    }
}

/// 購買頁那份目錄（多米 2026-12-25 選甲）：整本相書有哪幾章、哪幾章已經看得到、買了會看到什麼。
/// 有報告就照這份報告寫：這次沒看的，買之前先講，免得買了才發現看不到
struct PaywallOffer {
    struct Chapter: Equatable, Identifiable {
        let number: String
        let title: String
        var detail: String?
        /// 免費就看得到
        var free = false
        /// 只看得到一部分時右邊的小標，例如「3 件有 1 件」
        var badge: String?
        var id: String { title }
    }

    let chapters: [Chapter]
    /// 買了也看不到的，放在目錄上面
    let warning: String?

    /// asks：問古書開通了沒。還沒開通就不列進去賣
    init(report: Report?, asks: Bool) {
        let fortunes = report?.fortunes ?? []
        let seen = fortunes.filter { $0.status != .unjudged }.map(\.palace.topic)
        let unseen = fortunes.filter { $0.status == .unjudged }.map(\.palace.topic)

        var fortune = Chapter(number: "三", title: "運勢", detail: "錢財、整體運勢、兄弟朋友")
        if !fortunes.isEmpty {
            if unseen.isEmpty {
                fortune.detail = seen.joined(separator: "、")
            } else if seen.isEmpty {
                fortune.detail = "這次都沒看"
                fortune.badge = "這次沒看"
            } else {
                fortune.detail = "這次只看得到" + seen.joined(separator: "、")
                fortune.badge = "\(fortunes.count) 件有 \(seen.count) 件"
            }
        }

        var parts = Chapter(number: "四", title: "三段", detail: "臉的上中下，各管人生哪一段")
        let noParts = report != nil && report?.segments == nil
        if noParts { parts.badge = "這次沒看" }

        var others = Chapter(number: "六", title: "其他古書說法", detail: "臉上其他地方，古書另外寫的")
        if let report {
            others.detail = report.others.isEmpty ? "這次沒有對上" : "這次對上 \(report.others.count) 條"
        }

        var list = [
            Chapter(number: "一", title: "臉形", free: true),
            Chapter(number: "二", title: "五官", free: true),
            fortune, parts,
            Chapter(number: "五", title: "流年", detail: "今年和接下來十年走到臉上哪裡，要填生日"),
            others
        ]
        if asks {
            list.append(
                Chapter(
                    number: "加", title: "問古書 \(Paywall.includedQuestions) 題",
                    detail: "免費的 \(Paywall.freeQuestions) 題之外再加"))
        }
        chapters = list

        var missing = unseen
        if noParts { missing.append("三段") }
        warning = missing.isEmpty ? nil : Self.reason(report) + Self.list(missing) + "這次沒看，買了也看不到。"
    }

    /// 沒看是因為掃描前自己勾的、或沒拉髮際線，就把原因寫出來
    private static func reason(_ report: Report?) -> String {
        guard let m = report?.measurement else { return "" }
        var why: [String] = []
        if m.answers.browTattoo { why.append("勾了紋眉或修眉") }
        if m.answers.noseSurgery { why.append("勾了鼻子動過") }
        if report?.segments == nil, !m.hasHair { why.append("沒有拉髮際線") }
        return why.isEmpty ? "" : "你掃描時" + why.joined(separator: "、") + "，"
    }

    /// 「錢財」「整體運勢和兄弟朋友」「錢財、整體運勢和三段」
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: "、") + "和" + last
    }
}
