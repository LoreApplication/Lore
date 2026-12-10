import XCTest
import SwiftUI
@testable import LoreApp

/// The night card at large text (onboarding's example night, the Nights list, search). As a row at
/// accessibility sizes, the rank and score pill squeezed the title to "Tacos / and a / long / walk".
/// It must stack at every accessibility size and stay a row at every standard size.
final class NightCardLayoutTests: XCTestCase {
    func testStacksAtEveryAccessibilitySize() {
        let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                                .accessibility4, .accessibility5]
        for size in accessibility {
            XCTAssertTrue(nightCardStacks(at: size), "\(size)")
        }
    }

    func testStaysARowAtStandardSizes() {
        let standard: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        for size in standard {
            XCTAssertFalse(nightCardStacks(at: size), "\(size)")
        }
    }
}
