import UIKit
import XCTest

/// 暫時的：走一遍「掃描收滿蓋印」和「相書開卷」並截圖。
/// 模擬器沒有原深感相機，資料是 App/Shots.swift 給的（只在 Debug 版）。
/// 停住的那一刻用 -shotLinger 拉長，測試才來得及點；「會不會之後冒出來」的要等那段時間真的過完，只在淺色跑
final class ScanSealShots: XCTestCase {
    private let app = XCUIApplication()
    private var mode: String { ProcessInfo.processInfo.environment["SHOT_MODE"] ?? "light" }

    private func shot(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = mode + "-" + name
        item.lifetime = .keepAlways
        add(item)
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private var done: XCUIElement { app.staticTexts["收好了"] }
    private var confirm: XCUIElement { app.buttons["看報告"] }
    /// 報告視窗升起來了沒：看視窗底部的分頁列
    private var windowTab: XCUIElement { app.tabBars.buttons["設定"] }
    /// 報告頁左上的返回。首頁導覽列只有「設定」那一顆，要排除
    private var back: XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "label != '設定'")).firstMatch
    }

    private func launch(_ what: String, linger: Int = 0) {
        continueAfterFailure = false
        var args = ["-appearance", mode == "dark" ? "dark" : "light"]
        if mode == "large" {
            args += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        args += ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW", what, "1", "-shotLinger", String(linger)]
        app.launchArguments = args
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        XCTAssertEqual(UIAccessibility.isReduceMotionEnabled, mode == "still", "減少動態效果的設定不對")
    }

    private func tap(_ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// 等到條件成立，最多等這麼久
    private func wait(_ seconds: TimeInterval, _ what: String, until ready: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !ready(), Date() < end { usleep(300_000) }
        XCTAssertTrue(ready(), what)
    }

    private func pass(until end: Date) {
        while Date() < end { usleep(300_000) }
    }

    private func onlyInLight() throws {
        try XCTSkipUnless(mode == "light", "跟外觀無關，只在淺色跑一次")
    }

    /// 上面那一條「拿到新印章」會蓋住返回鈕幾秒，等它真的露出來再按
    private func goBack() {
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        wait(30, "返回鈕按不到") { back.isHittable }
        back.tap()
        // 視窗裡的封面也有「你的相書」，等視窗收掉才找首頁那張
        XCTAssertTrue(windowTab.waitForNonExistence(timeout: 20), "視窗沒有收掉")
    }

    // MARK: 蓋印

    /// 蓋印出現，點一下馬上往下走
    func test1SealSkip() {
        launch("-shotSeal", linger: 90)
        XCTAssertTrue(done.waitForExistence(timeout: 60), "沒有蓋印")
        XCTAssertFalse(confirm.exists)
        shot("1-seal")
        tap(0.5, 0.45)
        XCTAssertTrue(confirm.waitForExistence(timeout: 30), "點一下沒有往下走")
        shot("1-after-skip")
    }

    /// 不碰它：自己往下走一頁，看報告後接著開卷，返回直接回首頁
    func test2SealThenReport() {
        launch("-shotSeal")
        XCTAssertTrue(confirm.waitForExistence(timeout: 60), "沒有自動往下走")
        pass(until: Date().addingTimeInterval(2))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == '看報告'")).count, 1)
        shot("2-confirm")
        confirm.tap()
        XCTAssertTrue(windowTab.waitForExistence(timeout: 40), "報告視窗沒升起來")
        wait(15, "報告視窗還沒停好") { windowTab.isHittable }
        shot("2-report")
        goBack()
        XCTAssertTrue(button("你的相書").waitForExistence(timeout: 20), "返回沒有直接回首頁")
        XCTAssertFalse(confirm.exists)
    }

    /// 蓋印時按取消：回到掃描前，之後不會冒出下一頁
    func test3SealCancel() throws {
        try onlyInLight()
        launch("-shotSeal", linger: 30)
        XCTAssertTrue(done.waitForExistence(timeout: 60))
        let over = Date().addingTimeInterval(34)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["繼續"].waitForExistence(timeout: 20), "取消沒有回到掃描前")
        pass(until: over)
        XCTAssertFalse(confirm.exists, "取消之後又推了一頁")
        XCTAssertTrue(app.buttons["繼續"].exists)
        shot("3-cancelled")
    }

    /// 蓋印時切到背景：回來印還在，不會自己換頁，點一下才走
    func test4SealBackground() throws {
        try onlyInLight()
        launch("-shotSeal", linger: 30)
        XCTAssertTrue(done.waitForExistence(timeout: 60))
        let over = Date().addingTimeInterval(34)
        XCUIDevice.shared.press(.home)
        // app.state 在這裡不會變（錄影看得到已經回主畫面），改看主畫面的圖示，再點它回來
        let icon = XCUIApplication(bundleIdentifier: "com.apple.springboard").icons["瓜相"]
        wait(20, "沒有切到背景") { icon.exists && icon.isHittable }
        sleep(1)
        icon.tap()
        let next = button("點一下繼續")
        XCTAssertTrue(next.waitForExistence(timeout: 20), "回來之後沒有等人點")
        shot("4-held")
        pass(until: over)
        XCTAssertFalse(confirm.exists, "回來之後自己換頁了")
        XCTAssertTrue(done.exists)
        next.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
    }

    // MARK: 開卷

    /// 照平常的速度播完，視窗自己升起來（錄影看這一段）
    func test5OpeningPlays() {
        launch("-shotOpening")
        XCTAssertTrue(windowTab.waitForExistence(timeout: 60), "播完視窗沒升起來")
        wait(15, "報告視窗還沒停好") { windowTab.isHittable }
        shot("5-report")
    }

    /// 點一下跳過；第二次打開不播。-shotLinger 90 還沒過完視窗就在，才算是跳過的、沒播的
    func test6OpeningSkipAndSecondOpen() {
        launch("-shotOpening", linger: 90)
        if mode != "still" {
            XCTAssertTrue(back.waitForExistence(timeout: 60))
            // 等墨線和虛線畫完停住
            pass(until: Date().addingTimeInterval(4))
            XCTAssertFalse(windowTab.exists, "開卷還沒完視窗就升了")
            shot("6-opening")
            tap(0.5, 0.35)
        }
        XCTAssertTrue(windowTab.waitForExistence(timeout: 40), mode == "still" ? "減少動態效果要直接看到報告" : "點一下沒有跳到最後")
        wait(15, "報告視窗還沒停好") { windowTab.isHittable }
        shot("6-after-skip")
        goBack()
        let card = button("你的相書")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        wait(15, "相書卡按不到") { card.isHittable }
        card.tap()
        XCTAssertTrue(windowTab.waitForExistence(timeout: 30), "第二次打開又播了一次")
        shot("6-second-open")
    }

    /// 開場中按返回：回首頁，視窗之後不會冒出來；再打開直接看到報告
    func test7OpeningBack() throws {
        try onlyInLight()
        launch("-shotOpening", linger: 30)
        XCTAssertTrue(back.waitForExistence(timeout: 60))
        let over = Date().addingTimeInterval(36)
        wait(10, "開場中返回鈕要按得到") { back.isHittable }
        XCTAssertFalse(windowTab.exists)
        back.tap()
        let card = button("你的相書")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "沒有回到首頁")
        pass(until: over)
        XCTAssertFalse(windowTab.exists, "離開之後視窗冒出來了")
        shot("7-home")
        wait(15, "相書卡按不到") { card.isHittable }
        card.tap()
        XCTAssertTrue(windowTab.waitForExistence(timeout: 20), "再打開視窗升不起來")
        shot("7-reopened")
    }

    /// 開場中從左緣滑一點又放回去：留在報告，視窗要升得起來
    func test8OpeningBackSwipeCancelled() throws {
        try onlyInLight()
        launch("-shotOpening", linger: 90)
        XCTAssertTrue(back.waitForExistence(timeout: 60))
        pass(until: Date().addingTimeInterval(4))
        XCTAssertFalse(windowTab.exists)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 1)
        XCTAssertTrue(windowTab.waitForExistence(timeout: 30), "滑回來取消後視窗沒升起來")
        shot("8-after-cancel")
    }
}
