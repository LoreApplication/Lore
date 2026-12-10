import XCTest
import SwiftUI
@testable import LoreApp

/// #134's XL check found onboarding's buttons pinned over its scrolling content (a bottom
/// safe-area inset, 150pt at accessibility XL text), so the example night and the first row
/// scrolled underneath "Log last night →". The content now scrolls in a view that stops
/// above the buttons, at every text size.
@MainActor
final class OnboardingLayoutXLTests: XCTestCase {

    func testButtonsSitBelowTheScrollingContent() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            // "Log last night →" and "Find friends first": at least 100pt at any text size.
            XLLayoutProbe.assertButtonsBelowScroll(OnboardingView(isPresented: .constant(true)), size: size,
                                                   buttonArea: 100, "onboarding at \(size)")
        }
    }
}
