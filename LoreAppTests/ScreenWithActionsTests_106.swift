import XCTest
import SwiftUI
@testable import LoreApp

/// ScreenWithActions pins its buttons in a bar at standard text sizes and lets them scroll after
/// the content at accessibility sizes (XL review round 4).
final class ScreenWithActionsTests_106: XCTestCase {
    func testButtonsScrollOnlyAtAccessibilitySizes() {
        XCTAssertTrue(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .accessibility3))
        XCTAssertFalse(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .large))
    }
}
