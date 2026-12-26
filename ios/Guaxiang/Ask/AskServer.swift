import CryptoKit
import Foundation
import os

/// 問古書的伺服器（app-servers 的 guaxiang-ask）。金鑰在伺服器上，app 裡沒有金鑰。
/// - 第一次用時跟伺服器做一次 App Attest 註冊，之後每個請求都簽整個 body
/// - 伺服器用計數器擋重放，計數器小的晚到就不收，所以一次只送一個，等上一個回來才簽下一個
/// - 出錯要不要再送看 AskRetry。每次重送都重新組 body（時間會變）、重新簽
actor AskServer {
    static let shared = AskServer()

    /// 重新拿一次完整版的購買憑證
    typealias Proof = @Sendable () async -> String?

    static let silent = "伺服器沒有回應，請晚點再試。"
    static let offline = "現在沒有網路。連上之後按重試。"
    static let slow = "等太久沒有回應。按重試再問一次。"
    static let unverified = "這支手機沒有通過驗證，請再試一次。"

    /// 伺服器一張憑證最多收這麼長
    static let receiptLimit = 8000
    private static let log = Logger(subsystem: "org.domyweb.guaxiang", category: "ask")

    private let session: URLSession
    private let base: String
    private let attest: any AttestService
    private let defaults: UserDefaults
    private let account: @Sendable () -> String
    private let now: @Sendable () -> Date
    private let pause: @Sendable (Int) async throws -> Void

    /// 手機時間跟伺服器差幾秒
    private var offset = 0
    private var occupied = false
    private var waiting: [Waiter] = []

    private struct Waiter {
        let id: UUID
        let go: CheckedContinuation<Void, Error>
    }

    init(
        session: URLSession = .shared, base: String = AskConfig.endpoint, attest: any AttestService = AppleAttest(),
        defaults: UserDefaults = .standard, account: @escaping @Sendable () -> String = { AskAccount.id },
        now: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.session = session
        self.base = base
        self.attest = attest
        self.defaults = defaults
        self.account = account
        self.now = now
        self.pause = pause
    }

    /// 這支手機能不能用伺服器。模擬器做不了 App Attest，就當還沒開通
    nonisolated var isReady: Bool { !base.isEmpty && attest.isSupported }

    // MARK: 兩條路

    private struct AskBody: Encodable {
        let ts: Int
        let account: String
        let request_id: String
        let pack: [AskClient.Payload.Item]
        let question: String
        let profile: ProfileWire
        let history: [Prompt.Exchange]
        /// 沒買就是 nil，整個欄位不送
        let full_jws: String?
    }

    private struct LeftBody: Encodable {
        let ts: Int
        let account: String
        let full_jws: String?
        let pack_jws: [String]?
    }

    /// 問一題
    func ask(_ payload: AskClient.Payload, ticket: AskTicket, proof: @escaping Proof) async throws
        -> AskClient.Outcome
    {
        let full = await proof()
        let mine = account()
        let data = try await send("v1/ask", timeout: AskConfig.askTimeout, ticket: ticket, full: full, proof: proof) {
            ts, full in
            try JSONEncoder().encode(
                AskBody(
                    ts: ts, account: mine, request_id: ticket.id, pack: payload.pack, question: payload.question,
                    profile: payload.profile, history: payload.history, full_jws: full))
        }
        guard let reply = try? JSONDecoder().decode(AskReply.self, from: data) else {
            throw AskError.server(AskReply.badFormat)
        }
        return AskClient.Outcome(reply: reply, quota: Quota.read(data))
    }

    /// 還能問幾題，順便把新買的題包記到帳上。不問問題，也不會傳報告
    func left(full: String?, packs: [String]) async throws -> Quota {
        let mine = account()
        let data = try await send("v1/left", timeout: AskConfig.leftTimeout, ticket: nil, full: full, proof: nil) {
            ts, full in
            try JSONEncoder().encode(
                LeftBody(ts: ts, account: mine, full_jws: full, pack_jws: packs.isEmpty ? nil : packs))
        }
        guard let quota = Quota.read(data) else { throw AskError.server(Self.silent) }
        return quota
    }

    // MARK: 送

    private struct Reply {
        let status: Int
        let data: Data
        /// 這次用哪把金鑰簽的
        let key: String
    }

    private func send(
        _ path: String, timeout: TimeInterval, ticket: AskTicket?, full first: String?, proof: Proof?,
        body: (_ ts: Int, _ full: String?) throws -> Data
    ) async throws -> Data {
        guard isReady else { throw AskError.notReady }
        var retry = AskRetry()
        var full = Self.usable(first)
        while true {
            try Task.checkCancellation()
            let sent = full
            let reply: Reply
            do {
                reply = try await sendOnce(path, timeout: timeout) { ts in try body(ts, sent) }
            } catch let error as URLError {
                if Task.isCancelled || error.code == .cancelled { throw CancellationError() }
                guard error.code == .networkConnectionLost, retry.lost() else {
                    throw AskError.server(Self.words(error.code))
                }
                continue
            }
            if reply.status == 200 { return reply.data }
            let problem = Problem(reply.data)
            // 就算不再送也要換掉，下次按重試才不會又撞到
            if AskRetry.spent(problem.code) { await ticket?.renew() }
            switch retry.after(problem.code, now: problem.now) {
            case .resend:
                break
            case .newKey:
                forget(reply.key)
            case .fixClock(let server):
                offset = server - Int(now().timeIntervalSince1970)
            case .wait(let seconds):
                try await pause(seconds)
            case .checkPurchase:
                var again: String?
                if let proof { again = Self.usable(await proof()) }
                guard again != nil, again != sent else { throw Self.failure(reply.status, reply.data) }
                full = again
            case .stop:
                throw Self.failure(reply.status, reply.data)
            }
        }
    }

    /// 排隊、組 body、簽名、送出，等到回覆才讓下一個進來
    private func sendOnce(_ path: String, timeout: TimeInterval, body: (_ ts: Int) throws -> Data) async throws -> Reply {
        try await enter()
        defer { leave() }
        var key = try await registeredKey()
        // 排隊、註冊都可能等很久，要送了才看時間
        let bytes = try body(Int(now().timeIntervalSince1970) + offset)
        let hash = Self.hash(bytes)
        let signature: Data
        do {
            signature = try await attest.sign(key, hash: hash)
        } catch {
            // 金鑰失效（重裝、換機還原）：換一把再簽一次
            try Task.checkCancellation()
            Self.note("sign", error)
            forget(key)
            key = try await registeredKey()
            do {
                signature = try await attest.sign(key, hash: hash)
            } catch {
                Self.note("sign again", error)
                throw AskError.server(Self.unverified)
            }
        }
        let got = try await post(
            path, body: bytes, timeout: timeout,
            headers: ["x-app-key": key, "x-app-assertion": signature.base64EncodedString()])
        return Reply(status: got.status, data: got.data, key: key)
    }

    private func post(_ path: String, body: Data, timeout: TimeInterval, headers: [String: String] = [:]) async throws
        -> (status: Int, data: Data)
    {
        guard let url = URL(string: base + "/" + path) else { throw AskError.notReady }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    // MARK: 註冊

    /// 一把在伺服器註冊過的金鑰，沒有就做一把。
    /// 註冊成功才存：一把只能驗一次，半路失敗的留著也不能用。
    /// 存一般設定，不存鑰匙圈：金鑰本身在刪掉 app 時就沒了，編號留著只會多撞一次錯
    private func registeredKey() async throws -> String {
        if let key = defaults.string(forKey: Storage.Keys.attestKey), !key.isEmpty { return key }
        let asked = try await post("v1/attest/challenge", body: Data("{}".utf8), timeout: AskConfig.leftTimeout)
        guard asked.status == 200, let challenge = Self.json(asked.data)["challenge"] as? String else {
            throw Self.failure(asked.status, asked.data)
        }
        let key: String
        let proof: Data
        do {
            key = try await attest.generateKey()
            // 簽的是那串字的 UTF-8，不要先解 base64
            proof = try await attest.attest(key, hash: Self.hash(Data(challenge.utf8)))
        } catch {
            try Task.checkCancellation()
            Self.note("attest", error)
            throw AskError.server(Self.unverified)
        }
        let form = ["keyId": key, "attestation": proof.base64EncodedString(), "challenge": challenge]
        let done = try await post(
            "v1/attest/register", body: try JSONEncoder().encode(form), timeout: AskConfig.leftTimeout)
        guard done.status == 200 else { throw Self.failure(done.status, done.data) }
        defaults.set(key, forKey: Storage.Keys.attestKey)
        return key
    }

    /// 只丟剛剛用的那把：排在前面的請求可能已經換好新的了
    private func forget(_ used: String) {
        guard defaults.string(forKey: Storage.Keys.attestKey) == used else { return }
        defaults.removeObject(forKey: Storage.Keys.attestKey)
    }

    // MARK: 排隊

    /// 輪到了才回來，做完一定要叫 leave()。等的時候被取消就丟 CancellationError，不用叫 leave()
    private func enter() async throws {
        try Task.checkCancellation()
        guard occupied else {
            occupied = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (go: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    go.resume(throwing: CancellationError())
                } else {
                    waiting.append(Waiter(id: id, go: go))
                }
            }
        } onCancel: {
            Task { await self.drop(id) }
        }
    }

    private func leave() {
        if waiting.isEmpty {
            occupied = false
        } else {
            // 位子直接交給下一個，中間不會有人插隊
            waiting.removeFirst().go.resume()
        }
    }

    private func drop(_ id: UUID) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: i).go.resume(throwing: CancellationError())
    }

    // MARK: 讀回應

    private struct Problem {
        let code: String?
        let message: String?
        /// 伺服器時間（秒），手機時間差太多才有
        let now: Int?

        init(_ data: Data) {
            let body = AskServer.json(data)
            code = body["error"] as? String
            message = body["message"] as? String
            now = body["now"] as? Int
        }
    }

    private static func json(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    /// 402 是不給問（沒買、題數用完），其他是一般的錯。字用伺服器給的那一句
    static func failure(_ status: Int, _ data: Data) -> AskError {
        let problem = Problem(data)
        let message = problem.message ?? silent
        guard status == 402 else { return .server(message) }
        return .refused(message: message, code: problem.code, quota: Quota.read(data))
    }

    private static func words(_ code: URLError.Code) -> String {
        switch code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .networkConnectionLost: return offline
        case .timedOut: return slow
        default: return silent
        }
    }

    /// 太長的伺服器不收，當成沒有
    private static func usable(_ receipt: String?) -> String? {
        guard let receipt, !receipt.isEmpty, receipt.utf8.count <= receiptLimit else { return nil }
        return receipt
    }

    private static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private static func note(_ step: String, _ error: Error) {
        log.error("\(step, privacy: .public) failed: \(String(describing: error), privacy: .public)")
    }
}

/// 隨機的帳號編號，伺服器拿來認同一題有沒有送過、一天送了幾次。題數不記在它上面，記在購買那筆交易。
/// 鑰匙圈存一份，重裝還是同一個；鑰匙圈讀不到時用一般設定那一份
enum AskAccount {
    static var id: String {
        let key = Storage.Keys.askAccount
        let kept = valid(Keychain.get(key))
        let spare = valid(UserDefaults.standard.string(forKey: key))
        let id = kept ?? spare ?? UUID().uuidString.lowercased()
        if kept == nil { Keychain.set(id, for: key) }
        if spare != id { UserDefaults.standard.set(id, forKey: key) }
        return id
    }

    static func valid(_ text: String?) -> String? {
        text.flatMap { UUID(uuidString: $0) }.map { $0.uuidString.lowercased() }
    }
}
