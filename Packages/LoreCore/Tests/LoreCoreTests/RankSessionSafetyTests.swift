import XCTest
@testable import LoreCore

final class RankSessionSafetyTests: XCTestCase {

    private func venue(_ id: String, name: String) -> Venue {
        Venue(id: id, name: name, category: .dinner, eveningId: "night", bucket: .fine)
    }

    func testRevealSkipsAStopThatWasRemoved() {
        let items = ["kept": venue("kept", name: "Ippudo")]
        let infos = revealStops(stopIds: ["kept", "gone"], items: items,
                                highlights: ["kept"], scores: ["kept": 8.2])
        XCTAssertEqual(infos.map { $0.name }, ["Ippudo"])
        XCTAssertEqual(infos.map { $0.score ?? 0 }, [8.2])
        XCTAssertEqual(infos.map { $0.highlight }, [true])
    }

    func testRevealOfAnEmptyNightIsEmpty() {
        let infos = revealStops(stopIds: ["gone"], items: [:], highlights: [], scores: [:])
        XCTAssertTrue(infos.isEmpty)
    }

    func testCompareCardSkipsARemovedStop() {
        let items = ["kept": venue("kept", name: "Tartine")]
        let lines = stopSummaryLines(stopIds: ["gone", "kept"], items: items, highlights: [])
        XCTAssertEqual(lines.map { $0.name }, ["Tartine"])
        XCTAssertEqual(lines.map { $0.category }, [.dinner])
        XCTAssertEqual(lines.map { $0.highlight }, [false])
    }
}
