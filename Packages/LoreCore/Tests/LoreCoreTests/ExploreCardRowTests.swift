import XCTest
@testable import LoreCore

/// The low panel's night cards stop one at a time, and the map follows the one they stop on.
final class ExploreCardRowTests: XCTestCase {
    private func row(_ count: Int, viewport: Double = 393) -> ExploreCardRow {
        ExploreCardRow(count: count, card: 288, spacing: 12, edge: 16, viewport: viewport)
    }

    func testCardsStopInTheMiddleAndTheEndsKeepToTheEnds() {
        let r = row(4)
        XCTAssertEqual(r.offset(of: 0), 0, "the row opens as it always has")
        XCTAssertEqual(r.offset(of: 1), 263.5, accuracy: 0.001)
        // Both edges, four cards and three gaps, less the screen: 32 + 1152 + 36 - 393.
        XCTAssertEqual(r.offset(of: 3), 827.0, accuracy: 0.001)
    }

    func testEveryCardCanBeStoppedOnAtEveryPhoneWidth() {
        for viewport in [320.0, 375, 393, 440] {
            for count in 2...5 {
                let r = row(count, viewport: viewport)
                for i in 0..<count {
                    XCTAssertEqual(r.index(at: r.offset(of: i)), i, "card \(i) of \(count) at \(viewport)")
                }
            }
        }
    }

    func testTheNearestCardWins() {
        XCTAssertEqual(row(4).index(at: 100), 0)
        XCTAssertEqual(row(4).index(at: 180), 1)
        XCTAssertEqual(row(4).index(at: 9000), 3)
        XCTAssertEqual(row(1).index(at: 40), 0)
        XCTAssertNil(row(0).index(at: 0))
    }
}
