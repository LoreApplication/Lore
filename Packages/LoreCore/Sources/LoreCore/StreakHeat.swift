import Foundation

// How hot a weekly streak looks. The longer the run of weeks with a night out, the warmer its
// flame: grey, gold, orange, coral, magenta, white-hot. Only color and a soft glow change. There
// is no copy for it, no countdown and nothing when it resets (docs/emotion-guardrails.md, Streak):
// a shorter streak is simply drawn in its own tier. Foundation only, so the tiers and the contrast
// of every pairing are unit-tested (`StreakHeatTests`).

/// The six tiers, coldest first.
public enum StreakHeatTier: Int, CaseIterable, Comparable, Sendable {
    case cold, warm, glowing, hot, blazing, whiteHot

    /// The first week count that gets this tier: 0, 2, 4, 8, 12, 26. One week is never a streak
    /// (`RankFunCopy.streak`), so 0 and 1 are both cold.
    public var firstWeek: Int {
        switch self {
        case .cold: return 0
        case .warm: return 2
        case .glowing: return 4
        case .hot: return 8
        case .blazing: return 12
        case .whiteHot: return 26
        }
    }

    /// The tier for `weeks` in a row. Anything under 2 (a negative count too) is cold.
    public init(weeks: Int) {
        self = Self.allCases.last { weeks >= $0.firstWeek } ?? .cold
    }

    /// 0 (cold) to 1 (white-hot).
    public var heat: Double { Double(rawValue) / Double(Self.allCases.count - 1) }

    /// The flame symbol: an outline while cold, filled once there's a streak.
    public var symbol: String { self == .cold ? "flame" : "flame.fill" }

    public var style: StreakHeatStyle { StreakHeatStyle.style(for: self) }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// A tier's colors. Light values are deep, for a white page and its warm cards; dark values are
/// bright, for the dark page and for the ink chip on the pastel banner (the banner is the same in
/// both modes, so its chip is too).
public struct StreakHeatStyle: Equatable, Sendable {
    /// The number and words: 4.5:1 on the page, a card, a fill, and the tier's own wash on each.
    public let ink: ColorPair
    /// The flame's gradient, top then bottom: 3:1 on the same grounds in light mode, 4.5:1 in dark
    /// (the banner sets the number in it).
    public let flameTop: ColorPair
    public let flameBottom: ColorPair
    /// The glow behind the flame. Clear while cold, stronger with each tier, quieter on white.
    public let glow: TranslucentPair
    /// The glow's blur radius, in points.
    public let glowRadius: Double
    /// The tint behind a streak pill, laid over the page or a card.
    public let wash: TranslucentPair

    private init(ink: ColorPair, top: ColorPair, bottom: ColorPair, glow: Double, radius: Double) {
        self.ink = ink
        flameTop = top
        flameBottom = bottom
        self.glow = TranslucentPair(light: bottom.light, lightOpacity: glow / 2,
                                    dark: bottom.dark, darkOpacity: glow)
        glowRadius = radius
        // No tint while cold: there's nothing to warm up yet.
        wash = TranslucentPair(light: ink.light, lightOpacity: glow > 0 ? 0.10 : 0,
                               dark: bottom.dark, darkOpacity: glow > 0 ? 0.16 : 0)
    }

    static func style(for tier: StreakHeatTier) -> StreakHeatStyle {
        switch tier {
        case .cold:
            let quiet = FaceliftPalette.textSecondary
            return StreakHeatStyle(ink: quiet, top: quiet, bottom: quiet, glow: 0, radius: 0)
        case .warm:
            return StreakHeatStyle(ink: ColorPair(light: 0x855800, dark: 0xF2C14E),
                                   top: ColorPair(light: 0xB37600, dark: 0xF9D77E),
                                   bottom: ColorPair(light: 0x9A6200, dark: 0xF2B233), glow: 0.30, radius: 3)
        case .glowing:
            return StreakHeatStyle(ink: ColorPair(light: 0xA03E00, dark: 0xFF9F45),
                                   top: ColorPair(light: 0xC46C00, dark: 0xFFC35A),
                                   bottom: ColorPair(light: 0xB84A00, dark: 0xFF8A2B), glow: 0.40, radius: 4)
        case .hot:
            return StreakHeatStyle(ink: ColorPair(light: 0xB51830, dark: 0xFF7F6B),
                                   top: ColorPair(light: 0xD9541E, dark: 0xFFA25C),
                                   bottom: ColorPair(light: 0xC01F38, dark: 0xFF5C5C), glow: 0.50, radius: 5)
        case .blazing:
            return StreakHeatStyle(ink: ColorPair(light: 0xB0127A, dark: 0xFF78BC),
                                   top: ColorPair(light: 0xD42A4A, dark: 0xFF8A6B),
                                   bottom: ColorPair(light: 0xB0127A, dark: 0xFF5CB0), glow: 0.60, radius: 6)
        case .whiteHot:
            // White can't show on a white page, so light mode ends on a deep violet-magenta instead.
            return StreakHeatStyle(ink: ColorPair(light: 0x7C0A94, dark: 0xFFF1E0),
                                   top: ColorPair(light: 0xD42A6A, dark: 0xFFF6EA),
                                   bottom: ColorPair(light: 0x7C0A94, dark: 0xFF9AD2), glow: 0.75, radius: 8)
        }
    }
}

/// The streak on the pastel profile banner. Bright heat colors don't read on pink and peach, so
/// from 2 weeks on it sits on a small ink chip, as your photo does, in the tier's dark colors.
public enum StreakHeatBanner {
    /// The chip's ground.
    public static let chip: UInt32 = FaceliftPalette.ink
    /// "weeks in a row" on the chip.
    public static let chipLabel: UInt32 = 0xD9D2C8

    /// Whether `weeks` gets the chip. A cold count stays plain ink on the banner.
    public static func showsChip(weeks: Int) -> Bool { StreakHeatTier(weeks: weeks) > .cold }
}
