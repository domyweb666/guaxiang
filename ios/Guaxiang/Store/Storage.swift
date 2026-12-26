import Foundation
import Security

/// 手機裡存的東西：上一次的量測數字、照片、簡介、問答紀錄。都在 App 自己的資料夾裡，不上傳。
final class Storage {
    static let shared = Storage()

    enum File: String, CaseIterable {
        case measurement = "measurement.json"
        case profile = "profile.json"
        case chat = "chat.json"
        case photo = "photo.jpg"
        case photoMarks = "photo.json"
    }

    private let directory: URL

    init(directory: URL? = nil) {
        let base =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Guaxiang", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    private func url(_ file: File) -> URL {
        directory.appendingPathComponent(file.rawValue)
    }

    func load<T: Decodable>(_ type: T.Type, from file: File) -> T? {
        guard let data = try? Data(contentsOf: url(file)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    func save<T: Encodable>(_ value: T, to file: File) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(file), options: [.atomic, .completeFileProtection])
    }

    func data(_ file: File) -> Data? {
        try? Data(contentsOf: url(file))
    }

    /// 存檔，而且不跟著 iCloud／電腦備份離開這支手機
    func saveLocalOnly(_ data: Data, to file: File) {
        try? data.write(to: url(file), options: [.atomic, .completeFileProtection])
        excludeFromBackup(file)
    }

    func excludeFromBackup(_ file: File) {
        var target = url(file)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    func remove(_ file: File) {
        try? FileManager.default.removeItem(at: url(file))
    }

    /// 「清除所有資料」：報告、照片、簡介、問答紀錄、同意紀錄、開發用的金鑰和電腦連線，全部刪掉。
    /// 買了沒、問過幾題、伺服器認這支手機的編號不清：買的題數記在上面
    func eraseAll() {
        finishPhotoWrites()
        File.allCases.forEach(remove)
        UserDefaults.standard.removeObject(forKey: Keys.aiConsent)
        UserDefaults.standard.removeObject(forKey: Keys.oldConsent)
        UserDefaults.standard.removeObject(forKey: Keys.openingPending)
        Keychain.delete(Keys.devAPIKey)
        Keychain.delete(Keys.devBridge)
    }

    enum Keys {
        /// 同意把文字經過我們的伺服器傳給 Claude
        static let aiConsent = "ai.consent.server"
        /// 舊版的同意，說明頁沒講到伺服器，不能沿用
        static let oldConsent = "ai.consent"
        /// 隨機的帳號編號（AskAccount）
        static let askAccount = "ask.account"
        /// 在伺服器註冊過的 App Attest 金鑰編號（AskServer）
        static let attestKey = "ask.attest.key"
        static let questionsAsked = "ask.count"
        /// 買過的題包（PackLedger）
        static let packs = "ask.packs"
        /// 伺服器已經記到帳上的題包（PackAcks）
        static let packsAcked = "ask.packs.acked"
        /// 伺服器拒收的題包：退款了，或已經記在別人身上（PackRejects）
        static let packsRejected = "ask.packs.rejected"
        /// 伺服器上次回的題數（QuotaStore）
        static let quota = "ask.quota"
        /// 上次問 Apple 的結果：買了完整版沒有
        static let fullVersion = "full.version"
        /// 開發工具裡的收費測試開關
        static let paywallTest = "paywall.test"
        /// 掃完還沒開過卷的那一份報告（OpeningLog）
        static let openingPending = "report.opening"
        static let devAPIKey = "dev.anthropic.key"
        static let devBridge = "dev.claude.bridge"
    }
}

/// 問答紀錄跟著某一次報告走；重新掃描後舊的問答就不再顯示
struct ChatLog: Codable {
    var reportWhen: Date
    var entries: [ChatEntry]
}

struct ChatEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var q: String
    var a: String
    var pack: [Evidence]
    var t: Date
    /// 回答的種類。舊版存的沒有這一格
    var kind: AskReply.Kind?
    /// 沒問成的原因。問題留著，可以重試
    var error: String?
    /// 常問的那幾題直接從報告回答的（沒有連網、不算題數）。舊版存的沒有這一格
    var local: Bool?
    /// 送給伺服器的編號（AskTicket）。重試沿用。舊版存的沒有這一格
    var request: String?

    /// 整理過、可以顯示的回答。還在等、沒問成的是 nil
    var reply: AskReply? {
        if let kind { return AskReply(kind: kind, answer: a) }
        return a.isEmpty ? nil : AskReply(kind: .answer, answer: a)
    }

    /// 回答只講到「這部分在完整版裡」：不算題數，下面放購買鈕
    var onlyLocked: Bool {
        guard let reply, let id = pack.first(where: { $0.key == Pack.lockedKey })?.id else { return false }
        return AskReply.citeOrder(reply.pieces(validIDs: Set(pack.map(\.id)))) == [id]
    }

    /// 鎖住的內容改成這一句。編號指到依據清單裡「完整版裡的內容」那一條
    mutating func showLocked() {
        guard let id = pack.first(where: { $0.key == Pack.lockedKey })?.id else { return }
        kind = .answer
        a = LocalAnswer.lockedLine + "［\(id)］"
    }

    /// 送出去了、還沒回來
    var waiting: Bool { reply == nil && error == nil }

    /// 給下一題當前情提要的。沒問成的不算
    var exchange: Prompt.Exchange? {
        reply.map { Prompt.Exchange(q: q, a: $0.answer, kind: $0.kind) }
    }
}

/// 鑰匙圈：題數、題包、隨機的帳號編號，還有開發工具裡自己貼的金鑰和電腦連線。
/// 正式版走伺服器，app 裡沒有 AI 的金鑰。
enum Keychain {
    private static let service = "org.domyweb.guaxiang"

    static func set(_ value: String, for key: String) {
        delete(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}
