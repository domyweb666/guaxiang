import Foundation

/// 收費的規則（多米 2026-12-25 定案）：買斷一次付清 NT$150，含問古書 10 題；沒買不能問 AI；
/// 題數用完另外買題包，一包 10 題。臉形、五官免費，運勢、三段、流年、其他古書說法在完整版。
/// 現成的那幾題直接從報告回答，不連網、不算題數，沒買也能點。
/// 買賣本身在 Purchases，這裡只回答「鎖不鎖、還剩幾題」。
enum Paywall {
    static let fullReportProductID = "org.domyweb.guaxiang.full"
    /// 題包：用掉就沒了的那種商品
    static let packProductID = "org.domyweb.guaxiang.questions10"
    static let includedQuestions = 10
    static let packQuestions = 10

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

    /// 總共能問幾題：完整版含 10 題，每買一包題包再加 10 題。沒買的是 0
    static func allowance(purchased: Bool, packs: Int = 0) -> Int {
        (purchased ? includedQuestions : 0) + max(0, packs) * packQuestions
    }

    /// 還剩幾題，不會小於 0
    static func left(asked: Int, purchased: Bool, packs: Int = 0) -> Int {
        max(0, allowance(purchased: purchased, packs: packs) - asked)
    }

    /// 還能問幾題。nil 表示現在不限
    static var questionsLeft: Int? {
        enforced ? left(asked: questionsAsked, purchased: purchased, packs: PackLedger.count) : nil
    }

    /// 沒買完整版，不能自己打字問
    static var needsFull: Bool { questionsLeft == 0 && !purchased }

    /// 買了完整版，題數用完了，可以買題包
    static var needsPack: Bool { questionsLeft == 0 && purchased }

    /// 題數那個小標：「還能問 3 題」。沒買的寫在完整版裡。nil 表示現在不限
    static var questionsNote: String? {
        guard let left = questionsLeft else { return nil }
        return needsFull ? "在完整版裡" : "還能問 \(left) 題"
    }

    /// 不能問時聊天裡顯示的那句，不寫價格
    static var outOfQuestions: String {
        purchased
            ? "題數用完了。再買 \(packQuestions) 題可以繼續問。"
            : "自己打字問在完整版裡，買了可以問 \(includedQuestions) 題。"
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

/// 買了幾包題包。記的是 Apple 那筆交易的編號，同一筆不會算兩次；退款就拿掉。
/// 跟問過幾題一樣，鑰匙圈和一般設定各存一份，重裝不會不見。
/// 之後帳本會搬到中繼站（多米 2026-12-25），這裡到時候只當還沒連上時的備份
enum PackLedger {
    private static var cached: Set<String>?

    static var ids: Set<String> {
        if let cached { return cached }
        let all = merged(
            keychain: Keychain.get(Storage.Keys.packs),
            defaults: UserDefaults.standard.string(forKey: Storage.Keys.packs))
        cached = all
        return all
    }

    static var count: Int { ids.count }

    static func merged(keychain: String?, defaults: String?) -> Set<String> {
        Set(((keychain ?? "") + "," + (defaults ?? "")).split(separator: ",").map(String.init))
    }

    /// 回傳這筆是不是第一次記
    @discardableResult
    static func add(_ id: String) -> Bool {
        var all = ids
        guard all.insert(id).inserted else { return false }
        set(all)
        return true
    }

    static func remove(_ id: String) {
        var all = ids
        guard all.remove(id) != nil else { return }
        set(all)
    }

    static func set(_ all: Set<String>) {
        cached = all
        let text = all.sorted().joined(separator: ",")
        UserDefaults.standard.set(text, forKey: Storage.Keys.packs)
        Keychain.set(text, for: Storage.Keys.packs)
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
                    detail: "自己打字問 AI。用完可以再買，一次 \(Paywall.packQuestions) 題"))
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
