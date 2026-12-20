import XCTest

@testable import Guaxiang

/// 掃描收滿蓋印：只蓋一次、只前進一次，離開或被打斷之後不會自己換頁
final class ScanSealGateTests: XCTestCase {
    func testStampsOnceAndAdvancesOnce() {
        var gate = ScanSealGate()
        XCTAssertFalse(gate.sealed)
        XCTAssertFalse(gate.advance(byTap: true), "還沒收滿，點了不能往下走")
        XCTAssertTrue(gate.stamp(active: true))
        XCTAssertFalse(gate.stamp(active: true), "同一次掃描只蓋一次")
        XCTAssertTrue(gate.sealed)
        XCTAssertTrue(gate.advance(byTap: true))
        XCTAssertFalse(gate.advance(byTap: false), "點過之後，時間到不能再推一頁")
        XCTAssertFalse(gate.advance(byTap: true))
    }

    func testTimerFirstThenTap() {
        var gate = ScanSealGate()
        XCTAssertTrue(gate.stamp(active: true))
        XCTAssertTrue(gate.advance(byTap: false))
        XCTAssertFalse(gate.advance(byTap: true))
    }

    func testLeavingBlocksEverything() {
        var gate = ScanSealGate()
        XCTAssertTrue(gate.stamp(active: true))
        gate.close()
        XCTAssertFalse(gate.sealed)
        XCTAssertFalse(gate.advance(byTap: false))
        XCTAssertFalse(gate.advance(byTap: true))
        XCTAssertFalse(gate.stamp(active: true), "取消之後才送到的掃描結果不算")
    }

    func testInterruptedWaitsForATap() {
        var gate = ScanSealGate()
        XCTAssertFalse(gate.hold(), "還沒蓋印，沒有東西要停")
        XCTAssertEqual(gate.phase, .scanning)
        XCTAssertTrue(gate.stamp(active: true))
        XCTAssertTrue(gate.hold())
        XCTAssertFalse(gate.hold())
        XCTAssertTrue(gate.sealed, "印留在畫面上")
        XCTAssertFalse(gate.advance(byTap: false), "回來之後不會自己換頁")
        XCTAssertTrue(gate.advance(byTap: true))
    }

    func testFinishedInBackgroundWaitsForATap() {
        var gate = ScanSealGate()
        XCTAssertTrue(gate.stamp(active: false))
        XCTAssertEqual(gate.phase, .held)
        XCTAssertFalse(gate.advance(byTap: false))
        XCTAssertTrue(gate.advance(byTap: true))
    }
}

/// 相書開卷：什麼時候播、播到一半離開和跳過
final class BookOpeningTests: XCTestCase {
    func testPlaysThenEnds() {
        var opening = BookOpening(plays: true)
        XCTAssertTrue(opening.covered, "滑進來的時候就蓋著封面")
        XCTAssertTrue(opening.pageShown(still: false))
        XCTAssertEqual(opening.stage, .drawing)
        opening.reveal()
        XCTAssertFalse(opening.covered)
        opening.finish()
        XCTAssertEqual(opening.stage, .done)
        opening.reveal()
        XCTAssertEqual(opening.stage, .done)
    }

    func testOldReportGoesStraightToTheWindow() {
        var opening = BookOpening(plays: false)
        XCTAssertFalse(opening.covered)
        XCTAssertFalse(opening.pageShown(still: false))
    }

    func testReduceMotionGoesStraightToTheWindow() {
        var opening = BookOpening(plays: true)
        XCTAssertFalse(opening.pageShown(still: true))
        XCTAssertFalse(opening.covered)
    }

    func testTapBeforeThePageArrives() {
        var opening = BookOpening(plays: true)
        opening.finish()
        XCTAssertFalse(opening.pageShown(still: false), "進來之前就點掉了：直接升視窗")
    }

    func testComingBackHalfwayDoesNotReplay() {
        var opening = BookOpening(plays: true)
        XCTAssertTrue(opening.pageShown(still: false))
        XCTAssertFalse(opening.pageShown(still: false), "畫到一半離開又回來：直接升視窗")
        XCTAssertFalse(opening.covered)
    }

    func testStrokesStartEmptyEndFullAndGoInOrder() {
        let n = 20
        for k in 0..<n {
            XCTAssertEqual(BookOpening.stroke(k, of: n, at: 0), 0, accuracy: 0.0001)
            XCTAssertEqual(BookOpening.stroke(k, of: n, at: 1), 1, accuracy: 0.0001)
        }
        for t in [0.2, 0.5, 0.8] {
            let parts = (0..<n).map { BookOpening.stroke($0, of: n, at: t) }
            XCTAssertEqual(parts, parts.sorted(by: >), "前面的筆畫先畫完")
        }
        XCTAssertEqual(BookOpening.stroke(0, of: n, at: 0.5), 1, "一半的時候第一筆早就畫完")
        XCTAssertEqual(BookOpening.stroke(19, of: n, at: 0.5), 0, "一半的時候最後一筆還沒開始")
        XCTAssertEqual(BookOpening.stroke(0, of: 1, at: 1), 1)
    }

    func testLogKnowsOnlyTheReportJustScanned() throws {
        let name = "opening-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let log = OpeningLog(defaults: defaults)
        let first = Date(timeIntervalSince1970: 1_795_000_000), second = first.addingTimeInterval(60)
        XCTAssertFalse(log.isPending(first), "以前掃的報告沒有記，不播")
        log.scanned(first)
        XCTAssertTrue(log.isPending(first))
        log.opened()
        XCTAssertFalse(log.isPending(first), "播過就不再播")
        log.scanned(second)
        XCTAssertTrue(log.isPending(second), "重新掃描的新報告再播一次")
        XCTAssertFalse(log.isPending(first))
    }
}

/// 整個 app 的狀態：掃完只推一頁、哪一次打開報告要播
@MainActor
final class ScanToReportTests: XCTestCase {
    private func makeModel() -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return AppModel(storage: Storage(directory: folder))
    }

    private func capture() -> ScanCapture {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
        }
        var marks = PhotoMarks()
        marks[.glabella] = UV(x: 0.5, y: 0.4)
        marks[.chin] = UV(x: 0.5, y: 0.8)
        return ScanCapture(
            frames: [[:]], lights: [140], best: BestShot(image: image, frame: [:], marks: marks), gaps: [])
    }

    func testScanFinishedPushesOnePage() {
        let model = makeModel()
        model.path = [.consent, .scan]
        model.scanFinished(capture())
        XCTAssertEqual(model.path, [.consent, .scan, .hairline])
        model.scanFinished(capture())
        XCTAssertEqual(model.path, [.consent, .scan, .hairline])
    }

    func testScanFinishedAfterCancelDoesNothing() {
        let model = makeModel()
        model.path = [.consent]
        model.scanFinished(capture())
        XCTAssertEqual(model.path, [.consent])
        XCTAssertNil(model.capture)
    }

    func testOpeningPlaysOncePerNewReport() throws {
        let model = makeModel()
        let rules = try XCTUnwrap(model.rules)
        defer { OpeningLog().opened() }
        var measurement = Sample.measurement(rulesVersion: rules.version)
        model.show(measurement, photo: nil)
        XCTAssertTrue(model.opening)
        model.reportShown()
        XCTAssertFalse(model.opening)
        model.path = []
        model.openSaved()
        XCTAssertFalse(model.opening, "第二次打開不播")
        model.path = []
        model.openSample()
        XCTAssertFalse(model.opening, "範例不播")
        measurement.when = measurement.when.addingTimeInterval(60)
        model.show(measurement, photo: nil)
        XCTAssertTrue(model.opening, "新的報告再播一次")
        // 先看範例不會把還沒開過的那一份算成看過
        model.openSample()
        model.reportShown()
        model.openSaved()
        XCTAssertTrue(model.opening)
    }

    func testEraseAllForgetsTheOpening() throws {
        let model = makeModel()
        let rules = try XCTUnwrap(model.rules)
        let measurement = Sample.measurement(rulesVersion: rules.version)
        model.show(measurement, photo: nil)
        XCTAssertTrue(OpeningLog().isPending(measurement.when))
        model.eraseAll()
        XCTAssertFalse(OpeningLog().isPending(measurement.when))
        XCTAssertFalse(model.opening)
    }
}

/// 掃描的進度圈要貼著直的橢圓框，從正上方順時針走
final class ScanRingTests: XCTestCase {
    private let rect = CGRect(x: 10, y: 20, width: 300, height: 400)

    func testRingFitsTheFrame() {
        let box = ScanRing().path(in: rect).boundingRect
        XCTAssertEqual(box.minX, rect.minX, accuracy: 1)
        XCTAssertEqual(box.maxX, rect.maxX, accuracy: 1)
        XCTAssertEqual(box.minY, rect.minY, accuracy: 1)
        XCTAssertEqual(box.maxY, rect.maxY, accuracy: 1)
    }

    func testRingStartsAtTheTopAndGoesRight() {
        let quarter = ScanRing().path(in: rect).trimmedPath(from: 0, to: 0.2).boundingRect
        XCTAssertEqual(quarter.minX, rect.midX, accuracy: 1)
        XCTAssertEqual(quarter.minY, rect.minY, accuracy: 1)
        XCTAssertGreaterThan(quarter.maxX, rect.midX + 50)
    }
}
