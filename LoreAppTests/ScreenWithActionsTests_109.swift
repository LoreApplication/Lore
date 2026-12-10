import XCTest
import SwiftUI
@testable import LoreApp

/// `ScreenWithActions` pins its buttons in a bar at standard text sizes and lets them scroll after
/// the content at accessibility sizes, where a pinned bar would cut off the card behind it.
@MainActor
final class ScreenWithActionsTests_109: XCTestCase {

    func testActionsScrollOnlyAtAccessibilitySizes() {
        XCTAssertTrue(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .accessibility3))
        XCTAssertFalse(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .large))
    }
}
