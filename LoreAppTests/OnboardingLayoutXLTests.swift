import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// #134's XL check found onboarding's buttons pinned over its scrolling content (a bottom
/// safe-area inset, 150pt at accessibility XL text), so the example night and the first row
/// scrolled underneath "Log last night →". Round 4 (XL review of run 48468060008): even as a bar
/// under the scroll view, the buttons took a fifth of the screen at XL and covered the example
/// card. The screen now uses `ScreenWithActions`: a bar under the content at standard sizes, and
/// at accessibility sizes the buttons come after the content inside the scroll view.
@MainActor
final class OnboardingLayoutXLTests: XCTestCase {

    private var screen: some View { OnboardingView(isPresented: .constant(true)) }

    /// Standard sizes: the scroll view stops above "Log last night →" and "Find friends first".
    func testButtonsSitBelowTheScrollingContentAtStandardSizes() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            // The two buttons: at least 100pt at any text size.
            XLLayoutProbe.assertButtonsBelowScroll(screen, size: size, buttonArea: 100, "onboarding at \(size)")
        }
    }

    /// Accessibility sizes: nothing is pinned. The scroll view runs to the bottom of the screen's
    /// padding (so the buttons are inside it, after the content) and nothing is inset under a bar.
    func testButtonsScrollAfterTheContentAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(screen, size: size).first, "\(size)")
            XCTAssertGreaterThan(main.frame.maxY, XLLayoutProbe.phone.height - Theme.spaceLG - 2,
                                 "onboarding at \(size): a pinned bar still takes the bottom (\(main.frame))")
            XCTAssertLessThan(main.bottomInset, 1, "onboarding at \(size): content is inset under a pinned bar")
            XCTAssertGreaterThan(main.contentHeight, main.frame.height,
                                 "onboarding at \(size): the content and buttons should scroll")
        }
    }

    // MARK: Steps 4 to 6

    private func permissionSteps() -> PermissionStepsView {
        let flow = PermissionStepsFlow(contacts: .notAsked, location: .notAsked, notifications: .notAsked)
        return PermissionStepsView(model: PermissionStepsModel(flow: flow), myName: "maya", nightCount: 1,
                                   animates: false)
    }

    /// The mockup's canvas has fixed type: at accessibility sizes the step is a scrolling page
    /// instead, so nothing is clipped.
    func testPermissionStepsScrollAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertTrue(PermissionStepsView.usesLargeText(size))
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(permissionSteps(), size: size).first, "\(size)")
            XCTAssertLessThanOrEqual(main.frame.width, XLLayoutProbe.phone.width + 1, "\(size): wider than the phone")
        }
        XCTAssertGreaterThan(
            try XCTUnwrap(XLLayoutProbe.scrollViews(permissionSteps(), size: .accessibility5).first).contentHeight,
            XLLayoutProbe.phone.height, "at the largest size the words and buttons need scrolling")
    }

    /// The canvas is drawn for the default text size, so it stays there and below.
    func testPermissionStepsKeepTheMockupCanvasAtTheDefaultSize() {
        for size in [DynamicTypeSize.xSmall, .medium, .large] {
            XCTAssertFalse(PermissionStepsView.usesLargeText(size), "\(size)")
        }
    }

    /// Any larger size gets the page whose type grows. Its drawings stay until the accessibility
    /// sizes, and its buttons sit under the scrolling content.
    func testPermissionStepsGrowAboveTheDefaultSize() {
        for size in [DynamicTypeSize.xLarge, .xxLarge, .xxxLarge] {
            XCTAssertTrue(PermissionStepsView.usesLargeText(size), "\(size)")
            XCTAssertTrue(PermissionStepsView.showsDrawings(size), "\(size)")
            // One button since "Not now" went (every step is answered in iOS's own prompt).
            XLLayoutProbe.assertButtonsBelowScroll(permissionSteps(), size: size, buttonArea: 50, "step 4 at \(size)")
        }
        XCTAssertFalse(PermissionStepsView.showsDrawings(.accessibility1))
    }
}
