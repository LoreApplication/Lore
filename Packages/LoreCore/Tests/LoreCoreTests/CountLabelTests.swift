import XCTest
@testable import LoreCore

final class CountLabelTests: XCTestCase {
    func testOneNightIsSingular() {
        XCTAssertEqual(sectionCountLabel(1, singular: "night", plural: "nights"), "1 NIGHT")
    }

    func testZeroAndManyArePlural() {
        XCTAssertEqual(sectionCountLabel(0, singular: "night", plural: "nights"), "0 NIGHTS")
        XCTAssertEqual(sectionCountLabel(2, singular: "night", plural: "nights"), "2 NIGHTS")
        XCTAssertEqual(sectionCountLabel(12, singular: "night", plural: "nights"), "12 NIGHTS")
    }

    func testUnitsWithoutPluralFormStayTheSame() {
        XCTAssertEqual(sectionCountLabel(1, singular: "to try", plural: "to try"), "1 TO TRY")
        XCTAssertEqual(sectionCountLabel(1, singular: "done", plural: "done"), "1 DONE")
    }

    func testRankLineWithOneNightIsSingular() {
        XCTAssertEqual(nightPlaceLabel(position: 1, of: 1), "#1 of 1 night")
    }

    func testRankLineWithManyNightsIsPlural() {
        XCTAssertEqual(nightPlaceLabel(position: 1, of: 2), "#1 of 2 nights")
        XCTAssertEqual(nightPlaceLabel(position: 3, of: 12), "#3 of 12 nights")
    }
}
