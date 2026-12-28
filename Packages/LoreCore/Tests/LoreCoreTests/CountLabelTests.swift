import XCTest
@testable import LoreCore

final class CountLabelTests: XCTestCase {
    /// Regression (#192): Edit night said "#1 of 1 nights" with one ranked night.
    func testRankLineWithOneNightIsSingular() {
        XCTAssertEqual(nightPlaceLabel(position: 1, of: 1), "#1 of 1 night")
    }

    func testRankLineWithManyNightsIsPlural() {
        XCTAssertEqual(nightPlaceLabel(position: 1, of: 2), "#1 of 2 nights")
        XCTAssertEqual(nightPlaceLabel(position: 3, of: 12), "#3 of 12 nights")
    }
}
