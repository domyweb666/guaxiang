import StoreKit
import StoreKitTest
import XCTest

@testable import Guaxiang

/// 收費（多米 2026-11-21 買斷、12-25 購買頁用目錄、完整版含 10 題、沒買不能問、題包另外買）：題數、鎖哪幾區、鎖住的內容不從別的地方漏出來
final class PaywallTests: XCTestCase {
    private var savedQuota: Quota?
    private var savedAcks: Set<String> = []

    override func setUp() {
        super.setUp()
        lock(true)
        // 這裡測的是手機上自己算的題數：伺服器回過的題數、認過帳的題包先收起來，跑完放回去
        savedQuota = QuotaStore.value
        savedAcks = PackAcks.ids
        QuotaStore.set(nil)
        PackAcks.set([])
        PackSilent.reset()
        Paywall.denied = false
    }

    override func tearDown() {
        QuotaStore.set(savedQuota)
        PackAcks.set(savedAcks)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.fullVersion)
        super.tearDown()
    }

    private func lock(_ on: Bool, bought: Bool = false) {
        UserDefaults.standard.set(on, forKey: Storage.Keys.paywallTest)
        UserDefaults.standard.set(bought, forKey: Storage.Keys.fullVersion)
    }

    private func loadRules() throws -> Rules {
        let bundle = Bundle(for: PaywallTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))
        return try Rules.decode(Data(contentsOf: url))
    }

    private func report(_ change: (inout Guaxiang.Measurement) -> Void = { _ in }) throws -> Report {
        let rules = try loadRules()
        var m = Sample.measurement(rulesVersion: rules.version)
        change(&m)
        return Report(measurement: m, rules: rules)
    }

    // MARK: 題數

    func testFreeUsersCannotAsk() {
        XCTAssertEqual(Paywall.allowance(purchased: false), 0)
        XCTAssertEqual(Paywall.left(asked: 0, purchased: false), 0)
        PackLedger.set([])
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsFull)
        XCTAssertFalse(Paywall.needsPack)
        XCTAssertEqual(Paywall.questionsNote, "在完整版裡")
    }

    func testFullVersionIncludesTen() {
        XCTAssertEqual(Paywall.allowance(purchased: true), 10)
        XCTAssertEqual(Paywall.left(asked: 0, purchased: true), 10)
        XCTAssertEqual(Paywall.left(asked: 9, purchased: true), 1)
        XCTAssertEqual(Paywall.left(asked: 10, purchased: true), 0)
    }

    func testEachPackAddsTen() {
        XCTAssertEqual(Paywall.allowance(purchased: true, packs: 2), 30)
        // 10 題用完才買一包，還有 10 題
        XCTAssertEqual(Paywall.left(asked: 10, purchased: true, packs: 1), 10)
        XCTAssertEqual(Paywall.left(asked: 20, purchased: true, packs: 1), 0)
        // 完整版退款了，買過的題包還在
        XCTAssertEqual(Paywall.left(asked: 3, purchased: false, packs: 1), 7)
    }

    func testLeftNeverGoesNegative() {
        XCTAssertEqual(Paywall.left(asked: 99, purchased: false), 0)
        XCTAssertEqual(Paywall.left(asked: 99, purchased: true, packs: 3), 0)
        XCTAssertEqual(Paywall.allowance(purchased: true, packs: -1), 10)
    }

    /// 同一筆題包只算一次；鑰匙圈和一般設定哪邊有都算；退款就拿掉
    func testPackLedger() {
        XCTAssertEqual(PackLedger.merged(keychain: "11,12", defaults: "12,13"), ["11", "12", "13"])
        XCTAssertEqual(PackLedger.merged(keychain: nil, defaults: nil), [])
        XCTAssertEqual(PackLedger.merged(keychain: "", defaults: "7"), ["7"])
        let before = PackLedger.ids
        defer { PackLedger.set(before) }
        PackLedger.set([])
        XCTAssertTrue(PackLedger.add("901"))
        XCTAssertFalse(PackLedger.add("901"))
        XCTAssertEqual(PackLedger.count, 1)
        lock(true, bought: true)
        QuestionCount.set(10)
        defer { QuestionCount.set(0) }
        XCTAssertEqual(Paywall.questionsLeft, 10)
        PackLedger.remove("901")
        XCTAssertEqual(Paywall.questionsLeft, 0)
        XCTAssertTrue(Paywall.needsPack)
        XCTAssertEqual(Paywall.questionsNote, "還能問 0 題")
    }

    func testOutOfQuestionsHasNoPrice() {
        XCTAssertFalse(Paywall.outOfQuestions.contains("$"))
        XCTAssertFalse(Paywall.outOfQuestions.contains("元"))
    }

    /// 重裝之後一般設定是空的，鑰匙圈還在：用大的那個，不歸零
    func testQuestionCountSurvivesReinstall() {
        XCTAssertEqual(QuestionCount.merged(keychain: "4", defaults: 0), 4)
        XCTAssertEqual(QuestionCount.merged(keychain: nil, defaults: 3), 3)
        XCTAssertEqual(QuestionCount.merged(keychain: "壞掉", defaults: 2), 2)
        XCTAssertEqual(QuestionCount.merged(keychain: "-5", defaults: 0), 0)
    }

    // MARK: 鎖哪幾區

    func testWhatIsLocked() throws {
        let r = try report()
        for s in [ReportSection.palaces, .santing, .liunian, .others] { XCTAssertTrue(r.locks(s), s.title) }
        for s in [ReportSection.wuxing, .officials, .cannotSee, .diagram] { XCTAssertFalse(r.locks(s), s.title) }
    }

    func testNothingLockedWhenOffOrBoughtOrSample() throws {
        let r = try report()
        lock(false)
        XCTAssertTrue(ReportSection.allCases.allSatisfy { !r.locks($0) })
        XCTAssertNil(Paywall.questionsLeft)
        lock(true, bought: true)
        XCTAssertTrue(ReportSection.allCases.allSatisfy { !r.locks($0) })
        lock(true)
        let sample = Report.sample(try loadRules())
        XCTAssertTrue(ReportSection.allCases.allSatisfy { !sample.locks($0) })
    }

    /// 首頁和封面那幾列也不能露出鎖住的結論；買了馬上回來，不用重開報告
    func testHighlightsHideLockedGoods() throws {
        let r = try report()
        XCTAssertTrue(r.highlights.contains { $0.section == .palaces })
        XCTAssertTrue(r.shownHighlights.allSatisfy { $0.section == .officials })
        lock(true, bought: true)
        XCTAssertEqual(r.shownHighlights.map(\.id), r.highlights.map(\.id))
    }

    // MARK: 問古書不漏

    /// 送給 AI 的依據裡沒有鎖住的結果，只有一條說它在完整版
    func testPackHasNoLockedResults() throws {
        let r = try report()
        let full = Pack.build(r, profile: nil)
        let pack = Pack.build(r, profile: nil, locked: true)
        let keys = Set(pack.map(\.key))
        XCTAssertTrue(keys.contains(Pack.lockedKey))
        XCTAssertFalse(full.contains { $0.key == Pack.lockedKey })
        XCTAssertFalse(keys.contains("santing"))
        XCTAssertFalse(keys.contains("liunian"))
        for x in r.others { XCTAssertFalse(keys.contains(x.id), x.id) }
        for x in r.palaces where x.palace.measure != nil { XCTAssertFalse(keys.contains("gong-" + x.palace.id)) }
        // 買了也看不到的那幾件照舊寫沒看，不說在完整版
        for g in r.unseenTopics { XCTAssertTrue(keys.contains("gong-" + g.id), g.topic) }
        let all = pack.map { $0.title + $0.text }.joined()
        for x in r.fortunes {
            if let say = x.palace.say { XCTAssertFalse(all.contains(say.good), say.good) }
        }
        XCTAssertEqual(pack.map(\.id), (1...pack.count).map { "E\($0)" })
    }

    /// 這次真的沒看的，不說成「在完整版裡」
    func testUnseenIsNotSoldAsLocked() throws {
        let r = try report {
            $0.answers.browTattoo = true
            $0.hasHair = false
        }
        let pack = Pack.build(r, profile: nil, locked: true)
        let locked = try XCTUnwrap(pack.first { $0.key == Pack.lockedKey })
        XCTAssertTrue(locked.text.contains("錢財"), locked.text)
        for word in ["整體運勢", "兄弟朋友", "臉的三段"] { XCTAssertFalse(locked.text.contains(word), locked.text) }
        XCTAssertTrue(pack.contains { $0.key == "gong-ming" })
        XCTAssertTrue(pack.contains { $0.key == "santing" })
        XCTAssertFalse(LocalAnswer.isLocked("整體運勢那一項，古書怎麼說？", report: r))
        // 有拉髮際線時，整體格局就是三段的結果，不能從這一題漏出來
        let hair = try report { $0.answers.browTattoo = true }
        let hairPack = Pack.build(hair, profile: nil, locked: true)
        let whole = LocalAnswer.reply("整體運勢那一項，古書怎麼說？", report: hair, pack: hairPack, age: nil, year: 2026)
        XCTAssertFalse(try XCTUnwrap(whole).answer.contains("整體格局"))
        XCTAssertFalse(LocalAnswer.isLocked(AskSuggestions.santing, report: r))
        XCTAssertTrue(LocalAnswer.isLocked("古書怎麼看我的財運？", report: r))
    }

    /// 建議的小籤不放鎖住的題；自己打一模一樣的字，也只回「在完整版裡」
    func testSuggestionsAndLocalAnswersStayLocked() throws {
        let r = try report()
        var profile = Profile()
        profile.age = 30
        profile.topics = ["錢財", "整體", "感情"]
        let list = AskSuggestions.list(report: r, profile: profile)
        XCTAssertGreaterThanOrEqual(list.count, 3)
        XCTAssertTrue(list.allSatisfy { !LocalAnswer.isLocked($0, report: r) }, "\(list)")
        let pack = Pack.build(r, profile: profile, locked: true)
        let locked = [
            AskSuggestions.liunian, AskSuggestions.santing, "古書怎麼看我的財運？", "整體運勢那一項，古書怎麼說？",
            "朋友那一項，古書怎麼說？", "子女和兄弟姊妹，古書看臉上哪裡？"
        ]
        for q in locked {
            XCTAssertTrue(LocalAnswer.isLocked(q, report: r), q)
            XCTAssertTrue(LocalAnswer.covers(q, report: r, hasAge: false), q)
            let reply = try XCTUnwrap(LocalAnswer.reply(q, report: r, pack: pack, age: 30, year: 2026), q)
            XCTAssertTrue(reply.answer.hasPrefix(LocalAnswer.lockedLine), reply.answer)
            var entry = ChatEntry(q: q, a: reply.answer, pack: pack, t: Date())
            entry.kind = reply.kind
            XCTAssertTrue(entry.onlyLocked, q)
        }
        // 臉上看不到的，買了也沒有，不騙人說在完整版
        XCTAssertFalse(LocalAnswer.isLocked("感情方面古書怎麼說？", report: r))
        XCTAssertFalse(LocalAnswer.isLocked(AskSuggestions.guan, report: r))
        lock(true, bought: true)
        XCTAssertFalse(locked.contains { LocalAnswer.isLocked($0, report: r) })
    }

    /// 給 AI 的那句指令不出現在畫面看得到的依據裡
    func testInstructionOnlyGoesToAI() throws {
        let pack = Pack.build(try report(), profile: nil, locked: true)
        XCTAssertFalse(pack.contains { $0.text.contains("只能回答") })
        let sent = Pack.forAI(pack)
        XCTAssertEqual(sent.filter { $0.text.contains("只能回答") }.map(\.key), [Pack.lockedKey])
        XCTAssertEqual(sent.map(\.id), pack.map(\.id))
    }

    /// 收費打開前、退款之前問到的鎖住內容，畫面上換掉；買了就回來。沒鎖的回答不動
    @MainActor
    func testOldAnswersAreHidden() throws {
        let r = try report()
        let full = Pack.build(r, profile: nil)
        func entry(_ key: String) throws -> ChatEntry {
            let id = try XCTUnwrap(full.first { $0.key == key }?.id)
            var e = ChatEntry(q: "問", a: "結論［\(id)］。", pack: full, t: Date())
            e.kind = .answer
            return e
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = AskChat(report: r, storage: Storage(directory: folder))
        for key in ["gong-caibo", "santing"] {
            let old = try entry(key)
            XCTAssertTrue(chat.shown(old).onlyLocked, key)
            XCTAssertFalse(chat.shown(old).pack.contains { $0.key == key }, key)
            lock(true, bought: true)
            XCTAssertEqual(chat.shown(old), old)
            lock(true)
        }
        let free = try entry("wuxing")
        XCTAssertEqual(chat.shown(free), free)
    }

    /// 一般的回答要算題數
    func testNormalAnswerCounts() throws {
        let r = try report()
        let pack = Pack.build(r, profile: nil, locked: true)
        var entry = ChatEntry(q: "眉毛", a: "你的眉毛比眼睛長［E1］。這部分在完整版裡［E\(pack.count)］。", pack: pack, t: Date())
        entry.kind = .answer
        XCTAssertFalse(entry.onlyLocked)
    }

    // MARK: 購買頁的目錄

    func testOfferListsWhatYouGet() throws {
        let offer = PaywallOffer(report: try report(), asks: true)
        XCTAssertEqual(offer.chapters.map(\.title), ["臉形", "五官", "運勢", "三段", "流年", "其他古書說法", "問古書 10 題"])
        XCTAssertEqual(offer.chapters.filter(\.free).map(\.title), ["臉形", "五官"])
        XCTAssertNil(offer.warning)
        // 問古書還沒開通就不能拿來賣
        XCTAssertFalse(PaywallOffer(report: nil, asks: false).chapters.contains { $0.title.contains("問古書") })
    }

    /// 勾了紋眉：買之前先講哪幾件看不到
    func testOfferWarnsBeforeBuying() throws {
        let brow = PaywallOffer(report: try report { $0.answers.browTattoo = true }, asks: true)
        let line = try XCTUnwrap(brow.warning)
        XCTAssertTrue(line.contains("紋眉"), line)
        XCTAssertTrue(line.contains("整體運勢") && line.contains("兄弟朋友") && !line.contains("錢財"), line)
        XCTAssertTrue(line.hasSuffix("買了也看不到。"), line)
        XCTAssertEqual(brow.chapters.first { $0.title == "運勢" }?.badge, "3 件有 1 件")

        let hair = PaywallOffer(
            report: try report {
                $0.hasHair = false
            }, asks: true)
        XCTAssertEqual(hair.warning, "你掃描時沒有拉髮際線，三段這次沒看，買了也看不到。")
    }

    /// 購買相關的字不用「解鎖」，不寫死價格
    func testWording() throws {
        let r = try report()
        var texts = [Paywall.outOfQuestions, LocalAnswer.lockedLine]
        for s in ReportSection.allCases { texts.append(LockedText.lead(s, report: r)) }
        texts += LockedText.rows(.palaces, report: r).map(\.place)
        texts += PaywallOffer(report: r, asks: true).chapters.flatMap { [$0.title, $0.detail ?? "", $0.badge ?? ""] }
        for result in [BuyResult.pending, .unconfirmed, .unverified, .offline, .blocked, .fail] {
            texts.append(try XCTUnwrap(result.message))
            // 題包不能用恢復購買拿回來，不叫人去按
            let pack = try XCTUnwrap(result.packMessage)
            XCTAssertFalse(pack.contains("恢復購買"), pack)
            texts.append(pack)
        }
        lock(true, bought: true)
        texts.append(Paywall.outOfQuestions)
        lock(true)
        for t in texts {
            for word in ["解鎖", "$", "150", "限時"] { XCTAssertFalse(t.contains(word), t) }
        }
        // 鎖住的卡只說看臉上哪裡，不先露結論
        for row in LockedText.rows(.palaces, report: r) { XCTAssertTrue(row.place.hasPrefix("看"), row.place) }
    }

    // MARK: 時限

    /// App Store 一直不回，時間到就算失敗，不會一直轉圈
    func testTimeoutGivesUp() async {
        let start = Date()
        do {
            _ = try await Timeout.run(0.2) { () async throws -> Int in
                // 不理會取消，跟 StoreKit 一樣
                await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + 3) { c.resume() } }
                return 1
            }
            XCTFail("應該要放棄")
        } catch {
            XCTAssertTrue(error is Timeout.Expired)
            XCTAssertEqual(Purchases.failure(error), .offline)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}

/// 用 StoreKit 的測試商店真的買一次、退款一次（不連 App Store、不花錢）。
/// 有的機器上 purchase() 會一直等，所以平常不跑；環境變數 GUAXIANG_STOREKIT=1 才跑
@MainActor
final class PurchaseFlowTests: XCTestCase {
    private let suite = "guaxiang.tests.purchase"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        UserDefaults.standard.removeObject(forKey: Storage.Keys.paywallTest)
        super.tearDown()
    }

    private func store() async throws -> SKTestSession {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GUAXIANG_STOREKIT"] == "1", "要開 GUAXIANG_STOREKIT=1 才跑")
        let url = try XCTUnwrap(Bundle(for: PurchaseFlowTests.self).url(forResource: "Full", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        // GitHub 的模擬器上測試商店常常起不來（SKInternalErrorDomain 3），那時候商品是空的、purchase() 會一直等。
        // 先問一次商品，問不到就略過，不要卡 20 分鐘
        let found = try? await Timeout.run(10) { try await Product.products(for: [Paywall.fullReportProductID]) }
        try XCTSkipIf(found?.isEmpty ?? true, "這台機器的測試商店沒有起來")
        // 價格不是 Full.storekit 的 150：連到真的沙盒了，按購買會跳 Apple 登入，一直等
        try XCTSkipUnless(found?.first?.displayPrice.contains("150") ?? false, "讀到的不是測試商店的價格")
        return session
    }

    func testBuyThenRefundLocksAgain() async throws {
        let session = try await store()
        UserDefaults.standard.set(true, forKey: Storage.Keys.paywallTest)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let shop = Purchases(defaults: defaults)
        await shop.refresh()
        XCTAssertFalse(shop.full)

        shop.loadPrice()
        for _ in 0..<50 where shop.price == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(try XCTUnwrap(shop.price).contains("150"))

        let result = await shop.buy()
        XCTAssertEqual(result, .ok)
        XCTAssertTrue(shop.full)
        XCTAssertEqual(shop.notice, Purchases.boughtNotice)
        XCTAssertTrue(defaults.bool(forKey: Storage.Keys.fullVersion))

        // 換一支手機：同一個 Apple 帳號打開就有
        let other = Purchases(defaults: defaults)
        await other.refresh()
        XCTAssertTrue(other.full)

        let deal = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: deal.identifier)
        await shop.refresh()
        XCTAssertFalse(shop.full)
        XCTAssertNil(shop.notice)
        XCTAssertFalse(defaults.bool(forKey: Storage.Keys.fullVersion))
    }

    /// 買一包題包多 10 題，再買一包再多 10 題
    func testEachPackBoughtAddsTen() async throws {
        _ = try await store()
        UserDefaults.standard.set(true, forKey: Storage.Keys.paywallTest)
        let before = PackLedger.ids
        defer { PackLedger.set(before) }
        PackLedger.set([])
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let shop = Purchases(defaults: defaults)
        let first = await shop.buy()
        XCTAssertEqual(first, .ok)

        shop.loadPackPrice()
        for _ in 0..<50 where shop.packPrice == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(try XCTUnwrap(shop.packPrice).contains("30"))

        let one = await shop.buyPack()
        XCTAssertEqual(one, .ok)
        XCTAssertEqual(shop.packs, 1)
        let two = await shop.buyPack()
        XCTAssertEqual(two, .ok)
        XCTAssertEqual(shop.packs, 2)
        XCTAssertEqual(PackLedger.count, 2)
    }
}
