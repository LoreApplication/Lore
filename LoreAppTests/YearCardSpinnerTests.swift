import XCTest
@testable import LoreApp

/// The year-in-review card's spinner: it must not sit next to "No nights logged yet this year."
final class YearCardSpinnerTests: XCTestCase {
    func testNoSpinnerWhenThereAreNoNights() {
        XCTAssertFalse(yearCardShowsSpinner(isFirstLoad: true, nightCount: 0))
    }

    func testSpinnerOnlyDuringFirstLoadWithNights() {
        XCTAssertTrue(yearCardShowsSpinner(isFirstLoad: true, nightCount: 3))
        XCTAssertFalse(yearCardShowsSpinner(isFirstLoad: false, nightCount: 3))
        XCTAssertFalse(yearCardShowsSpinner(isFirstLoad: false, nightCount: 0))
    }
}
