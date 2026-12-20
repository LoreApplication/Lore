import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Light mode is a white page with Apple-style light grey cards (it was cream F3EEE6 / FBF8F4).
/// These pin the new light grounds, check that dark mode kept its values, and check that every
/// text color the app draws on those grounds still reads at WCAG AA (`ColorMath.contrastRatio`).
final class LightModePaletteTests: XCTestCase {
    private let modes: [UIUserInterfaceStyle] = [.light, .dark]

    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        hex(UIColor(color), style)
    }

    private func hex(_ ui: UIColor, _ style: UIUserInterfaceStyle) -> UInt32 {
        let resolved = ui.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    private func ratio(_ a: Color, _ b: Color, _ style: UIUserInterfaceStyle) -> Double {
        ColorMath.contrastRatio(hex(a, style), hex(b, style))
    }

    private func name(_ style: UIUserInterfaceStyle) -> String { style == .dark ? "dark" : "light" }

    // MARK: Values

    /// The light page is pure white; cards and the hairline are the facelift mockups' warm
    /// F6F4F1 and E4E0DC (were F5F5F7 and DCDCE0); white on the light accent.
    func testLightGroundsAreWhiteAndLightGrey() {
        XCTAssertEqual(hex(Theme.background, .light), 0xFFFFFF)
        XCTAssertEqual(hex(Theme.surface, .light), 0xF6F4F1)
        XCTAssertEqual(hex(Theme.border, .light), 0xE4E0DC)
        XCTAssertEqual(hex(Theme.onAccent, .light), 0xFFFFFF)
    }

    /// Dark mode's values: the facelift mockups' grounds, hairline, secondary text and pastel
    /// pink accent (were 12100E, 1C1916, 322C28, A69C92 and F2A8B4; the field outline went
    /// from 6A645F to 726C66 to keep 3:1 on the lighter card). The rest is unchanged.
    func testDarkModeKeepsItsValues() {
        let expected: [(String, Color, UInt32)] = [
            ("background", Theme.background, 0x141312),
            ("surface", Theme.surface, 0x1F1D1B),
            ("text", Theme.text, 0xF3EEE6),
            ("textSecondary", Theme.textSecondary, 0x9E968E),
            ("border", Theme.border, 0x2D2A27),
            ("fieldBorder", Theme.fieldBorder, 0x726C66),
            ("accent", Theme.accent, 0xF9A8C9),
            ("onAccent", Theme.onAccent, 0x1A1614),
            ("accentWash", Theme.accentWash, 0x3C242A),
            ("destructive", Theme.destructive, 0xFF6B61),
            ("loved", Theme.loved, 0x8FCBAA),
            ("fine", Theme.fine, 0xE2C48A),
            ("meh", Theme.meh, 0xCDB5AC),
        ]
        for (token, color, value) in expected {
            XCTAssertEqual(hex(color, .dark), value, "dark \(token)")
        }
    }

    /// The app's default tint (Assets.xcassets/AccentColor) holds the same two values as
    /// `Theme.accent`, so system controls match the app's own accent.
    func testAccentColorAssetMatchesTheme() throws {
        let asset = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil))
        for style in modes {
            XCTAssertEqual(hex(asset, style), hex(Theme.accent, style), name(style))
        }
    }

    // MARK: Contrast

    /// Text, secondary text, accent and destructive read at 4.5:1 or more on the page and on
    /// cards, in light and dark.
    func testTextColorsClearAAOnPageAndCards() {
        let inks: [(String, Color)] = [
            ("text", Theme.text), ("textSecondary", Theme.textSecondary),
            ("accent", Theme.accent), ("destructive", Theme.destructive),
        ]
        let grounds: [(String, Color)] = [("background", Theme.background), ("surface", Theme.surface)]
        for style in modes {
            for (inkName, ink) in inks {
                for (groundName, ground) in grounds {
                    let r = ratio(ink, ground, style)
                    XCTAssertGreaterThanOrEqual(r, 4.5, "\(name(style)) \(inkName) on \(groundName): \(r)")
                }
            }
        }
    }

    /// Accent on its wash (tinted pills, the highlighted chip) and content on an accent fill.
    func testAccentPairingsClearAA() {
        for style in modes {
            let wash = ratio(Theme.accent, Theme.accentWash, style)
            XCTAssertGreaterThanOrEqual(wash, 4.5, "\(name(style)) accent on accentWash: \(wash)")
            let on = ratio(Theme.onAccent, Theme.accent, style)
            XCTAssertGreaterThanOrEqual(on, 4.5, "\(name(style)) onAccent on accent: \(on)")
        }
    }

    /// Score inks are text on cards; the field outline is a non-text edge (3:1, WCAG 1.4.11).
    func testScoreInksAndFieldOutlineStayReadable() {
        for style in modes {
            for (token, ink) in [("loved", Theme.loved), ("fine", Theme.fine), ("meh", Theme.meh)] {
                let r = ratio(ink, Theme.surface, style)
                XCTAssertGreaterThanOrEqual(r, 4.5, "\(name(style)) \(token) on surface: \(r)")
            }
            for (groundName, ground) in [("background", Theme.background), ("surface", Theme.surface)] {
                let r = ratio(Theme.fieldBorder, ground, style)
                XCTAssertGreaterThanOrEqual(r, 3, "\(name(style)) fieldBorder on \(groundName): \(r)")
            }
        }
    }
}
