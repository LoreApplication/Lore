import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// BB-27 / BB-29 / BB-30 / BB-33: Dynamic Type on Spot detail, Night recap and Places map;
/// 44 pt tap targets; Theme colors wired to the contrast-checked `Palette`; the time stepper.
@MainActor
final class A11yTypeContrastTargetsTests: XCTestCase {

    // MARK: BB-27 Dynamic Type

    /// The hand-picked sizes on the three screens draw exactly as before at the standard size.
    func testScaledSizeIsUnchangedAtStandardSize() {
        for size: CGFloat in [10.5, 11, 11.5, 12, 12.5, 13, 14, 14.5, 15, 16, 17, 20, 22, 24, 26] {
            XCTAssertEqual(Theme.scaledSize(size, at: .large), size, accuracy: 0.01, "\(size) pt")
        }
    }

    /// ... and grow at XL and again at the accessibility sizes.
    func testScaledSizeGrowsWithTextSize() {
        for size: CGFloat in [11.5, 12.5, 14.5, 17, 22, 26] {
            let large = Theme.scaledSize(size, at: .large)
            let xl = Theme.scaledSize(size, at: .xLarge)
            let xxxl = Theme.scaledSize(size, at: .xxxLarge)
            let ax3 = Theme.scaledSize(size, at: .accessibility3)
            XCTAssertGreaterThan(xl, large, "\(size) pt at XL")
            XCTAssertGreaterThan(xxxl, xl, "\(size) pt at XXXL")
            XCTAssertGreaterThan(ax3, xxxl, "\(size) pt at AX3")
        }
    }

    func testNearestTextStyle() {
        XCTAssertEqual(Theme.textStyle(nearest: 10.5), .caption2)
        XCTAssertEqual(Theme.textStyle(nearest: 11.5), .caption2)
        XCTAssertEqual(Theme.textStyle(nearest: 12.5), .caption1)
        XCTAssertEqual(Theme.textStyle(nearest: 14.5), .subheadline)
        XCTAssertEqual(Theme.textStyle(nearest: 17), .body)
        XCTAssertEqual(Theme.textStyle(nearest: 24), .title2)
        XCTAssertEqual(Theme.textStyle(nearest: 26), .title1)
    }

    /// A scaled-font Text is the same width as the fixed-size font at standard size, and wider at AX3.
    func testScaledFontMatchesFixedFontAtStandardSize() {
        func width<V: View>(_ v: V, _ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: v.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
        }
        let scaled = Text("Open in Maps").scaledFont(size: 13, weight: .semibold)
        let fixed = Text("Open in Maps").font(.system(size: 13, weight: .semibold))
        XCTAssertEqual(width(scaled, .large), width(fixed, .large), accuracy: 0.5)
        XCTAssertGreaterThan(width(scaled, .accessibility3), width(fixed, .accessibility3) + 10)
    }

    /// At accessibility sizes rows that sat side by side stack or wrap, so nothing is cut off.
    /// (The night recap's old timeline row is gone: main's #218 night page puts each stop's name
    /// over its meta line at every size, covered by FirstHourLayoutTests.)
    func testLayoutsStackOnlyAtAccessibilitySizes() {
        for size in [DynamicTypeSize.large, .xLarge, .xxxLarge] {
            XCTAssertFalse(SpotDetailView.statsStack(at: size))
            XCTAssertEqual(SpotDetailView.rowLineLimit(at: size), 1)
            XCTAssertFalse(PlacesMapView.legendStacks(at: size))
            XCTAssertEqual(PlaceCallout.lineLimit(at: size), 1)
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertTrue(SpotDetailView.statsStack(at: size))
            XCTAssertNil(SpotDetailView.rowLineLimit(at: size))
            XCTAssertTrue(PlacesMapView.legendStacks(at: size))
            XCTAssertNil(PlaceCallout.lineLimit(at: size))
        }
    }

    /// Preview XL round 1: at accessibility sizes nothing sits beside a name that needs the
    /// width. Spot detail's icon goes above the name, the timeline's subtype and star / ✕ go
    /// under the stop's name, and the feed card's date goes under the byline and its score under
    /// the title (main's round 3 card). Standard sizes keep them side by side.
    func testNamesGetTheWholeWidthAtAccessibilitySizes() {
        for size in [DynamicTypeSize.large, .xLarge, .xxxLarge] {
            XCTAssertFalse(SpotDetailView.iconAboveName(at: size))
            XCTAssertFalse(TimelineStopCard.controlsBelowName(at: size))
            XCTAssertFalse(FeedPostCard.actionsBelow(at: size))
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertTrue(SpotDetailView.iconAboveName(at: size))
            XCTAssertTrue(TimelineStopCard.controlsBelowName(at: size))
            XCTAssertTrue(FeedPostCard.actionsBelow(at: size))
        }
    }

    // MARK: BB-29 Tap targets

    func testTargetOverflowKeepsTheDrawnHeight() {
        XCTAssertEqual(Theme.minTarget, 44)
        XCTAssertEqual(Theme.targetOverflow(drawnHeight: 22), 11)
        XCTAssertEqual(Theme.targetOverflow(drawnHeight: 28), 8)
        XCTAssertEqual(Theme.targetOverflow(drawnHeight: 44), 0)
        XCTAssertEqual(Theme.targetOverflow(drawnHeight: 60), 0)
        // Drawn height plus the reach above and below is always at least 44.
        for h: CGFloat in [12, 22, 28, 40] {
            XCTAssertEqual(h + 2 * Theme.targetOverflow(drawnHeight: h), 44, accuracy: 0.001)
        }
    }

    /// The time stepper is at least 44 pt tall, so its − / + targets are 44 × 44.
    func testTimeStepperIsATapTargetTall() {
        let view = TimeStepper(minutes: .constant(21 * 60), stopName: "Westlight")
            .frame(width: 300)
            .environment(\.dynamicTypeSize, .large)
        let height = UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(height, 44)
    }

    // MARK: BB-30 Theme colors come from the checked palette

    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ c: CGFloat) -> UInt32 { UInt32((min(max(c, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    func testThemeColorsResolveToThePalette() {
        let pairs: [(String, Color, ColorPair)] = [
            ("background", Theme.background, Palette.background), ("surface", Theme.surface, Palette.surface),
            ("accent", Theme.accent, Palette.accent), ("onAccent", Theme.onAccent, Palette.onAccent),
            ("danger", Theme.danger, Palette.danger), ("warning", Theme.warning, Palette.warning),
            ("pinLoved", Theme.pinLoved, Palette.pinLoved), ("pinFine", Theme.pinFine, Palette.pinFine),
            ("pinMeh", Theme.pinMeh, Palette.pinMeh), ("onPin", Theme.onPin, Palette.onPin),
        ]
        for (name, color, pair) in pairs {
            XCTAssertEqual(hex(color, .light), pair.light, "\(name) light")
            XCTAssertEqual(hex(color, .dark), pair.dark, "\(name) dark")
        }
    }

    /// The map's pins use the checked pin colors, not the system red / orange / gray.
    func testMapPinsUseThePinPalette() {
        XCTAssertEqual(hex(pinColor(for: .loved), .light), Palette.pinLoved.light)
        XCTAssertEqual(hex(pinColor(for: .fine), .light), Palette.pinFine.light)
        XCTAssertEqual(hex(pinColor(for: .meh), .light), Palette.pinMeh.light)
        XCTAssertEqual(hex(pinColor(for: .fine), .dark), Palette.pinFine.dark)
    }

    /// The app's default tint (Assets AccentColor) carries the same light accent as Theme.
    func testAssetAccentColorMatchesTheme() throws {
        let asset = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil))
        XCTAssertEqual(hex(Color(uiColor: asset), .light), Palette.accent.light)
        XCTAssertEqual(hex(Color(uiColor: asset), .dark), Palette.accent.dark)
    }
}
