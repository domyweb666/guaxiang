import XCTest

/// 暫時的：走一遍支援對話並截圖，不送出任何訊息
final class SupportShots: XCTestCase {
    private let app = XCUIApplication()

    private func shot(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private func launch() {
        continueAfterFailure = false
        let mode = ProcessInfo.processInfo.environment["SHOT_MODE"] ?? "light"
        app.launchArguments += ["-appearance", mode == "dark" ? "dark" : "light"]
        if mode == "large" {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        }
        app.launchArguments += ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        app.launch()
    }

    private func scroll(to element: XCUIElement, above limit: CGFloat) {
        var tries = 0
        while !(element.exists && element.isHittable && element.frame.midY < app.frame.height * limit), tries < 25 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
    }

    /// 從設定頁一路走到對話頁打字，再退回設定頁
    private func walk(_ prefix: String) {
        let row = button("支援對話")
        scroll(to: row, above: 0.75)
        shot(prefix + "1-settings")
        row.tap()
        let new = button("回報新問題")
        XCTAssertTrue(new.waitForExistence(timeout: 10))
        _ = app.staticTexts["有話直接跟多米說"].waitForExistence(timeout: 15)
        sleep(1)
        shot(prefix + "2-list")
        new.tap()
        let field = app.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType IN {49, 52}")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        sleep(1)
        shot(prefix + "3-chat")
        field.tap()
        sleep(1)
        field.typeText("掃描到一半畫面停住，要重開才會好\n第二行")
        sleep(1)
        shot(prefix + "4-typing")
        XCTAssertTrue(button("傳送").isEnabled)
        XCTAssertTrue(button("附上截圖").exists)
        app.navigationBars["回報新問題"].buttons.firstMatch.tap()
        XCTAssertTrue(new.waitForExistence(timeout: 10))
        sleep(1)
        app.navigationBars["支援對話"].buttons.firstMatch.tap()
        sleep(2)
        shot(prefix + "5-back")
        XCTAssertTrue(row.exists)
    }

    /// 首頁右上角齒輪打開的設定
    func testFromHome() {
        launch()
        let gear = button("設定")
        XCTAssertTrue(gear.waitForExistence(timeout: 30))
        gear.tap()
        XCTAssertTrue(button("完成").waitForExistence(timeout: 10))
        walk("")
    }

    /// 報告視窗的「設定」分頁：底下有系統分頁列
    func testFromReport() {
        launch()
        let sample = button("先看一份範例報告")
        XCTAssertTrue(button("開始掃描").waitForExistence(timeout: 30))
        scroll(to: sample, above: 1)
        sample.tap()
        let tab = app.tabBars.buttons["設定"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        sleep(1)
        tab.tap()
        sleep(1)
        walk("report-")
    }
}
