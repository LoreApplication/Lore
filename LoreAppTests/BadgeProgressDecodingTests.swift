import XCTest
import LoreCore
@testable import LoreApp

/// How `my_badge_progress()` rows decode into what the Profile's badge section shows.
final class BadgeProgressDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> [BadgeProgress] {
        try JSONDecoder().decode([SBBadgeProgress].self, from: Data(json.utf8)).compactMap { $0.progress }
    }

    func testRowsDecode() throws {
        let rows = try decode("""
        [
          {"kind": "critic", "value": 138, "tier": 3, "next_threshold": 150},
          {"kind": "night_owl", "value": 151, "tier": 5, "next_threshold": null},
          {"kind": "regular", "value": 2, "tier": 0, "next_threshold": 5}
        ]
        """)
        XCTAssertEqual(rows, [
            BadgeProgress(kind: .critic, value: 138, tier: .gold, nextThreshold: 150),
            BadgeProgress(kind: .nightOwl, value: 151, tier: .diamond, nextThreshold: nil),
            BadgeProgress(kind: .regular, value: 2, tier: nil, nextThreshold: 5),
        ])
    }

    func testUnknownKindIsDroppedNotAnError() throws {
        let rows = try decode("""
        [{"kind": "moonwalker", "value": 3, "tier": 1, "next_threshold": 5},
         {"kind": "crew", "value": 1, "tier": 1, "next_threshold": 4}]
        """)
        XCTAssertEqual(rows.map(\.kind), [.goodCompany])
    }

    func testNullValueAndTierDecode() throws {
        let rows = try decode("""
        [{"kind": "explorer", "value": null, "tier": null, "next_threshold": 3}]
        """)
        XCTAssertEqual(rows, [BadgeProgress(kind: .explorer, value: 0, tier: nil, nextThreshold: 3)])
    }

    /// A brand-new account: every kind at 0, so the section stays hidden.
    func testNewAccountShowsNoBadges() throws {
        let json = "[" + BadgeKind.allCases.map {
            "{\"kind\": \"\($0.rawValue)\", \"value\": 0, \"tier\": 0, \"next_threshold\": 1}"
        }.joined(separator: ",") + "]"
        let rows = try decode(json)
        XCTAssertEqual(rows.count, 16)
        XCTAssertTrue(BadgeShelf.earned(rows).isEmpty)
    }

    func testShelfFromServerRows() throws {
        let rows = try decode("""
        [
          {"kind": "big_night", "value": 1, "tier": 1, "next_threshold": 4},
          {"kind": "loyal", "value": 50, "tier": 5, "next_threshold": null},
          {"kind": "critic", "value": 138, "tier": 3, "next_threshold": 150},
          {"kind": "crew", "value": 0, "tier": 0, "next_threshold": 1}
        ]
        """)
        let shown = BadgeShelf.earned(rows)
        XCTAssertEqual(shown.map(\.kind), [.critic, .bigNight])
        XCTAssertEqual(shown.map(\.accessibilityLabel),
                       ["Critic, Gold. 12 to Platinum.", "Big night, Bronze. 3 to Silver."])
    }
}
