import XCTest
@testable import LoreCore

final class BadgeCatalogTests: XCTestCase {
    func testSixteenKindsFiveTiersEach() {
        XCTAssertEqual(BadgeKind.allCases.count, 16)
        for kind in BadgeKind.allCases {
            let steps = BadgeCatalog.thresholds[kind]
            XCTAssertEqual(steps?.count, 5, "\(kind)")
            XCTAssertEqual(steps, steps?.sorted(), "\(kind) thresholds must rise")
            XCTAssertEqual(Set(steps ?? []).count, 5, "\(kind) thresholds must be distinct")
            XCTAssertGreaterThan(steps?.first ?? 0, 0, "\(kind)")
        }
    }

    func testLaunchKindsAreEightDistinctAndOrdered() {
        XCTAssertEqual(BadgeKind.launch.count, 8)
        XCTAssertEqual(Set(BadgeKind.launch).count, 8)
        XCTAssertEqual(BadgeKind.launch.first, .regular)
        XCTAssertTrue(BadgeKind.regular.isShownAtLaunch)
        XCTAssertFalse(BadgeKind.loyal.isShownAtLaunch)
        XCTAssertFalse(BadgeKind.trailblazer.isShownAtLaunch)
        XCTAssertEqual(BadgeKind.allCases.filter(\.isShownAtLaunch).count, 8)
    }

    func testTierBoundaries() {
        XCTAssertNil(BadgeCatalog.tier(for: .regular, value: 0))
        XCTAssertNil(BadgeCatalog.tier(for: .regular, value: 4))
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 5), .bronze)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 14), .bronze)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 15), .silver)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 100), .platinum)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 399), .platinum)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 400), .diamond)
        XCTAssertEqual(BadgeCatalog.tier(for: .regular, value: 10_000), .diamond)
        XCTAssertNil(BadgeCatalog.tier(for: .regular, value: -3))
    }

    func testNextThreshold() {
        XCTAssertEqual(BadgeCatalog.nextThreshold(for: .onARoll, value: 0), 2)
        XCTAssertEqual(BadgeCatalog.nextThreshold(for: .onARoll, value: 2), 5)
        XCTAssertEqual(BadgeCatalog.nextThreshold(for: .onARoll, value: 103), 104)
        XCTAssertNil(BadgeCatalog.nextThreshold(for: .onARoll, value: 104))
    }

    func testProgressCombinesTierAndNext() {
        let p = BadgeCatalog.progress(for: .explorer, value: 12)
        XCTAssertEqual(p, BadgeProgress(kind: .explorer, value: 12, tier: .silver, nextThreshold: 20))
    }

    func testTierOrdering() {
        XCTAssertLessThan(BadgeTier.bronze, BadgeTier.diamond)
        XCTAssertEqual(BadgeTier.allCases.map(\.rawValue), [1, 2, 3, 4, 5])
    }

    /// The phone's numbers must match the migration's `badge_tiers` insert, or progress bars lie.
    func testThresholdsMatchServerMigration() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        let sql = url.appendingPathComponent("supabase/migrations/20261209180000_server_badges.sql")
        guard let text = try? String(contentsOf: sql, encoding: .utf8) else {
            throw XCTSkip("migration file not reachable from this test run")
        }
        var seen: [String: [Int: Int]] = [:]
        let pattern = try NSRegularExpression(pattern: "\\('([a-z_]+)',\\s*([1-5]),\\s*(\\d+)\\)")
        let range = NSRange(text.startIndex..., in: text)
        pattern.enumerateMatches(in: text, range: range) { m, _, _ in
            guard let m = m,
                  let k = Range(m.range(at: 1), in: text), let t = Range(m.range(at: 2), in: text),
                  let v = Range(m.range(at: 3), in: text),
                  let tier = Int(text[t]), let value = Int(text[v]) else { return }
            seen[String(text[k]), default: [:]][tier] = value
        }
        XCTAssertEqual(seen.count, 16)
        for kind in BadgeKind.allCases {
            let server = (1...5).compactMap { seen[kind.rawValue]?[$0] }
            XCTAssertEqual(server, BadgeCatalog.thresholds[kind], "\(kind.rawValue)")
        }
    }
}
