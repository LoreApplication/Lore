import XCTest
@testable import LoreApp

/// Regression test: with one night logged, the Nights list heading read "1 NIGHTS".
/// `SectionLabel` now takes a singular unit for a count of exactly one.
final class SectionLabelPluralTests: XCTestCase {
    func testOneNightIsSingular() {
        XCTAssertEqual(SectionLabel.text(n: 1, unit: "nights", singular: "night"), "1 NIGHT")
    }

    func testOtherCountsArePlural() {
        XCTAssertEqual(SectionLabel.text(n: 0, unit: "nights", singular: "night"), "0 NIGHTS")
        XCTAssertEqual(SectionLabel.text(n: 2, unit: "nights", singular: "night"), "2 NIGHTS")
        XCTAssertEqual(SectionLabel.text(n: 24, unit: "nights", singular: "night"), "24 NIGHTS")
    }

    /// Units with no singular form ("done", "to try") stay as they are for every count.
    func testNoSingularKeepsUnit() {
        XCTAssertEqual(SectionLabel.text(n: 1, unit: "to try"), "1 TO TRY")
        XCTAssertEqual(SectionLabel.text(n: 1, unit: "done"), "1 DONE")
    }

}
