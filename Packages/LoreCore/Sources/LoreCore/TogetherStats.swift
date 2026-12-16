import Foundation

/// What `together_stats(other_user)` returns for a friend profile's "Together" card
/// (supabase/migrations/20261213225918_together_stats.sql): how many nights out you shared
/// with this person, how many places you have both rated, how many of those you put in the
/// same band, and up to three places you both loved, in your own spelling.
///
/// The server already applies the privacy rules (private nights, private accounts you don't
/// follow, blocks), so every number here is one the signed-in user may see.
public struct TogetherStatsRow: Decodable, Equatable {
    public let nightsTogether: Int
    public let matchedSpots: Int
    public let sameBandSpots: Int
    public let lovedTogether: [String]

    /// Fewer matched spots than this and a percentage says more about luck than taste.
    public static let minimumSpotsForTasteMatch = 3

    public static let empty = TogetherStatsRow(nightsTogether: 0, matchedSpots: 0,
                                            sameBandSpots: 0, lovedTogether: [])

    public init(nightsTogether: Int, matchedSpots: Int, sameBandSpots: Int, lovedTogether: [String]) {
        self.nightsTogether = nightsTogether
        self.matchedSpots = matchedSpots
        self.sameBandSpots = sameBandSpots
        self.lovedTogether = lovedTogether
    }

    /// Share of the places you both rated that you put in the same band, 0...1. Nil below
    /// `minimumSpotsForTasteMatch` matched spots.
    public var tasteMatch: Double? {
        guard matchedSpots >= Self.minimumSpotsForTasteMatch else { return nil }
        let same = min(max(sameBandSpots, 0), matchedSpots)
        return Double(same) / Double(matchedSpots)
    }

    enum CodingKeys: String, CodingKey {
        case nightsTogether = "nights_together"
        case matchedSpots = "matched_spots"
        case sameBandSpots = "same_band_spots"
        case lovedTogether = "loved_together"
    }

    /// The three counts are required, so a reply of the wrong shape fails instead of reading as
    /// zeros. A missing or null `loved_together` is no names.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nightsTogether = try c.decode(Int.self, forKey: .nightsTogether)
        matchedSpots = try c.decode(Int.self, forKey: .matchedSpots)
        sameBandSpots = try c.decode(Int.self, forKey: .sameBandSpots)
        lovedTogether = try c.decodeIfPresent([String].self, forKey: .lovedTogether) ?? []
    }
}

/// Reads the reply from `together_stats`. PostgREST sends the function's one row as a
/// one-element array (or as an object when asked for one); both are read. An empty array is
/// `TogetherStatsRow.empty`. Anything else is nil.
public func togetherStats(fromRPCBody data: Data) -> TogetherStatsRow? {
    let decoder = JSONDecoder()
    if let rows = try? decoder.decode([TogetherStatsRow].self, from: data) {
        switch rows.count {
        case 0: return .empty
        case 1: return rows[0]
        default: return nil
        }
    }
    return try? decoder.decode(TogetherStatsRow.self, from: data)
}
