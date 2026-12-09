import XCTest

@testable import Guaxiang

/// 線描臉和照片標註共用的部位表（多米 12/09：照片標註改成線描臉那套畫法）
final class LineFaceTests: XCTestCase {
    private func rulesFile() throws -> Rules {
        let bundle = Bundle(for: LineFaceTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "rules", withExtension: "json"))
        return try Rules.decode(Data(contentsOf: url))
    }

    /// 十二宮裡有一個位置的都對得到臉上一個部位；福德宮、相貌宮看整張臉，沒有點
    func testEveryPalaceWithAPlaceHasAPart() throws {
        let rules = try rulesFile()
        XCTAssertFalse(rules.palaces.isEmpty)
        for p in rules.palaces {
            if ["fude", "xiangmao"].contains(p.id) {
                XCTAssertNil(LineFace.Part(palace: p.id), p.id)
            } else {
                XCTAssertNotNil(LineFace.Part(palace: p.id), "\(p.id)（\(p.place)）在臉上沒有位置")
            }
        }
    }

    /// 照片和線描臉要對得上：兄弟宮在眉、財帛宮在鼻頭、命宮在兩眉中間
    func testPalacePartsMatchTheBook() {
        XCTAssertEqual(LineFace.Part(palace: "xiongdi"), .brow)
        XCTAssertEqual(LineFace.Part(palace: "caibo"), .nose)
        XCTAssertEqual(LineFace.Part(palace: "ming"), .browCenter)
        XCTAssertEqual(LineFace.Part(palace: "guanlu"), .forehead)
        XCTAssertEqual(LineFace.Part(palace: "nupu"), .chin)
        XCTAssertNil(LineFace.Part(palace: "沒有這一宮"))
    }

    /// 運勢的標籤：沒看的不標，標籤寫是哪一件事
    func testPalaceCalloutsSkipUnjudged() throws {
        let rules = try rulesFile()
        let palace = { (id: String) in rules.palaces.first { $0.id == id } }
        let caibo = try XCTUnwrap(palace("caibo")), ming = try XCTUnwrap(palace("ming"))
        let fude = try XCTUnwrap(palace("fude"))
        let results = [
            PalaceResult(palace: caibo, status: .pass, line: "", edge: false, unstable: false),
            PalaceResult(palace: ming, status: .unjudged, line: "", edge: false, unstable: false),
            PalaceResult(palace: fude, status: .pass, line: "", edge: false, unstable: false)
        ]
        let callouts = LineFace.Callout.palaces(results)
        XCTAssertEqual(callouts, [LineFace.Callout(part: .nose, label: caibo.topic)])
    }

    func testOfficialCalloutsAreTheFourShownOfficials() throws {
        let rules = try rulesFile()
        let shown = rules.officials.filter { !$0.conditions.isEmpty }.map(\.plain)
        XCTAssertEqual(LineFace.Callout.officials.map(\.label), shown)
    }
}
