import XCTest

/// 暫時的：走一遍更新提示並截圖
final class UpdateShots: XCTestCase {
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

    private var whatsNewTitle: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS '0.2.0 新功能'")).firstMatch
    }

    private func launch(_ extra: [String] = []) {
        continueAfterFailure = false
        let mode = ProcessInfo.processInfo.environment["SHOT_MODE"] ?? "light"
        var args = ["-appearance", mode == "dark" ? "dark" : "light"]
        if mode == "large" {
            args += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        args += ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        app.launchArguments = args + extra
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func scroll(to element: XCUIElement, above limit: CGFloat = 0.8) {
        var tries = 0
        while !(element.exists && element.isHittable && element.frame.midY < app.frame.height * limit), tries < 45 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(element.exists, "捲不到")
    }

    private func openSettings() {
        let gear = app.navigationBars.buttons["設定"]
        XCTAssertTrue(gear.waitForExistence(timeout: 30))
        gear.tap()
        XCTAssertTrue(button("完成").waitForExistence(timeout: 10))
    }

    private func simulate(_ title: String) {
        let row = button(title)
        scroll(to: row)
        // 捲過頭時按鈕會停在標題列後面，點下去點到標題列：往回拉到看得見的地方
        let bar = app.navigationBars["設定"]
        let top = bar.exists ? bar.frame.maxY : 130
        var tries = 0
        while row.frame.minY < top + 8, tries < 8 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 90)))
            sleep(1)
            tries += 1
        }
        XCTAssertGreaterThanOrEqual(row.frame.minY, top, "按鈕還在標題列後面")
        row.tap()
    }

    /// 更新後第一次打開，按「好」要收掉。重複 8 次，每次都記結果，最後一起判
    func test6DismissRepeated() {
        var stuck: [String] = []
        for round in 1...8 {
            launch(["-updateNotice.lastOpenedVersion", "0.1.0"])
            XCTAssertTrue(whatsNewTitle.waitForExistence(timeout: 30))
            sleep(1)
            app.buttons["好"].tap()
            if !whatsNewTitle.waitForNonExistence(timeout: 5) {
                app.buttons["好"].tap()
                let second = whatsNewTitle.waitForNonExistence(timeout: 5)
                stuck.append("第 \(round) 次沒收，再按一下\(second ? "收了" : "還是沒收")")
            }
            app.terminate()
        }
        XCTAssertEqual(stuck, [])
    }

    /// 全新安裝不跳新功能，重開也不跳；從舊版更新上來跳一次，再開就沒有
    func test1Launches() {
        launch()
        XCTAssertTrue(button("開始掃描").waitForExistence(timeout: 30))
        XCTAssertFalse(whatsNewTitle.waitForExistence(timeout: 4), "全新安裝不該有新功能頁")
        shot("0-fresh")
        app.terminate()
        launch()
        XCTAssertFalse(whatsNewTitle.waitForExistence(timeout: 4), "重開不該有新功能頁")
        app.terminate()
        launch(["-updateNotice.lastOpenedVersion", "0.1.0"])
        XCTAssertTrue(whatsNewTitle.waitForExistence(timeout: 15), "更新上來要有新功能頁")
        sleep(1)
        shot("1-whatsnew-after-update")
        app.buttons["好"].tap()
        XCTAssertTrue(whatsNewTitle.waitForNonExistence(timeout: 5))
        app.terminate()
        launch()
        XCTAssertFalse(whatsNewTitle.waitForExistence(timeout: 4), "第二次打開不該再跳")
    }

    /// 首頁齒輪打開的設定：開關、三個測試按鈕、提示卡的三種關法
    func test2FromHome() {
        launch()
        openSettings()
        let toggle = app.switches["產品更新"]
        scroll(to: toggle, above: 0.95)
        XCTAssertEqual(toggle.value as? String, "1", "預設要開")
        shot("2-toggle")
        simulate("模擬有新版本")
        let later = button("之後再說")
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        sleep(1)
        shot("3-card")
        XCTAssertTrue(app.staticTexts["瓜相 0.2.1 可以更新了"].exists)
        let start = button("開始掃描")
        XCTAssertTrue(start.isHittable, "卡片擋住開始掃描")
        XCTAssertLessThanOrEqual(button("前往 App Store").frame.maxY, start.frame.minY)
        later.tap()
        XCTAssertTrue(later.waitForNonExistence(timeout: 5))

        openSettings()
        simulate("模擬有新版本")
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["關閉"].tap()
        XCTAssertTrue(later.waitForNonExistence(timeout: 5))

        openSettings()
        simulate("模擬剛更新完")
        XCTAssertTrue(whatsNewTitle.waitForExistence(timeout: 10))
        sleep(1)
        shot("4-whatsnew")
        app.buttons["好"].tap()
        XCTAssertTrue(whatsNewTitle.waitForNonExistence(timeout: 5))

        openSettings()
        let clear = button("清除更新提示紀錄")
        scroll(to: clear, above: 0.7)
        clear.tap()
        sleep(1)
        shot("5-cleared")
    }

    /// 報告視窗的「設定」分頁：會先離開報告，回到首頁才出現
    func test3FromReport() {
        for (title, name) in [("模擬有新版本", "6-report-card"), ("模擬剛更新完", "7-report-whatsnew")] {
            launch()
            XCTAssertTrue(button("開始掃描").waitForExistence(timeout: 30))
            let sample = button("先看一份範例報告")
            scroll(to: sample, above: 1)
            sample.tap()
            let tab = app.tabBars.buttons["設定"]
            XCTAssertTrue(tab.waitForExistence(timeout: 15))
            sleep(1)
            tab.tap()
            sleep(1)
            simulate(title)
            let target = title == "模擬有新版本" ? button("之後再說") : whatsNewTitle
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            sleep(1)
            shot(name)
            app.terminate()
        }
    }

    /// 用過 app 的人（test3 看過範例，有成就紀錄）清掉紀錄再開：當作從舊版更新上來，新功能頁會再出現
    func test5ClearThenReopen() {
        launch()
        openSettings()
        let clear = button("清除更新提示紀錄")
        scroll(to: clear)
        clear.tap()
        XCTAssertTrue(app.staticTexts["已清除，關掉 App 重開就會重來一次"].waitForExistence(timeout: 5))
        app.terminate()
        launch()
        XCTAssertTrue(whatsNewTitle.waitForExistence(timeout: 15))
    }

    /// 按「前往 App Store」：卡片收掉。模擬器沒有 App Store，只看得到收掉
    func test4OpenStore() {
        launch()
        openSettings()
        simulate("模擬有新版本")
        let open = button("前往 App Store")
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        sleep(1)
        open.tap()
        sleep(2)
        shot("8-after-store")
        app.activate()
        XCTAssertTrue(open.waitForNonExistence(timeout: 5))
    }
}
