import Foundation

/// 收費的規則（多米 2026-12-25 定案）：買斷一次付清 NT$150，含問古書 10 題；沒買不能問 AI；
/// 題數用完另外買題包，一包 10 題。臉形、五官免費，運勢、三段、流年、其他古書說法在完整版。
/// 現成的那幾題直接從報告回答，不連網、不算題數，沒買也能點。
/// 題數的帳本在伺服器（記在買斷那筆交易上，重裝、換手機恢復購買後題數跟著回來）；
/// 手機上也記一份，伺服器還沒回、連不上時先用。
/// 買賣本身在 Purchases，這裡只回答「鎖不鎖、還剩幾題」。
enum Paywall {
    static let fullReportProductID = "org.domyweb.guaxiang.full"
    /// 題包：用掉就沒了的那種商品
    static let packProductID = "org.domyweb.guaxiang.questions10"
    static let includedQuestions = 10
    static let packQuestions = 10

    /// 收費開關。false 是全部功能都開著，跟還沒接付款以前一樣。
    /// App Store Connect 建好內購項目之後改成 true，同時拿掉 project.yml 的 DEVTOOLS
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

    /// 伺服器說沒買或退款了（402 needs_purchase，或查回來總共 0 題），手機卻以為買了：題數照沒買算，
    /// 帶去看完整版。只記在記憶體裡，重買、恢復、下次打開 app 都重新來過。報告鎖不鎖還是看 Apple 的
    static var denied = false

    /// 總共能問幾題：完整版含 10 題，每買一包題包再加 10 題。沒買的是 0
    static func allowance(purchased: Bool, packs: Int = 0) -> Int {
        (purchased ? includedQuestions : 0) + max(0, packs) * packQuestions
    }

    /// 還剩幾題，不會小於 0
    static func left(asked: Int, purchased: Bool, packs: Int = 0) -> Int {
        max(0, allowance(purchased: purchased, packs: packs) - asked)
    }

    /// 還剩幾題，伺服器回過題數就以它為準；沒回過（quota 是 nil）照手機上記的算。
    /// - 沒買完整版、手上也沒有題包：一律照手機算，就是 0，舊的題數不能拿來問
    /// - 剛買的題包（packs 裡有，伺服器還沒認帳）：先各加 10 題頂著，不會買了還是 0 題
    /// - 認過帳（acked）之後伺服器又拿掉的（退款）：不再加
    /// - 伺服器拒收的（rejected，已經記在別的帳號上）：不算題數
    static func left(
        asked: Int, purchased: Bool, packs: Set<String>, acked: Set<String> = [], rejected: Set<String> = [],
        quota: Quota?
    ) -> Int {
        let mine = packs.subtracting(rejected)
        guard let quota, purchased || !mine.isEmpty else {
            return left(asked: asked, purchased: purchased, packs: mine.count)
        }
        let waiting = mine.subtracting(quota.packs).subtracting(acked).count
        return max(0, quota.left) + waiting * packQuestions
    }

    /// 還能問幾題。nil 表示現在不限
    static var questionsLeft: Int? {
        guard enforced else { return nil }
        if denied { return 0 }
        // 伺服器看過、沒說收不收的，跟認過帳又拿掉的一樣，不先加
        return left(
            asked: questionsAsked, purchased: purchased, packs: PackLedger.ids,
            acked: PackAcks.ids.union(PackSilent.ids), rejected: PackRejects.ids, quota: QuotaStore.value)
    }

    /// 手上還有題包沒記到伺服器的帳上，值得先對一次帳。認過帳又不見的只試一次，試過就不算
    static var hasLoosePacks: Bool {
        !PackLedger.ids.subtracting(QuotaStore.value?.packs ?? []).subtracting(PackRejects.ids)
            .subtracting(PackAcks.ids.intersection(PackSilent.ids)).isEmpty
    }

    /// 一次最多送幾包題包的憑證，伺服器定的。多的由 PackSync 分幾次送
    static let packSendLimit = 2

    /// 還要送哪幾包題包給伺服器，回傳交易編號，順序照 held。
    /// - 沒退款的：伺服器帳上沒有的都送（booked 是 nil 表示還沒存過題數，全部送）。
    ///   認過帳的也送：完整版退款後重買，伺服器要再收到一次憑證，才會把題包搬到新的那筆底下
    /// - 退款的：還沒跟 Apple 說收到的（open）、認過帳的、帳上還有的才送，讓伺服器也拿掉
    /// - 認過帳、再送一次伺服器卻沒說話的（silent）：先不送了，下次打開 app 或完整版換了一筆再試
    /// - 拒收過的不送
    static func packsDue(
        held: [String], revoked: Set<String> = [], open: Set<String> = [], acked: Set<String> = [],
        rejected: Set<String> = [], silent: Set<String> = [], booked: [String]?
    ) -> [String] {
        let onBooks = Set(booked ?? [])
        let again = acked.subtracting(silent)
        var seen = Set<String>()
        var due: [String] = []
        for id in held where !rejected.contains(id) && seen.insert(id).inserted {
            if revoked.contains(id) {
                if open.contains(id) || again.contains(id) || onBooks.contains(id) { due.append(id) }
            } else if !onBooks.contains(id), !acked.contains(id) || again.contains(id) {
                due.append(id)
            }
        }
        return due
    }

    /// 沒買完整版，不能自己打字問
    static var needsFull: Bool { questionsLeft == 0 && (!purchased || denied) }

    /// 買了完整版，題數用完了，可以買題包
    static var needsPack: Bool { questionsLeft == 0 && purchased && !denied }

    /// 題數那個小標：「還能問 3 題」。沒買的寫在完整版裡。nil 表示現在不限
    static var questionsNote: String? {
        guard let left = questionsLeft else { return nil }
        return needsFull ? "在完整版裡" : "還能問 \(left) 題"
    }

    /// 不能問時聊天裡顯示的那句，不寫價格
    static var outOfQuestions: String {
        purchased && !denied
            ? "題數用完了。再買 \(packQuestions) 題可以繼續問。"
            : "自己打字問在完整版裡，買了可以問 \(includedQuestions) 題。"
    }

    /// 問成了一題。quota 是伺服器這次回的題數：有就照它記，手機不另外加一；
    /// 沒有（連電腦、自己貼金鑰、伺服器還沒開始記帳）就手機自己加一
    static func noteAsked(quota: Quota? = nil) {
        if let quota {
            accept(quota)
        } else if enforced {
            // 收費還沒開之前問的不算，免得一打開就沒題數
            QuestionCount.add()
            // 存著伺服器上次回的題數：那一份也跟著少一題，不然畫面的題數會卡住不動
            if var stored = QuotaStore.value {
                stored.left = max(0, stored.left - 1)
                stored.used += 1
                QuotaStore.set(stored)
            }
        }
        Achievements.count(AchievementCatalog.Counter.questions)
    }

    /// 收下伺服器回的題數。手機上「問過幾題」跟著對齊，哪天連不上、退回手機自己算，兩邊才不會差太多。
    /// 伺服器拒收的題包（已經記在別的帳號上）：從手機的帳拿掉、記進拒收清單，之後不算題數也不再送。
    /// 那筆交易跟 Apple 說收到是 Purchases 的事
    static func accept(_ quota: Quota) {
        // 帳上有的就不算拒收
        let refused = Set(quota.rejected).subtracting(quota.packs)
        if !refused.isEmpty {
            PackRejects.add(refused)
            let kept = PackLedger.ids.subtracting(refused)
            if kept != PackLedger.ids { PackLedger.set(kept) }
        }
        // 拒收是這一次的事，已經另外記了，存檔不留
        var stored = quota
        stored.rejected = []
        QuotaStore.set(stored)
        // 總共 0 題就是伺服器認不到完整版（沒買、退款），也沒有題包
        denied = quota.allowance <= 0
        if QuestionCount.value != quota.used { QuestionCount.set(max(0, quota.used)) }
    }

    /// 伺服器說題數用完了（402 quota）。它不附題數，就照手上的把剩幾題記成 0，畫面會出現「再買 10 題」那張卡；
    /// 之後 Purchases 會再查一次，以查回來的為準。
    /// 伺服器還沒認、也沒拒收的題包留著：那是付過錢的，拿掉的話會叫人再買一次。下次對帳會再送
    static func ranOut(_ quota: Quota?) {
        var known =
            quota
            ?? QuotaStore.value
            ?? Quota(left: 0, allowance: 0, used: 0, packs: PackLedger.ids.intersection(PackAcks.ids).sorted())
        if quota == nil {
            known.left = 0
            known.allowance = max(known.allowance, questionsAsked, includedQuestions)
            known.used = known.allowance
        }
        accept(known)
    }
}

/// 伺服器記的題數（/v1/left 和 /v1/ask 回的 quota，欄位名跟那邊一樣，不能改）
struct Quota: Codable, Equatable {
    /// 還剩幾題
    var left: Int
    /// 總共能問幾題
    var allowance: Int
    /// 問過幾題
    var used: Int
    /// 已經記在帳上的題包（Apple 那筆交易的編號）
    var packs: [String]
    /// 這次送去、但不能用的題包：退款了，或已經記在別人身上。/v1/ask 不回這一格、舊存檔沒有這一格，都是空的
    var rejected: [String]

    private enum CodingKeys: String, CodingKey {
        case left, allowance, used, packs, rejected
    }

    init(left: Int, allowance: Int, used: Int, packs: [String], rejected: [String] = []) {
        self.left = left
        self.allowance = allowance
        self.used = used
        self.packs = packs
        self.rejected = rejected
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        left = try box.decode(Int.self, forKey: .left)
        allowance = try box.decode(Int.self, forKey: .allowance)
        used = try box.decode(Int.self, forKey: .used)
        packs = try box.decode([String].self, forKey: .packs)
        // 可有可無；長得不對也當沒有，不能因為這一格讓整份題數讀不到
        rejected = (try? box.decodeIfPresent([String].self, forKey: .rejected)) ?? []
    }

    private struct Envelope: Decodable {
        let quota: Quota?

        private enum CodingKeys: String, CodingKey {
            case quota
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            // 沒有這一格、是 null、長得不對，都當成不知道，不能當成 0
            quota = try? box.decodeIfPresent(Quota.self, forKey: .quota)
        }
    }

    /// 從伺服器的回應裡讀 quota。讀不到就是 nil（不知道）
    static func read(_ data: Data) -> Quota? {
        (try? JSONDecoder().decode(Envelope.self, from: data))?.quota
    }
}

/// 伺服器上次回的題數。跟問過幾題一樣，記憶體、一般設定、鑰匙圈各一份。
/// 沒存過就是 nil：還沒問到伺服器，題數照手機上記的算
enum QuotaStore {
    private static var loaded = false
    private static var cached: Quota?

    static var value: Quota? {
        if loaded { return cached }
        let found =
            decode(UserDefaults.standard.string(forKey: Storage.Keys.quota))
            ?? decode(Keychain.get(Storage.Keys.quota))
        cached = found
        loaded = true
        return found
    }

    static func decode(_ text: String?) -> Quota? {
        guard let text else { return nil }
        return try? JSONDecoder().decode(Quota.self, from: Data(text.utf8))
    }

    /// nil 是清掉（完整版買了、退了，舊的題數不能再用）
    static func set(_ quota: Quota?) {
        cached = quota
        loaded = true
        guard let quota, let data = try? JSONEncoder().encode(quota), let text = String(data: data, encoding: .utf8)
        else {
            UserDefaults.standard.removeObject(forKey: Storage.Keys.quota)
            Keychain.delete(Storage.Keys.quota)
            return
        }
        UserDefaults.standard.set(text, forKey: Storage.Keys.quota)
        Keychain.set(text, for: Storage.Keys.quota)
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
/// 帳本在伺服器（多米 2026-12-25）：這裡是手機上的那一份，剛買完伺服器還沒回、或連不上時先頂著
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

/// 伺服器已經記到帳上的題包。認了帳才能跟 Apple 說收到；
/// 認過之後伺服器又拿掉的（退款），題數不再幫它加。存法跟 PackLedger 一樣
enum PackAcks {
    private static var cached: Set<String>?

    static var ids: Set<String> {
        if let cached { return cached }
        let all = PackLedger.merged(
            keychain: Keychain.get(Storage.Keys.packsAcked),
            defaults: UserDefaults.standard.string(forKey: Storage.Keys.packsAcked))
        cached = all
        return all
    }

    static func add(_ more: Set<String>) {
        let all = ids.union(more)
        if all != ids { set(all) }
    }

    static func remove(_ id: String) {
        var all = ids
        guard all.remove(id) != nil else { return }
        set(all)
    }

    static func set(_ all: Set<String>) {
        cached = all
        let text = all.sorted().joined(separator: ",")
        UserDefaults.standard.set(text, forKey: Storage.Keys.packsAcked)
        Keychain.set(text, for: Storage.Keys.packsAcked)
    }
}

/// 伺服器拒收的題包：那筆已經記在別的帳號上，不算題數、不再送，看到就直接跟 Apple 說收到。
/// 存法跟 PackLedger 一樣
enum PackRejects {
    private static var cached: Set<String>?

    static var ids: Set<String> {
        if let cached { return cached }
        let all = PackLedger.merged(
            keychain: Keychain.get(Storage.Keys.packsRejected),
            defaults: UserDefaults.standard.string(forKey: Storage.Keys.packsRejected))
        cached = all
        return all
    }

    static func add(_ more: Set<String>) {
        let all = ids.union(more)
        if all != ids { set(all) }
    }

    static func set(_ all: Set<String>) {
        cached = all
        let text = all.sorted().joined(separator: ",")
        UserDefaults.standard.set(text, forKey: Storage.Keys.packsRejected)
        Keychain.set(text, for: Storage.Keys.packsRejected)
    }
}

/// 送給伺服器過、它沒說收不收的題包（完整版的憑證無效、測試和正式的混在一起），還有手機拿不出憑證的。
/// 題數先不算它；認過帳的那幾包也不再一直送。只記在記憶體裡：重開 app、完整版換了一筆就重新試
enum PackSilent {
    private(set) static var ids: Set<String> = []
    private static var receipt: String?

    /// 每次對帳前叫，full 是完整版那筆交易的編號
    static func start(_ full: String) {
        if receipt != full { ids = [] }
        receipt = full
    }

    static func add(_ more: Set<String>) { ids.formUnion(more) }

    static func remove(_ some: Set<String>) { ids.subtract(some) }

    static func reset() {
        ids = []
        receipt = nil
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
