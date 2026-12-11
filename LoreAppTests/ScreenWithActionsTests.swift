import XCTest
import SwiftUI
@testable import LoreApp

/// `ScreenWithActions` (used by #106, #107 and #109's screens) pins its buttons in a bar at
/// standard text sizes and lets them scroll after the content at accessibility sizes, where a
/// pinned bar would cut off the content behind it. One test for the shared view, replacing the
/// three identical copies those PRs each added.
@MainActor
final class ScreenWithActionsTests: XCTestCase {

    func testActionsScrollOnlyAtAccessibilitySizes() {
        XCTAssertTrue(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .accessibility3))
        XCTAssertFalse(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .large))
        for size in DynamicTypeSize.allCases {
            XCTAssertEqual(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: size),
                           size.isAccessibilitySize, "\(size)")
        }
    }
}
