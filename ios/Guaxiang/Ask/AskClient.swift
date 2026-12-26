import Foundation

/// 問古書往哪裡送。
/// 正式版一律走伺服器（app-servers repo 的 apps/guaxiang-ask），金鑰在伺服器上，app 裡沒有金鑰（HANDOFF 4-4）。
/// 伺服器只回答買過的人，所以收費打開了才會走（AskClient.serverOpen）。
enum AskConfig {
    static let endpoint = "https://guaxiang-ask.domyweb.org"
    static let model = "claude-sonnet-5-5"
    static let maxTokens = 1500
    /// 自己貼金鑰直連最多等這麼久
    static let timeout: TimeInterval = 60
    /// 伺服器一次最多想 45 秒，格式不對會再想一次
    static let askTimeout: TimeInterval = 100
    /// 只查題數、註冊手機，不用等那麼久
    static let leftTimeout: TimeInterval = 20
    /// 電腦轉接一題最多 170 秒，格式不對會再問一次，前面可能還有人排隊
    static let bridgeTimeout: TimeInterval = 360

    static var clientHeader: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        return "ios/\(version)"
    }
}

enum AskError: LocalizedError {
    case notReady
    case server(String)
    /// 伺服器不給問（402）。message 是可以直接顯示的白話；code 是原因；有附題數才有 quota
    case refused(message: String, code: String?, quota: Quota?)

    /// 伺服器 402 的兩種原因（那邊定的字，不能改）：沒買或退款了、題數用完了
    static let needsPurchase = "needs_purchase"
    static let usedUp = "quota"
    /// 剛買的題包送不到伺服器，先不問：問了會被說題數用完
    static let packsWaiting = "題包還在記帳，等一下再試一次。"

    var errorDescription: String? {
        switch self {
        case .notReady: return "問古書還沒開通，現在還不能問。"
        case .server(let message): return message
        case .refused(let message, _, _): return message
        }
    }
}

/// 送出去的只有文字：依據清單、簡介（只有年紀，沒有生日）、問題、前幾輪問答。
/// 照片、臉部座標、深度資料都不在裡面（鐵則 1）。
/// 走伺服器時多帶購買憑證（Apple 簽過的那串字）和隨機編號，伺服器靠它記題數；格式在 AskServer
struct AskClient {
    struct Payload: Encodable {
        struct Item: Encodable {
            let id: String
            let title: String
            let text: String
        }

        let pack: [Item]
        let profile: ProfileWire
        let question: String
        let history: [Prompt.Exchange]
    }

    /// 問到的回答，和伺服器順便回的題數（沒回就是 nil）
    struct Outcome: Equatable {
        var reply: AskReply
        var quota: Quota?
    }

    var session: URLSession = .shared
    /// 測試可以換成假的
    var server: AskServer = .shared
    /// 送之前先把還沒記帳的題包送過去，不然剛買的題數用不到。送不到就丟錯，這一題先不送
    var prepare: @Sendable () async throws -> Void = { try await Purchases.shared.bookPacksFirst() }
    /// 取完整版的購買憑證。平常跟 Purchases 要，測試可以塞假的
    var proof: AskServer.Proof = { await Purchases.shared.fullReceipt() }

    static var isReady: Bool { AskClient().isReady }

    /// 有沒有一條路可以問。跟 answer 挑路用同一組條件
    var isReady: Bool { ClaudeBridge.current != nil || Self.devKey != nil || serverOpen }

    /// 收費沒打開就不走伺服器：它會說沒買，畫面上又沒有地方可以買
    var serverOpen: Bool { Paywall.enforced && server.isReady }

    /// 開發工具裡自己貼的金鑰。正式版沒有這條路
    static var devKey: String? {
        #if DEVTOOLS
            return Keychain.get(Storage.Keys.devAPIKey)
        #else
            return nil
        #endif
    }

    /// 有連電腦就走電腦，再來是自己貼的金鑰（這兩條只有開發工具有），最後是伺服器。
    /// 回來的一律再檢查一次：跑題、健康那幾種不帶模型寫的字，不存在的編號拿掉
    /// ticket 是這一題的編號，重試要拿同一個來
    func answer(
        pack: [Evidence], profile: Profile, question: String, history: [Prompt.Exchange],
        ticket: AskTicket = AskTicket()
    ) async throws -> Outcome {
        let sendable = Prompt.usable(history)
        let pack = Pack.forAI(pack)
        let raw: Outcome
        if let bridge = ClaudeBridge.current {
            raw = Outcome(
                reply: try await viaBridge(bridge, pack: pack, profile: profile, question: question, history: sendable))
        } else if let key = Self.devKey {
            raw = Outcome(
                reply: try await direct(key, pack: pack, profile: profile, question: question, history: sendable))
        } else if serverOpen {
            raw = try await viaServer(
                pack: pack, profile: profile, question: question, history: sendable, ticket: ticket)
        } else {
            throw AskError.notReady
        }
        return Outcome(reply: raw.reply.sanitized(validIDs: Set(pack.map(\.id))), quota: raw.quota)
    }

    // MARK: 伺服器

    /// 剛買的題包先記到帳上，再問
    func viaServer(
        pack: [Evidence], profile: Profile, question: String, history: [Prompt.Exchange], ticket: AskTicket
    ) async throws -> Outcome {
        try await prepare()
        try Task.checkCancellation()
        return try await server.ask(
            payload(pack: pack, profile: profile, question: question, history: history), ticket: ticket, proof: proof)
    }

    // MARK: 電腦

    private func payload(pack: [Evidence], profile: Profile, question: String, history: [Prompt.Exchange]) -> Payload {
        Payload(
            pack: pack.map { Payload.Item(id: $0.id, title: $0.title, text: $0.text) }, profile: ProfileWire(profile),
            question: question, history: history)
    }

    private func post<Body: Encodable>(_ url: URL, timeout: TimeInterval, body: Body) async throws -> (
        status: Int, data: Data
    ) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(AskConfig.clientHeader, forHTTPHeaderField: "x-guaxiang-client")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func read(_ status: Int, _ data: Data, otherwise: String) throws -> AskReply {
        if status == 200, let reply = try? JSONDecoder().decode(AskReply.self, from: data) { return reply }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        throw AskError.server((json?["error"] as? String) ?? otherwise)
    }

    func viaBridge(
        _ bridge: ClaudeBridge, pack: [Evidence], profile: Profile, question: String, history: [Prompt.Exchange]
    ) async throws -> AskReply {
        #if DEVTOOLS
            // 問一題最多等好幾分鐘，電腦關著的話不能也等那麼久：先敲門，8 秒沒應就說連不到
            _ = try await bridge.ping(session: session)
        #endif
        let result: (status: Int, data: Data)
        do {
            result = try await post(
                bridge.askURL, timeout: AskConfig.bridgeTimeout,
                body: payload(pack: pack, profile: profile, question: question, history: history))
        } catch {
            // 按了停止的不算連不到
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            // 送出去了才斷的，跟一開始就連不到不一樣
            if (error as? URLError)?.code == .networkConnectionLost { throw AskError.server(ClaudeBridge.dropped) }
            throw AskError.server(ClaudeBridge.notFound)
        }
        if result.status == 401 { throw AskError.server(ClaudeBridge.wrongPassword) }
        return try read(result.status, result.data, otherwise: "電腦上的轉接程式回得怪怪的，看一下它有沒有在跑。")
    }

    // MARK: 自己的金鑰直連（開發用）

    private func direct(
        _ key: String, pack: [Evidence], profile: Profile, question: String, history: [Prompt.Exchange]
    ) async throws -> AskReply {
        let built = Prompt.buildRequest(pack: pack, profile: profile, question: question, history: history)
        // 格式不對自動再問一次
        for _ in 0..<2 {
            let raw = try await complete(key, system: built.system, messages: built.messages)
            if let reply = AskReply.parse(raw) { return reply }
        }
        throw AskError.server(AskReply.badFormat)
    }

    private func complete(_ key: String, system: String, messages: [Prompt.Message]) async throws -> String {
        struct Body: Encodable {
            let model: String
            let max_tokens: Int
            let system: String
            let messages: [Prompt.Message]
        }
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw AskError.notReady }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = AskConfig.timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONEncoder().encode(
            Body(model: AskConfig.model, max_tokens: AskConfig.maxTokens, system: system, messages: messages))
        let (data, response) = try await session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let detail = (json?["error"] as? [String: Any])?["message"] as? String
            throw AskError.server(detail ?? "AI 服務暫時無法回答。")
        }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        return blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            .joined(separator: "\n")
    }
}
