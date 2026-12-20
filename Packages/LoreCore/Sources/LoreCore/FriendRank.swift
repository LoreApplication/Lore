import Foundation

// A friend's rank, wherever another person's place among their own nights can show: the rank chip
// on friends' nights in the feed ("#4 · 8.9"), a shared night's chips and verdict line, and "Our
// NYE, ranked". One rule everywhere (Noah, Dec 19 2026, answering Ben's "Top 5 or Top 10?"): a
// friend's place shows only inside their top 10, so it only ever flatters the night. Outside it
// the feed shows the score alone and a shared night says "Ranked". Your own place always shows.
//
// The server applies the same number to `shared_night` through `algo_params`
// ('friend_rank_show_max', 20261219200000_hall_of_fame_reactions.sql). Keep the two equal:
// `FriendRankTests` reads the migration and checks.

public enum FriendRank {
    /// A friend's place shows when it's 1...showMax. Was 5 (the shared-night verdict, #228).
    public static let showMax = 10

    /// True when a 1-based `position` is inside a friend's top `showMax`.
    public static func shows(_ position: Int?, showMax: Int = showMax) -> Bool {
        guard let position else { return false }
        return position >= 1 && position <= showMax
    }

    /// The 1-based place from a night's 0-based `rank_index`. Nil when it isn't ranked.
    public static func position(rankIndex: Int?) -> Int? {
        guard let rankIndex, rankIndex >= 0 else { return nil }
        return rankIndex + 1
    }

    /// The feed's rank chip on a friend's night: "#4 · 8.9", or "#4" while your own scores are
    /// still locked (`score` nil). Nil outside their top 10, and for a night that isn't ranked:
    /// the card then shows the score alone, as before.
    public static func feedChip(position: Int?, score: String?) -> String? {
        guard shows(position), let position else { return nil }
        guard let score, !score.isEmpty else { return "#\(position)" }
        return "#\(position) · \(score)"
    }

    /// What VoiceOver reads for the chip: "Their number 4, score 8.9".
    public static func feedChipSpoken(position: Int?, score: String?) -> String? {
        guard shows(position), let position else { return nil }
        guard let score, !score.isEmpty else { return "Their number \(position)" }
        return "Their number \(position), score \(score)"
    }
}
