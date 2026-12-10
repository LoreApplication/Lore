import XCTest
import SwiftUI
@testable import LoreApp

/// Round-4 XL check on the share-card editor: with no photo picked, the empty frames held a tall
/// row of space for arrows that weren't there, an odd gap above "From this night" at AX3.
final class ShareEditorXLTests: XCTestCase {
    func testEmptyFramesHoldNoArrowRowAtAccessibilitySizesUntilSomethingIsPicked() {
        XCTAssertFalse(ShareCardEditor.reservesArrowRow(picked: 0, at: .accessibility3))
        XCTAssertTrue(ShareCardEditor.reservesArrowRow(picked: 1, at: .accessibility3))
    }

    /// Standard sizes look as before: the row is always held, so it doesn't jump on the first pick.
    func testStandardSizesAlwaysHoldTheArrowRow() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertTrue(ShareCardEditor.reservesArrowRow(picked: 0, at: size))
            XCTAssertTrue(ShareCardEditor.reservesArrowRow(picked: 3, at: size))
        }
    }
}
