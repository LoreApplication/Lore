import XCTest
import SwiftUI
@testable import LoreApp

/// The year-in-review card at large text. As a row (icon | title | "See it →") at accessibility
/// sizes, the title stacked one word per line and the card was cut off at the bottom. It must
/// switch to a column at every accessibility size, and stay a row at every standard size.
final class YearCardLayoutTests: XCTestCase {
    func testStacksAtEveryAccessibilitySize() {
        let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                                .accessibility4, .accessibility5]
        for size in accessibility {
            XCTAssertTrue(yearCardStacks(at: size), "\(size)")
        }
    }

    func testStaysARowAtStandardSizes() {
        let standard: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        for size in standard {
            XCTAssertFalse(yearCardStacks(at: size), "\(size)")
        }
    }
}
