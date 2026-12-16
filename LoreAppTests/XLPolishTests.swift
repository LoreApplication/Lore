import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Accent tint, the recap card's close button, and text-field fonts at large text.
final class XLPolishTests: XCTestCase {

    private func rgb(_ color: UIColor, _ style: UIUserInterfaceStyle) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }

    /// The AccentColor asset was empty, so system controls that no `.tint` reached ("Tag more",
    /// the Appearance picker) drew in iOS blue. It must hold Theme.accent, light and dark.
    func testAccentColorAssetIsThemeAccent() throws {
        let asset = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil),
                                  "Assets.xcassets/AccentColor has no color")
        for style in [UIUserInterfaceStyle.light, .dark] {
            let got = rgb(asset, style), want = rgb(UIColor(Theme.accent), style)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g, w, accuracy: 0.01, "AccentColor (\(style.rawValue)) \(got) vs Theme.accent \(want)")
            }
        }
    }

    /// The search field's typed text stayed at the standard size at XL: UIKit sized `.body`
    /// from the window, not from SwiftUI's dynamicTypeSize. `fieldBody` builds it for the size.
    /// (The placeholder is SwiftUI Text; see SearchFieldXLTests.)
    func testFieldBodyGrowsWithDynamicTypeSize() {
        func points(_ size: DynamicTypeSize) -> CGFloat {
            UIFont.preferredFont(forTextStyle: .body,
                                 compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                    Theme.contentSizeCategory(size))).pointSize
        }
        XCTAssertEqual(points(.large), 17, accuracy: 0.5)
        let ordered = DynamicTypeSize.allCases
        for (smaller, larger) in zip(ordered, ordered.dropFirst()) {
            XCTAssertLessThanOrEqual(points(smaller), points(larger), "\(smaller) vs \(larger)")
        }
        XCTAssertGreaterThan(points(.accessibility3), points(.large) * 2)
    }

    func testContentSizeCategoryNamesEverySizeOnce() {
        XCTAssertEqual(Theme.contentSizeCategory(.large), .large)
        XCTAssertEqual(Theme.contentSizeCategory(.accessibility3), .accessibilityExtraLarge)
        XCTAssertEqual(Theme.contentSizeCategory(.accessibility5), .accessibilityExtraExtraExtraLarge)
        let all = DynamicTypeSize.allCases.map { Theme.contentSizeCategory($0) }
        XCTAssertEqual(Set(all).count, all.count)
    }

    /// The recap card's close button moved into the header row. It stays a 44pt target and
    /// takes the old 32pt of width there.
    func testRecapCloseButtonIsA44ptTarget() {
        XCTAssertEqual(WeeklyRecapBanner.closeHitSize, 44)
        XCTAssertLessThanOrEqual(WeeklyRecapBanner.closeLayoutWidth, WeeklyRecapBanner.closeHitSize)
    }

    /// The close button's tap area once spilled 14pt over the headline, so a tap on the
    /// headline's top-right hid the card. The header row now holds the whole tap area, and its
    /// lift into the card's padding keeps that area inside the card.
    func testRecapCloseTapAreaStaysInItsOwnRow() {
        XCTAssertGreaterThanOrEqual(WeeklyRecapBanner.headerMinHeight, WeeklyRecapBanner.closeHitSize)
        XCTAssertGreaterThanOrEqual(WeeklyRecapBanner.headerLift, 0)
        XCTAssertLessThan(WeeklyRecapBanner.headerLift, Theme.spaceLG, "the card's padding is spaceLG")
    }

    /// "YOUR WEEK" is no longer inside the open button, so the button says it.
    func testRecapOpenButtonReadsEyebrowHeadlineAndLink() {
        let label = WeeklyRecapBanner.openAccessibilityLabel(headline: "3 nights out, 7 stops")
        XCTAssertEqual(label, "Your week. 3 nights out, 7 stops. See your recap")
    }
}
