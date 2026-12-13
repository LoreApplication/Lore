import SwiftUI
import UIKit
import LoreCore

/// Warm paper and ink, one rose accent, three score colors.
/// Light and dark each resolve at render time.
enum Theme {
    // Page ground and the cards that sit on it.
    static let background = adaptive(0xF3EEE6, 0x12100E)
    static let surface = adaptive(0xFBF8F4, 0x1C1916)

    // Type.
    static let text = adaptive(0x1A1614, 0xF3EEE6)
    static let textSecondary = adaptive(0x6F675F, 0xA69C92)

    // Hairlines.
    static let border = adaptive(0xE3DBD1, 0x322C28)
    /// Text-field outline. Darker than `border` so a field's edge passes 3:1 (WCAG 1.4.11)
    /// against both `surface` and `background`.
    static let fieldBorder = adaptive(0x8F8882, 0x6A645F)

    // The add button, links, and other actions. One hue.
    // Assets.xcassets/AccentColor holds the same two values: it is the app's default tint, so
    // system controls (bordered buttons, menu pickers) that no `.tint` reaches aren't iOS blue.
    static let accent = adaptive(0xC23B56, 0xF2A8B4)
    static let onAccent = adaptive(0xFFF8F6, 0x1A1614)
    // Light value keeps `accent` text on it at 4.5:1 (WCAG AA for small text).
    static let accentWash = adaptive(0xFBEEF1, 0x3C242A)

    // Destructive text (the Discard button). The light value is 5.7:1 on `background` (iOS's
    // systemRed was 3.1:1 there); the dark value is 6.8:1 on dark `background`.
    static let destructive = adaptive(0xB3261E, 0xFF6B61)

    // Loved / Fine / Meh. Not used for buttons or links.
    static let loved = adaptive(0x1F6B45, 0x8FCBAA)
    static let fine = adaptive(0x6E5220, 0xE2C48A)
    static let meh = adaptive(0x6E5A54, 0xCDB5AC)

    /// Dimmer over a photo. Stays dark in both modes because the photo does not flip.
    static let scrim = Color.black.opacity(0.45)
    static let onScrim = Color.white

    // Dynamic Type. Five sizes: 34, 28, 20, 17, 12 at the default content size.
    static let display = Font.system(.largeTitle, design: .serif, weight: .semibold)
    static let title = Font.system(.title3, design: .serif, weight: .semibold)
    static let body = Font.system(.body)
    static let caption = Font.system(.caption, weight: .medium)
    static let score = Font.system(.title, design: .serif, weight: .semibold)

    /// `body` for a text field, sized for `size` (the view's `dynamicTypeSize`). A TextField is
    /// drawn by UIKit, which sizes `.body` from the window's text size rather than SwiftUI's
    /// `dynamicTypeSize`, so its text and placeholder could stay at the standard size while the
    /// screen around them grew. A UIFont built for the environment's size always matches.
    static func fieldBody(at size: DynamicTypeSize) -> Font {
        Font(UIFont.preferredFont(forTextStyle: .body,
                                  compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                        contentSizeCategory(size))))
    }

    /// UIKit's name for a Dynamic Type size.
    static func contentSizeCategory(_ size: DynamicTypeSize) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }

    // The simplified Profile and feed card (round 3). Serif only for names and night titles;
    // the sans in a few sizes. All Dynamic Type styles.
    /// A profile's name: serif, 28 at the default size.
    static let nameSerif = Font.system(.title, design: .serif, weight: .semibold)
    /// "Your people", "Your nights": sans, 22 at the default size.
    static let heading = Font.system(.title2, weight: .semibold)
    /// Grey meta lines, "Best first ▾" and counts: 15 at the default size.
    static let meta = Font.system(.subheadline)
    /// A score at the end of a row or on a feed card: sans semibold, 20.
    static let rowScore = Font.system(.title3, weight: .semibold)
    /// The feed card's heart and comment counts: 20, regular.
    static let title3Sans = Font.system(.title3)

    /// The one left edge on the simplified screens.
    static let pageEdge: CGFloat = 24
    static let spaceXXL: CGFloat = 32
    /// Row thumbnails.
    static let radiusThumb: CGFloat = 10

    static let spaceXS: CGFloat = 4
    static let spaceSM: CGFloat = 8
    static let spaceMD: CGFloat = 12
    static let spaceLG: CGFloat = 16
    static let spaceXL: CGFloat = 24

    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 16
}

extension Theme {
    /// A badge tier's medal inks: the light and dark ends of the disc's shading, the mid tone
    /// between them, and the symbol's ink. Pastels from `BadgeTier.metal(darkMode:)` in
    /// LoreCore, a little deeper in dark mode. Only for the medal: the tile's words use
    /// `text` and `textSecondary`.
    static func metal(_ tier: BadgeTier) -> (light: Color, mid: Color, dark: Color, ink: Color) {
        let l = tier.metal(darkMode: false), d = tier.metal(darkMode: true)
        return (adaptive(l.light, d.light), adaptive(l.mid, d.mid),
                adaptive(l.dark, d.dark), adaptive(l.ink, d.ink))
    }
}

private func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
        UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
    })
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}

/// Fixed inks for the exported share card. The card has its own light and dark
/// themes and does not follow the adaptive app palette.
extension Color {
    init(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgb)
        let r = Double((rgb & 0xFF0000) >> 16) / 255.0
        let g = Double((rgb & 0x00FF00) >> 8) / 255.0
        let b = Double(rgb & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
