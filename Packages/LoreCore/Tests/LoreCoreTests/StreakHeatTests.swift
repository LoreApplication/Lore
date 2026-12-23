import XCTest
@testable import LoreCore

/// The streak heating up: which weeks get which tier, that each tier is hotter than the last, and
/// that every tier reads on every ground it's drawn on, in light mode, dark mode and on the pastel
/// profile banner.
final class StreakHeatTests: XCTestCase {

    private typealias Tier = StreakHeatTier
    private let grounds = [("page", FaceliftPalette.background), ("card", FaceliftPalette.card),
                           ("fill", FaceliftPalette.fill)]
    /// The tiers a streak can show in (2 weeks and up).
    private let hotTiers = StreakHeatTier.allCases.filter { $0 > .cold }

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double { ColorMath.contrastRatio(a, b) }
    private func blend(_ top: UInt32, _ bottom: UInt32, _ alpha: Double) -> UInt32 {
        OnboardingBackdropSpec.blend(top, over: bottom, alpha: alpha)
    }

    // MARK: Tiers

    func testTheTierForEachWeekCount() {
        let expected: [(Int, Tier)] = [
            (0, .cold), (1, .cold), (2, .warm), (3, .warm), (4, .glowing), (7, .glowing), (8, .hot), (11, .hot),
            (12, .blazing), (25, .blazing), (26, .whiteHot), (27, .whiteHot), (52, .whiteHot), (520, .whiteHot),
        ]
        for (weeks, tier) in expected { XCTAssertEqual(Tier(weeks: weeks), tier, "\(weeks) weeks") }
    }

    func testNonsenseCountsDontCrash() {
        XCTAssertEqual(Tier(weeks: -1), .cold)
        XCTAssertEqual(Tier(weeks: .min), .cold)
        XCTAssertEqual(Tier(weeks: .max), .whiteHot)
    }

    func testALongerStreakIsNeverCooler() {
        var last = Tier(weeks: 0)
        for weeks in 1...200 {
            let tier = Tier(weeks: weeks)
            XCTAssertGreaterThanOrEqual(tier, last, "\(weeks) weeks")
            XCTAssertLessThanOrEqual(tier.rawValue - last.rawValue, 1, "a tier is skipped at \(weeks) weeks")
            last = tier
        }
        XCTAssertEqual(last, .whiteHot)
    }

    func testEachTierStartsAtItsFirstWeek() {
        XCTAssertEqual(Tier.allCases.map(\.firstWeek), [0, 2, 4, 8, 12, 26])
        for tier in hotTiers {
            XCTAssertEqual(Tier(weeks: tier.firstWeek), tier)
            XCTAssertEqual(Tier(weeks: tier.firstWeek - 1).rawValue, tier.rawValue - 1)
        }
    }

    /// Heat starts exactly where the app starts calling it a streak.
    func testHeatStartsWhereAStreakDoes() {
        for weeks in 0...30 {
            XCTAssertEqual(Tier(weeks: weeks) > .cold, RankFunCopy.streak(weeks: weeks) != nil, "\(weeks) weeks")
            XCTAssertEqual(StreakHeatBanner.showsChip(weeks: weeks), weeks >= 2, "\(weeks) weeks")
        }
    }

    // MARK: Heating up

    func testHeatAndGlowRiseWithEachTier() {
        XCTAssertEqual(Tier.cold.heat, 0)
        XCTAssertEqual(Tier.whiteHot.heat, 1)
        for (a, b) in zip(Tier.allCases, Tier.allCases.dropFirst()) {
            XCTAssertLessThan(a.heat, b.heat)
            XCTAssertLessThan(a.style.glowRadius, b.style.glowRadius, "\(b)")
            XCTAssertLessThan(a.style.glow.darkOpacity, b.style.glow.darkOpacity, "\(b)")
            XCTAssertLessThan(a.style.glow.lightOpacity, b.style.glow.lightOpacity, "\(b)")
        }
        XCTAssertEqual(Tier.cold.style.glow.darkOpacity, 0, "no glow without a streak")
        for tier in hotTiers {
            XCTAssertLessThan(tier.style.glow.lightOpacity, tier.style.glow.darkOpacity, "\(tier): quieter on white")
            XCTAssertLessThanOrEqual(tier.style.glow.darkOpacity, 1)
        }
    }

    func testTheFlameFillsInOnceThereIsAStreak() {
        XCTAssertEqual(Tier.cold.symbol, "flame")
        for tier in hotTiers { XCTAssertEqual(tier.symbol, "flame.fill") }
    }

    /// Gold, orange, coral, magenta: the hue only ever turns one way round the wheel.
    func testTheHueRunsFromGoldToMagenta() {
        /// Hue in degrees with magenta and violet below zero, so gold to magenta only goes down.
        func turned(_ hex: UInt32) -> Double {
            let h = ColorMath.hue(hex)
            return h > 180 ? h - 360 : h
        }
        let light = hotTiers.map { turned($0.style.ink.light) }
        XCTAssertEqual(light, light.sorted(by: >), "light: \(light)")
        let dark = hotTiers.filter { $0 != .whiteHot }.map { turned($0.style.ink.dark) }
        XCTAssertEqual(dark, dark.sorted(by: >), "dark: \(dark)")
    }

    func testWhiteHotIsTheBrightestInTheDark() {
        let top = ColorMath.relativeLuminance(Tier.whiteHot.style.ink.dark)
        XCTAssertGreaterThan(top, 0.85)
        for tier in Tier.allCases where tier != .whiteHot {
            XCTAssertLessThan(ColorMath.relativeLuminance(tier.style.ink.dark), top, "\(tier)")
        }
    }

    /// Moving up a tier is something you can see.
    func testNeighborsLookDifferent() {
        for (a, b) in zip(Tier.allCases, Tier.allCases.dropFirst()) {
            XCTAssertGreaterThan(ColorMath.deltaE(a.style.ink.light, b.style.ink.light), 20, "\(a) to \(b), light")
            XCTAssertGreaterThan(ColorMath.deltaE(a.style.ink.dark, b.style.ink.dark), 20, "\(a) to \(b), dark")
        }
    }

    // MARK: Contrast (WCAG 2)

    func testTheWordsReadOnEveryGround() {
        for tier in Tier.allCases {
            for (name, ground) in grounds {
                let ink = tier.style.ink
                XCTAssertGreaterThanOrEqual(ratio(ink.light, ground.light), 4.5, "\(tier) on \(name), light")
                XCTAssertGreaterThanOrEqual(ratio(ink.dark, ground.dark), 4.5, "\(tier) on \(name), dark")
            }
        }
    }

    /// The reveal's pill: the words on the tier's own tint, over whatever is under it.
    func testTheWordsReadOnTheirWash() {
        for tier in Tier.allCases {
            let style = tier.style
            for (name, ground) in grounds {
                let light = blend(style.wash.light, ground.light, style.wash.lightOpacity)
                let dark = blend(style.wash.dark, ground.dark, style.wash.darkOpacity)
                XCTAssertGreaterThanOrEqual(ratio(style.ink.light, light), 4.5, "\(tier) wash on \(name), light")
                XCTAssertGreaterThanOrEqual(ratio(style.ink.dark, dark), 4.5, "\(tier) wash on \(name), dark")
            }
        }
    }

    /// Both ends of the flame show as a graphic (3:1) on every ground.
    func testTheFlameShowsOnEveryGround() {
        for tier in Tier.allCases {
            for stop in [tier.style.flameTop, tier.style.flameBottom] {
                for (name, ground) in grounds {
                    XCTAssertGreaterThanOrEqual(ratio(stop.light, ground.light), 3, "\(tier) on \(name), light")
                    XCTAssertGreaterThanOrEqual(ratio(stop.dark, ground.dark), 3, "\(tier) on \(name), dark")
                }
            }
        }
    }

    /// On the banner the number is set in the flame's gradient, so both ends are text there.
    func testTheBannerChipReads() {
        for tier in hotTiers {
            for stop in [tier.style.flameTop.dark, tier.style.flameBottom.dark] {
                XCTAssertGreaterThanOrEqual(ratio(stop, StreakHeatBanner.chip), 4.5, "\(tier)")
            }
        }
        XCTAssertGreaterThanOrEqual(ratio(StreakHeatBanner.chipLabel, StreakHeatBanner.chip), 4.5)
        // And the chip stands out from every part of the pastel.
        for ground in ProfileBannerSpec.groundStops {
            XCTAssertGreaterThanOrEqual(ratio(StreakHeatBanner.chip, ground), 3, String(format: "%06X", ground))
        }
    }
}
