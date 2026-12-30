import SwiftUI
import UIKit
import LoreCore

/// The facelift's design tokens, from the Dec 19 mockups (People web, the navs, core memory):
/// warm dark paper or a white page, one pastel gradient as the only accent, Gelasio italic for
/// titles, DM Mono for small labels and the system sans for body.
///
/// Groundwork only: no screen uses these yet, so nothing on screen changes. Everything sits under
/// `Facelift` so it never collides with `Theme`, which the current screens keep using. The hex
/// values live in LoreCore's `FaceliftPalette`, where `FaceliftTests` checks their contrast.
enum Facelift {

    // MARK: - Colors

    enum Colors {
        // Grounds: the page, a card on it, and a fill inside a card (chips, round buttons).
        static let background = faceliftAdaptive(FaceliftPalette.background)
        static let card = faceliftAdaptive(FaceliftPalette.card)
        static let fill = faceliftAdaptive(FaceliftPalette.fill)
        /// Hairlines between rows.
        static let line = faceliftAdaptive(FaceliftPalette.line)

        // Text levels.
        static let text = faceliftAdaptive(FaceliftPalette.text)
        static let textSecondary = faceliftAdaptive(FaceliftPalette.textSecondary)
        /// Ink on the pastel gradient, the same in both modes.
        static let ink = Color(uiColor: UIColor(faceliftHex: FaceliftPalette.ink))

        // Translucent chrome.
        /// A card's 1 pt edge.
        static let glassLine = faceliftAdaptive(FaceliftPalette.glassLine)
        /// A toast or floating sheet, over a blur.
        static let glass = faceliftAdaptive(FaceliftPalette.glass)
        /// A bar over a scrolled page, over a blur.
        static let chrome = faceliftAdaptive(FaceliftPalette.chrome)

        /// The ring around a face, in the page color, so overlapping faces stay apart.
        static let faceRing = background
        /// The initial on a matte face.
        static let faceInk = Color(uiColor: UIColor(faceliftHex: FaceliftPalette.faceInk))
        /// The glowing period's glow.
        static let markGlow = faceliftAdaptive(FaceliftPalette.markGlow)

        /// A person's matte tone, picked from their id (else their name) by `FaceTone`.
        static func faceTone(id: String?, name: String) -> Color {
            Color(uiColor: UIColor(faceliftHex: FaceTone.tone(id: id, name: name)))
        }
    }

    // MARK: - Gradients

    enum Gradients {
        /// CSS `linear-gradient(120deg, ...)` as SwiftUI points: left and a little up, to right
        /// and a little down.
        static let start = UnitPoint(x: 0.067, y: 0.25)
        static let end = UnitPoint(x: 0.933, y: 0.75)

        /// The one accent (`--g`): pink, peach, lilac. Fills pills and the log button, under `ink`.
        static let pastel = LinearGradient(stops: faceliftStops(FaceliftPalette.pastel),
                                           startPoint: start, endPoint: end)

        /// The glowing period (`--gd`): the pastel in dark mode, deeper stops in light mode so a
        /// 4 to 6 pt dot still shows on white.
        static let mark = LinearGradient(
            stops: zip(FaceliftPalette.markLight, FaceliftPalette.markDark).map { light, dark in
                Gradient.Stop(color: faceliftAdaptive(ColorPair(light: light.hex, dark: dark.hex)),
                              location: CGFloat(dark.location))
            },
            startPoint: start, endPoint: end)

        /// Gradient text (`.gt`): the pastel in dark mode, deeper stops on a light page.
        static let text = LinearGradient(
            stops: zip(FaceliftPalette.gradientTextLight, FaceliftPalette.pastel).map { light, dark in
                Gradient.Stop(color: faceliftAdaptive(ColorPair(light: light.hex, dark: dark.hex)),
                              location: CGFloat(dark.location))
            },
            startPoint: start, endPoint: end)
    }

    // MARK: - Spacing and radii

    /// Spacing, in points. The mockups' gaps are 4 to 32; cards sit `pageEdge` from the screen's
    /// edge and big titles `titleEdge`.
    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
        static let pageEdge: CGFloat = 16
        static let titleEdge: CGFloat = 22
    }

    /// Corner radii, in points. Cards are rounder than today's (26 to 34).
    enum Radius {
        /// Chips and small tags (24 pt tall).
        static let chip: CGFloat = 12
        /// Toasts and small tiles.
        static let tile: CGFloat = 18
        /// Photo inside a card, 8 pt in from the card's edge.
        static let photo: CGFloat = 23
        /// Rows and list cards.
        static let card: CGFloat = 26
        /// Hero cards.
        static let cardLarge: CGFloat = 30
        /// Sheets and the big summary cards.
        static let sheet: CGFloat = 34
    }

    /// Smallest tap target (Apple HIG). The same 44 as `Theme.minTarget`.
    static let minTarget: CGFloat = 44
    /// A full-width primary button's height (Save, Done).
    static let primaryHeight: CGFloat = 56

    // MARK: - Motion

    /// The mockups' curves as SwiftUI animations. Every one has a Reduce Motion form: a plain
    /// crossfade (`Motion.resolved(_:reduceMotion:)`).
    enum Motion {
        /// `--spr` (cubic-bezier(.3, 1.3, .5, 1), 0.35 s): a small overshoot for a press, a face
        /// being picked, a tab.
        static let pop = Animation.spring(duration: 0.35, bounce: 0.3)
        /// `SPRING` (cubic-bezier(.3, 1.45, .5, 1), about 0.56 s): cards and rows that rise in.
        static let bouncy = Animation.spring(duration: 0.56, bounce: 0.4)
        /// The glowing period landing (cubic-bezier(.3, 1.7, .5, 1), 0.5 s).
        static let land = Animation.spring(duration: 0.5, bounce: 0.55)
        /// A face gliding to its place on the web (`.spring(duration: 0.95)` in the build notes).
        static let glide = Animation.spring(duration: 0.95)
        /// Faces that glide in one after another start this far apart, in seconds.
        static let stagger: Double = 0.15
        /// A pushed screen (cubic-bezier(.2, .9, .25, 1), 0.42 s). No overshoot.
        static let push = Animation.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.42)
        /// Things easing to rest (`OUT`, cubic-bezier(.2, .8, .2, 1), 0.52 s).
        static let settle = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.52)
        /// Something small showing, going or changing where it is: a toast, a dialog, a row put away,
        /// a photo coming in. A fade already, so Reduce Motion keeps it.
        static let quick = Animation.easeOut(duration: 0.25)
        /// The glowing period's breathing (3.2 s each way).
        static let breathe = Animation.easeInOut(duration: 3.2).repeatForever(autoreverses: true)
        /// What every motion becomes with Reduce Motion on.
        static let crossfade = Animation.easeInOut(duration: 0.25)

        /// `animation`, or the crossfade when Reduce Motion is on.
        static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? crossfade : animation
        }
    }
}

// MARK: - Grain

extension Facelift {
    /// The fine grain over the gradient and the faces: a tiled dot pattern from `FaceliftGrain`,
    /// made once.
    static let grainImage: Image = {
        let side = FaceliftGrain.side
        // Black dots: premultiplied RGBA, so each pixel is (0, 0, 0, alpha).
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for (i, a) in FaceliftGrain.alphas(side: side).enumerated() { bytes[i * 4 + 3] = a }
        let cg: CGImage? = bytes.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let cg else { return Image(systemName: "circle").resizable() }
        // Scale 2: one grain dot per 2 screen pixels, as fine as the mockup's.
        return Image(decorative: cg, scale: 2)
    }()
}

/// The grain laid over a shape: an overlay blend, so it darkens and lightens the fill under it
/// without changing its hue.
private struct FaceliftGrainOverlay: ViewModifier {
    let opacity: Double

    func body(content: Content) -> some View {
        content.overlay {
            Rectangle()
                .fill(ImagePaint(image: Facelift.grainImage))
                .blendMode(.overlay)
                .opacity(opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// The facelift grain over this view, clipped by whatever clips the view (a capsule, a
    /// circle). 0.7 is the mockups' strength on the gradient.
    func faceliftGrain(opacity: Double = 0.7) -> some View {
        modifier(FaceliftGrainOverlay(opacity: opacity))
    }
}

// MARK: - Type

extension Facelift {
    /// The bundled fonts, by PostScript name (LoreApp/Facelift/Fonts, listed in Info.plist's
    /// UIAppFonts). Each helper scales with Dynamic Type (`relativeTo`), and falls back to the
    /// system serif or monospaced if a font isn't in the bundle.
    enum FontName {
        static let serifItalic = "Gelasio-Italic"
        static let serifSemiBoldItalic = "Gelasio-SemiBoldItalic"
        static let mono = "DMMono-Regular"
        static let monoMedium = "DMMono-Medium"
        /// Gelasio SemiBold, upright: card titles and numbers (`.serif` in the mockups).
        static let serifSemiBold = "Gelasio-SemiBold"
        /// Syne ExtraBold: the night page's big title (`.wide` in the mockups).
        static let wide = "Syne-ExtraBold"
        /// Playfair Display Bold Italic: your name on the profile header (the mockups' "glam"
        /// name font).
        static let nameItalic = "PlayfairDisplay-BoldItalic"

        static let all = [serifItalic, serifSemiBoldItalic, mono, monoMedium, serifSemiBold, wide, nameItalic]

        /// Whether `name` is registered with the app.
        static func isAvailable(_ name: String) -> Bool { UIFont(name: name, size: 12) != nil }
    }

    enum Fonts {
        /// Gelasio italic, regular or semibold, at `size` points at the standard text size.
        static func serif(_ size: CGFloat, relativeTo style: Font.TextStyle,
                          semibold: Bool = true) -> Font {
            let name = semibold ? FontName.serifSemiBoldItalic : FontName.serifItalic
            guard FontName.isAvailable(name) else {
                return Font.system(style, design: .serif, weight: semibold ? .semibold : .regular).italic()
            }
            return Font.custom(name, size: size, relativeTo: style)
        }

        /// DM Mono, regular or medium, for small labels ("12 nights", "the details").
        static func mono(_ size: CGFloat, relativeTo style: Font.TextStyle,
                         medium: Bool = false) -> Font {
            let name = medium ? FontName.monoMedium : FontName.mono
            guard FontName.isAvailable(name) else {
                return Font.system(style, design: .monospaced, weight: medium ? .medium : .regular)
            }
            return Font.custom(name, size: size, relativeTo: style)
        }

        /// Gelasio SemiBold upright, for card titles and numbers ("WV Holiday Bar Crawl", "9.8"),
        /// or the system serif if the font isn't in the bundle.
        static func card(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
            guard FontName.isAvailable(FontName.serifSemiBold) else {
                return Font.system(style, design: .serif, weight: .semibold)
            }
            return Font.custom(FontName.serifSemiBold, size: size, relativeTo: style)
        }

        /// Syne ExtraBold, the night page's big title, or the system's heavy sans if the font
        /// isn't in the bundle.
        static func wide(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
            guard FontName.isAvailable(FontName.wide) else {
                return Font.system(style, weight: .heavy)
            }
            return Font.custom(FontName.wide, size: size, relativeTo: style)
        }

        /// Playfair Display Bold Italic, a profile's name, or the system serif bold italic if the
        /// font isn't in the bundle.
        static func name(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
            guard FontName.isAvailable(FontName.nameItalic) else {
                return Font.system(style, design: .serif, weight: .bold).italic()
            }
            return Font.custom(FontName.nameItalic, size: size, relativeTo: style)
        }

        // Titles: Gelasio semibold italic.
        /// A big screen title ("The lore."): 34 at the standard size.
        static let display = serif(34, relativeTo: .largeTitle)
        /// A page or night title: 28.
        static let title = serif(28, relativeTo: .title)
        /// A section title or a stat: 20.
        static let section = serif(20, relativeTo: .title3)

        // Small labels: DM Mono.
        /// Labels, meta lines and counts: 12.
        static let label = mono(12, relativeTo: .caption)
        /// The same, medium, for a label that leads.
        static let labelStrong = mono(12, relativeTo: .caption, medium: true)
        /// The smallest labels, under faces: 11.
        static let labelSmall = mono(11, relativeTo: .caption2)

        // Body: the system sans (Inter in the mockups).
        static let body = Font.system(.body)
        static let bodyStrong = Font.system(.body, weight: .semibold)
        /// Secondary lines and names under faces: 15.
        static let meta = Font.system(.subheadline)

        /// Your name in the name font you picked (`NameFontChoice`, Make it yours), at `size`
        /// points for Glam and scaled by the choice's `sizeScale`. A bundled face that isn't in
        /// the bundle falls back to the system serif, as `name` does.
        static func name(_ choice: NameFontChoice, size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
            let scaled = size * CGFloat(choice.sizeScale)
            // The system faces grow with the text size the way `Font.custom(relativeTo:)` does.
            let grown = UIFontMetrics(forTextStyle: WhoFont.uiStyle(style)).scaledValue(for: scaled)
            switch choice.face {
            case .bundled(let fontName):
                guard FontName.isAvailable(fontName) else {
                    let fallback = Font.system(style, design: .serif, weight: .bold)
                    return choice.isItalic ? fallback.italic() : fallback
                }
                return Font.custom(fontName, size: scaled, relativeTo: style)
            case .systemSans:
                return Font.system(size: grown, weight: .semibold)
            }
        }
    }
}

// MARK: - Helpers

private extension UIColor {
    convenience init(faceliftHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

func faceliftAdaptive(_ pair: ColorPair) -> Color {
    Color(uiColor: UIColor { traits in
        UIColor(faceliftHex: traits.userInterfaceStyle == .dark ? pair.dark : pair.light)
    })
}

func faceliftAdaptive(_ pair: TranslucentPair) -> Color {
    Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(faceliftHex: pair.dark, alpha: CGFloat(pair.darkOpacity))
            : UIColor(faceliftHex: pair.light, alpha: CGFloat(pair.lightOpacity))
    })
}

private func faceliftStops(_ stops: [GradientStop]) -> [Gradient.Stop] {
    stops.map { Gradient.Stop(color: Color(uiColor: UIColor(faceliftHex: $0.hex)), location: CGFloat($0.location)) }
}
