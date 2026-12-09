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
            row(.crew, 1, .bronze, next: 4),
        ]
        XCTAssertEqual(BadgeShelf.earned(rows).map(\.kind), [.crew])
    }

    func testOrderIsTierDescThenLaunchOrder() {
        let rows = [
            row(.storyteller, 3, .bronze, next: 10),
            row(.crew, 10, .gold, next: 25),
            row(.regular, 5, .bronze, next: 15),
            row(.critic, 80, .gold, next: 150),
            row(.nightOwl, 150, .diamond, next: nil),
            row(.explorer, 8, .silver, next: 20),
        ]
        // Launch order is regular, critic, explorer, on a roll, night owl, big night, crew, storyteller.
        XCTAssertEqual(BadgeShelf.earned(rows).map(\.kind),
                       [.nightOwl, .critic, .crew, .explorer, .regular, .storyteller])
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
        XCTAssertEqual(row(.crew, 74, .platinum, next: 75).progressCaption, "1 to Diamond")
        XCTAssertEqual(row(.crew, 80, .diamond, next: nil).progressCaption, "80", "Diamond shows its count")
        XCTAssertEqual(row(.crew, 80, .diamond, next: 999).progressCaption, "80", "Diamond shows its count")
        XCTAssertNil(row(.crew, 0, nil, next: 1).progressCaption, "not earned: no caption")
        XCTAssertNil(row(.crew, 3, .silver, next: nil).progressCaption)
        XCTAssertNil(row(.crew, 4, .silver, next: 4).progressCaption, "never \"0 to Gold\"")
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

    func testMetalsMatchTheDesign() {
        XCTAssertEqual(BadgeTier.bronze.metal, BadgeMetal(light: 0xEBC7A5, mid: 0xC98E5E, dark: 0x5E3214))
        XCTAssertEqual(BadgeTier.gold.metal, BadgeMetal(light: 0xF6DE8F, mid: 0xD4A73A, dark: 0x5A410A))
        XCTAssertEqual(BadgeTier.diamond.metal, BadgeMetal(light: 0xE6F4FC, mid: 0x9CCBEA, dark: 0x164A70))
        XCTAssertEqual(Set(BadgeTier.allCases.map(\.metal.mid)).count, 5, "each tier looks different")
    }

    /// Each disc shades from light to dark, and the dark symbol stays readable on the mid tone.
    func testMetalsShadeLightToDarkAndSymbolReads() {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ v: UInt32) -> Double {
                let c = Double(v) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel((hex >> 16) & 0xFF) + 0.7152 * channel((hex >> 8) & 0xFF)
                + 0.0722 * channel(hex & 0xFF)
        }
        for tier in BadgeTier.allCases {
            let m = tier.metal
            XCTAssertGreaterThan(luminance(m.light), luminance(m.mid), "\(tier)")
            XCTAssertGreaterThan(luminance(m.mid), luminance(m.dark), "\(tier)")
            let contrast = (luminance(m.mid) + 0.05) / (luminance(m.dark) + 0.05)
            XCTAssertGreaterThanOrEqual(contrast, 3.0, "\(tier) symbol on mid")
        }
    }
}
