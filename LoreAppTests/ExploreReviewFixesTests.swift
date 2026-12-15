import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests for Ben's six #239 review errors (Dec 14): the + over Try this night, XL
/// time tabs, XL search, the search hint's contrast, the first-run sheet at XL, and Explore in
/// light mode.
final class ExploreReviewFixesTests: XCTestCase {
    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        hex(UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)))
    }

    private func hex(_ ui: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(ui.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// 1 and 5: the sheet leaves room for the raised + under the peek and under a card's
    /// Try this night, which is pinned below the card rather than scrolled out of view.
    func testThePlusNeverCoversTheSheetsLastLine() {
        XCTAssertGreaterThan(ExploreView.peekBottomRoom, ExploreView.plusOverhang)
        XCTAssertGreaterThan(ExploreView.footerBottomRoom, ExploreView.plusOverhang)
    }

    /// 5: at XL the peek may grow to just under the search bar, so the first-run tips all show.
    func testAtXLThePeekGrowsToFitTheTips() {
        let total: CGFloat = 760
        XCTAssertEqual(ExploreView.peekCap(total: total, accessibility: false), total * 0.62, accuracy: 0.01)
        XCTAssertEqual(ExploreView.peekCap(total: total, accessibility: true), total - 96, accuracy: 0.01)
    }

    /// 5, at XL (Ben's audit, Dec 14): the tips fill the XL peek, and the privacy line, the last
    /// row of the scroll view, ended under the tab bar with the + over "posted". On the peek it is
    /// now pinned below the scroll view with the +'s room under it, so it shows whatever scrolls
    /// above; in the half and full sheets and under a card it isn't pinned.
    func testFirstRunPrivacyLineIsPinnedOnThePeek() {
        XCTAssertTrue(ExploreView.pinsFirstRunNote(shown: true, cardOpen: false, detent: .peek))
        XCTAssertFalse(ExploreView.pinsFirstRunNote(shown: false, cardOpen: false, detent: .peek))
        XCTAssertFalse(ExploreView.pinsFirstRunNote(shown: true, cardOpen: true, detent: .peek))
        XCTAssertFalse(ExploreView.pinsFirstRunNote(shown: true, cardOpen: false, detent: .half))
        XCTAssertFalse(ExploreView.pinsFirstRunNote(shown: true, cardOpen: false, detent: .full))
    }

    /// 2: the time tabs wrap at the accessibility sizes (never "This weeken").
    func testTimeTabsWrapAtXL() {
        XCTAssertTrue(ExploreView.timeTabsWrap(.accessibility1))
        XCTAssertTrue(ExploreView.timeTabsWrap(.accessibility3))
        XCTAssertFalse(ExploreView.timeTabsWrap(.large))
        XCTAssertFalse(ExploreView.timeTabsWrap(.xxxLarge))
    }

    /// 3: at XL the field's hint is one word, so it's drawn at full size instead of shrunk to fit.
    func testXLSearchHintIsShort() {
        XCTAssertEqual(PeopleSearchView.hint(.accessibility3), "Search")
        XCTAssertEqual(PeopleSearchView.hint(.large), "Search people, places, nights")
    }

    /// 4: the search hints (the field's own prompt and the map's bar) use textSecondary on the
    /// surface box: 4.5:1 or better in both modes (iOS's placeholder grey was about 2.6:1).
    func testSearchHintContrast() {
        for style: UIUserInterfaceStyle in [.light, .dark] {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Theme.textSecondary, style), hex(Theme.surface, style)),
                                        4.5, "\(style.rawValue)")
        }
    }

    /// 6: Explore follows the app's appearance; in light mode its sheet labels stay readable on
    /// the white page, and the map inks change with it.
    func testLightModeInks() {
        let page = hex(Theme.background, .light)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(ExploreInk.pickText(false)), page), 4.5)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(ExploreInk.crowdText(false)), page), 4.5)
        let night = hex(Theme.background, .dark)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(ExploreInk.pickText(true)), night), 4.5)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(ExploreInk.crowdText(true)), night), 4.5)
        XCTAssertNotEqual(hex(ExploreInk.route(true)), hex(ExploreInk.route(false)))
    }
}
