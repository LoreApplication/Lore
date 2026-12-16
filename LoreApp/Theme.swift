import SwiftUI
import UIKit
import LoreCore

/// A white page with light grey cards (light) or warm dark paper (dark), warm ink, one rose
/// accent, three score colors. Light and dark each resolve at render time.
/// `LightModePaletteTests` pins the light page, card and hairline values and checks contrast.
enum Theme {
    // The hex values live in LoreCore's `Palette`, where a unit test checks their contrast.

    // Page ground and the cards that sit on it: a white page with light grey cards in light.
    static let background = adaptive(Palette.background)
    static let surface = adaptive(Palette.surface)

    // Type.
    static let text = adaptive(Palette.text)
    static let textSecondary = adaptive(Palette.textSecondary)

    // Hairlines.
    static let border = adaptive(Palette.border)
    /// Text-field outline. Darker than `border` so a field's edge passes 3:1 (WCAG 1.4.11)
    /// against both `surface` and `background`.
    static let fieldBorder = adaptive(Palette.fieldBorder)

    // The add button, links, and other actions. One hue.
    // Assets.xcassets/AccentColor holds the same two values: it is the app's default tint, so
    // system controls (bordered buttons, menu pickers) that no `.tint` reaches aren't iOS blue.
    static let accent = adaptive(Palette.accent)
    static let onAccent = adaptive(Palette.onAccent)
    // Light value keeps `accent` text on it at 4.5:1 (WCAG AA for small text).
    static let accentWash = adaptive(Palette.accentWash)

    // Destructive text (the Discard button): 6.5:1 on the light page (`Palette.destructive`).
    static let destructive = adaptive(Palette.destructive)

    // Loved / Fine / Meh. Not used for buttons or links.
    static let loved = adaptive(Palette.loved)
    static let fine = adaptive(Palette.fine)
    static let meh = adaptive(Palette.meh)

    /// Destructive text, e.g. "Delete account". Use instead of `.red`, which is 3.1:1 in light mode.
    static let danger = adaptive(Palette.danger)
    /// Warning text, e.g. a failed upload. Use instead of `.orange`, which is 2.0:1 in light mode.
    static let warning = adaptive(Palette.warning)

    // Places map pins by score band, and the glyph drawn on a filled pin.
    static let pinLoved = adaptive(Palette.pinLoved)
    static let pinFine = adaptive(Palette.pinFine)
    static let pinMeh = adaptive(Palette.pinMeh)
    static let onPin = adaptive(Palette.onPin)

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

    /// A fixed design size that follows Dynamic Type: exactly `size` at the standard text size
    /// (Large), and grown at larger sizes by the curve of `style`, the text style nearest `size`
    /// unless given. For screens drawn at hand-picked sizes (12.5, 14.5, ...) that the five
    /// Theme fonts don't match: they keep their look at standard size and still scale.
    static func scaledSize(_ size: CGFloat, relativeTo style: UIFont.TextStyle? = nil,
                           at typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory(typeSize))
        // `scaledValue(for:)` rounds to the screen's pixel grid (12.5 came back 12.67 at Large),
        // so take the curve's ratio from a large round value and apply it to `size` exactly.
        let reference: CGFloat = 1000
        let ratio = UIFontMetrics(forTextStyle: style ?? textStyle(nearest: size))
            .scaledValue(for: reference, compatibleWith: traits) / reference
        return size * ratio
    }

    /// The iOS text style whose standard size is closest to `size`, so a hand-picked size
    /// scales like the text around it (11 caption2, 12 caption1, 13 footnote, 15 subheadline,
    /// 16 callout, 17 body, 20 title3, 22 title2, 28 title1, 34 largeTitle).
    static func textStyle(nearest size: CGFloat) -> UIFont.TextStyle {
        let styles: [(CGFloat, UIFont.TextStyle)] = [
            (11, .caption2), (12, .caption1), (13, .footnote), (15, .subheadline), (16, .callout),
            (17, .body), (20, .title3), (22, .title2), (28, .title1), (34, .largeTitle),
        ]
        // On a tie the smaller style wins (12.5 scales like caption1, not footnote).
        return styles.min { abs($0.0 - size) < abs($1.0 - size) }!.1
    }

    /// Smallest tap target, in points (Apple HIG; WCAG 2.5.5).
    static let minTarget: CGFloat = 44

    /// How far a `minTarget` tap area reaches above and below a control drawn `drawnHeight`
    /// tall, when negative padding keeps the row at the drawn height. Zero once the drawn
    /// control is 44 pt or taller.
    static func targetOverflow(drawnHeight: CGFloat) -> CGFloat {
        max(0, (minTarget - drawnHeight) / 2)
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

private func adaptive(_ pair: ColorPair) -> Color {
    adaptive(pair.light, pair.dark)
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

/// `.font(.system(size:weight:design:))` that grows with Dynamic Type. Same font as the fixed
/// size at the standard text size; see `Theme.scaledSize`.
private struct ScaledSystemFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let style: UIFont.TextStyle?
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.font(.system(size: Theme.scaledSize(size, relativeTo: style, at: typeSize),
                             weight: weight, design: design))
    }
}

extension View {
    /// A system font of `size` points at the standard text size that scales with Dynamic Type.
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo style: UIFont.TextStyle? = nil) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, design: design, style: style))
    }
}
