import Foundation

/// 一份報告的問答：問題、回答、沒問成的原因，跟送出和取消。
/// 畫面收掉時這個物件跟著沒了，還在等的那一題就取消；下次打開會看到問題還在，可以重試
@MainActor
final class AskChat: ObservableObject {
    @Published private(set) var entries: [ChatEntry] = []
    @Published private(set) var busy = false

    /// 前情提要帶幾輪
    nonisolated private static let remember = 3
    nonisolated static let stopped = "你按了停止。"
    nonisolated static let interrupted = "上次還沒等到回答就離開了。"

    private let report: Report
    private let storage: Storage
    private let client: AskClient
    /// 題數變了要跟它講，畫面才會重畫
    private let shop: Purchases
    private var task: Task<Void, Never>?
    /// 沒買完整版也看得到的依據。舊回答引用了別的，就是鎖住的內容
    private lazy var freePack = Pack.build(report, profile: nil, locked: true)
    private var checked: [UUID: Bool] = [:]

    init(report: Report, storage: Storage = .shared, client: AskClient = AskClient(), shop: Purchases? = nil) {
        self.report = report
        self.storage = storage
        self.client = client
        self.shop = shop ?? Purchases.shared
        if let log = storage.load(ChatLog.self, from: .chat), log.reportWhen == report.measurement.when {
            entries = Self.settled(log.entries)
        }
    }

    deinit {
        task?.cancel()
    }

    /// 存檔裡還在等的，代表上次等到一半就離開了
    nonisolated static func settled(_ saved: [ChatEntry]) -> [ChatEntry] {
        saved.map { entry in
            var out = entry
            if out.waiting { out.error = interrupted }
            return out
        }
    }

    /// 畫面上顯示的那一則。收費打開前問的、退款之前問的，講到鎖住內容的換成「在完整版裡」；存檔不動，買了就回來
    func shown(_ entry: ChatEntry) -> ChatEntry {
        guard hides(entry) else { return entry }
        var out = entry
        out.pack = freePack
        out.showLocked()
        return out
    }

    private func hides(_ entry: ChatEntry) -> Bool {
        guard report.hasLocks, let reply = entry.reply else { return false }
        if let known = checked[entry.id] { return known }
        let cited = Set(AskReply.citeOrder(reply.pieces(validIDs: Set(entry.pack.map(\.id)))))
        let free = Set(freePack.map(\.key))
        let result = entry.pack.contains { cited.contains($0.id) && !free.contains($0.key) }
        checked[entry.id] = result
        return result
    }

    /// 拿掉一則（買了之後把「在完整版裡」那一題重問）
    func remove(_ id: UUID) {
        guard !busy else { return }
        entries.removeAll { $0.id == id }
        save()
    }

    /// 這一題之前、問成了的那幾輪。跑題的不帶
    nonisolated static func history(before id: UUID, in entries: [ChatEntry]) -> [Prompt.Exchange] {
        let past = entries.prefix(while: { $0.id != id }).compactMap(\.exchange)
        return Array(Prompt.usable(past).suffix(remember))
    }

    func send(_ text: String) {
        guard !busy else { return }
        let entry = ChatEntry(q: text, a: "", pack: [], t: Date())
        entries.append(entry)
        run(entry.id)
    }

    /// 常問的那幾題直接從報告回答：不連網、不算題數、不用先同意。答得了就放進對話、回 true；
    /// 答不了回 false，畫面照舊走問 AI 的流程（要同意那一步不能跳過）
    func answerLocally(_ text: String) -> Bool {
        guard !busy else { return false }
        let profile = (storage.load(Profile.self, from: .profile) ?? Profile()).forAsk()
        guard LocalAnswer.covers(text, report: report, hasAge: profile.age != nil) else { return false }
        let pack = Pack.build(report, profile: profile, locked: report.hasLocks)
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        guard let reply = LocalAnswer.reply(text, report: report, pack: pack, age: profile.age, year: year) else {
            return false
        }
        var entry = ChatEntry(q: text, a: reply.answer, pack: pack, t: Date())
        entry.kind = reply.kind
        entry.local = true
        entries.append(entry)
        save()
        return true
    }

    func retry(_ id: UUID) {
        guard !busy, let i = index(id) else { return }
        entries[i].error = nil
        run(id)
    }

    func stop() {
        task?.cancel()
    }

    func clear() {
        task?.cancel()
        task = nil
        busy = false
        entries = []
        storage.remove(.chat)
    }

    private func index(_ id: UUID) -> Int? {
        entries.firstIndex { $0.id == id }
    }

    /// 手機上算出來沒題數，要不要先擋下來。這兩種不擋，交給伺服器決定：
    /// - 送過的那一則（有編號）重試：題數可能就是它扣掉的，伺服器 24 小時內會重答，不會再扣
    /// - 還有題包沒記到帳上：送之前會先對帳，對完就有題數
    func blocked(_ id: UUID? = nil) -> Bool {
        guard let left = Paywall.questionsLeft, left <= 0 else { return false }
        if let id, let i = index(id), entries[i].request != nil { return false }
        return !Paywall.hasLoosePacks
    }

    private func run(_ id: UUID) {
        guard let i = index(id) else { return }
        if blocked(id) {
            entries[i].error = Paywall.outOfQuestions
            save()
            return
        }
        // 每一題都重讀簡介：可能剛在設定裡改過
        let profile = (storage.load(Profile.self, from: .profile) ?? Profile()).forAsk()
        let pack = Pack.build(report, profile: profile, locked: report.hasLocks)
        entries[i].pack = pack
        // 這一題的編號存在對話裡：斷線、按停止、關掉 app 再重試都是同一個，不會多扣一題
        let storage = storage
        let ticket = AskTicket(entries[i].request ?? AskTicket.fresh()) { [weak self] request in
            if let self {
                self.keep(request, for: id)
            } else {
                AskChat.keep(request, for: id, in: storage)
            }
        }
        entries[i].request = ticket.id
        save()
        let question = entries[i].q
        // 鎖住的內容不跟著前情提要送出去；「在完整版裡」那種回答對下一題沒用
        let history = Self.history(before: id, in: entries.filter { $0.id == id || !($0.onlyLocked || hides($0)) })
        let client = client
        busy = true
        task = Task { [weak self] in
            do {
                let got = try await client.answer(
                    pack: pack, profile: profile, question: question, history: history, ticket: ticket)
                guard !Task.isCancelled else { throw CancellationError() }
                self?.finish(id, reply: got.reply, quota: got.quota)
            } catch {
                let cancelled =
                    Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled, case .refused(_, let code, let quota)? = error as? AskError {
                    self?.refused(code: code, quota: quota)
                }
                self?.finish(id, error: cancelled ? Self.stopped : error.localizedDescription)
            }
        }
    }

    /// 伺服器說舊的編號不能再用時會換一個。送出去之前就要存進檔案，之後關掉 app 再重試才是同一個
    private func keep(_ request: String, for id: UUID) {
        guard let i = index(id), entries[i].request != request else { return }
        entries[i].request = request
        save()
    }

    /// 同一件事，對話那個物件已經收掉的時候直接改檔案
    static func keep(_ request: String, for id: UUID, in storage: Storage) {
        guard var log = storage.load(ChatLog.self, from: .chat),
            let i = log.entries.firstIndex(where: { $0.id == id })
        else { return }
        log.entries[i].request = request
        storage.save(log, to: .chat)
    }

    /// 伺服器不給問。題數用完：記成 0，畫面會出現「再買 10 題」那張卡；
    /// 沒買或退款了：畫面會出現「看完整版」那張卡，順便重新問一次 Apple 買了沒。
    /// 這一則顯示的字是伺服器給的那一句
    private func refused(code: String?, quota: Quota?) {
        switch code ?? "" {
        case AskError.usedUp:
            Paywall.ranOut(quota)
            shop.quotaChanged()
            // 再跟伺服器查一次：剛買的題包可能還沒送到，或帳其實還有。
            // 只查這一次，查回來還是 0 就停，不會一直問
            shop.kickSync()
        case AskError.needsPurchase:
            Paywall.denied = true
            shop.quotaChanged()
            let shop = shop
            Task { await shop.refresh() }
        default:
            break
        }
    }

    /// quota 是伺服器這次順便回的題數，沒回就是 nil
    private func finish(_ id: UUID, reply: AskReply? = nil, quota: Quota? = nil, error: String? = nil) {
        // 開新對話時已經清掉的那一則，回來了也不理
        guard let i = index(id) else { return }
        busy = false
        task = nil
        if let reply {
            entries[i].kind = reply.kind
            entries[i].a = reply.answer
            // 只講到「在完整版裡」的不算一題。AI 有時會說成「古書沒講到」，統一換成同一句
            if entries[i].onlyLocked {
                entries[i].showLocked()
                // 伺服器有回題數的話照它的記
                if let quota { Paywall.accept(quota) }
            } else {
                Paywall.noteAsked(quota: quota)
            }
            // 伺服器這次沒回題數、但手機存著上次的：那一份剛被減了一題，也要讓畫面重畫
            if quota != nil || QuotaStore.value != nil { shop.quotaChanged() }
        } else {
            entries[i].error = error
        }
        save()
    }

    private func save() {
        storage.save(ChatLog(reportWhen: report.measurement.when, entries: entries), to: .chat)
    }
}
