import Foundation

/// 伺服器說不行之後，要不要再送、怎麼再送。這裡只做決定，不連網；真的送在 AskServer。
/// 代碼照伺服器 repo 的 docs/手機要接的.md「收到錯誤怎麼做」。送一次問題用一個，記著每種狀況試過了沒
struct AskRetry {
    enum Step: Equatable {
        /// 重簽再送
        case resend
        /// 丟掉這把金鑰，重新註冊再送
        case newKey
        /// 手機時間不準：照伺服器的時間（秒）補，再送
        case fixClock(Int)
        /// 等幾秒再送
        case wait(Int)
        /// 重拿一次購買憑證，拿到不一樣的才再送
        case checkPurchase
        /// 不送了，把原因給使用者看
        case stop
    }

    /// 上一次還在做：每 10 秒問一次，最多等 90 秒（伺服器一次最多想 45 秒、最多想兩次）。
    /// 文件寫 5 秒，但瓜相一支手機一分鐘只能送 10 次，5 秒一次會先被當成問太快
    static let busyWait = 10
    static let busyLimit = 9
    /// AI 斷線、忙線、資料庫出錯：連第一次最多送 3 次
    static let downWait = 3
    static let downLimit = 2

    private var lostOnce = false
    private var clockFixed = false
    private var signedAgain = false
    private var keyRenewed = false
    private var idRenewed = false
    private var purchaseChecked = false
    private var busyCount = 0
    private var downCount = 0

    /// 這個編號不能再用了，要換新的
    static func spent(_ code: String?) -> Bool {
        code == "already_done" || code == "request_mismatch"
    }

    /// 送到一半斷線：同一個編號再送一次不會多扣。回 false 就別再送
    mutating func lost() -> Bool {
        defer { lostOnce = true }
        return !lostOnce
    }

    mutating func after(_ code: String?, now: Int? = nil) -> Step {
        switch code ?? "" {
        case "clock":
            guard let now, !clockFixed else { return .stop }
            clockFixed = true
            return .fixClock(now)
        case "not_registered":
            return renewKey()
        case "attest_failed":
            // 多半是計數器晚到，同一把重簽就好；還是不行才換金鑰
            guard signedAgain else {
                signedAgain = true
                return .resend
            }
            return renewKey()
        case "busy":
            guard busyCount < Self.busyLimit else { return .stop }
            busyCount += 1
            return .wait(Self.busyWait)
        case "already_done", "request_mismatch":
            guard !idRenewed else { return .stop }
            idRenewed = true
            return .resend
        case "needs_purchase":
            guard !purchaseChecked else { return .stop }
            purchaseChecked = true
            return .checkPurchase
        case "ai_down", "ai_busy", "unavailable":
            guard downCount < Self.downLimit else { return .stop }
            downCount += 1
            return .wait(Self.downWait)
        default:
            // 題數用完、問太快、答案不合格：再送也一樣，或會再花一次錢
            return .stop
        }
    }

    private mutating func renewKey() -> Step {
        guard !keyRenewed else { return .stop }
        keyRenewed = true
        return .newKey
    }
}

/// 一題的編號（request_id）。同一題重試沿用，伺服器才不會扣兩次；伺服器說不能再用了才換。
/// 換過的那個要先存進對話的檔案（onRenew）才能送：只留在記憶體的話，送到一半關掉 app，重試會用舊的編號再扣一題
final class AskTicket: @unchecked Sendable {
    typealias Saver = @MainActor @Sendable (String) -> Void

    private let lock = NSLock()
    private var value: String
    private let onRenew: Saver?

    init(_ id: String = AskTicket.fresh(), onRenew: Saver? = nil) {
        value = id
        self.onRenew = onRenew
    }

    var id: String {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    /// 換一個編號，存好了才回來
    func renew() async {
        let id = change()
        await onRenew?(id)
    }

    private func change() -> String {
        lock.lock()
        defer { lock.unlock() }
        value = Self.fresh()
        return value
    }

    static func fresh() -> String { UUID().uuidString.lowercased() }
}
