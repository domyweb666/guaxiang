import XCTest

@testable import Guaxiang

/// 假的伺服器：攔下送出去的請求，回事先寫好的字。不連網。
/// App Attest 註冊那兩步自己會回好，記在 paths 裡，不算在 sent 裡
final class RelayStub: URLProtocol {
    enum Answer {
        case reply(Int, String)
        case fail(URLError.Code)
    }

    /// 送出去的一筆
    struct Call {
        let path: String
        /// 名字一律小寫：標頭不分大小寫，系統可能改成 X-App-Key
        let headers: [String: String]
        let bytes: Data
    }

    static var replyStatus = 200
    static var replyBody = "{}"
    /// 先照這份一個一個回，用完了才用上面那個固定的
    static var script: [Answer] = []
    /// 送出去的內容，有帶內容的請求一筆一個
    static var sent: [[String: Any]] = []
    static var calls: [Call] = []
    /// 註冊那兩步也算在內的路徑，照送的順序
    static var paths: [String] = []
    /// 每收到一筆就叫一次，在回覆之前
    static var onSend: (@Sendable ([String: Any]) -> Void)?

    static func reset(status: Int = 200, body: String = "{}", script: [Answer] = []) {
        replyStatus = status
        replyBody = body
        Self.script = script
        sent = []
        calls = []
        paths = []
        onSend = nil
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RelayStub.self]
        return URLSession(configuration: config)
    }

    /// URLSession 把內容改成串流交過來，httpBody 會是空的
    private static func content(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private static func answer(to request: URLRequest) -> Answer {
        let path = request.url?.path ?? ""
        paths.append(path)
        if path == "/v1/attest/challenge" { return .reply(200, #"{"ok":true,"challenge":"abc.def"}"#) }
        if path == "/v1/attest/register" { return .reply(200, #"{"ok":true}"#) }
        if let data = content(of: request),
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            sent.append(json)
            onSend?(json)
            let headers = (request.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) }
            calls.append(Call(path: path, headers: Dictionary(headers) { $1 }, bytes: data))
        }
        return script.isEmpty ? .reply(replyStatus, replyBody) : script.removeFirst()
    }

    override func startLoading() {
        switch Self.answer(to: request) {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .reply(let status, let body):
            guard let url = request.url,
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["content-type": "application/json"])
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

/// 題數的帳本搬到伺服器（多米 2026-12-25）：送憑證、讀伺服器回的題數、伺服器不給問時怎麼辦
final class QuotaTests: XCTestCase {
    private static let suite = "guaxiang.tests.quota"

    private var savedQuota: Quota?
    private var savedPacks: Set<String> = []
    private var savedAcks: Set<String> = []
    private var savedRejects: Set<String> = []
    private var savedAsked = 0

    /// 每一條都從「買了完整版、沒問過、沒有題包、伺服器還沒回過」開始；跑完把手機上原本記的放回去
    override func setUp() {
        super.setUp()
        savedQuota = QuotaStore.value
        savedPacks = PackLedger.ids
        savedAcks = PackAcks.ids
        savedAsked = QuestionCount.value
        savedRejects = PackRejects.ids
        QuotaStore.set(nil)
        PackLedger.set([])
        PackAcks.set([])
        PackRejects.set([])
        PackSilent.reset()
        QuestionCount.set(0)
        Paywall.denied = false
        UserDefaults().removePersistentDomain(forName: Self.suite)
        lock(true, bought: true)
        RelayStub.reset()
    }

    override func tearDown() {
        QuotaStore.set(savedQuota)
        PackLedger.set(savedPacks)
        PackAcks.set(savedAcks)
        PackRejects.set(savedRejects)
        QuestionCount.set(savedAsked)
        PackSilent.reset()
        Paywall.denied = false
        UserDefaults.standard.removeObject(forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.fullVersion)
        UserDefaults().removePersistentDomain(forName: Self.suite)
        super.tearDown()
    }

    private func lock(_ on: Bool, bought: Bool) {
        UserDefaults.standard.set(on, forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.set(bought, forKey: Storage.Keys.fullVersion)
    }

    private func server(ready: Bool = true) throws -> AskServer {
        let attest = FakeAttest()
        attest.isSupported = ready
        return AskServer(
            session: RelayStub.session(), base: "https://ask.test", attest: attest,
            defaults: try XCTUnwrap(UserDefaults(suiteName: Self.suite)), account: { FakeAttest.account },
            pause: { _ in })
    }

    private func client(full: String? = "FULL.JWS", ready: Bool = true) throws -> AskClient {
        AskClient(
            session: RelayStub.session(), server: try server(ready: ready), prepare: {}, proof: { full })
    }

    private let evidence = [Evidence(id: "E1", title: "臉形", text: "量測：臉長。", key: "wuxing")]

    private func askServer(_ client: AskClient, ticket: AskTicket = AskTicket()) async throws -> AskClient.Outcome {
        try await client.viaServer(
            pack: evidence, profile: Profile(), question: "問", history: [Prompt.Exchange(q: "前", a: "後", kind: .answer)],
            ticket: ticket)
    }

    /// 拿真的規則和範例數字開一段對話
    @MainActor
    private func openChat(_ client: AskClient, folder: URL) throws -> AskChat {
        let bundle = Bundle(for: QuotaTests.self)
        let rules = try Rules.decode(Data(contentsOf: try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))))
        let report = Report(measurement: Sample.measurement(rulesVersion: rules.version), rules: rules)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suite))
        return AskChat(
            report: report, storage: Storage(directory: folder), client: client,
            shop: Purchases(defaults: defaults, server: try server()))
    }

    @MainActor
    private func settle(_ chat: AskChat) async throws {
        for _ in 0..<100 where chat.busy { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(chat.busy)
    }

    // MARK: 讀伺服器回的題數

    func testQuotaDecoding() throws {
        let with = Data(
            #"{"kind":"answer","answer":"好","quota":{"left":7,"allowance":10,"used":3,"packs":["2000000123"]}}"#.utf8)
        XCTAssertEqual(Quota.read(with), Quota(left: 7, allowance: 10, used: 3, packs: ["2000000123"]))
        // 多了 quota 這一格，回答照樣讀得到
        XCTAssertEqual(try JSONDecoder().decode(AskReply.self, from: with), AskReply(kind: .answer, answer: "好"))
        // 伺服器還沒開始記帳：null、沒有這一格，都是不知道，不是 0
        XCTAssertNil(Quota.read(Data(#"{"kind":"answer","answer":"好","quota":null}"#.utf8)))
        XCTAssertNil(Quota.read(Data(#"{"kind":"answer","answer":"好"}"#.utf8)))
        XCTAssertNil(Quota.read(Data(#"{"quota":{"left":"很多"}}"#.utf8)))
        XCTAssertNil(Quota.read(Data("壞掉".utf8)))
    }

    func testQuotaStoreKeepsAndClears() {
        XCTAssertNil(QuotaStore.value)
        let quota = Quota(left: 4, allowance: 20, used: 16, packs: ["31", "32"])
        QuotaStore.set(quota)
        XCTAssertEqual(QuotaStore.value, quota)
        XCTAssertEqual(QuotaStore.decode(UserDefaults.standard.string(forKey: Storage.Keys.quota)), quota)
        XCTAssertNil(QuotaStore.decode("壞掉"))
        XCTAssertNil(QuotaStore.decode(nil))
        QuotaStore.set(nil)
        XCTAssertNil(QuotaStore.value)
        XCTAssertNil(UserDefaults.standard.string(forKey: Storage.Keys.quota))
    }

    /// 伺服器多回的 rejected：可有可無，舊存檔沒有這一格也讀得到
    func testQuotaDecodesRejected() throws {
        let with = Data(#"{"quota":{"left":7,"allowance":10,"used":3,"packs":["1"],"rejected":["8","9"]}}"#.utf8)
        let got = try XCTUnwrap(Quota.read(with))
        XCTAssertEqual(got.rejected, ["8", "9"])
        XCTAssertEqual(got, Quota(left: 7, allowance: 10, used: 3, packs: ["1"], rejected: ["8", "9"]))
        // 有沒有拒收算不一樣的題數
        XCTAssertNotEqual(got, Quota(left: 7, allowance: 10, used: 3, packs: ["1"]))

        // 沒有這一格、是 null、長得不對：都當空的，其他幾格照讀
        let plain = Quota(left: 7, allowance: 10, used: 3, packs: ["1"])
        XCTAssertEqual(plain.rejected, [])
        for text in [
            #"{"quota":{"left":7,"allowance":10,"used":3,"packs":["1"]}}"#,
            #"{"quota":{"left":7,"allowance":10,"used":3,"packs":["1"],"rejected":null}}"#,
            #"{"quota":{"left":7,"allowance":10,"used":3,"packs":["1"],"rejected":"壞掉"}}"#
        ] {
            XCTAssertEqual(Quota.read(Data(text.utf8)), plain, text)
        }

        // 舊版存的那一份（沒有 rejected）照樣讀得到
        XCTAssertEqual(QuotaStore.decode(#"{"left":4,"allowance":20,"used":16,"packs":["31","32"]}"#),
            Quota(left: 4, allowance: 20, used: 16, packs: ["31", "32"]))
        // 存出去再讀回來一樣
        let full = Quota(left: 1, allowance: 20, used: 19, packs: ["31"], rejected: ["40"])
        let text = try XCTUnwrap(String(data: try JSONEncoder().encode(full), encoding: .utf8))
        XCTAssertEqual(QuotaStore.decode(text), full)
    }

    // MARK: 還剩幾題

    func testLeftFollowsRelayWhenKnown() {
        let quota = Quota(left: 4, allowance: 10, used: 6, packs: [])
        // 伺服器回過：照它的，手機上記的問過幾題不管
        XCTAssertEqual(Paywall.left(asked: 0, purchased: true, packs: [], quota: quota), 4)
        // 沒回過：照手機上記的
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: [], quota: nil), 4)
        XCTAssertEqual(Paywall.left(asked: 3, purchased: true, packs: ["1"], quota: nil), 17)
        // 沒買、沒有題包：一律 0，存著舊的題數也不能問
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: [], quota: quota), 0)
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: [], quota: nil), 0)
        // 伺服器回負的也不會變負的
        XCTAssertEqual(
            Paywall.left(asked: 0, purchased: true, packs: [], quota: Quota(left: -2, allowance: 10, used: 12, packs: [])),
            0)
    }

    func testFreshPackCountsUntilBooked() {
        let before = Quota(left: 4, allowance: 10, used: 6, packs: [])
        // 剛買的題包，伺服器還沒認帳：先加 10 題頂著
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], quota: before), 14)
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1", "2"], quota: before), 24)
        // 題數用完才買的，不會買了還是 0 題
        let empty = Quota(left: 0, allowance: 10, used: 10, packs: [])
        XCTAssertEqual(Paywall.left(asked: 10, purchased: true, packs: ["1"], quota: empty), 10)
        // 認帳之後不重複加
        let after = Quota(left: 14, allowance: 20, used: 6, packs: ["1"])
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], quota: after), 14)
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], acked: ["1"], quota: after), 14)
        // 認過帳、後來伺服器拿掉的（退款）：不再加
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], acked: ["1"], quota: before), 4)
        // 完整版退款了，題包還在：照伺服器的
        XCTAssertEqual(Paywall.left(asked: 6, purchased: false, packs: ["1"], acked: ["1"], quota: after), 14)
    }

    func testQuestionsLeftReadsWhatIsStored() {
        QuestionCount.set(2)
        XCTAssertEqual(Paywall.questionsLeft, 8)

        Paywall.accept(Quota(left: 3, allowance: 10, used: 7, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 3)
        XCTAssertEqual(Paywall.questionsNote, "還能問 3 題")
        // 手機上問過幾題跟著伺服器對齊
        XCTAssertEqual(QuestionCount.value, 7)

        PackLedger.add("55")
        XCTAssertEqual(Paywall.questionsLeft, 13)
        Paywall.accept(Quota(left: 13, allowance: 20, used: 7, packs: ["55"]))
        PackAcks.add(["55"])
        XCTAssertEqual(Paywall.questionsLeft, 13)
        XCTAssertFalse(Paywall.needsPack)

        // 完整版沒了、題包也沒了：存著的題數不能拿來問
        PackLedger.set([])
        lock(true, bought: false)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsFull)

        lock(false, bought: false)
        XCTAssertNil(Paywall.questionsLeft)
    }

    func testRanOutShowsPackCard() {
        PackLedger.add("9")
        XCTAssertEqual(Paywall.questionsLeft, 20)
        // 那一包伺服器還沒看過：付過錢的要留著，先算 10 題，不能叫人再買
        Paywall.ranOut(Quota(left: 0, allowance: 10, used: 10, packs: []))
        XCTAssertEqual(PackLedger.ids, ["9"])
        XCTAssertEqual(Paywall.questionsLeft, 10)
        XCTAssertFalse(Paywall.needsPack)
        // 送過了、伺服器沒說收：題數不算它，出現再買 10 題那張卡，那一包照樣留著
        PackSilent.add(["9"])
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
        XCTAssertFalse(Paywall.needsFull)
        XCTAssertEqual(QuestionCount.value, 10)
        XCTAssertEqual(PackLedger.ids, ["9"])

        // 沒附題數也要出得來那張卡
        PackLedger.set([])
        QuotaStore.set(nil)
        QuestionCount.set(4)
        XCTAssertEqual(Paywall.questionsLeft, 6)
        Paywall.ranOut(nil)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
    }

    // MARK: 拒收的題包

    /// 已經記在別的帳號上的題包不算題數，過渡期的「先加 10 題」也不算
    func testRejectedPackDoesNotCount() {
        let before = Quota(left: 4, allowance: 10, used: 6, packs: [])
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], rejected: ["1"], quota: before), 4)
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1", "2"], rejected: ["1"], quota: before), 14)
        // 伺服器還沒回過、照手機算的時候也不算
        XCTAssertEqual(Paywall.left(asked: 3, purchased: true, packs: ["1", "2"], rejected: ["1"], quota: nil), 17)
        // 沒買完整版、手上只有拒收的那一包：0 題
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: ["1"], rejected: ["1"], quota: before), 0)
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: ["1"], rejected: ["1"], quota: nil), 0)
    }

    /// 收到題數時：拒收的從手機的帳拿掉、記進拒收清單；存下來的那份不留 rejected
    func testAcceptDropsRejectedPacks() {
        PackLedger.set(["1", "2"])
        XCTAssertEqual(Paywall.questionsLeft, 30)
        Paywall.accept(Quota(left: 10, allowance: 10, used: 0, packs: [], rejected: ["2"]))
        XCTAssertEqual(PackLedger.ids, ["1"])
        XCTAssertEqual(PackRejects.ids, ["2"])
        XCTAssertEqual(UserDefaults.standard.string(forKey: Storage.Keys.packsRejected), "2")
        XCTAssertEqual(QuotaStore.value, Quota(left: 10, allowance: 10, used: 0, packs: []))
        // "1" 伺服器還沒認帳，先加 10 題頂著；"2" 不算
        XCTAssertEqual(Paywall.questionsLeft, 20)

        // 拒收的又被記回手機的帳（不該發生），題數也不算它
        PackLedger.add("2")
        XCTAssertEqual(Paywall.questionsLeft, 20)

        // 之後的回應沒有 rejected：拒收清單還在
        Paywall.accept(Quota(left: 20, allowance: 20, used: 0, packs: ["1"]))
        XCTAssertEqual(PackRejects.ids, ["2"])
        XCTAssertEqual(Paywall.questionsLeft, 20)

        // 帳上有的不算拒收
        Paywall.accept(Quota(left: 20, allowance: 20, used: 0, packs: ["1"], rejected: ["1", "3"]))
        XCTAssertEqual(PackRejects.ids, ["2", "3"])
        XCTAssertTrue(PackLedger.ids.contains("1"))
    }

    /// 題數用完那條路附的題數裡有拒收的，一樣要記
    func testRanOutKeepsRejects() {
        PackLedger.set(["5"])
        Paywall.ranOut(Quota(left: 0, allowance: 10, used: 10, packs: [], rejected: ["5"]))
        XCTAssertEqual(PackRejects.ids, ["5"])
        XCTAssertTrue(PackLedger.ids.isEmpty)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
    }

    // MARK: 伺服器沒回題數

    /// 存著上次的題數、這次問成了但伺服器沒回題數：存的那份少一題，畫面的題數才會動
    func testNoteAskedWithoutQuotaCountsDown() {
        // noteAsked 會順便記成就（問過幾題），跑完把成就的存檔放回去。鍵名跟 Achievements 裡的一樣
        let keys = ["achievements.unlocked", "achievements.fresh", "achievements.log"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value {
                    UserDefaults.standard.set(value, forKey: key)
                } else {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        }

        Paywall.accept(Quota(left: 2, allowance: 10, used: 8, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 2)

        Paywall.noteAsked(quota: nil)
        XCTAssertEqual(QuotaStore.value, Quota(left: 1, allowance: 10, used: 9, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 1)
        XCTAssertEqual(QuestionCount.value, 9)
        // 有存到，不是只改記憶體
        XCTAssertEqual(
            QuotaStore.decode(UserDefaults.standard.string(forKey: Storage.Keys.quota)),
            Quota(left: 1, allowance: 10, used: 9, packs: []))

        Paywall.noteAsked(quota: nil)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        // 不會變負的
        Paywall.noteAsked(quota: nil)
        XCTAssertEqual(QuotaStore.value, Quota(left: 0, allowance: 10, used: 11, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 0)

        // 伺服器有回的話照它的，不另外減
        Paywall.noteAsked(quota: Quota(left: 5, allowance: 20, used: 15, packs: ["1"]))
        XCTAssertEqual(QuotaStore.value, Quota(left: 5, allowance: 20, used: 15, packs: ["1"]))

        // 沒存過題數：照舊只有手機自己加一，不會憑空存一份
        QuotaStore.set(nil)
        QuestionCount.set(3)
        Paywall.noteAsked(quota: nil)
        XCTAssertNil(QuotaStore.value)
        XCTAssertEqual(QuestionCount.value, 4)
        XCTAssertEqual(Paywall.questionsLeft, 6)
    }

    // MARK: 要送哪些題包

    func testPacksDueFollowsRelayBooks() {
        // 還沒存過題數：手上的全部送
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2", "3"], booked: nil), ["1", "2", "3"])
        // 伺服器帳上有的不送
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2", "3"], booked: ["2"]), ["1", "3"])
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2"], booked: ["1", "2"]), [])
        // 手機上記過「認過帳」、伺服器的帳卻沒有（帳掉了）：照樣送，讓它補回去
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2"], acked: ["1", "2"], booked: ["2"]), ["1"])
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2"], acked: ["1", "2"], booked: []), ["1", "2"])
        // 拒收過的不送
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2"], rejected: ["2"], booked: nil), ["1"])
        XCTAssertEqual(Paywall.packsDue(held: ["2"], revoked: ["2"], open: ["2"], rejected: ["2"], booked: ["2"]), [])
        // 同一筆只送一次
        XCTAssertEqual(Paywall.packsDue(held: ["1", "1", "2"], booked: nil), ["1", "2"])
    }

    /// 退款的照原本的規則：還沒說收到的、認過帳的、帳上還有的才送
    func testPacksDueRevoked() {
        XCTAssertEqual(Paywall.packsDue(held: ["1"], revoked: ["1"], booked: nil), [])
        XCTAssertEqual(Paywall.packsDue(held: ["1"], revoked: ["1"], booked: []), [])
        XCTAssertEqual(Paywall.packsDue(held: ["1"], revoked: ["1"], open: ["1"], booked: []), ["1"])
        XCTAssertEqual(Paywall.packsDue(held: ["1"], revoked: ["1"], acked: ["1"], booked: []), ["1"])
        XCTAssertEqual(Paywall.packsDue(held: ["1"], revoked: ["1"], booked: ["1"]), ["1"])
        // 沒退款的和退款的混在一起，順序照手上的
        XCTAssertEqual(
            Paywall.packsDue(held: ["1", "2", "3", "4"], revoked: ["2", "4"], open: ["4"], booked: ["3"]), ["1", "4"])
    }

    /// 規則這邊不限幾包，一次送幾包是 PackSync 的事
    func testPacksDueListsAll() {
        let many = (1...30).map { String($0) }
        XCTAssertEqual(Paywall.packsDue(held: many, booked: nil), many)
        XCTAssertEqual(Paywall.packsDue(held: many, booked: Array(many.prefix(15))), Array(many.suffix(15)))
    }

    // MARK: 送出去的東西

    func testAskBody() async throws {
        RelayStub.reset(
            body: #"{"ok":true,"kind":"answer","answer":"好［E1］","quota":{"left":9,"allowance":10,"used":1,"packs":["77"]}}"#)
        let ticket = AskTicket()
        let got = try await askServer(try client(), ticket: ticket)
        XCTAssertEqual(got.reply, AskReply(kind: .answer, answer: "好［E1］"))
        XCTAssertEqual(got.quota, Quota(left: 9, allowance: 10, used: 1, packs: ["77"]))

        XCTAssertEqual(RelayStub.calls.last?.path, "/v1/ask")
        let body = try XCTUnwrap(RelayStub.sent.last)
        XCTAssertEqual(
            Set(body.keys),
            ["ts", "account", "request_id", "pack", "question", "profile", "history", "full_jws"])
        XCTAssertEqual(body["account"] as? String, FakeAttest.account)
        XCTAssertEqual(body["request_id"] as? String, ticket.id)
        XCTAssertEqual(body["full_jws"] as? String, "FULL.JWS")
        XCTAssertEqual(body["question"] as? String, "問")
        XCTAssertEqual((body["pack"] as? [[String: Any]])?.first.map { Set($0.keys) }, ["id", "title", "text"])
        XCTAssertEqual((body["history"] as? [[String: Any]])?.first?["q"] as? String, "前")
        let sentAt = try XCTUnwrap(body["ts"] as? Int)
        XCTAssertLessThan(abs(sentAt - Int(Date().timeIntervalSince1970)), 60)
    }

    /// 沒買完整版：full_jws 整格不送。伺服器沒回題數是不知道，不是 0
    func testAskBodyWithoutFull() async throws {
        RelayStub.reset(body: #"{"ok":true,"kind":"answer","answer":"好［E1］"}"#)
        let got = try await askServer(try client(full: nil))
        XCTAssertNil(got.quota)
        XCTAssertNil(try XCTUnwrap(RelayStub.sent.last)["full_jws"])
        // 太長的伺服器不收，當成沒有
        _ = try await askServer(try client(full: String(repeating: "x", count: 8001)))
        XCTAssertNil(try XCTUnwrap(RelayStub.sent.last)["full_jws"])
    }

    /// 問之前先把題包記到帳上
    func testPrepareRunsBeforeAsking() async throws {
        RelayStub.reset(body: #"{"ok":true,"kind":"answer","answer":"好［E1］"}"#)
        var asking = try client()
        asking.prepare = { XCTAssertTrue(RelayStub.sent.isEmpty) }
        _ = try await askServer(asking)
        XCTAssertEqual(RelayStub.sent.count, 1)
    }

    /// 連電腦那條路不帶憑證，回來的也不讀題數
    func testBridgeBodyHasNoEntitlement() async throws {
        // 開發版會先敲門（/ping 要回電腦的名字），所以名字也放進去
        RelayStub.reset(
            body: #"{"name":"mac","kind":"answer","answer":"好［E1］","quota":{"left":1,"allowance":10,"used":9,"packs":[]}}"#
        )
        let token = String(repeating: "a1", count: 16)
        let bridge = try XCTUnwrap(ClaudeBridge("http://192.168.0.2:8790/ask?t=\(token)"))
        let reply = try await (try client()).viaBridge(
            bridge, pack: evidence, profile: Profile(), question: "問", history: [])
        XCTAssertEqual(reply, AskReply(kind: .answer, answer: "好［E1］"))
        let body = try XCTUnwrap(RelayStub.sent.last)
        XCTAssertEqual(body["question"] as? String, "問")
        XCTAssertEqual(Set(body.keys), ["pack", "profile", "question", "history"])
        XCTAssertNil(RelayStub.calls.last?.headers["x-app-key"])
    }

    /// 順序：電腦、自己貼的金鑰、伺服器。貼了就用它，格式照舊直接問 Anthropic，伺服器能用也不碰
    func testOwnKeyBeatsServer() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil, "這台機器有連電腦，不會走到這裡")
        let saved = Keychain.get(Storage.Keys.devAPIKey)
        defer {
            if let saved { Keychain.set(saved, for: Storage.Keys.devAPIKey) } else { Keychain.delete(Storage.Keys.devAPIKey) }
        }
        Keychain.set("test-key", for: Storage.Keys.devAPIKey)
        try XCTSkipUnless(AskClient.devKey == "test-key", "這台機器存不了鑰匙圈，或沒開開發工具")

        RelayStub.reset(body: #"{"content":[{"type":"text","text":"{\"kind\":\"answer\",\"answer\":\"好［E1］\"}"}]}"#)
        let own = try await (try client()).answer(pack: evidence, profile: Profile(), question: "問", history: [])
        XCTAssertEqual(own.reply, AskReply(kind: .answer, answer: "好［E1］"))
        XCTAssertNil(own.quota)
        XCTAssertEqual(RelayStub.paths, ["/v1/messages"])
        XCTAssertEqual(try XCTUnwrap(RelayStub.sent.last).keys.sorted(), ["max_tokens", "messages", "model", "system"])

        // 刪掉金鑰才輪到伺服器
        Keychain.delete(Storage.Keys.devAPIKey)
        RelayStub.reset(body: #"{"ok":true,"kind":"answer","answer":"好［E1］"}"#)
        _ = try await (try client()).answer(pack: evidence, profile: Profile(), question: "問", history: [])
        XCTAssertEqual(RelayStub.calls.map(\.path), ["/v1/ask"])
    }

    /// 收費沒打開：伺服器一定說沒買，畫面上又沒地方買，所以當作還沒開通，不送
    func testServerNeedsPaywallOn() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil || AskClient.devKey != nil, "這台機器有連電腦或貼了金鑰")
        let asking = try client()
        XCTAssertTrue(asking.isReady)
        lock(false, bought: true)
        XCTAssertFalse(asking.isReady)
        do {
            _ = try await asking.answer(pack: evidence, profile: Profile(), question: "問", history: [])
            XCTFail("不該送出去")
        } catch {
            guard case .notReady? = error as? AskError else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(RelayStub.paths.isEmpty)
    }

    /// 模擬器做不了 App Attest：就是還沒開通，不會去連
    func testServerNotReadyWithoutAttest() async throws {
        let off = try server(ready: false)
        XCTAssertFalse(off.isReady)
        do {
            _ = try await off.left(full: "FULL.JWS", packs: [])
            XCTFail("不該送出去")
        } catch {
            guard case .notReady? = error as? AskError else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(RelayStub.paths.isEmpty)
    }

    func testLeftRequest() async throws {
        RelayStub.reset(
            body: #"{"ok":true,"quota":{"left":12,"allowance":20,"used":8,"packs":["77"],"rejected":["78"]},"full":true}"#)
        let got = try await (try server()).left(full: "FULL.JWS", packs: ["PACK.JWS"])
        XCTAssertEqual(got, Quota(left: 12, allowance: 20, used: 8, packs: ["77"], rejected: ["78"]))
        XCTAssertEqual(RelayStub.calls.last?.path, "/v1/left")
        let body = try XCTUnwrap(RelayStub.sent.last)
        XCTAssertEqual(Set(body.keys), ["ts", "account", "full_jws", "pack_jws"])
        XCTAssertEqual(body["pack_jws"] as? [String], ["PACK.JWS"])

        _ = try await (try server()).left(full: "FULL.JWS", packs: [])
        XCTAssertNil(try XCTUnwrap(RelayStub.sent.last)["pack_jws"])

        // 讀不到題數就當沒查到，不能存成 0
        RelayStub.reset(body: #"{"ok":true}"#)
        do {
            _ = try await (try server()).left(full: "FULL.JWS", packs: [])
            XCTFail("應該失敗")
        } catch {
            guard case .server? = error as? AskError else { return XCTFail("\(error)") }
        }
    }

    // MARK: 伺服器不給問

    func testRefusals() async throws {
        let cases: [(code: String, message: String)] = [
            (AskError.usedUp, "題數用完了。再買 10 題可以繼續問。"),
            (AskError.needsPurchase, "買完整版才能問古書，含 10 題。")
        ]
        for want in cases {
            RelayStub.reset(status: 402, body: #"{"ok":false,"error":"\#(want.code)","message":"\#(want.message)"}"#)
            do {
                _ = try await askServer(try client())
                XCTFail("應該被擋：\(want.code)")
            } catch {
                guard case .refused(let message, let code, let quota)? = error as? AskError else {
                    XCTFail("\(want.code)：\(error)")
                    continue
                }
                XCTAssertEqual(message, want.message)
                XCTAssertEqual(code, want.code)
                XCTAssertNil(quota)
                // 對話裡顯示的就是伺服器給的那一句
                XCTAssertEqual(error.localizedDescription, want.message)
            }
        }

        // 其他的錯不是「不給問」，字也照伺服器的，不顯示英文代碼
        RelayStub.reset(status: 503, body: #"{"ok":false,"error":"budget","message":"問古書現在不能問，請晚點再試。"}"#)
        do {
            _ = try await askServer(try client())
            XCTFail("應該失敗")
        } catch {
            guard case .server(let message)? = error as? AskError else { return XCTFail("\(error)") }
            XCTAssertEqual(message, "問古書現在不能問，請晚點再試。")
        }
    }

    /// 整條路走一次：伺服器說題數用完、沒附題數，題數記成 0、那一則顯示伺服器的字、畫面會出現買題包那張卡
    @MainActor
    func testUsedUpInChat() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil || AskClient.devKey != nil, "這台機器有連電腦或貼了金鑰，問古書不會走伺服器")
        let message = "題數用完了。再買 10 題可以繼續問。"
        RelayStub.reset(status: 402, body: #"{"ok":false,"error":"quota","message":"\#(message)"}"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try openChat(try client(), folder: folder)

        XCTAssertEqual(Paywall.questionsLeft, 10)
        chat.send("眉毛古書怎麼說？")
        try await settle(chat)
        XCTAssertEqual(chat.entries.last?.error, message)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
        XCTAssertFalse(Paywall.needsFull)
        XCTAssertEqual(QuestionCount.value, 10)
        XCTAssertEqual(try XCTUnwrap(RelayStub.sent.last)["full_jws"] as? String, "FULL.JWS")
    }

    /// 伺服器說沒買（或退款了）：手機以為買了也照沒買處理，出現看完整版那張卡
    @MainActor
    func testNeedsPurchaseInChat() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil || AskClient.devKey != nil, "這台機器有連電腦或貼了金鑰，問古書不會走伺服器")
        let message = "買完整版才能問古書，含 10 題。"
        RelayStub.reset(status: 402, body: #"{"ok":false,"error":"needs_purchase","message":"\#(message)"}"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try openChat(try client(), folder: folder)
        chat.send("眉毛古書怎麼說？")
        try await settle(chat)
        XCTAssertEqual(chat.entries.last?.error, message)
        // 憑證沒有變，就不再送
        XCTAssertEqual(RelayStub.sent.count, 1)
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsFull)
        XCTAssertFalse(Paywall.needsPack)
        // 之後查到有題數就恢復
        Paywall.accept(Quota(left: 10, allowance: 10, used: 0, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 10)
    }

    /// 同一則重試沿用編號，關掉再打開也一樣；伺服器說不能用了才換，換過的存回去
    @MainActor
    func testRetryKeepsRequestID() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil || AskClient.devKey != nil, "這台機器有連電腦或貼了金鑰，問古書不會走伺服器")
        RelayStub.reset(status: 502, body: #"{"ok":false,"error":"bad_output","message":"這次的回答格式不對，請再試一次。"}"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try openChat(try client(), folder: folder)
        chat.send("眉毛古書怎麼說？")
        try await settle(chat)
        let entry = try XCTUnwrap(chat.entries.last)
        let first = try XCTUnwrap(RelayStub.sent.last?["request_id"] as? String)
        XCTAssertEqual(entry.request, first)

        let reopened = try openChat(try client(), folder: folder)
        reopened.retry(entry.id)
        try await settle(reopened)
        XCTAssertEqual(RelayStub.sent.compactMap { $0["request_id"] as? String }, [first, first])

        RelayStub.reset(status: 409, body: #"{"ok":false,"error":"already_done","message":"這一題已經回答過了，重新打一次再問。"}"#)
        reopened.retry(entry.id)
        try await settle(reopened)
        let ids = RelayStub.sent.compactMap { $0["request_id"] as? String }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(ids.first, first)
        XCTAssertNotEqual(ids.last, first)
        // 第二次也不行：再換一個存起來，下次按重試才不會又撞到
        let kept = try XCTUnwrap(reopened.entries.last?.request)
        XCTAssertFalse(ids.contains(kept))
    }
}
