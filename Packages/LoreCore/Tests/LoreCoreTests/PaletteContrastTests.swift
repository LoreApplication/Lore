import XCTest
@testable import LoreCore

/// BB-30: every text color in the palette reads at WCAG AA (4.5:1) on the grounds it is drawn on,
/// in light and in dark mode. Ratios use the WCAG 2 formula (`ColorMath.contrastRatio`).
final class PaletteContrastTests: XCTestCase {

    /// WCAG AA for normal-size text.
    private let aa = 4.5

    private func assertReadable(_ fg: ColorPair, on bg: ColorPair, _ name: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let light = ColorMath.contrastRatio(fg.light, bg.light)
        let dark = ColorMath.contrastRatio(fg.dark, bg.dark)
        XCTAssertGreaterThanOrEqual(light, aa, "\(name), light: \(String(format: "%.2f", light)):1",
                                    file: file, line: line)
        XCTAssertGreaterThanOrEqual(dark, aa, "\(name), dark: \(String(format: "%.2f", dark)):1",
                                    file: file, line: line)
    }

    // MARK: The formula

    func testFormulaEndpoints() {
        XCTAssertEqual(ColorMath.contrastRatio(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(ColorMath.contrastRatio(0xFFFFFF, 0x000000), 21, accuracy: 0.01)
        XCTAssertEqual(ColorMath.contrastRatio(0x777777, 0x777777), 1, accuracy: 0.0001)
        // The usual reference: #767676 is the lightest gray that passes 4.5:1 on white.
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(0x767676, 0xFFFFFF), 4.5)
        XCTAssertLessThan(ColorMath.contrastRatio(0x777777, 0xFFFFFF), 4.5)
    }

    // MARK: Accent

    /// Caption text in `accent` on the page was 4.49:1 with the old light value on the old cream
    /// page (F3EEE6). The page is white now (#184); the darker accent passes on both.
    func testAccentCaptionOnBackgroundPasses() {
        let oldCreamPage: UInt32 = 0xF3EEE6
        XCTAssertLessThan(ColorMath.contrastRatio(0xC23B56, oldCreamPage), aa,
                          "the old light accent on the old page is the bug this guards against")
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(Palette.accent.light, oldCreamPage), aa)
        assertReadable(Palette.accent, on: Palette.background, "accent on background")
    }

    /// The facelift (facelift-v2 mockups): the page, cards and hairline are the mockups'
    /// values in both modes, a white page in light, with white on the light accent. (Main's
    /// #184 light grey cards F5F5F7 and hairline DCDCE0 became the mockups' warm F6F4F1 and
    /// E4E0DC.) Pinned here as well as in the app's `LightModePaletteTests`.
    func testGroundsAreTheFaceliftOnes() {
        XCTAssertEqual(Palette.background, FaceliftPalette.background)
        XCTAssertEqual(Palette.surface, FaceliftPalette.card)
        XCTAssertEqual(Palette.border, FaceliftPalette.line)
        XCTAssertEqual(Palette.textSecondary, FaceliftPalette.textSecondary)
        XCTAssertEqual(Palette.background.light, 0xFFFFFF)
        XCTAssertEqual(Palette.surface.light, 0xF6F4F1)
        XCTAssertEqual(Palette.background.dark, 0x141312)
        XCTAssertEqual(Palette.surface.dark, 0x1F1D1B)
        XCTAssertEqual(Palette.onAccent.light, 0xFFFFFF)
    }

    /// The Discard button's destructive red reads on the page and on cards in both modes.
    func testDestructiveText() {
        assertReadable(Palette.destructive, on: Palette.background, "destructive on background")
        assertReadable(Palette.destructive, on: Palette.surface, "destructive on surface")
    }

    func testAccentTextPairs() {
        assertReadable(Palette.accent, on: Palette.surface, "accent on surface")
        assertReadable(Palette.accent, on: Palette.accentWash, "accent on accentWash")
        // Log a night's date pill and its "Add a stop" field: pink words, and the quiet line.
        assertReadable(Palette.text, on: Palette.accentWash, "text on accentWash")
        assertReadable(Palette.textSecondary, on: Palette.accentWash, "textSecondary on accentWash")
    }

    /// BB-28: digits on an accent fill (the share card's order badge) use `onAccent`. White on
    /// the dark-mode accent is 1.9:1.
    func testOnAccentOnAccentPasses() {
        assertReadable(Palette.onAccent, on: Palette.accent, "onAccent on accent")
        XCTAssertLessThan(ColorMath.contrastRatio(0xFFFFFF, Palette.accent.dark), aa,
                          "white on the dark accent fails, which is why the badge can't be white")
    }

    // MARK: Text and score inks

    func testTextAndScoreInks() {
        for ground in [("background", Palette.background), ("surface", Palette.surface)] {
            assertReadable(Palette.text, on: ground.1, "text on \(ground.0)")
            assertReadable(Palette.textSecondary, on: ground.1, "textSecondary on \(ground.0)")
        }
        assertReadable(Palette.loved, on: Palette.surface, "loved on surface")
        assertReadable(Palette.fine, on: Palette.surface, "fine on surface")
        assertReadable(Palette.meh, on: Palette.surface, "meh on surface")
    }

    // MARK: Danger and warning

    /// "Delete account" sits on a `surface` row; it was the system red (3.4:1 in light mode).
    func testDangerText() {
        XCTAssertLessThan(ColorMath.contrastRatio(0xFF3B30, Palette.surface.light), aa)
        assertReadable(Palette.danger, on: Palette.surface, "danger on surface")
        assertReadable(Palette.danger, on: Palette.background, "danger on background")
    }

    /// "Photos didn't upload" sits on `secondarySystemBackground`; it was the system orange
    /// (2.0:1 in light mode).
    func testWarningText() {
        XCTAssertLessThan(ColorMath.contrastRatio(0xFF9500, Palette.systemSecondaryBackground.light), aa)
        assertReadable(Palette.warning, on: Palette.systemSecondaryBackground, "warning on its card")
        assertReadable(Palette.warning, on: Palette.surface, "warning on surface")
    }

    // MARK: Map pins

    /// The callout's best score is drawn in the pin color on a `surface` card.
    func testPinColorsAsScoreText() {
        assertReadable(Palette.pinLoved, on: Palette.surface, "pinLoved on surface")
        assertReadable(Palette.pinFine, on: Palette.surface, "pinFine on surface")
        assertReadable(Palette.pinMeh, on: Palette.surface, "pinMeh on surface")
    }

    /// The category glyph on the callout's filled pin circle.
    func testGlyphOnPins() {
        assertReadable(Palette.onPin, on: Palette.pinLoved, "onPin on pinLoved")
        assertReadable(Palette.onPin, on: Palette.pinFine, "onPin on pinFine")
        assertReadable(Palette.onPin, on: Palette.pinMeh, "onPin on pinMeh")
    }

    /// Dark mode already passed, so its values are the ones the app used before, except the
    /// accent: the facelift's pastel pink, the gradient's first stop (was F2A8B4).
    func testDarkValuesUnchanged() {
        XCTAssertEqual(Palette.accent.dark, FaceliftPalette.pastel[0].hex)
        XCTAssertEqual(Palette.accent.dark, 0xF9A8C9)
        XCTAssertEqual(Palette.danger.dark, 0xFF453A)    // system red, dark
        XCTAssertEqual(Palette.warning.dark, 0xFF9F0A)   // system orange, dark
        XCTAssertEqual(Palette.pinLoved.dark, 0xFF453A)
        XCTAssertEqual(Palette.pinFine.dark, 0xFF9F0A)
        XCTAssertEqual(Palette.pinMeh.dark, 0x8E8E93)    // system gray
    }

    /// The three pins stay three different colors in each mode.
    func testPinsAreDistinct() {
        for mode in [\ColorPair.light, \ColorPair.dark] {
            let pins = [Palette.pinLoved, Palette.pinFine, Palette.pinMeh].map { $0[keyPath: mode] }
            XCTAssertEqual(Set(pins).count, 3)
        }
    }
}
