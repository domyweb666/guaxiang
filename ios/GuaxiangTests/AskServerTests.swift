import CryptoKit
import XCTest

@testable import Guaxiang

/// 假的 App Attest：記下簽了什麼，不用真機
final class FakeAttest: AttestService, @unchecked Sendable {
    static let account = "3f2b8c1e-5d47-4a90-9c36-1b7e0d2a4f58"

    var isSupported = true
    /// 接下來幾次簽名會失敗（金鑰失效）
    var broken = 0
    private(set) var made = 0
    private(set) var attested: [Data] = []
    private(set) var signed: [Data] = []

    struct Dead: Error {}

    func generateKey() async throws -> String {
        made += 1
        return "KEY-\(made)"
    }

    func attest(_ key: String, hash: Data) async throws -> Data {
        attested.append(hash)
        return Data("attest \(key)".utf8)
    }

    func sign(_ key: String, hash: Data) async throws -> Data {
        if broken > 0 {
            broken -= 1
            throw Dead()
        }
        signed.append(hash)
        return Data("sign \(key) \(signed.count)".utf8)
    }
}

/// 記下等了幾秒
private final class Pauses: @unchecked Sendable {
    var seconds: [Int] = []
}

/// 問古書的伺服器：註冊、簽名、排隊、出錯怎麼重送
final class AskServerTests: XCTestCase {
    private static let suite = "guaxiang.tests.server"
    private static let good = #"{"ok":true,"quota":{"left":3,"allowance":10,"used":7,"packs":[],"rejected":[]},"full":true}"#
    private let attest = FakeAttest()
    private let pauses = Pauses()

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: Self.suite)
        RelayStub.reset(body: Self.good)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: Self.suite)
        super.tearDown()
    }

    private func server(now: Date = Date()) throws -> AskServer {
        let pauses = pauses
        return AskServer(
            session: RelayStub.session(), base: "https://ask.test", attest: attest,
            defaults: try XCTUnwrap(UserDefaults(suiteName: Self.suite)), account: { FakeAttest.account },
            now: { now }, pause: { pauses.seconds.append($0) })
    }

    private static func no(_ status: Int, _ code: String, _ more: String = "") -> RelayStub.Answer {
        .reply(status, #"{"ok":false,"error":"\#(code)","message":"字：\#(code)"\#(more)}"#)
    }

    /// 送一次查題數，回錯誤顯示的字；成了是 nil
    private func failure(_ server: AskServer) async -> String? {
        do {
            _ = try await server.left(full: "FULL.JWS", packs: [])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var keys: [String?] { RelayStub.calls.map { $0.headers["x-app-key"] } }

    // MARK: 註冊和簽名

    func testRegistersOnceAndSignsWhatItSends() async throws {
        let server = try server()
        _ = try await server.left(full: "FULL.JWS", packs: [])
        _ = try await server.left(full: "FULL.JWS", packs: ["P"])
        XCTAssertEqual(RelayStub.paths, ["/v1/attest/challenge", "/v1/attest/register", "/v1/left", "/v1/left"])
        XCTAssertEqual(attest.made, 1)
        // 註冊簽的是挑戰那串字的 UTF-8
        XCTAssertEqual(attest.attested, [Data(SHA256.hash(data: Data("abc.def".utf8)))])
        // 簽的就是送出去的那一份
        XCTAssertEqual(attest.signed, RelayStub.calls.map { Data(SHA256.hash(data: $0.bytes)) })
        XCTAssertEqual(keys, ["KEY-1", "KEY-1"])
        XCTAssertEqual(
            RelayStub.calls.map { $0.headers["x-app-assertion"] },
            ["sign KEY-1 1", "sign KEY-1 2"].map { Data($0.utf8).base64EncodedString() })
        XCTAssertNil(RelayStub.calls[0].headers["x-guaxiang-client"])

        // 重開 app 不用再註冊
        _ = try await (try self.server()).left(full: "FULL.JWS", packs: [])
        XCTAssertEqual(attest.made, 1)
    }

    /// 重裝、換機還原：存著的金鑰簽不了，換一把
    func testBrokenKeyIsReplaced() async throws {
        let server = try server()
        _ = try await server.left(full: nil, packs: [])
        attest.broken = 1
        _ = try await server.left(full: nil, packs: [])
        XCTAssertEqual(attest.made, 2)
        XCTAssertEqual(keys, ["KEY-1", "KEY-2"])
        // 換了還是不行就停，不會一直做新的
        attest.broken = 9
        let text = await failure(server)
        XCTAssertEqual(text, AskServer.unverified)
        XCTAssertEqual(attest.made, 3)
    }

    /// 同時來好幾個：一個回來才簽下一個，送的順序跟簽的順序一樣
    func testSendsOneAtATime() async throws {
        let server = try server()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 { group.addTask { _ = try await server.left(full: nil, packs: []) } }
            try await group.waitForAll()
        }
        XCTAssertEqual(attest.made, 1)
        XCTAssertEqual(
            RelayStub.calls.map { $0.headers["x-app-assertion"] },
            (1...6).map { Data("sign KEY-1 \($0)".utf8).base64EncodedString() })
    }

    // MARK: 出錯怎麼重送

    func testClockIsFixedOnce() async throws {
        let phone = Date(timeIntervalSince1970: 1_000_000)
        let server = try server(now: phone)
        RelayStub.reset(body: Self.good, script: [Self.no(400, "clock", #","now":1003600"#)])
        _ = try await server.left(full: nil, packs: [])
        XCTAssertEqual(RelayStub.sent.compactMap { $0["ts"] as? Int }, [1_000_000, 1_003_600])
        // 之後都照補過的
        _ = try await server.left(full: nil, packs: [])
        XCTAssertEqual(RelayStub.sent.last?["ts"] as? Int, 1_003_600)

        RelayStub.reset(script: [Self.no(400, "clock", #","now":5"#), Self.no(400, "clock", #","now":9"#)])
        let text = await failure(server)
        XCTAssertEqual(text, "字：clock")
        XCTAssertEqual(RelayStub.sent.count, 2)
    }

    func testDroppedKeyRegistersAgain() async throws {
        let server = try server()
        RelayStub.reset(body: Self.good, script: [Self.no(401, "not_registered")])
        _ = try await server.left(full: nil, packs: [])
        XCTAssertEqual(keys, ["KEY-1", "KEY-2"])
    }

    /// 先重簽、再換金鑰，再不行就停
    func testAttestFailed() async throws {
        let server = try server()
        RelayStub.reset(status: 401, body: #"{"ok":false,"error":"attest_failed","message":"沒通過"}"#)
        let text = await failure(server)
        XCTAssertEqual(text, "沒通過")
        XCTAssertEqual(keys, ["KEY-1", "KEY-1", "KEY-2"])
    }

    func testLostConnectionIsSentOnceMore() async throws {
        let server = try server()
        RelayStub.reset(body: Self.good, script: [.fail(.networkConnectionLost)])
        _ = try await server.left(full: nil, packs: [])
        XCTAssertEqual(RelayStub.sent.count, 2)

        // 一開始就沒網路、等太久：不自己重送
        RelayStub.reset(script: [.fail(.notConnectedToInternet)])
        let offline = await failure(server)
        XCTAssertEqual(offline, AskServer.offline)
        RelayStub.reset(script: [.fail(.timedOut)])
        let slow = await failure(server)
        XCTAssertEqual(slow, AskServer.slow)
        XCTAssertEqual(RelayStub.sent.count, 1)
    }

    func testDownIsTriedThreeTimes() async throws {
        let server = try server()
        RelayStub.reset(status: 502, body: #"{"ok":false,"error":"ai_down","message":"斷線"}"#)
        let text = await failure(server)
        XCTAssertEqual(text, "斷線")
        XCTAssertEqual(RelayStub.sent.count, 3)
        XCTAssertEqual(pauses.seconds, [AskRetry.downWait, AskRetry.downWait])
    }

    /// 購買憑證重拿了不一樣的，才再送一次
    func testNewReceiptIsSentAgain() async throws {
        let server = try server()
        let ok = #"{"ok":true,"kind":"answer","answer":"好［E1］"}"#
        RelayStub.reset(body: ok, script: [Self.no(402, "needs_purchase")])
        let receipts = Receipts(["OLD", "NEW", "NEW"])
        let payload = AskClient.Payload(
            pack: [.init(id: "E1", title: "臉形", text: "長")], profile: ProfileWire(Profile()), question: "問", history: [])
        let ticket = AskTicket()
        _ = try await server.ask(payload, ticket: ticket, proof: { await receipts.next() })
        XCTAssertEqual(RelayStub.sent.compactMap { $0["full_jws"] as? String }, ["OLD", "NEW"])
        XCTAssertEqual(RelayStub.sent.compactMap { $0["request_id"] as? String }, [ticket.id, ticket.id])
    }

    private actor Receipts {
        private var left: [String]
        init(_ all: [String]) { left = all }
        func next() -> String? { left.isEmpty ? nil : left.removeFirst() }
    }

    // MARK: 重送的規則

    func testRetryTable() {
        // 不自動重送的
        for code in [
            "bad_request", "quota", "not_found", "bad_method", "too_long", "refused", "too_fast", "too_many",
            "rate_limited", "cut_off", "bad_output", "budget", "not_ready", "沒看過的"
        ] {
            var retry = AskRetry()
            XCTAssertEqual(retry.after(code), .stop, code)
        }
        var none = AskRetry()
        XCTAssertEqual(none.after(nil), .stop)
        // clock 沒附時間就不知道差多少
        XCTAssertEqual(none.after("clock"), .stop)

        for code in ["ai_down", "ai_busy", "unavailable"] {
            var retry = AskRetry()
            XCTAssertEqual(retry.after(code), .wait(AskRetry.downWait), code)
            XCTAssertEqual(retry.after(code), .wait(AskRetry.downWait), code)
            XCTAssertEqual(retry.after(code), .stop, code)
        }
        for code in ["already_done", "request_mismatch"] {
            var retry = AskRetry()
            XCTAssertTrue(AskRetry.spent(code))
            XCTAssertEqual(retry.after(code), .resend, code)
            XCTAssertEqual(retry.after(code), .stop, code)
        }
        XCTAssertFalse(AskRetry.spent("busy"))

        var busy = AskRetry()
        for _ in 0..<AskRetry.busyLimit { XCTAssertEqual(busy.after("busy"), .wait(AskRetry.busyWait)) }
        XCTAssertEqual(busy.after("busy"), .stop)
        // 等的這段時間要蓋過伺服器最久的一次，一分鐘又不能超過 10 次
        XCTAssertGreaterThanOrEqual(AskRetry.busyWait * AskRetry.busyLimit, 90)
        XCTAssertLessThan(60 / AskRetry.busyWait, 10)

        var buy = AskRetry()
        XCTAssertEqual(buy.after("needs_purchase"), .checkPurchase)
        XCTAssertEqual(buy.after("needs_purchase"), .stop)
    }

    func testAccountIsStable() {
        let first = AskAccount.id
        XCTAssertEqual(AskAccount.id, first)
        XCTAssertEqual(AskAccount.valid(first), first)
        XCTAssertNil(AskAccount.valid("壞掉"))
        XCTAssertNil(AskAccount.valid(nil))
        XCTAssertEqual(AskAccount.valid(FakeAttest.account.uppercased()), FakeAttest.account)
    }
}

/// 題包對帳：一次兩包、送到沒有為止、伺服器沒說的不跟 Apple 說收到
@MainActor
final class PackSyncTests: XCTestCase {
    private var saved: (quota: Quota?, packs: Set<String>, acks: Set<String>, rejects: Set<String>, asked: Int)?
    private var batches: [[String]] = []
    private var finished: [String] = []

    override func setUp() async throws {
        saved = (QuotaStore.value, PackLedger.ids, PackAcks.ids, PackRejects.ids, QuestionCount.value)
        QuotaStore.set(nil)
        PackLedger.set([])
        PackAcks.set([])
        PackRejects.set([])
        PackSilent.reset()
        batches = []
        finished = []
    }

    override func tearDown() async throws {
        guard let saved else { return }
        QuotaStore.set(saved.quota)
        PackLedger.set(saved.packs)
        PackAcks.set(saved.acks)
        PackRejects.set(saved.rejects)
        QuestionCount.set(saved.asked)
        PackSilent.reset()
        Paywall.denied = false
    }

    private func held(_ ids: [String], revoked: Set<String> = []) -> [PackSync.Held] {
        ids.map { PackSync.Held(id: $0, jws: $0, revoked: revoked.contains($0)) }
    }

    /// 假的帳本：knows 裡的認帳，refuses 裡的不收，其他兩邊都不說。第 breakAt 次連不到
    private func run(_ held: [PackSync.Held], knows: Set<String>, refuses: Set<String> = [], breakAt: Int = 99) async throws {
        var books: [String] = []
        let sync = PackSync(
            held: held,
            left: { jws in
                self.batches.append(jws)
                if self.batches.count == breakAt { throw AskError.server("連不到") }
                books += jws.filter { knows.contains($0) }
                let allowance = 10 + books.count * 10
                return Quota(
                    left: allowance, allowance: allowance, used: 0, packs: books,
                    rejected: jws.filter { refuses.contains($0) })
            },
            finish: { self.finished.append($0.id) })
        try await sync.run()
    }

    func testTwoAtATimeUntilDone() async throws {
        try await run(held(["1", "2", "3", "4", "5"]), knows: ["1", "2", "3", "4", "5"])
        XCTAssertEqual(batches, [["1", "2"], ["3", "4"], ["5"]])
        XCTAssertEqual(finished, ["1", "2", "3", "4", "5"])
        XCTAssertEqual(PackAcks.ids, ["1", "2", "3", "4", "5"])
        XCTAssertEqual(QuotaStore.value?.left, 60)
    }

    /// 沒有題包也要問一次，才知道剩幾題
    func testAsksOnceWithoutPacks() async throws {
        try await run([], knows: [])
        XCTAssertEqual(batches, [[]])
        XCTAssertEqual(QuotaStore.value?.left, 10)
    }

    /// 伺服器兩樣都沒說的：這次不再送，也不跟 Apple 說收到
    func testSilentPacksStayOpen() async throws {
        try await run(held(["1", "2", "3"]), knows: ["3"])
        XCTAssertEqual(batches, [["1", "2"], ["3"]])
        XCTAssertEqual(finished, ["3"])
        XCTAssertEqual(PackSync.next(held(["1", "2", "3"])).map(\.id), ["1", "2"])
    }

    /// 退款的要等伺服器說不收了才結
    func testRevokedWaitsForRejection() async throws {
        try await run(held(["1"], revoked: ["1"]), knows: [])
        XCTAssertEqual(batches, [["1"]])
        XCTAssertEqual(finished, [])

        batches = []
        try await run(held(["1", "2"], revoked: ["1"]), knows: ["2"], refuses: ["1"])
        XCTAssertEqual(batches, [["1", "2"]])
        XCTAssertEqual(finished.sorted(), ["1", "2"])
        XCTAssertEqual(PackRejects.ids, ["1"])
        XCTAssertEqual(PackLedger.ids, ["2"])
        XCTAssertTrue(PackSync.next(held(["1", "2"], revoked: ["1"])).isEmpty)
    }

    /// 送到一半連不到：認過的照結，沒送到的留著下次送
    func testStopsWhenServerIsGone() async throws {
        let packs = held(["1", "2", "3"])
        do {
            try await run(packs, knows: ["1", "2", "3"], breakAt: 2)
            XCTFail("應該丟錯")
        } catch {
            XCTAssertEqual(error.localizedDescription, "連不到")
        }
        XCTAssertEqual(finished, ["1", "2"])
        XCTAssertEqual(PackSync.next(packs).map(\.id), ["3"])
    }

    /// 憑證太長的不送，也不結
    func testLongReceiptIsSkipped() async throws {
        let long = PackSync.Held(id: "1", jws: String(repeating: "x", count: AskServer.receiptLimit + 1))
        try await run([long], knows: ["1"])
        XCTAssertEqual(batches, [[]])
        XCTAssertEqual(finished, [])
    }
}
