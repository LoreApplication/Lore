import XCTest
import SwiftUI
@testable import LoreApp

/// `ScreenWithActions` (used by the log-night screen in #107) pins its buttons in a bar at
/// standard text sizes and lets them scroll after the content at accessibility sizes.
@MainActor
final class ScreenWithActionsTests_107: XCTestCase {

    func testActionsScrollOnlyAtAccessibilitySizes() {
        XCTAssertTrue(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .accessibility3))
        XCTAssertFalse(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .large))
    }
}
