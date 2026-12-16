import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The badge tile's colors as the app resolves them, in light and dark mode: the words use
/// Theme's text colors (readable on the tile), and the medal gets LoreCore's pastel for each
/// mode. The pastels themselves are checked in LoreCore (`BadgeDisplayTests`).
final class BadgeTileColorTests: XCTestCase {
    private let modes: [UIUserInterfaceStyle] = [.light, .dark]

    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(ui.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// The badge name and tier name (`Theme.text`) and the count or "12 to Platinum"
    /// (`Theme.textSecondary`) read at 4.5:1 or more on the tile (`Theme.surface`).
    func testTileWordsAreReadableInBothModes() {
        for style in modes {
            let surface = hex(Theme.surface, style)
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Theme.text, style), surface), 4.5, "\(style.rawValue)")
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Theme.textSecondary, style), surface), 4.5,
                                        "\(style.rawValue)")
        }
    }

    /// `Theme.metal` follows the mode: LoreCore's light pastels in light mode and the deeper
    /// ones in dark mode, ink included.
    func testMedalFollowsTheMode() {
        for style in modes {
            for tier in BadgeTier.allCases {
                let expected = tier.metal(darkMode: style == .dark)
                let ink = Theme.metal(tier)
                XCTAssertEqual(hex(ink.light, style), expected.light, "\(tier) \(style.rawValue)")
                XCTAssertEqual(hex(ink.mid, style), expected.mid, "\(tier) \(style.rawValue)")
                XCTAssertEqual(hex(ink.dark, style), expected.dark, "\(tier) \(style.rawValue)")
                XCTAssertEqual(hex(ink.ink, style), expected.ink, "\(tier) \(style.rawValue)")
            }
        }
    }

    /// "Discard" on the discard dialog (`Theme.destructive`) reads at 4.5:1 or more on the button's
    /// background (`Theme.background`) in light and dark mode. iOS's systemRed was 3.1:1 in light.
    func testDiscardRedIsReadableInBothModes() {
        for style in modes {
            XCTAssertGreaterThanOrEqual(
                ColorMath.contrastRatio(hex(Theme.destructive, style), hex(Theme.background, style)), 4.5,
                "\(style.rawValue)")
        }
    }
}
