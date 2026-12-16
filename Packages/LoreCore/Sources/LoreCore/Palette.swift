import Foundation

/// One color as a light-mode and a dark-mode sRGB hex value (0xRRGGBB).
public struct ColorPair: Equatable, Sendable {
    public let light: UInt32
    public let dark: UInt32
    public init(light: UInt32, dark: UInt32) {
        self.light = light
        self.dark = dark
    }
}

/// The app's colors as hex values. `Theme` in the app turns each pair into an adaptive Color,
/// so these are the only place a value is written. They live here, Foundation only, so the
/// WCAG contrast of every text pairing is checked by a plain unit test (`ColorMath`).
public enum Palette {
    // Page ground and the cards that sit on it. Light is a white page with Apple-style light
    // grey cards (was cream F3EEE6 / FBF8F4); dark is unchanged.
    public static let background = ColorPair(light: 0xFFFFFF, dark: 0x12100E)
    public static let surface = ColorPair(light: 0xF5F5F7, dark: 0x1C1916)

    // Type.
    public static let text = ColorPair(light: 0x1A1614, dark: 0xF3EEE6)
    public static let textSecondary = ColorPair(light: 0x6F675F, dark: 0xA69C92)

    // Hairlines. Light is a neutral grey (was beige E3DBD1, tuned to the cream page) at about
    // the same strength: 1.26:1 on `surface`, 1.37:1 on `background`.
    public static let border = ColorPair(light: 0xDCDCE0, dark: 0x322C28)
    /// Text-field outline: passes 3:1 (WCAG 1.4.11) against `surface` and `background`.
    public static let fieldBorder = ColorPair(light: 0x8F8882, dark: 0x6A645F)

    /// The action hue. Light was 0xC23B56, which made caption text on the old cream page
    /// (F3EEE6) 4.49:1; 0xBE3753 is 4.71:1 there and looks the same. On the white page it is
    /// 5.4:1 on `background` and 5.0:1 on `surface`. Dark is unchanged.
    public static let accent = ColorPair(light: 0xBE3753, dark: 0xF2A8B4)
    /// Light is plain white to match the white page (was warm FFF8F6).
    public static let onAccent = ColorPair(light: 0xFFFFFF, dark: 0x1A1614)
    /// Light value keeps `accent` text on it at 4.5:1 (WCAG AA for small text).
    public static let accentWash = ColorPair(light: 0xFBEEF1, dark: 0x3C242A)

    /// Destructive text (the Discard button). The light value is 6.5:1 on `background` and
    /// 6.0:1 on `surface` (iOS's systemRed is under 4.5:1); the dark value is 6.8:1 on dark
    /// `background`.
    public static let destructive = ColorPair(light: 0xB3261E, dark: 0xFF6B61)

    // Loved / Fine / Meh score inks. Not used for buttons or links.
    public static let loved = ColorPair(light: 0x1F6B45, dark: 0x8FCBAA)
    public static let fine = ColorPair(light: 0x6E5220, dark: 0xE2C48A)
    public static let meh = ColorPair(light: 0x6E5A54, dark: 0xCDB5AC)

    /// Destructive text ("Delete account"). Dark is the system red; light is a deeper red,
    /// because the system red is 3.1:1 on `background`.
    public static let danger = ColorPair(light: 0xC0392F, dark: 0xFF453A)
    /// Warning text ("2 photos didn't upload"). Dark is the system orange; light is a deep
    /// orange, because the system orange is 2.0:1 on a light card.
    public static let warning = ColorPair(light: 0xAD4E00, dark: 0xFF9F0A)

    // Places map pins and the callout's score, by score band. Dark values are the system
    // red / orange / gray the map used before; light values are deep enough for 4.5:1 text.
    public static let pinLoved = ColorPair(light: 0xC0392F, dark: 0xFF453A)
    public static let pinFine = ColorPair(light: 0xAD4E00, dark: 0xFF9F0A)
    public static let pinMeh = ColorPair(light: 0x68686D, dark: 0x8E8E93)
    /// Glyph on a filled pin circle. White on the light pins; dark ink on the bright dark ones
    /// (white on the dark-mode orange is 2.1:1).
    public static let onPin = ColorPair(light: 0xFFFFFF, dark: 0x1A1614)

    /// iOS `secondarySystemBackground`, the ground of the photo upload status card. Here only
    /// so the warning text on it can be checked.
    public static let systemSecondaryBackground = ColorPair(light: 0xF2F2F7, dark: 0x1C1C1E)
}

// Contrast math: `ColorMath.contrastRatio` (BadgeDisplay.swift).
