import Foundation

/// The 16 badge kinds. The server awards them (see `supabase/migrations/20261209180000_server_badges.sql`);
/// the phone only shows them, so these raw values must match the server's `badge_tiers.kind`.
public enum BadgeKind: String, CaseIterable, Codable {
    case regular, critic, explorer
    case onARoll = "on_a_roll"
    case nightOwl = "night_owl"
    case crew, loyal
    case bigNight = "big_night"
    case storyteller
    case weekendWarrior = "weekend_warrior"
    case weeknightHero = "weeknight_hero"
    case earlyBird = "early_bird"
    case plusOne = "plus_one"
    case dayTripper = "day_tripper"
    case trailblazer, tastemaker
}

/// Bronze through Diamond, stored as tier 1 to 5.
public enum BadgeTier: Int, CaseIterable, Codable, Comparable {
    case bronze = 1, silver, gold, platinum, diamond
    public static func < (a: BadgeTier, b: BadgeTier) -> Bool { a.rawValue < b.rawValue }
}

/// Where a user stands on one kind: the tier held (nil below Bronze) and what the next tier needs.
public struct BadgeProgress: Equatable {
    public let kind: BadgeKind
    public let value: Int
    public let tier: BadgeTier?
    public let nextThreshold: Int?
}

public enum BadgeCatalog {
    /// Value needed for tiers 1...5, per kind. Same numbers as the server's `badge_tiers` table.
    public static let thresholds: [BadgeKind: [Int]] = [
        .regular: [5, 15, 40, 100, 250],
        .critic: [10, 30, 75, 150, 300],
        .explorer: [3, 8, 15, 30, 50],
        .onARoll: [2, 4, 8, 16, 52],
        .nightOwl: [1, 5, 15, 40, 100],
        .crew: [1, 3, 8, 15, 30],
        .loyal: [3, 6, 12, 24, 36],
        .bigNight: [1, 5, 10, 20, 50],
        .storyteller: [3, 10, 30, 75, 150],
        .weekendWarrior: [3, 10, 25, 60, 150],
        .weeknightHero: [3, 10, 25, 60, 150],
        .earlyBird: [3, 10, 25, 60, 150],
        .plusOne: [1, 3, 8, 15, 40],
        .dayTripper: [1, 5, 10, 20, 50],
        .trailblazer: [1, 5, 15, 40, 100],
        .tastemaker: [1, 5, 15, 40, 100],
    ]

    /// Tier held at `value`, or nil below the first threshold. Negative values count as 0.
    public static func tier(for kind: BadgeKind, value: Int) -> BadgeTier? {
        guard let steps = thresholds[kind] else { return nil }
        let reached = steps.filter { value >= $0 }.count
        return BadgeTier(rawValue: reached)
    }

    /// Threshold of the next tier, or nil at Diamond.
    public static func nextThreshold(for kind: BadgeKind, value: Int) -> Int? {
        thresholds[kind]?.first { value < $0 }
    }

    public static func progress(for kind: BadgeKind, value: Int) -> BadgeProgress {
        BadgeProgress(kind: kind, value: value,
                      tier: tier(for: kind, value: value),
                      nextThreshold: nextThreshold(for: kind, value: value))
    }
}
