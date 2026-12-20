import XCTest
@testable import LoreCore

/// What the Profile's badge section shows: which badges, in what order, and the words on each tile.
final class BadgeDisplayTests: XCTestCase {
    private func row(_ kind: BadgeKind, _ value: Int, _ tier: BadgeTier?, next: Int?) -> BadgeProgress {
        BadgeProgress(kind: kind, value: value, tier: tier, nextThreshold: next)
    }

    // MARK: Which badges, in what order

    func testNothingEarnedHidesTheSection() {
        XCTAssertTrue(BadgeShelf.earned([]).isEmpty)
        let none = BadgeKind.allCases.map { BadgeCatalog.progress(for: $0, value: 0) }
        XCTAssertTrue(BadgeShelf.earned(none).isEmpty, "no \"0 of 1\" tiles")
    }

    func testOnlyLaunchKindsWithATierAreShown() {
        let rows = [
            row(.loyal, 48, .diamond, next: nil),          // earned, but not a launch kind
            row(.trailblazer, 3, .bronze, next: 5),        // earned, but not a launch kind
            row(.critic, 4, nil, next: 10),                // launch kind, no tier yet
            row(.goodCompany, 1, .bronze, next: 4),
        ]
        XCTAssertEqual(BadgeShelf.earned(rows).map(\.kind), [.goodCompany])
    }

    func testOrderIsTierDescThenLaunchOrder() {
        let rows = [
            row(.storyteller, 3, .bronze, next: 10),
            row(.goodCompany, 10, .gold, next: 25),
            row(.regular, 5, .bronze, next: 15),
            row(.critic, 80, .gold, next: 150),
            row(.nightOwl, 150, .diamond, next: nil),
            row(.explorer, 8, .silver, next: 20),
        ]
        // Launch order is regular, critic, explorer, on a roll, night owl, big night, good company, storyteller.
        XCTAssertEqual(BadgeShelf.earned(rows).map(\.kind),
                       [.nightOwl, .critic, .goodCompany, .explorer, .regular, .storyteller])
    }

    func testAllEightLaunchKindsAtOneTierFollowLaunchOrder() {
        let rows = BadgeKind.allCases.reversed().map { row($0, 1, .bronze, next: 99) }
        XCTAssertEqual(BadgeShelf.earned(rows).map(\.kind), BadgeKind.launch)
    }

    func testDuplicateKindKeepsHigherTier() {
        let rows = [row(.regular, 5, .bronze, next: 15), row(.regular, 40, .gold, next: 100),
                    row(.regular, 15, .silver, next: 40)]
        let shown = BadgeShelf.earned(rows)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?.tier, .gold)
    }

    // MARK: Server rows

    func testServerRowMapping() {
        XCTAssertEqual(BadgeProgress(serverKind: "on_a_roll", value: 6, tier: 2, nextThreshold: 10),
                       row(.onARoll, 6, .silver, next: 10))
        // The server sends 0 below Bronze.
        XCTAssertNil(BadgeProgress(serverKind: "critic", value: 3, tier: 0, nextThreshold: 10)?.tier)
        XCTAssertNil(BadgeProgress(serverKind: "critic", value: 3, tier: nil, nextThreshold: 10)?.tier)
        XCTAssertNil(BadgeProgress(serverKind: "critic", value: 3, tier: 9, nextThreshold: 10)?.tier)
        // A kind this build doesn't know is dropped.
        XCTAssertNil(BadgeProgress(serverKind: "night_shift", value: 3, tier: 1, nextThreshold: 10))
    }

    // MARK: Words

    func testTierNamesAndNext() {
        XCTAssertEqual(BadgeTier.allCases.map(\.displayName), ["Bronze", "Silver", "Gold", "Platinum", "Diamond"])
        XCTAssertEqual(BadgeTier.bronze.next, .silver)
        XCTAssertEqual(BadgeTier.platinum.next, .diamond)
        XCTAssertNil(BadgeTier.diamond.next)
    }

    func testProgressCaption() {
        XCTAssertEqual(row(.critic, 138, .gold, next: 150).progressCaption, "12 to Platinum")
        XCTAssertEqual(row(.regular, 14, .bronze, next: 15).progressCaption, "1 to Silver")
        XCTAssertEqual(row(.goodCompany, 74, .platinum, next: 75).progressCaption, "1 to Diamond")
        XCTAssertEqual(row(.goodCompany, 80, .diamond, next: nil).progressCaption, "80", "Diamond shows its count")
        XCTAssertEqual(row(.goodCompany, 80, .diamond, next: 999).progressCaption, "80", "Diamond shows its count")
        XCTAssertNil(row(.goodCompany, 0, nil, next: 1).progressCaption, "not earned: no caption")
        XCTAssertNil(row(.goodCompany, 3, .silver, next: nil).progressCaption)
        XCTAssertNil(row(.goodCompany, 4, .silver, next: 4).progressCaption, "never \"0 to Gold\"")
    }

    func testCaptionMatchesCatalog() {
        // Every launch kind, at a value just past each threshold, agrees with the catalog.
        for kind in BadgeKind.launch {
            for threshold in BadgeCatalog.thresholds[kind] ?? [] {
                let p = BadgeCatalog.progress(for: kind, value: threshold)
                if p.tier == .diamond {
                    XCTAssertEqual(p.progressCaption, "\(threshold)", "\(kind): Diamond shows its count")
                } else {
                    let next = p.nextThreshold ?? 0
                    XCTAssertEqual(p.progressCaption, "\(next - threshold) to \(p.tier?.next?.displayName ?? "?")", "\(kind)")
                }
            }
        }
    }

    func testAccessibilityLabel() {
        XCTAssertEqual(row(.critic, 138, .gold, next: 150).accessibilityLabel, "Critic, Gold. 12 to Platinum.")
        XCTAssertEqual(row(.nightOwl, 150, .diamond, next: nil).accessibilityLabel, "Night owl, Diamond. 150.")
        XCTAssertEqual(row(.onARoll, 2, .bronze, next: 5).accessibilityLabel, "On a roll, Bronze. 3 to Silver.")
    }

    func testEveryKindHasANameAndADistinctSymbol() {
        let names = BadgeKind.allCases.map(\.displayName)
        let symbols = BadgeKind.allCases.map(\.symbol)
        XCTAssertFalse(names.contains(""))
        XCTAssertFalse(symbols.contains(""))
        XCTAssertEqual(Set(names).count, BadgeKind.allCases.count)
        XCTAssertEqual(Set(symbols).count, BadgeKind.allCases.count)
        XCTAssertEqual(BadgeKind.launch.map(\.symbol),
                       ["book.closed", "list.number", "map", "flame", "moon.stars", "sparkles", "person.3",
                        "photo.on.rectangle"])
    }

    func testLaunchIndex() {
        XCTAssertEqual(BadgeKind.regular.launchIndex, 0)
        XCTAssertEqual(BadgeKind.storyteller.launchIndex, 7)
        XCTAssertNil(BadgeKind.loyal.launchIndex)
    }

    // MARK: Medal inks

    private let modes = [false, true]

    func testPastelsMatchTheChosenValues() {
        XCTAssertEqual(BadgeTier.bronze.metal, BadgeMetal(light: 0xFFE2CC, mid: 0xF7BD94, dark: 0xE39C6C, ink: 0x5A2A0C))
        XCTAssertEqual(BadgeTier.silver.metal, BadgeMetal(light: 0xF2EEF6, mid: 0xD8CFE2, dark: 0xB3A8C4, ink: 0x34304A))
        XCTAssertEqual(BadgeTier.gold.metal, BadgeMetal(light: 0xFFF5C4, mid: 0xF8DF80, dark: 0xE0BF50, ink: 0x4F3B06))
        XCTAssertEqual(BadgeTier.platinum.metal, BadgeMetal(light: 0xDCF6EA, mid: 0xA8E3CA, dark: 0x79C8A8, ink: 0x154536))
        XCTAssertEqual(BadgeTier.diamond.metal, BadgeMetal(light: 0xDCEEFF, mid: 0x9FCBF7, dark: 0x74ABEA, ink: 0x1C3168))
        for tier in BadgeTier.allCases {
            XCTAssertEqual(tier.metal, tier.metal(darkMode: false), "\(tier)")
            XCTAssertNotEqual(tier.metal(darkMode: true), tier.metal(darkMode: false), "\(tier) has a dark-mode variant")
        }
    }

    /// Every pair of tiers is clearly a different color, in both modes: the mid tones (most of
    /// the disc) are at least ΔE 20 apart. The closest pair, Silver and Diamond, is about 21.
    func testTiersArePairwiseDistinct() {
        for dark in modes {
            let tiers = BadgeTier.allCases
            for i in tiers.indices {
                for j in tiers.indices where j > i {
                    let a = tiers[i].metal(darkMode: dark), b = tiers[j].metal(darkMode: dark)
                    XCTAssertGreaterThanOrEqual(ColorMath.deltaE(a.mid, b.mid), 20,
                                                "\(tiers[i]) vs \(tiers[j]), dark \(dark)")
                }
            }
        }
    }

    /// One hue per tier, in order around the wheel: peach, butter, mint, baby blue, lavender.
    /// The four colorful tiers are at least 25° apart in hue.
    func testEachTierHasItsOwnHue() {
        for dark in modes {
            func hue(_ t: BadgeTier) -> Double { ColorMath.hue(t.metal(darkMode: dark).mid) }
            XCTAssertTrue((40...75).contains(hue(.bronze)), "bronze is peach: \(hue(.bronze))")
            XCTAssertTrue((80...105).contains(hue(.gold)), "gold is butter: \(hue(.gold))")
            XCTAssertTrue((145...185).contains(hue(.platinum)), "platinum is mint: \(hue(.platinum))")
            XCTAssertTrue((240...275).contains(hue(.diamond)), "diamond is baby blue: \(hue(.diamond))")
            XCTAssertTrue((285...330).contains(hue(.silver)), "silver is lavender-grey: \(hue(.silver))")
            let colorful: [BadgeTier] = [.bronze, .gold, .platinum, .diamond]
            for i in colorful.indices {
                for j in colorful.indices where j > i {
                    let d = abs(hue(colorful[i]) - hue(colorful[j]))
                    XCTAssertGreaterThanOrEqual(min(d, 360 - d), 25, "\(colorful[i]) vs \(colorful[j]), dark \(dark)")
                }
            }
        }
    }

    /// Pastels: light, soft colors, not saturated metals. Every mid tone is light (L* 70 or
    /// more) and none is loud (chroma 60 or less).
    func testTiersArePastel() {
        for dark in modes {
            for tier in BadgeTier.allCases {
                let c = ColorMath.lab(tier.metal(darkMode: dark).mid)
                XCTAssertGreaterThanOrEqual(c.l, 70, "\(tier), dark \(dark)")
                XCTAssertLessThanOrEqual((c.a * c.a + c.b * c.b).squareRoot(), 60, "\(tier), dark \(dark)")
            }
        }
    }

    /// Dark mode is a slightly deeper pastel: each tone is darker than its light-mode twin.
    func testDarkModeIsDeeper() {
        for tier in BadgeTier.allCases {
            let l = tier.metal(darkMode: false), d = tier.metal(darkMode: true)
            for (a, b) in [(l.light, d.light), (l.mid, d.mid), (l.dark, d.dark), (l.ink, d.ink)] {
                XCTAssertGreaterThan(ColorMath.relativeLuminance(a), ColorMath.relativeLuminance(b), "\(tier)")
            }
        }
    }

    /// Each disc shades light → mid → dark, and the symbol ink reads at 4.5:1 or more against
    /// every part of it (the light and dark ends as well as the mid tone it sits on), in both modes.
    func testMetalsShadeLightToDarkAndSymbolReads() {
        for dark in modes {
            for tier in BadgeTier.allCases {
                let m = tier.metal(darkMode: dark)
                let label = "\(tier), dark \(dark)"
                XCTAssertGreaterThan(ColorMath.relativeLuminance(m.light), ColorMath.relativeLuminance(m.mid), label)
                XCTAssertGreaterThan(ColorMath.relativeLuminance(m.mid), ColorMath.relativeLuminance(m.dark), label)
                for ground in [m.light, m.mid, m.dark] {
                    XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(m.ink, ground), 4.5,
                                                "\(label): symbol on \(String(ground, radix: 16))")
                }
            }
        }
    }

    // MARK: Color math

    func testContrastRatioMatchesWCAG() {
        XCTAssertEqual(ColorMath.contrastRatio(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(ColorMath.contrastRatio(0xFFFFFF, 0x000000), 21, accuracy: 0.01)
        XCTAssertEqual(ColorMath.contrastRatio(0x777777, 0x777777), 1, accuracy: 0.0001)
        // #767676 on white is the classic 4.54:1 grey.
        XCTAssertEqual(ColorMath.contrastRatio(0x767676, 0xFFFFFF), 4.54, accuracy: 0.01)
    }

    /// Audit #335, 80: initials were near-black on mid-tone circles in dark mode. The ink now
    /// follows the circle's own colour.
    func testInitialInkReadsOnEveryCircle() {
        XCTAssertEqual(ColorMath.ink(on: 0x5E4B7E), ColorMath.lightInk)
        XCTAssertEqual(ColorMath.ink(on: Palette.accent.light), ColorMath.lightInk)
        XCTAssertEqual(ColorMath.ink(on: Palette.accent.dark), ColorMath.darkInk)
        let circles = FaceColor.inks + [Palette.accent.light, Palette.accent.dark]
        for circle in circles {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ColorMath.ink(on: circle), circle), 4.5,
                                        String(circle, radix: 16))
        }
        for step: UInt32 in 0...255 {
            let grey = step << 16 | step << 8 | step
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ColorMath.ink(on: grey), grey), 4, "\(step)")
        }
    }

    /// Audit #335, 199: one person, one colour, whichever way a screen spells their id.
    func testAPersonHasOneFaceColor() {
        let id = "0DE00000-0000-4000-8000-00000000C001"
        XCTAssertEqual(FaceColor.ink(for: id), FaceColor.ink(for: "u:" + id.lowercased()))
        XCTAssertEqual(FaceColor.ink(for: id), FaceColor.ink(for: "U:" + id))
        XCTAssertTrue(FaceColor.inks.contains(FaceColor.ink(for: "")))
        let used = Set((0..<40).map { FaceColor.ink(for: "0de00000-0000-4000-8000-0000000000\(10 + $0)") })
        XCTAssertGreaterThan(used.count, 2, "people next to each other mostly look different")
    }

    func testDeltaEAndHue() {
        XCTAssertEqual(ColorMath.deltaE(0x123456, 0x123456), 0, accuracy: 0.0001)
        XCTAssertEqual(ColorMath.lab(0xFFFFFF).l, 100, accuracy: 0.1)
        XCTAssertEqual(ColorMath.lab(0x000000).l, 0, accuracy: 0.1)
        XCTAssertGreaterThan(ColorMath.deltaE(0xFF0000, 0x00FF00), 100)
        XCTAssertEqual(ColorMath.hue(0xFF0000), 40, accuracy: 2)   // CIELAB red sits near 40°
        XCTAssertEqual(ColorMath.hue(0x0000FF), 306, accuracy: 2)  // and blue near 306°
    }
}
