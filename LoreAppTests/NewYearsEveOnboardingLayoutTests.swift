import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// A first run on December 31 or January 1 leads with New Year's Eve (`NewYearsEveOnboarding`).
/// The welcome only swaps its words and adds an overline, so it keeps onboarding's XL layout: a
/// bar under the content at standard sizes, buttons after the content at accessibility sizes.
@MainActor
final class NewYearsEveOnboardingLayoutTests: XCTestCase {

    private var screen: some View { OnboardingView(isPresented: .constant(true), newYearsEve: "2026-12-31") }

    func testButtonsSitBelowTheScrollingContentAtStandardSizes() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XLLayoutProbe.assertButtonsBelowScroll(screen, size: size, buttonArea: 100, "NYE onboarding at \(size)")
        }
    }

    func testButtonsScrollAfterTheContentAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(screen, size: size).first, "\(size)")
            XCTAssertGreaterThan(main.frame.maxY, XLLayoutProbe.phone.height - Theme.spaceLG - 2,
                                 "NYE onboarding at \(size): a pinned bar still takes the bottom (\(main.frame))")
            XCTAssertLessThan(main.bottomInset, 1, "NYE onboarding at \(size): content is inset under a pinned bar")
        }
    }

    /// The usual onboarding keeps its own words; the New Year's Eve one reuses the Jan 1 prompt's.
    func testTheUsualCopyIsUnchanged() {
        XCTAssertEqual(OnboardingView.headline, "Your nights out, ranked")
        XCTAssertEqual(OnboardingView.primaryAction, "Log last night →")
        XCTAssertTrue(NewYearsEveOnboarding.primaryAction.hasPrefix(NewYearsEvePromptCard.title))
        XCTAssertEqual(LogNightView.newYearsEveName, "New Year's Eve")
    }
}
