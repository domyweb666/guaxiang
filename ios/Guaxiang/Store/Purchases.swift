import Foundation
import StoreKit
import UIKit
import os

/// 按了購買之後的結果
enum BuyResult: Equatable {
    case ok, busy, cancel, pending, unconfirmed, unverified, offline, blocked, fail

    /// 買題包沒買成時講的那一句。題包不能用「恢復購買」拿回來，所以不叫人去按
    var packMessage: String? {
        switch self {
        case .pending: return "等家長同意。同意之後，題數會自己加上去。"
        case .unconfirmed: return "Apple 還沒回覆買好了沒。買成的話，題數等一下會自己加上去，不會重複扣款。"
        case .unverified: return "這筆購買驗不過，題數還沒加上去。"
        default: return message
        }
    }

    /// 購買頁按鈕上面那一句。買好了直接關頁，取消不是錯，都不用講
    var message: String? {
        switch self {
        case .ok, .busy, .cancel: return nil
        case .pending: return "等家長同意。同意之後，完整版會自己打開。"
        case .unconfirmed: return "Apple 還沒回覆買好了沒。等一下按「恢復購買」，不會重複扣款。"
        case .unverified: return "這筆購買驗不過，完整版還沒打開。按「恢復購買」再試一次。"
        case .offline: return "連不到 App Store，沒有扣款。檢查網路再試一次。"
        case .blocked: return "這個 Apple 帳號現在不能買。看一下「螢幕使用時間」有沒有關掉 App 內購買。"
        case .fail: return "沒有買成，請再試一次。"
        }
    }
}

/// 按了恢復購買之後的結果
enum RestoreResult: Equatable {
    case ok, busy, cancel, none, unverified, offline
}

/// 完整版的買賣：問 Apple 買了沒、讀價格、買、恢復購買。做法照茄記 2.x 的 Purchases。
/// - 買了沒只看 Transaction.currentEntitlements：驗過簽章、沒被退款的才算
/// - 手機上記的那一格只是上次的結果：打開 app、回到前景、買完、恢復完都重問一次，以 Apple 為準
/// - 憑證（Apple 簽過的那串字）只在問古書、查題數時送給伺服器，手機上不存、不印出來
/// - 題數的帳本在伺服器：題包要伺服器認了帳，才跟 Apple 說收到
/// - 價格只用 App Store 傳回來的字，畫面上不寫死
@MainActor
final class Purchases: ObservableObject {
    static let shared = Purchases()
    /// 跟 Apple 要價格最多等幾秒（豆鍵被退過：審查的 iPad 上一直轉圈）
    static let patience: Double = 10
    private static let log = Logger(subsystem: "org.domyweb.guaxiang", category: "purchase")

    @Published private(set) var full: Bool
    @Published private(set) var price: String?
    @Published private(set) var priceFailed = false
    /// 題包的價格。讀不到就不顯示那顆鈕旁邊的價錢，按下去會再問一次
    @Published private(set) var packPrice: String?
    /// 買了幾包題包。畫面靠它知道題數變了
    @Published private(set) var packs = PackLedger.count
    /// 伺服器上次回的題數。畫面靠它知道題數變了；還沒問到是 nil
    @Published private(set) var quota: Quota? = QuotaStore.value
    /// 正在買或正在恢復，那兩顆先不能再點
    @Published private(set) var busy = false
    /// 剛買好、剛恢復：報告上面放一句，離開報告就收掉
    @Published var notice: String?
    static let boughtNotice = "完整版買好了"

    /// 跟 StoreKit 要憑證的兩條路。測試換成假的，不用真的買
    struct Deals {
        struct Full {
            /// 那筆交易的編號，重買會換一個
            let id: String
            let jws: String
        }

        /// 一筆驗過的題包交易：送給伺服器看的那幾樣，和怎麼跟 Apple 說收到
        struct Pack {
            let pack: PackSync.Held
            let finish: () async -> Void
        }

        var full: () async -> Full?
        var packs: () async -> [Pack]
    }

    private let defaults: UserDefaults
    private let server: AskServer
    private let deals: Deals
    private var started = false
    private var pricing = false
    private var packPricing = false
    private var updates: Task<Void, Never>?
    private var lastUnverified = false
    /// 第幾次問 Apple。同時問了兩次，舊的那次晚回來就丟掉，不然會把剛買好的蓋回去
    private var asking = 0
    /// 第幾次按購買或恢復
    private var attempt = 0
    /// 按了之後等這麼多秒（app 在畫面上的時間）還沒結果，就先放開按鈕
    private static let stall = 25
    /// 等太久了：按鈕放開，畫面上講一句
    @Published private(set) var stalled = false
    /// 正在問伺服器題數。同時只問一個
    private var syncing = false
    /// 問到一半又有人要問（例如剛好買了題包）：這次問完再問一次
    private var syncAgain = false
    /// 上一次對帳連不到、或伺服器說不行
    private var syncFailed = false
    /// 拒收清單裡，已經去跟 Apple 說過收到的那幾筆。清單多了新的才再跑一次
    private var sweptRejects: Set<String> = []

    init(defaults: UserDefaults = .standard, server: AskServer = .shared, deals: Deals = .storeKit) {
        self.defaults = defaults
        self.server = server
        self.deals = deals
        full = defaults.bool(forKey: Storage.Keys.fullVersion)
    }

    /// 打開 app 時叫一次。之後聽著別處完成的交易：家長同意、退款、別台手機買的
    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
            if let shop = Shots.shop {
                PackLedger.set([])
                packs = 0
                settle(shop == "owned")
                return
            }
        #endif
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                if case .verified(let deal) = result { await self?.take(deal) }
                await self?.refresh()
            }
        }
        Task {
            for await result in StoreKit.Transaction.unfinished {
                if case .verified(let deal) = result { await take(deal) }
            }
            await refresh()
            await syncQuota()
        }
    }

    /// 收下一筆驗過的交易。題包要先記到帳上才能跟 Apple 說收到了：
    /// 說了之後 Apple 就不會再送這筆來，沒記到就等於白買。
    /// 帳本在伺服器，所以手機先記（買完馬上看得到多 10 題），等伺服器認了帳才說收到（book）；
    /// 沒認到的留著，下次打開 app、下次查題數再送
    private func take(_ deal: StoreKit.Transaction) async {
        guard deal.productID == Paywall.packProductID else {
            await deal.finish()
            return
        }
        let id = String(deal.id)
        // 伺服器拒收過的（退款了，或已經記在別人身上）：不記帳、不送，直接說收到
        if PackRejects.ids.contains(id) {
            PackLedger.remove(id)
            if packs != PackLedger.count { packs = PackLedger.count }
            await deal.finish()
            return
        }
        let revoked = deal.revocationDate != nil
        if revoked {
            PackLedger.remove(id)
        } else {
            PackLedger.add(id)
        }
        if packs != PackLedger.count { packs = PackLedger.count }
        // 上次伺服器認過帳、但還沒來得及說收到的
        if !revoked, PackAcks.ids.contains(id) {
            await deal.finish()
            return
        }
        // 退款的也一樣等伺服器說不收了才結。伺服器還用不了、沒買完整版的時候就先留著，Apple 會一直再送來，不會掉
        kickSync()
    }

    // MARK: 憑證和伺服器的題數

    /// 完整版那一筆的憑證
    func fullReceipt() async -> String? {
        await deals.full()?.jws
    }

    /// 這支手機用不了伺服器、收費沒開、手上什麼都沒買，就不問
    private var syncable: Bool {
        server.isReady && Paywall.enforced && (full || !PackLedger.ids.isEmpty)
    }

    /// 問伺服器現在剩幾題，順便把還沒認帳的題包送過去，等到有結果。問不到就算了，下次再問
    func syncQuota() async {
        kickSync()
        await syncDone()
    }

    /// 不等結果：買完、收到交易、問古書被說題數用完時用，伺服器慢或連不到都不能卡住。
    /// 問到一半又有人要問，這次問完再問一次
    func kickSync() {
        guard syncable else { return }
        if syncing {
            syncAgain = true
            return
        }
        syncing = true
        Task {
            repeat {
                syncAgain = false
                await syncOnce()
            } while syncAgain
            syncing = false
        }
    }

    /// 問古書之前叫：剛買的題包先記到帳上，不然會被說題數用完。沒有要送的馬上回來。
    /// 對帳失敗、題包還沒記到就丟錯，這一題先不送
    func bookPacksFirst() async throws {
        guard syncable else { return }
        let held = await deals.packs().map(\.pack)
        guard !PackSync.next(held).isEmpty else { return }
        if !syncing { kickSync() }
        await syncDone()
        try Task.checkCancellation()
        if syncFailed, !PackSync.next(held).isEmpty { throw AskError.server(AskError.packsWaiting) }
    }

    /// 等對帳做完。用看的不用等的：使用者按停止時要馬上放手
    private func syncDone() async {
        while syncing {
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
        }
    }

    private func syncOnce() async {
        syncFailed = false
        // 沒有完整版的憑證，伺服器認不出人，題包也記不了：不問，免得把題數存成 0
        guard let full = await deals.full() else { return }
        // 先看手機的帳再列交易：列到一半才買的不能當成「拿不出憑證」
        let known = PackLedger.ids
        let held = await deals.packs()
        PackSilent.start(full.id)
        let server = server
        let sync = PackSync(
            held: held.map(\.pack), known: known,
            left: { try await server.left(full: full.jws, packs: $0) },
            finish: { pack in await held.first { $0.pack.id == pack.id }?.finish() })
        do {
            try await sync.run()
            sweptRejects = PackRejects.ids
        } catch {
            syncFailed = true
            Self.log.error("quota failed: \(String(describing: type(of: error)), privacy: .public)")
        }
        // 只更新畫面，不能再叫一次對帳：連不到的時候會變成一直送，停不下來
        showQuota()
    }

    /// 拒收清單裡還沒跟 Apple 說收到的，找出來結掉
    private func finishRejected() async {
        let rejected = PackRejects.ids
        guard !rejected.isEmpty else { return }
        for await result in StoreKit.Transaction.unfinished {
            guard case .verified(let deal) = result, deal.productID == Paywall.packProductID,
                rejected.contains(String(deal.id))
            else { continue }
            await deal.finish()
        }
    }

    /// 問古書回來之後叫：讓畫面重畫。
    /// 伺服器帳上有手機還沒對過的題包，就再查一次，把那幾筆跟 Apple 說收到
    func quotaChanged() {
        showQuota()
        if let now = quota, !Set(now.packs).isSubset(of: PackAcks.ids) { kickSync() }
    }

    /// 題數變了，讓畫面重畫。有新拒收的題包也去結掉
    private func showQuota() {
        quota = QuotaStore.value
        if packs != PackLedger.count { packs = PackLedger.count }
        let rejected = PackRejects.ids
        if rejected != sweptRejects {
            sweptRejects = rejected
            Task { await finishRejected() }
        }
    }

    /// 重新問一次買了沒
    func refresh() async {
        #if DEBUG
            if Shots.shop != nil { return }
        #endif
        asking += 1
        let mine = asking
        var owned = false
        var unverified = false
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let deal) where deal.productID == Paywall.fullReportProductID:
                if deal.revocationDate == nil { owned = true }
            case .unverified(let deal, _) where deal.productID == Paywall.fullReportProductID:
                unverified = true
            default:
                break
            }
        }
        guard mine == asking else { return }
        lastUnverified = unverified && !owned
        // 買了、退了：重新問伺服器題數。不等它，恢復購買那顆鈕不能卡在伺服器
        if settle(owned) { kickSync() }
    }

    /// 回傳擁有狀態有沒有變。測試也會直接叫
    @discardableResult
    func settle(_ owned: Bool) -> Bool {
        // 先記下來再通知畫面：畫面重畫時會去讀 Paywall.purchased
        defaults.set(owned, forKey: Storage.Keys.fullVersion)
        let changed = full != owned
        if changed {
            // 伺服器上次回的題數是照舊的擁有狀態算的，不能再用：先照手機上記的算，等伺服器重新回
            QuotaStore.set(nil)
            Paywall.denied = false
            // 新買的 10 題從頭算，不能扣到以前問過的
            if owned { QuestionCount.set(0) }
            quota = nil
            full = owned
        }
        if !owned, notice != nil { notice = nil }
        if owned, busy { busy = false }
        return changed
    }

    /// 開始買或恢復。App Store 一直不回的話，不能讓按鈕永遠停在「處理中」。
    /// 付款視窗開著時 app 不在前景，那段時間不算
    private func begin() -> Int {
        attempt += 1
        let mine = attempt
        busy = true
        stalled = false
        Task { [weak self] in
            var waited = 0
            while waited < Self.stall {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.busy, self.attempt == mine else { return }
                if UIApplication.shared.applicationState == .active { waited += 1 }
            }
            guard let self, self.busy, self.attempt == mine else { return }
            self.busy = false
            self.stalled = true
        }
        return mine
    }

    private func end(_ mine: Int) {
        guard attempt == mine else { return }
        busy = false
        stalled = false
    }

    /// 讀價格。讀不到就照實說，讓人點一下重試
    func loadPrice() {
        guard Paywall.enforced, !pricing, !full || Paywall.denied, price == nil else { return }
        pricing = true
        if priceFailed { priceFailed = false }
        Task {
            defer { pricing = false }
            #if DEBUG
                if let shop = Shots.shop {
                    try? await Task.sleep(for: .milliseconds(500))
                    if shop != "down" { price = "NT$150" }
                    priceFailed = price == nil
                    return
                }
            #endif
            do {
                price = try await self.product()?.displayPrice
            } catch {
                Self.log.error("price failed: \(String(describing: type(of: error)), privacy: .public)")
            }
            priceFailed = price == nil
        }
    }

    /// 讀題包的價格。買了完整版、問古書開通了才需要
    func loadPackPrice() {
        guard Paywall.enforced, full, !packPricing, packPrice == nil else { return }
        packPricing = true
        Task {
            defer { packPricing = false }
            #if DEBUG
                if Shots.shop != nil {
                    packPrice = "NT$30"
                    return
                }
            #endif
            do {
                packPrice = try await self.product(Paywall.packProductID)?.displayPrice
            } catch {
                Self.log.error("pack price failed: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
    }

    private func product(_ id: String = Paywall.fullReportProductID) async throws -> Product? {
        try await Timeout.run(Self.patience) {
            try await Product.products(for: [id]).first
        }
    }

    /// 買一包題包。買成了題數馬上加上去。
    /// Apple 驗過就算買到；伺服器認帳是背景的事（take 裡面），連不到也不能說沒買成
    func buyPack() async -> BuyResult {
        guard !busy else { return .busy }
        let mine = begin()
        defer { end(mine) }
        #if DEBUG
            if Shots.shop != nil {
                try? await Task.sleep(for: .milliseconds(500))
                PackLedger.add("shot-\(PackLedger.count + 1)")
                packs = PackLedger.count
                return .ok
            }
        #endif
        let product: Product
        do {
            guard let found = try await self.product(Paywall.packProductID) else { return .fail }
            product = found
        } catch {
            Self.log.error("pack product failed: \(String(describing: type(of: error)), privacy: .public)")
            return Self.failure(error)
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let deal)):
                guard deal.revocationDate == nil else { return .unconfirmed }
                await take(deal)
                return .ok
            case .success(.unverified):
                return .unverified
            case .userCancelled:
                return .cancel
            case .pending:
                return .pending
            @unknown default:
                return .fail
            }
        } catch {
            Self.log.error("pack buy failed: \(String(describing: type(of: error)), privacy: .public)")
            let result = Self.failure(error)
            return result == .offline ? .unconfirmed : result
        }
    }

    func buy() async -> BuyResult {
        guard !busy else { return .busy }
        let mine = begin()
        defer { end(mine) }
        #if DEBUG
            if Shots.shop != nil {
                try? await Task.sleep(for: .milliseconds(500))
                settle(true)
                notice = Self.boughtNotice
                return .ok
            }
        #endif
        // 只有跟 Apple 要商品這一步限時。付款視窗出來之後人在按，不能限
        let product: Product
        do {
            guard let found = try await self.product() else { return .fail }
            product = found
        } catch {
            Self.log.error("product failed: \(String(describing: type(of: error)), privacy: .public)")
            return Self.failure(error)
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let deal)):
                // 這筆交易本身就是證明，不等「現在有哪些」那份清單更新；還在路上的查詢作廢
                guard deal.revocationDate == nil else { return .unconfirmed }
                asking += 1
                settle(true)
                Paywall.denied = false
                await deal.finish()
                notice = Self.boughtNotice
                kickSync()
                return .ok
            case .success(.unverified):
                await refresh()
                return .unverified
            case .userCancelled:
                return .cancel
            case .pending:
                return .pending
            @unknown default:
                return .fail
            }
        } catch {
            Self.log.error("buy failed: \(String(describing: type(of: error)), privacy: .public)")
            // 付款送出去之後才斷線，扣了沒不知道，不能說沒扣
            let result = Self.failure(error)
            return result == .offline ? .unconfirmed : result
        }
    }

    func restore() async -> RestoreResult {
        guard !busy else { return .busy }
        let mine = begin()
        defer { end(mine) }
        do {
            try await AppStore.sync()
        } catch {
            if case .userCancelled? = error as? StoreKitError { return .cancel }
            Self.log.error("restore failed: \(String(describing: type(of: error)), privacy: .public)")
            return .offline
        }
        await refresh()
        if full {
            notice = RestoreResult.ok.message
            Paywall.denied = false
            // 換手機、重裝：題數跟著買斷那一筆回來
            kickSync()
            return .ok
        }
        return lastUnverified ? .unverified : .none
    }

    /// StoreKit 丟出來的錯換成畫面要分的幾種。認不得的當一般失敗
    nonisolated static func failure(_ error: Error) -> BuyResult {
        if error is Timeout.Expired { return .offline }
        if let kit = error as? StoreKitError {
            switch kit {
            case .userCancelled: return .cancel
            case .networkError: return .offline
            case .notAvailableInStorefront, .notEntitled: return .blocked
            default: return .fail
            }
        }
        if case .purchaseNotAllowed? = error as? Product.PurchaseError { return .blocked }
        return .fail
    }
}

extension Purchases.Deals {
    static let storeKit = Purchases.Deals(full: { await latestFull() }, packs: { await listPacks() })

    /// 完整版那一筆。退款過的也照送，伺服器自己會看
    private static func latestFull() async -> Full? {
        guard let latest = await StoreKit.Transaction.latest(for: Paywall.fullReportProductID),
            case .verified(let deal) = latest
        else { return nil }
        return Full(id: String(deal.id), jws: latest.jwsRepresentation)
    }

    /// 手上找得到的題包交易：還沒說收到的，加上買過的紀錄
    /// （iOS 18 以後、Info.plist 有 SKIncludeConsumableInAppPurchaseHistory 才列得出已經說收到的；iOS 17 列不出來也沒關係）。
    /// 同一筆只留一個
    private static func listPacks() async -> [Pack] {
        var seen = Set<String>()
        var found: [Pack] = []
        for await result in StoreKit.Transaction.unfinished {
            guard let one = pack(result, open: true) else { continue }
            if seen.insert(one.pack.id).inserted { found.append(one) }
        }
        for await result in StoreKit.Transaction.all {
            guard let one = pack(result, open: false) else { continue }
            if seen.insert(one.pack.id).inserted { found.append(one) }
        }
        return found
    }

    private static func pack(_ result: VerificationResult<StoreKit.Transaction>, open: Bool) -> Pack? {
        guard case .verified(let deal) = result, deal.productID == Paywall.packProductID else { return nil }
        let held = PackSync.Held(
            id: String(deal.id), jws: result.jwsRepresentation, revoked: deal.revocationDate != nil, open: open)
        return Pack(pack: held, finish: { await deal.finish() })
    }
}

/// 等一件事最多幾秒，超過就當失敗。StoreKit 不理會取消，用 task group 會等它跑完，等於沒設時限
/// （豆鍵 2026-11-11 被退的原因）。改成兩個各跑各的，先到的算數
enum Timeout {
    struct Expired: Error {}

    static func run<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let reply = ReplyOnce(continuation)
            Task {
                do {
                    reply.send(.success(try await work()))
                } catch {
                    reply.send(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                reply.send(.failure(Expired()))
            }
        }
    }
}

/// 只讓第一個回覆送出去（continuation 回覆兩次會閃退）
private final class ReplyOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func send(_ result: Result<T, Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
