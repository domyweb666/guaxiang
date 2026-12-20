import XCTest

@testable import Guaxiang

final class UpdateNoticeVersionTests: XCTestCase {
    private func version(_ text: String) throws -> UpdateNoticeVersion {
        try XCTUnwrap(UpdateNoticeVersion(text), text)
    }

    func testComparesNumberByNumber() throws {
        XCTAssertGreaterThan(try version("1.10"), try version("1.9"))
        XCTAssertGreaterThan(try version("1.2.1"), try version("1.2"))
        XCTAssertGreaterThan(try version("2.0"), try version("1.99"))
        XCTAssertGreaterThan(try version("1.2.0.1"), try version("1.2"))
        XCTAssertLessThan(try version("1.3.2"), try version("1.4.0"))
    }

    func testMissingPartsCountAsZero() throws {
        XCTAssertEqual(try version("1.2"), try version("1.2.0"))
        XCTAssertFalse(try version("1.2") < version("1.2.0"))
        XCTAssertFalse(try version("1.2.0") < version("1.2"))
    }

    func testRejectsAnythingThatIsNotANumber() {
        for text in ["", "1.", ".1", "1..2", "1.2b", "v1.2", "1.-2", "1.+2", "１.２", "99999999999999999999"] {
            XCTAssertNil(UpdateNoticeVersion(text), text)
        }
    }

    func testNext() throws {
        XCTAssertEqual(try version("1.4").next, "1.4.1")
        XCTAssertEqual(try version("1.4.9").next, "1.4.10")
    }
}

final class AppStoreLookupTests: XCTestCase {
    private func parse(_ json: String) -> AppStoreRelease? {
        AppStoreLookup.parse(Data(json.utf8), country: "tw")
    }

    func testURL() {
        XCTAssertEqual(
            AppStoreLookup.url(bundleID: "org.example.app", country: "tw")?.absoluteString,
            "https://itunes.apple.com/lookup?bundleId=org.example.app&country=tw"
        )
    }

    func testUsesThePageTheStoreGives() {
        let found = parse(#"{"results":[{"version":"1.5","trackViewUrl":"https://a.b/c","trackId":7}]}"#)
        XCTAssertEqual(found?.version, "1.5")
        XCTAssertEqual(found?.pageURL.absoluteString, "https://a.b/c")
    }

    func testBuildsThePageFromTheID() {
        let found = parse(#"{"resultCount":1,"results":[{"version":"1.5","trackId":7}]}"#)
        XCTAssertEqual(found?.pageURL.absoluteString, "https://apps.apple.com/tw/app/id7")
    }

    func testNothingUsable() {
        XCTAssertNil(parse(#"{"resultCount":0,"results":[]}"#))
        XCTAssertNil(parse(#"{"resultCount":1,"results":[{"version":"1.5"}]}"#))
        XCTAssertNil(parse("<html>"))
    }
}

@MainActor
final class UpdateNoticeTests: XCTestCase {
    private let suite = "UpdateNoticeTests"
    private var defaults = UserDefaults.standard
    private var today = Date(timeIntervalSince1970: 1_780_000_000)
    private var store: String? = "1.5"
    private var fetches = 0

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    /// 每呼叫一次等於重開一次 App
    private func open(_ version: String = "1.4.0", before: String? = nil) -> UpdateNotice {
        let config = UpdateNoticeConfig(
            appName: "測試",
            bundleID: "org.example.app",
            country: "tw",
            keyPrefix: "test",
            appStoreURL: URL(string: "https://apps.apple.com/app/id7"),
            releases: [
                WhatsNewRelease(version: "1.5", points: []),
                WhatsNewRelease(version: "1.4", points: [WhatsNewRelease.Point(icon: "gift", text: "有寫")]),
            ],
            versionBeforeModule: { before }
        )
        let notice = UpdateNotice(
            config: config,
            currentVersion: version,
            defaults: defaults,
            now: { self.today },
            fetch: { _ in try await self.answer() }
        )
        notice.recordLaunch()
        return notice
    }

    private func answer() throws -> Data {
        fetches += 1
        guard let store else { throw URLError(.notConnectedToInternet) }
        return Data(#"{"resultCount":1,"results":[{"version":"\#(store)","trackId":7}]}"#.utf8)
    }

    private func nextDay() {
        today.addTimeInterval(86400)
    }

    // MARK: - 新功能

    func testNewInstallShowsNothing() {
        XCTAssertNil(open().whatsNew)
        XCTAssertNil(open().whatsNew)
    }

    func testShowsOnceAfterUpdating() {
        _ = open("1.3.2")
        XCTAssertEqual(open().whatsNew?.version, "1.4")
        XCTAssertNil(open().whatsNew)
    }

    func testUserFromBeforeTheModule() {
        XCTAssertEqual(open(before: "1.3").whatsNew?.version, "1.4")
        XCTAssertNil(open(before: "1.3").whatsNew)
    }

    func testNoTextOrSameVersionShowsNothing() {
        _ = open("1.4")
        XCTAssertNil(open("1.4.0").whatsNew)
        XCTAssertNil(open("1.4.1").whatsNew)
        XCTAssertNil(open("1.5").whatsNew)
        XCTAssertNil(open("1.4").whatsNew)
    }

    func testWhatsNewIgnoresTheSwitch() {
        _ = open("1.3")
        defaults.set(false, forKey: "test.enabled")
        XCTAssertNotNil(open().whatsNew)
    }

    // MARK: - 有新版本

    func testPromptsOncePerVersion() async {
        var notice = open()
        await notice.checkAppStore()
        XCTAssertEqual(notice.newVersion?.version, "1.5")
        nextDay()
        notice = open()
        await notice.checkAppStore()
        XCTAssertNil(notice.newVersion)
        nextDay()
        store = "1.10"
        notice = open()
        await notice.checkAppStore()
        XCTAssertEqual(notice.newVersion?.version, "1.10")
        XCTAssertEqual(fetches, 3)
    }

    func testChecksOnceADayEvenWhenItFails() async {
        store = nil
        await open().checkAppStore()
        store = "1.5"
        var notice = open()
        await notice.checkAppStore()
        XCTAssertEqual(fetches, 1)
        XCTAssertNil(notice.newVersion)
        nextDay()
        notice = open()
        await notice.checkAppStore()
        XCTAssertEqual(fetches, 2)
        XCTAssertNotNil(notice.newVersion)
    }

    func testSameOrOlderOrUnreadableStoreVersion() async {
        for text in ["1.4", "1.3.2", "beta"] {
            store = text
            let notice = open()
            await notice.checkAppStore()
            XCTAssertNil(notice.newVersion, text)
            nextDay()
        }
        XCTAssertEqual(fetches, 3)
    }

    func testSwitchOffNeverAsks() async {
        defaults.set(false, forKey: "test.enabled")
        let notice = open()
        await notice.checkAppStore()
        XCTAssertEqual(fetches, 0)
        XCTAssertNil(notice.newVersion)
    }

    func testDoesNotAskWhileShowingWhatsNew() async {
        let notice = open(before: "1.3")
        await notice.checkAppStore()
        XCTAssertEqual(fetches, 0)
    }

    // MARK: - 測試開關

    func testSimulatingLeavesNoRecord() async {
        var notice = open()
        notice.simulateNewVersion()
        XCTAssertEqual(notice.newVersion?.version, "1.4.1")
        store = "1.4.1"
        notice = open()
        XCTAssertNil(notice.newVersion)
        await notice.checkAppStore()
        XCTAssertEqual(notice.newVersion?.version, "1.4.1")
    }

    func testSimulatingAnUpdateWithoutTextUsesTheSample() {
        let notice = open("1.5")
        notice.simulateJustUpdated()
        XCTAssertEqual(notice.whatsNew?.points.first?.text, UpdateNoticeText.testSample)
    }

    func testClearingStartsOver() async {
        await open().checkAppStore()
        open().clearRecords()
        let notice = open()
        XCTAssertNil(notice.whatsNew)
        await notice.checkAppStore()
        XCTAssertNotNil(notice.newVersion)
    }
}
