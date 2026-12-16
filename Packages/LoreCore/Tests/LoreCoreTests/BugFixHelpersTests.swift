import XCTest
@testable import LoreCore

final class BugFixHelpersTests: XCTestCase {
    func testRankColumnGrowsWithDigitsAndNeverShrinksBelowTheMinimum() {
        XCTAssertEqual(nightRankColumnWidth(rank: nil, minimum: 24, perDigit: 12), 24)
        XCTAssertEqual(nightRankColumnWidth(rank: 3, minimum: 24, perDigit: 12), 24)
        XCTAssertEqual(nightRankColumnWidth(rank: 42, minimum: 24, perDigit: 12), 24)
        XCTAssertEqual(nightRankColumnWidth(rank: 100, minimum: 24, perDigit: 12), 36, "3 digits need 3 digit widths")
        XCTAssertEqual(nightRankColumnWidth(rank: 1234, minimum: 24, perDigit: 20), 80)
    }

    func testRankColumnAtTheLargestTextSizeIsNotCappedAt40() {
        // At accessibility sizes a digit is about 20 pt wide; 100 needs 60 pt, more than the old cap.
        XCTAssertGreaterThan(nightRankColumnWidth(rank: 100, minimum: 40, perDigit: 20), 40)
    }

    func testTopPercentRowKeepsItsValueWhenThereIsNoAnswer() {
        XCTAssertEqual(cityRankToShow(current: 5, answer: nil), 5, "offline: keep the row")
        XCTAssertEqual(cityRankToShow(current: 5, answer: .some(10)), 10, "new bucket replaces it")
        XCTAssertNil(cityRankToShow(current: 5, answer: .some(nil)), "server says no bucket: row goes")
        XCTAssertNil(cityRankToShow(current: Int?.none, answer: nil))
    }
}
