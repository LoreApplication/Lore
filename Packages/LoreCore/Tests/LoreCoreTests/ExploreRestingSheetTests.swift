import XCTest
@testable import LoreCore

final class ExploreRestingSheetTests: XCTestCase {
    /// #370: the 30% cap (193 pt) cut the night cards off above the Orbit nav.
    func testGrowsPastItsShareToShowTheNightCardsWhole() {
        let height = ExploreRestingSheet.height(fit: 233, cap: 193, ceiling: 399, bottomRoom: 30)
        XCTAssertEqual(height, 215, "everything but the spare room, plus the clearance")
    }

    func testKeepsToItsShareWhenTheCardsAlreadyFit() {
        XCTAssertEqual(ExploreRestingSheet.height(fit: 150, cap: 193, ceiling: 399, bottomRoom: 30), 150)
        XCTAssertEqual(ExploreRestingSheet.height(fit: 205, cap: 193, ceiling: 399, bottomRoom: 30), 193)
    }

    func testNeverPassesTheCeiling() {
        XCTAssertEqual(ExploreRestingSheet.height(fit: 600, cap: 193, ceiling: 399, bottomRoom: 30), 399)
    }
}
