import XCTest

@testable import Guaxiang

/// 假的中繼站：攔下送出去的請求，回事先寫好的字。不連網
final class RelayStub: URLProtocol {
    static var replyStatus = 200
    static var replyBody = "{}"
    /// 送出去的內容，有帶內容的請求一筆一個
    static var sent: [[String: Any]] = []

    static func reset(status: Int = 200, body: String = "{}") {
        replyStatus = status
        replyBody = body
        sent = []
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

    override func startLoading() {
        if let data = Self.content(of: request),
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            Self.sent.append(json)
        }
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: Self.replyStatus, httpVersion: "HTTP/1.1",
                headerFields: ["content-type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.replyBody.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// 題數的帳本搬到中繼站（多米 2026-12-25）：送憑證、讀中繼站回的題數、中繼站不給問時怎麼辦
final class QuotaTests: XCTestCase {
    private static let relay = "https://relay.test/ask"
    private static let suite = "guaxiang.tests.quota"

    private var savedQuota: Quota?
    private var savedPacks: Set<String> = []
    private var savedAcks: Set<String> = []
    private var savedRejects: Set<String> = []
    private var savedAsked = 0

    /// 每一條都從「買了完整版、沒問過、沒有題包、中繼站還沒回過」開始；跑完把手機上原本記的放回去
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
        QuestionCount.set(0)
        lock(true, bought: true)
        RelayStub.reset()
    }

    override func tearDown() {
        QuotaStore.set(savedQuota)
        PackLedger.set(savedPacks)
        PackAcks.set(savedAcks)
        PackRejects.set(savedRejects)
        QuestionCount.set(savedAsked)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.fullVersion)
        UserDefaults().removePersistentDomain(forName: Self.suite)
        super.tearDown()
    }

    private func lock(_ on: Bool, bought: Bool) {
        UserDefaults.standard.set(on, forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.set(bought, forKey: Storage.Keys.fullVersion)
    }

    private func client(full: String? = "FULL.JWS", packs: [String] = ["PACK.JWS"]) -> AskClient {
        AskClient(session: RelayStub.session(), endpoint: Self.relay, proof: { (full: full, packs: packs) })
    }

    private func relayURL() throws -> URL {
        try XCTUnwrap(URL(string: Self.relay))
    }

    private let evidence = [Evidence(id: "E1", title: "臉形", text: "量測：臉長。", key: "wuxing")]

    private func askRelay(_ client: AskClient) async throws -> AskClient.Outcome {
        try await client.viaRelay(try relayURL(), pack: evidence, profile: Profile(), question: "問", history: [])
    }

    // MARK: 讀中繼站回的題數

    func testQuotaDecoding() throws {
        let with = Data(
            #"{"kind":"answer","answer":"好","quota":{"left":7,"allowance":10,"used":3,"packs":["2000000123"]}}"#.utf8)
        XCTAssertEqual(Quota.read(with), Quota(left: 7, allowance: 10, used: 3, packs: ["2000000123"]))
        // 多了 quota 這一格，回答照樣讀得到
        XCTAssertEqual(try JSONDecoder().decode(AskReply.self, from: with), AskReply(kind: .answer, answer: "好"))
        // 中繼站還沒開始記帳：null、沒有這一格，都是不知道，不是 0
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

    /// 中繼站多回的 rejected：可有可無，舊存檔沒有這一格也讀得到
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
        // 中繼站回過：照它的，手機上記的問過幾題不管
        XCTAssertEqual(Paywall.left(asked: 0, purchased: true, packs: [], quota: quota), 4)
        // 沒回過：照手機上記的
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: [], quota: nil), 4)
        XCTAssertEqual(Paywall.left(asked: 3, purchased: true, packs: ["1"], quota: nil), 17)
        // 沒買、沒有題包：一律 0，存著舊的題數也不能問
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: [], quota: quota), 0)
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false, packs: [], quota: nil), 0)
        // 中繼站回負的也不會變負的
        XCTAssertEqual(
            Paywall.left(asked: 0, purchased: true, packs: [], quota: Quota(left: -2, allowance: 10, used: 12, packs: [])),
            0)
    }

    func testFreshPackCountsUntilBooked() {
        let before = Quota(left: 4, allowance: 10, used: 6, packs: [])
        // 剛買的題包，中繼站還沒認帳：先加 10 題頂著
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], quota: before), 14)
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1", "2"], quota: before), 24)
        // 題數用完才買的，不會買了還是 0 題
        let empty = Quota(left: 0, allowance: 10, used: 10, packs: [])
        XCTAssertEqual(Paywall.left(asked: 10, purchased: true, packs: ["1"], quota: empty), 10)
        // 認帳之後不重複加
        let after = Quota(left: 14, allowance: 20, used: 6, packs: ["1"])
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], quota: after), 14)
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], acked: ["1"], quota: after), 14)
        // 認過帳、後來中繼站拿掉的（退款）：不再加
        XCTAssertEqual(Paywall.left(asked: 6, purchased: true, packs: ["1"], acked: ["1"], quota: before), 4)
        // 完整版退款了，題包還在：照中繼站的
        XCTAssertEqual(Paywall.left(asked: 6, purchased: false, packs: ["1"], acked: ["1"], quota: after), 14)
    }

    func testQuestionsLeftReadsWhatIsStored() {
        QuestionCount.set(2)
        XCTAssertEqual(Paywall.questionsLeft, 8)

        Paywall.accept(Quota(left: 3, allowance: 10, used: 7, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 3)
        XCTAssertEqual(Paywall.questionsNote, "還能問 3 題")
        // 手機上問過幾題跟著中繼站對齊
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
        // 中繼站看過那一包還是不認：照它說的，沒題數了
        Paywall.ranOut(Quota(left: 0, allowance: 10, used: 10, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
        XCTAssertFalse(Paywall.needsFull)
        XCTAssertEqual(QuestionCount.value, 10)
        XCTAssertTrue(PackLedger.ids.isEmpty)

        // 沒附題數也要出得來那張卡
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
        // 中繼站還沒回過、照手機算的時候也不算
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
        // "1" 中繼站還沒認帳，先加 10 題頂著；"2" 不算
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

    // MARK: 中繼站沒回題數

    /// 存著上次的題數、這次問成了但中繼站沒回題數：存的那份少一題，畫面的題數才會動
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

        // 中繼站有回的話照它的，不另外減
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
        // 中繼站帳上有的不送
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2", "3"], booked: ["2"]), ["1", "3"])
        XCTAssertEqual(Paywall.packsDue(held: ["1", "2"], booked: ["1", "2"]), [])
        // 手機上記過「認過帳」、中繼站的帳卻沒有（帳掉了）：照樣送，讓它補回去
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

    func testPacksDueStopsAtLimit() {
        let many = (1...30).map { String($0) }
        let due = Paywall.packsDue(held: many, booked: nil)
        XCTAssertEqual(due.count, Paywall.packSendLimit)
        XCTAssertEqual(due, Array(many.prefix(20)))
        // 帳上有的不佔名額
        XCTAssertEqual(Paywall.packsDue(held: many, booked: Array(many.prefix(15))), Array(many.suffix(15)))
    }

    // MARK: 送出去的東西

    func testRelayBodyCarriesEntitlement() async throws {
        RelayStub.reset(
            body: #"{"kind":"answer","answer":"好［E1］","quota":{"left":9,"allowance":10,"used":1,"packs":["77"]}}"#)
        let got = try await askRelay(client())
        XCTAssertEqual(got.reply, AskReply(kind: .answer, answer: "好［E1］"))
        XCTAssertEqual(got.quota, Quota(left: 9, allowance: 10, used: 1, packs: ["77"]))

        let body = try XCTUnwrap(RelayStub.sent.last)
        let entitlement = try XCTUnwrap(body["entitlement"] as? [String: Any])
        XCTAssertEqual(entitlement["full"] as? String, "FULL.JWS")
        XCTAssertEqual(entitlement["packs"] as? [String], ["PACK.JWS"])
        // 原本那幾格照舊
        XCTAssertEqual(body["question"] as? String, "問")
        XCTAssertEqual((body["pack"] as? [[String: Any]])?.first?["id"] as? String, "E1")
        XCTAssertNotNil(body["profile"])
        XCTAssertNotNil(body["history"])
        XCTAssertNil(body["balance"])
    }

    /// 沒買完整版：full 那一格不送，packs 照樣是清單
    func testRelayBodyWithoutFull() async throws {
        RelayStub.reset(body: #"{"kind":"answer","answer":"好［E1］"}"#)
        let got = try await askRelay(client(full: nil, packs: []))
        // 中繼站沒回題數：不知道，不是 0
        XCTAssertNil(got.quota)
        let entitlement = try XCTUnwrap(RelayStub.sent.last?["entitlement"] as? [String: Any])
        XCTAssertNil(entitlement["full"])
        XCTAssertEqual(entitlement["packs"] as? [String], [])
    }

    /// 連電腦那條路不帶憑證，回來的也不讀題數
    func testBridgeBodyHasNoEntitlement() async throws {
        // 開發版會先敲門（/ping 要回電腦的名字），所以名字也放進去
        RelayStub.reset(
            body: #"{"name":"mac","kind":"answer","answer":"好［E1］","quota":{"left":1,"allowance":10,"used":9,"packs":[]}}"#
        )
        let token = String(repeating: "a1", count: 16)
        let bridge = try XCTUnwrap(ClaudeBridge("http://192.168.0.2:8790/ask?t=\(token)"))
        let reply = try await client().viaBridge(
            bridge, pack: evidence, profile: Profile(), question: "問", history: [])
        XCTAssertEqual(reply, AskReply(kind: .answer, answer: "好［E1］"))
        let body = try XCTUnwrap(RelayStub.sent.last)
        XCTAssertEqual(body["question"] as? String, "問")
        XCTAssertNil(body["entitlement"])
    }

    func testBalanceRequest() async throws {
        RelayStub.reset(body: #"{"quota":{"left":12,"allowance":20,"used":8,"packs":["77"]}}"#)
        let url = try relayURL()
        let got = try await client().balance(url, entitlement: (full: "FULL.JWS", packs: ["PACK.JWS"]))
        XCTAssertEqual(got, Quota(left: 12, allowance: 20, used: 8, packs: ["77"]))
        let body = try XCTUnwrap(RelayStub.sent.last)
        XCTAssertEqual(body["balance"] as? Bool, true)
        let entitlement = try XCTUnwrap(body["entitlement"] as? [String: Any])
        XCTAssertEqual(entitlement["full"] as? String, "FULL.JWS")
        XCTAssertEqual(entitlement["packs"] as? [String], ["PACK.JWS"])
        XCTAssertNil(body["question"])

        // 中繼站還沒開始記帳
        for text in [#"{"quota":null}"#, "{}"] {
            RelayStub.reset(body: text)
            let none = try await client().balance(url, entitlement: (full: "FULL.JWS", packs: []))
            XCTAssertNil(none, text)
        }
    }

    // MARK: 中繼站不給問

    func testRefusals() async throws {
        let full = Quota(left: 0, allowance: 10, used: 10, packs: [])
        let cases: [(code: String, message: String, body: String, quota: Quota?)] = [
            (
                AskError.outOfQuestions, "題數用完了，再買一包可以繼續問。",
                #"{"error":"題數用完了，再買一包可以繼續問。","code":"out_of_questions","quota":{"left":0,"allowance":10,"used":10,"packs":[]}}"#,
                full
            ),
            (
                AskError.noEntitlement, "要先買完整版才能問。",
                #"{"error":"要先買完整版才能問。","code":"no_entitlement"}"#, nil
            ),
            (
                AskError.badReceipt, "購買紀錄對不上，請按恢復購買再試一次。",
                #"{"error":"購買紀錄對不上，請按恢復購買再試一次。","code":"bad_receipt"}"#, nil
            )
        ]
        for want in cases {
            RelayStub.reset(status: 402, body: want.body)
            do {
                _ = try await askRelay(client())
                XCTFail("應該被擋：\(want.code)")
            } catch {
                guard case .refused(let message, let code, let quota)? = error as? AskError else {
                    XCTFail("\(want.code)：\(error)")
                    continue
                }
                XCTAssertEqual(message, want.message)
                XCTAssertEqual(code, want.code)
                XCTAssertEqual(quota, want.quota)
                // 對話裡顯示的就是中繼站給的那一句
                XCTAssertEqual(error.localizedDescription, want.message)
            }
        }

        // 查題數被擋也一樣
        RelayStub.reset(status: 402, body: cases[0].body)
        do {
            _ = try await client().balance(try relayURL(), entitlement: (full: nil, packs: []))
            XCTFail("應該被擋")
        } catch {
            guard case .refused(_, let code, let quota)? = error as? AskError else { return XCTFail("\(error)") }
            XCTAssertEqual(code, AskError.outOfQuestions)
            XCTAssertEqual(quota, full)
        }

        // 其他的錯不是「不給問」
        RelayStub.reset(status: 500, body: #"{"error":"中繼站出錯了。"}"#)
        do {
            _ = try await askRelay(client())
            XCTFail("應該失敗")
        } catch {
            guard case .server(let message)? = error as? AskError else { return XCTFail("\(error)") }
            XCTAssertEqual(message, "中繼站出錯了。")
        }
    }

    /// 整條路走一次：問了被中繼站說題數用完，題數存下來、那一則顯示中繼站的字、畫面會出現買題包那張卡
    @MainActor
    func testOutOfQuestionsInChat() async throws {
        try XCTSkipIf(ClaudeBridge.current != nil, "這台機器有連電腦，問古書不會走中繼站")
        let message = "題數用完了，再買一包可以繼續問。"
        RelayStub.reset(
            status: 402,
            body: #"{"error":"題數用完了，再買一包可以繼續問。","code":"out_of_questions","quota":{"left":0,"allowance":10,"used":10,"packs":[]}}"#
        )
        let bundle = Bundle(for: QuotaTests.self)
        let rules = try Rules.decode(Data(contentsOf: try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))))
        let report = Report(measurement: Sample.measurement(rulesVersion: rules.version), rules: rules)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suite))
        let chat = AskChat(
            report: report, storage: Storage(directory: folder), client: client(packs: []),
            shop: Purchases(defaults: defaults))

        XCTAssertEqual(Paywall.questionsLeft, 10)
        chat.send("眉毛古書怎麼說？")
        for _ in 0..<100 where chat.busy { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(chat.busy)
        XCTAssertEqual(chat.entries.last?.error, message)
        XCTAssertEqual(QuotaStore.value, Quota(left: 0, allowance: 10, used: 10, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
        // 送出去的那一筆有帶憑證
        let entitlement = try XCTUnwrap(RelayStub.sent.last?["entitlement"] as? [String: Any])
        XCTAssertEqual(entitlement["full"] as? String, "FULL.JWS")
    }
}
