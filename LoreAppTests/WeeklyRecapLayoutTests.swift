import XCTest
import UIKit
@testable import LoreApp

/// Layout rules for the weekly recap at large text.
final class WeeklyRecapLayoutTests: XCTestCase {
    /// The arrow once sat after a plain space (and later in a separate string), and at XL it dropped
    /// onto a line of its own. It is now an SF Symbol inside the same Text, after a no-break space.
    func testArrowStaysWithTheLastWord() {
        XCTAssertEqual(WeeklyRecapBanner.openWords, "See your recap")
        XCTAssertFalse(WeeklyRecapBanner.openWords.contains("→"), "the arrow is a symbol, not a character")
        XCTAssertFalse(WeeklyRecapBanner.openWords.hasSuffix(" "), "a normal space can break before the arrow")
    }

    func testArrowSymbolExists() {
        XCTAssertNotNil(UIImage(systemName: WeeklyRecapBanner.arrowSymbol))
    }
}
