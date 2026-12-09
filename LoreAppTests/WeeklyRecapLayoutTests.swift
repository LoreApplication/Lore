import XCTest
@testable import LoreApp

/// Layout rules for the weekly recap at large text.
final class WeeklyRecapLayoutTests: XCTestCase {
    func testArrowStaysWithTheLastWord() {
        let label = WeeklyRecapBanner.openLabel
        XCTAssertTrue(label.hasSuffix("recap\u{00A0}→"),
                      "a no-break space keeps the arrow from dropping onto its own line")
        XCTAssertFalse(label.contains("recap →"), "a normal space can break before the arrow")
    }
}
