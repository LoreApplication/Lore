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

/// The picker's frames at accessibility sizes (#169 audit: share-editor-photos-xl). Four frames
/// with two arrow buttons each are wider than the screen there, so they sit two across.
final class ShareEditorSlotRowsTests: XCTestCase {
    func testStandardSizesKeepAllFramesInOneRow() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(ShareCardEditor.slotRows(cap: 4, at: size), [[0, 1, 2, 3]])
        }
    }

    func testAccessibilitySizesPutTwoFramesAcrossAndKeepEveryFrame() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let rows = ShareCardEditor.slotRows(cap: 4, at: size)
            XCTAssertEqual(rows, [[0, 1], [2, 3]])
            XCTAssertEqual(rows.flatMap { $0 }, [0, 1, 2, 3])
        }
    }

    func testAnOddCapStillListsEveryFrameOnce() {
        XCTAssertEqual(ShareCardEditor.slotRows(cap: 3, at: .accessibility3), [[0, 1], [2]])
        XCTAssertEqual(ShareCardEditor.slotRows(cap: 0, at: .accessibility3), [])
    }
}
