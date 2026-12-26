import XCTest

@testable import Guaxiang

/// 送出去的編號，和那一刻檔案裡存的編號
private final class Pairs: @unchecked Sendable {
    var all: [(sent: String?, kept: String?)] = []
}

/// 付過錢的題數不能不見：重試不重扣、對帳失敗不叫人再買、連不到時不會一直送、退款重買題包跟得過去
@MainActor
final class QuestionRescueTests: XCTestCase {
    private static let suite = "guaxiang.tests.rescue"
    private static let answer = #"{"ok":true,"kind":"answer","answer":"好［E1］"}"#
    private static let question = "眉毛古書怎麼說？"

    private var saved: (quota: Quota?, packs: Set<String>, acks: Set<String>, rejects: Set<String>, asked: Int)?
    private var folder = FileManager.default.temporaryDirectory
    /// 手機列得出來的題包
    private var held: [PackSync.Held] = []
    private var finished: [String] = []
    private var fullID = "1"
    /// 問成一題會順便記成就，跑完放回去。鍵名跟 Achievements 裡的一樣
    private static let badges = ["achievements.unlocked", "achievements.fresh", "achievements.log"]
    private var savedBadges: [String: Any] = [:]

    /// 每一條都從「收費打開、買了完整版、沒問過、沒有題包」開始
    override func setUp() async throws {
        saved = (QuotaStore.value, PackLedger.ids, PackAcks.ids, PackRejects.ids, QuestionCount.value)
        for key in Self.badges { savedBadges[key] = UserDefaults.standard.object(forKey: key) }
        clear()
        QuestionCount.set(0)
        UserDefaults().removePersistentDomain(forName: Self.suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        buy(true)
        UserDefaults.standard.set(true, forKey: Storage.Keys.paywallTest)
        RelayStub.reset()
    }

    override func tearDown() async throws {
        clear()
        if let saved {
            QuotaStore.set(saved.quota)
            PackLedger.set(saved.packs)
            PackAcks.set(saved.acks)
            PackRejects.set(saved.rejects)
            QuestionCount.set(saved.asked)
        }
        for key in Self.badges { UserDefaults.standard.set(savedBadges[key], forKey: key) }
        UserDefaults.standard.removeObject(forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.fullVersion)
        UserDefaults().removePersistentDomain(forName: Self.suite)
        try? FileManager.default.removeItem(at: folder)
        RelayStub.reset()
    }

    private func clear() {
        QuotaStore.set(nil)
        PackLedger.set([])
        PackAcks.set([])
        PackRejects.set([])
        PackSilent.reset()
        Paywall.denied = false
    }

    private func buy(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Storage.Keys.fullVersion)
        UserDefaults(suiteName: Self.suite)?.set(on, forKey: Storage.Keys.fullVersion)
    }

    private func server() throws -> AskServer {
        AskServer(
            session: RelayStub.session(), base: "https://ask.test", attest: FakeAttest(),
            defaults: try XCTUnwrap(UserDefaults(suiteName: Self.suite)), account: { FakeAttest.account },
            pause: { _ in })
    }

    /// 買賣用假的憑證，其他都是真的
    private func shop() throws -> Purchases {
        Purchases(
            defaults: try XCTUnwrap(UserDefaults(suiteName: Self.suite)), server: try server(),
            deals: Purchases.Deals(
                full: { Purchases.Deals.Full(id: self.fullID, jws: "FULL.\(self.fullID)") },
                packs: {
                    self.held.map { pack in
                        Purchases.Deals.Pack(pack: pack, finish: { self.finished.append(pack.id) })
                    }
                }))
    }

    private func chat(_ shop: Purchases) throws -> AskChat {
        let bundle = Bundle(for: QuestionRescueTests.self)
        let rules = try Rules.decode(Data(contentsOf: try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))))
        let client = AskClient(
            session: RelayStub.session(), server: try server(), prepare: { try await shop.bookPacksFirst() },
            proof: { "FULL.JWS" })
        return AskChat(
            report: Report(measurement: Sample.measurement(rulesVersion: rules.version), rules: rules),
            storage: Storage(directory: folder), client: client, shop: shop)
    }

    private func settle(_ chat: AskChat) async throws {
        for _ in 0..<100 where chat.busy { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(chat.busy)
    }

    /// 等背景的事跑完，再看有沒有多送
    private func quiet() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    private func skipIfOtherPath() throws {
        try XCTSkipIf(ClaudeBridge.current != nil || AskClient.devKey != nil, "這台機器有連電腦或貼了金鑰，不會走伺服器")
    }

    private static func quota(_ left: Int, of allowance: Int, packs: [String] = []) -> String {
        let list = packs.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"ok":true,"quota":{"left":\#(left),"allowance":\#(allowance),"used":\#(allowance - left),"packs":[\#(list)],"rejected":[]},"full":true}"#
    }

    private static let down = #"{"ok":false,"error":"budget","message":"問古書現在不能問，請晚點再試。"}"#

    private var asks: Int { RelayStub.calls.filter { $0.path == "/v1/ask" }.count }
    private var packsSent: [[String]] { RelayStub.sent.compactMap { $0["pack_jws"] as? [String] } }

    // MARK: 1 最後一題扣了、答案沒收到

    /// 題數已經是 0，送過的那一則重試還是要送出去，而且是同一個編號
    func testRetryOfChargedQuestionIsSentAtZero() async throws {
        try skipIfOtherPath()
        let shop = try shop()
        let chat = try chat(shop)
        Paywall.accept(Quota(left: 1, allowance: 10, used: 9, packs: []))
        RelayStub.reset(script: [.fail(.timedOut)])
        chat.send(Self.question)
        try await settle(chat)
        let entry = try XCTUnwrap(chat.entries.last)
        XCTAssertEqual(entry.error, AskServer.slow)

        // 伺服器其實扣了
        Paywall.accept(Quota(left: 0, allowance: 10, used: 10, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertFalse(chat.blocked(entry.id))
        RelayStub.script = [.reply(200, Self.answer)]
        chat.retry(entry.id)
        try await settle(chat)
        XCTAssertNotNil(chat.entries.last?.reply)
        XCTAssertEqual(asks, 2)
        XCTAssertEqual(Set(RelayStub.sent.compactMap { $0["request_id"] as? String }), [try XCTUnwrap(entry.request)])

        // 新的一題照樣擋，沒送過的那一則重試也擋
        XCTAssertTrue(chat.blocked())
        chat.send("鼻子呢？")
        let fresh = try XCTUnwrap(chat.entries.last)
        XCTAssertEqual(fresh.error, Paywall.outOfQuestions)
        XCTAssertNil(fresh.request)
        XCTAssertTrue(chat.blocked(fresh.id))
        XCTAssertEqual(asks, 2)
    }

    // MARK: 2 對帳失敗不能一直重來

    func testFailedSyncIsSentOnce() async throws {
        let shop = try shop()
        // 帳上有一包手機還沒對過的
        QuotaStore.set(Quota(left: 5, allowance: 20, used: 15, packs: ["77"]))
        RelayStub.reset(status: 503, body: Self.down)
        // 不等它做完：壞掉的時候會一直送，等的話測試會卡死
        shop.kickSync()
        try await quiet()
        XCTAssertEqual(RelayStub.sent.count, 1)

        // 問古書回來會再查一次，也只有一次
        shop.quotaChanged()
        try await quiet()
        XCTAssertEqual(RelayStub.sent.count, 2)
    }

    // MARK: 4 剛付完錢、對帳失敗

    /// 題包送不到：這一題先不問，講可以再試的那一句；好了之後按重試就問得成
    func testQuestionWaitsForUnbookedPack() async throws {
        try skipIfOtherPath()
        held = [PackSync.Held(id: "77", jws: "P77")]
        PackLedger.add("77")
        Paywall.accept(Quota(left: 0, allowance: 10, used: 10, packs: []))
        let shop = try shop()
        let chat = try chat(shop)
        RelayStub.reset(status: 503, body: Self.down)
        chat.send(Self.question)
        try await settle(chat)
        XCTAssertEqual(chat.entries.last?.error, AskError.packsWaiting)
        XCTAssertEqual(asks, 0)
        XCTAssertEqual(PackLedger.ids, ["77"])
        XCTAssertFalse(Paywall.needsPack)
        XCTAssertEqual(finished, [])

        RelayStub.reset(body: Self.answer, script: [.reply(200, Self.quota(10, of: 20, packs: ["77"]))])
        chat.retry(try XCTUnwrap(chat.entries.last).id)
        try await settle(chat)
        XCTAssertNotNil(chat.entries.last?.reply)
        XCTAssertEqual(RelayStub.calls.map(\.path), ["/v1/left", "/v1/ask"])
        XCTAssertEqual(finished, ["77"])
        XCTAssertEqual(Paywall.questionsLeft, 9)
    }

    /// 手機算出來 0 題，但有一包不在帳上：按送出先對帳，不是叫人再買
    func testZeroWithUnbookedPackSyncsFirst() async throws {
        try skipIfOtherPath()
        held = [PackSync.Held(id: "77", jws: "P77", open: false)]
        PackLedger.add("77")
        PackAcks.add(["77"])
        Paywall.accept(Quota(left: 0, allowance: 10, used: 10, packs: []))
        XCTAssertEqual(Paywall.questionsLeft, 0)
        let chat = try chat(try shop())
        XCTAssertFalse(chat.blocked())
        RelayStub.reset(body: Self.answer, script: [.reply(200, Self.quota(10, of: 20, packs: ["77"]))])
        chat.send(Self.question)
        try await settle(chat)
        XCTAssertNotNil(chat.entries.last?.reply)
        XCTAssertEqual(RelayStub.calls.map(\.path), ["/v1/left", "/v1/ask"])
    }

    /// 伺服器說用完了：還沒記帳的留著，拒收的才拿掉
    func testRanOutKeepsUnbookedPacks() async {
        PackLedger.set(["1", "2", "3"])
        Paywall.ranOut(Quota(left: 0, allowance: 20, used: 20, packs: ["1"], rejected: ["3"]))
        XCTAssertEqual(PackLedger.ids, ["1", "2"])
        XCTAssertEqual(Paywall.questionsLeft, 10)
        Paywall.ranOut(nil)
        XCTAssertEqual(PackLedger.ids, ["1", "2"])
    }

    /// 重新買到完整版，10 題從頭算
    func testBuyingFullStartsFromZero() async throws {
        buy(false)
        let shop = try shop()
        QuestionCount.set(10)
        buy(true)
        shop.settle(true)
        XCTAssertEqual(QuestionCount.value, 0)
        XCTAssertEqual(Paywall.questionsLeft, 10)
        // 本來就有的不歸零
        QuestionCount.set(4)
        shop.settle(true)
        XCTAssertEqual(QuestionCount.value, 4)
    }

    // MARK: 5 換過的編號要先存再送

    func testNewRequestIDIsOnDiskBeforeSending() async throws {
        try skipIfOtherPath()
        let chat = try chat(try shop())
        let disk = Storage(directory: folder)
        let pairs = Pairs()
        RelayStub.reset(
            body: Self.answer,
            script: [.reply(409, #"{"ok":false,"error":"already_done","message":"這一題已經回答過了。"}"#)])
        RelayStub.onSend = { body in
            let kept = disk.load(ChatLog.self, from: .chat)?.entries.last?.request
            pairs.all.append((body["request_id"] as? String, kept))
        }
        chat.send(Self.question)
        try await settle(chat)
        XCTAssertEqual(pairs.all.count, 2)
        for pair in pairs.all {
            XCTAssertNotNil(pair.sent)
            XCTAssertEqual(pair.sent, pair.kept)
        }
        XCTAssertNotEqual(pairs.all.first?.sent, pairs.all.last?.sent)
    }

    /// 對話那一頁已經收掉：直接改檔案。清掉的那一則不會被寫回來
    func testNewRequestIDIsKeptWithoutChat() async {
        let disk = Storage(directory: folder)
        let entry = ChatEntry(q: "問", a: "", pack: [], t: Date(), request: "old")
        disk.save(ChatLog(reportWhen: Date(), entries: [entry]), to: .chat)
        AskChat.keep("new", for: entry.id, in: disk)
        XCTAssertEqual(disk.load(ChatLog.self, from: .chat)?.entries.map(\.request), ["new"])
        AskChat.keep("other", for: UUID(), in: disk)
        XCTAssertEqual(disk.load(ChatLog.self, from: .chat)?.entries.map(\.request), ["new"])
        disk.remove(.chat)
        AskChat.keep("new", for: entry.id, in: disk)
        XCTAssertNil(disk.load(ChatLog.self, from: .chat))
    }

    // MARK: 6 完整版退款了，題包還能用

    /// iOS 17 換新手機：題包列不出來，照伺服器帳上的記；題包退款了要拿掉
    func testBookedPacksSurviveFullRefund() async throws {
        let shop = try shop()
        RelayStub.reset(body: Self.quota(20, of: 20, packs: ["77"]))
        await shop.syncQuota()
        XCTAssertEqual(PackLedger.ids, ["77"])

        buy(false)
        shop.settle(false)
        RelayStub.reset(body: Self.quota(10, of: 10, packs: ["77"]))
        await shop.syncQuota()
        XCTAssertEqual(RelayStub.sent.count, 1)
        XCTAssertEqual(Paywall.questionsLeft, 10)

        // 之後題包也退款
        RelayStub.reset(body: Self.quota(0, of: 0))
        await shop.syncQuota()
        XCTAssertEqual(PackLedger.ids, [])
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsFull)
        XCTAssertFalse(Paywall.hasLoosePacks)
    }

    // MARK: 退款重買，題包搬到新的那筆

    /// 認過帳、帳上卻沒有的再送一次；伺服器沒說話就不一直送，完整版換了一筆才再試
    func testAcknowledgedPackIsResentOncePerReceipt() async throws {
        held = [PackSync.Held(id: "77", jws: "P77", open: false)]
        PackLedger.add("77")
        PackAcks.add(["77"])
        let shop = try shop()
        RelayStub.reset(body: Self.quota(10, of: 10))
        await shop.syncQuota()
        await shop.syncQuota()
        XCTAssertEqual(RelayStub.sent.count, 2)
        XCTAssertEqual(packsSent, [["P77"]])

        fullID = "2"
        RelayStub.reset(body: Self.quota(20, of: 20, packs: ["77"]))
        await shop.syncQuota()
        await shop.syncQuota()
        XCTAssertEqual(packsSent, [["P77"]])
        XCTAssertEqual(PackLedger.ids, ["77"])
        XCTAssertEqual(Paywall.questionsLeft, 20)
    }

    /// 對帳失敗的那次不算試過
    func testFailedResendIsTriedAgain() async throws {
        held = [PackSync.Held(id: "77", jws: "P77", open: false)]
        PackLedger.add("77")
        PackAcks.add(["77"])
        let shop = try shop()
        RelayStub.reset(status: 503, body: Self.down)
        await shop.syncQuota()
        await shop.syncQuota()
        XCTAssertEqual(packsSent, [["P77"], ["P77"]])
    }
}
