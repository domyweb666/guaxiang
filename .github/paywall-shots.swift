import UIKit
import XCTest

/// 暫時的：走一遍「還沒買 → 購買頁 → 買 → 回同一頁」並截圖。看完就刪。
/// 報告和商店都是 App/Shots.swift 的假資料，不連 App Store。真的買要在 TestFlight 用沙盒帳號驗
final class PaywallShots: XCTestCase {
    private let app = XCUIApplication()
    private var mode: String { ProcessInfo.processInfo.environment["SHOT_MODE"] ?? "light" }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        // 沒過的時候也留一張，看得到停在哪
        shot("end-" + name.filter { $0.isLetter || $0.isNumber })
        super.tearDown()
    }

    private func shot(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = mode + "-" + name
        item.lifetime = .keepAlways
        add(item)
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private func text(_ label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private func launch(_ extra: [String] = [], shop: String = "ok") {
        var args = ["-appearance", mode == "dark" ? "dark" : "light", "-paywall.test", "YES", "-shotShop", shop]
        if mode == "large" {
            args += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        args += ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        app.launchArguments = args + extra
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
    }

    private func wait(_ seconds: TimeInterval, _ what: String, until ready: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !ready(), Date() < end { usleep(300_000) }
        XCTAssertTrue(ready(), what)
    }

    private func openReport(shop: String = "ok", _ extra: [String] = []) {
        launch(["-shotOpening", "1"] + extra, shop: shop)
        let tab = app.tabBars.buttons["設定"]
        XCTAssertTrue(tab.waitForExistence(timeout: 60), "報告視窗沒升起來")
        wait(40, "報告視窗還沒停好") { tab.isHittable }
        sleep(5) // 等「拿到新印章」那一條收掉
        // 拉成整頁，內容比較看得到
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
        sleep(2)
    }

    private func scrollTo(_ e: XCUIElement) {
        var n = 0
        while !(e.exists && e.isHittable), n < (mode == "large" ? 40 : 12) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            n += 1
        }
        XCTAssertTrue(e.isHittable, "捲不到 \(e)")
    }

    private func segment(_ name: String) -> XCUIElement {
        app.segmentedControls.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// 掃描前就看得到價格
    func test1Consent() {
        launch()
        XCTAssertTrue(button("開始掃描").waitForExistence(timeout: 40))
        button("開始掃描").tap()
        XCTAssertTrue(app.buttons["繼續"].waitForExistence(timeout: 20))
        app.swipeUp()
        wait(20, "掃描前沒有價格") { text("150").exists }
        shot("1-consent")
    }

    /// 主線：五官 → 運勢鎖住 → 購買頁 → 買 → 同一頁打開
    func test2BuyFlow() {
        openReport()
        shot("2-free-top")
        let fortune = segment("運勢")
        scrollTo(fortune)
        XCTAssertTrue(segment("五官").isSelected, "沒買的要先停在五官")
        XCTAssertTrue(fortune.label.contains("完整版"), "旁白念不出鎖住：\(fortune.label)")
        shot("2-free-officials")
        fortune.tap()
        XCTAssertTrue(text("運勢在完整版裡").waitForExistence(timeout: 10))
        let see = button("看完整版有什麼")
        scrollTo(see)
        shot("2-locked")
        segment("三段").tap()
        XCTAssertTrue(text("三段在完整版裡").waitForExistence(timeout: 10))
        shot("2-locked-santing")
        segment("流年").tap()
        XCTAssertTrue(text("流年在完整版裡").waitForExistence(timeout: 10))
        segment("運勢").tap()
        XCTAssertTrue(text("運勢在完整版裡").waitForExistence(timeout: 10))
        scrollTo(see)
        see.tap()
        let buy = button("購買完整版")
        XCTAssertTrue(buy.waitForExistence(timeout: 25), "價格沒讀到")
        sleep(1)
        shot("2-paywall")
        app.buttons["先不用"].tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 10), "先不用沒有關掉")
        see.tap()
        XCTAssertTrue(buy.waitForExistence(timeout: 25))
        sleep(1)
        buy.tap()
        XCTAssertTrue(text("完整版買好了").waitForExistence(timeout: 40), "買完沒有回到報告")
        sleep(1)
        XCTAssertTrue(segment("運勢").isSelected, "買完沒有停在同一區")
        XCTAssertFalse(segment("運勢").label.contains("完整版"), "買完鎖還在")
        XCTAssertFalse(text("運勢在完整版裡").exists)
        shot("2-bought")
        app.tabBars.buttons["設定"].tap()
        let owned = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '已購買'")).firstMatch
        XCTAssertTrue(owned.waitForExistence(timeout: 10))
        scrollTo(owned)
        shot("2-settings-owned")
    }

    /// 紅色按鈕捲過標題底下時，標題要一直看得到
    func test7Title() {
        openReport()
        let fortune = segment("運勢")
        scrollTo(fortune)
        fortune.tap()
        let see = button("看完整版有什麼")
        scrollTo(see)
        let bar = app.navigationBars.firstMatch.frame
        var n = 0
        while see.exists, see.frame.maxY > bar.midY, n < 30 {
            let near = see.frame.minY < bar.maxY + 10
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: near ? 0.765 : 0.74)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            n += 1
            if see.exists, see.frame.minY < bar.maxY { usleep(700_000); shot("7-title-\(n)") }
        }
    }

    /// 設定頁、其他古書說法、問古書
    func test3Around() {
        openReport()
        let others = button("其他古書說法")
        scrollTo(others)
        shot("3-toc")
        others.tap()
        XCTAssertTrue(text("其他古書說法在完整版裡").waitForExistence(timeout: 10))
        shot("3-others")
        app.tabBars.buttons["問古書"].tap()
        XCTAssertTrue(text("自己打字問在完整版裡").waitForExistence(timeout: 10))
        shot("3-ask")
        XCTAssertFalse(button("財運").exists, "鎖住的題還在小籤上")
        app.tabBars.buttons["設定"].tap()
        let restore = button("恢復購買")
        scrollTo(restore)
        shot("3-settings-free")
        button("完整版").tap()
        XCTAssertTrue(app.buttons["先不用"].waitForExistence(timeout: 10))
        app.buttons["關閉"].tap()
    }

    /// 沒買完整版：不能自己打字問，現成的題目照樣能點
    func test4AskOut() {
        openAsk()
        XCTAssertTrue(text("自己打字問在完整版裡").waitForExistence(timeout: 10))
        sleep(1)
        shot("4-ask-out")
        if mode == "large" {
            XCTAssertTrue(text("自己打字問在完整版裡").isHittable, "最大字級一打開要看得到這張卡")
            scrollTo(button("看完整版有什麼"))
            shot("4-ask-out-button")
        } else {
            XCTAssertTrue(button("看完整版有什麼").isHittable, "按鈕要一打開就按得到")
        }
        // 現成的題目照樣能點
        let ready = button("五官，哪幾項")
        if mode == "large" { scrollTo(ready) }
        ready.tap()
        XCTAssertTrue(text("直接從你的報告回答").waitForExistence(timeout: 10))
        sleep(1)
        shot("4-ask-local")
    }

    private func openAsk(shop: String = "ok", _ extra: [String] = []) {
        launch(["-shotOpening", "1"] + extra, shop: shop)
        let tab = app.tabBars.buttons["問古書"]
        XCTAssertTrue(tab.waitForExistence(timeout: 60))
        wait(40, "報告視窗還沒停好") { tab.isHittable }
        sleep(5)
        tab.tap()
    }

    /// 買了完整版、題數用完：再買 10 題，買完就能繼續問
    func test6Pack() {
        openAsk(shop: "owned", ["-ask.count", "10"])
        XCTAssertTrue(text("題數用完了").waitForExistence(timeout: 10))
        let more = button("再買 10 題")
        scrollTo(more)
        wait(10, "題包沒有價格") { more.label.contains("30") }
        sleep(1)
        shot("6-out")
        more.tap()
        XCTAssertTrue(text("還能問 10 題").waitForExistence(timeout: 15), "買完題數沒有加上去")
        XCTAssertFalse(text("題數用完了").exists)
        sleep(1)
        shot("6-more")
    }

    /// App Store 讀不到價格：要能重試，不能一直轉
    func test5NoPrice() throws {
        try XCTSkipUnless(mode == "light", "只在淺色跑一次")
        openReport(shop: "down")
        app.tabBars.buttons["設定"].tap()
        scrollTo(button("恢復購買"))
        button("完整版").tap()
        let again = button("點一下重試")
        XCTAssertTrue(again.waitForExistence(timeout: 25), "讀不到價格沒有重試")
        shot("5-no-price")
        again.tap()
        sleep(2)
        XCTAssertTrue(again.waitForExistence(timeout: 25), "再試一次還是讀不到，要回到可以重試")
    }
}
