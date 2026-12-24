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

    func testASwipeMovesOneCardAtMost() {
        let r = row(6)
        let at = r.offset(of: 2)
        XCTAssertEqual(r.index(from: at, landing: at), 2)
        XCTAssertEqual(r.index(from: at, landing: at + 20), 2, "a nudge stays")
        XCTAssertEqual(r.index(from: at, landing: at + 90), 3, "a short, sure one is enough")
        XCTAssertEqual(r.index(from: at, landing: at - 90), 1)
        XCTAssertEqual(r.index(from: at, landing: at + 1500), 3, "never past the next")
        XCTAssertEqual(r.index(from: r.offset(of: 5), landing: r.offset(of: 5) + 400), 5)
        XCTAssertEqual(r.index(from: 0, landing: -300), 0)
        XCTAssertNil(row(0).index(from: 0, landing: 100))
    }

    func testTheMapKeepsItsHeightFromNightToNightWhereItFits() {
        func region(_ d: Double) -> ExploreRegion {
            ExploreRegion(center: ExploreCoordinate(latitude: 40.73, longitude: -74), latitudeDelta: d, longitudeDelta: d)
        }
        XCTAssertEqual(region(0.012).keeping(region(0.02)), region(0.02))
        XCTAssertEqual(region(0.03).keeping(region(0.02)), region(0.03), "it wouldn't fit")
        XCTAssertEqual(region(0.012).keeping(region(0.08)), region(0.012), "too far up to read")
        XCTAssertEqual(region(0.012).keeping(nil), region(0.012))
    }
}
