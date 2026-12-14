import Foundation

// Models and pure helpers for the engagement core RPCs: the relevance-ranked feed,
// suggested follows and "Who was there?" suggestions
// (supabase/migrations/20261212200000_engagement_core.sql). The server applies every
// privacy rule; these types only read what it sends.

// MARK: - Suggested follows (`suggested_follows`)

/// One `suggested_follows(p_limit)` row. Tier 1 out together / tagged you, 2 out with your
/// friends, 3 mutual friends, 4 contacts (merged on the phone, see `mergingContactMatches`).
public struct SuggestedFollow: Decodable, Equatable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let tier: Int
    public let reason: String
    public let mutualCount: Int
    public let score: Double

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                tier: Int, reason: String, mutualCount: Int = 0, score: Double = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.tier = tier
        self.reason = reason
        self.mutualCount = mutualCount
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case username, tier, reason, score
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case mutualCount = "mutual_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        tier = try c.decode(Int.self, forKey: .tier)
        reason = try c.decode(String.self, forKey: .reason)
        mutualCount = try c.decodeIfPresent(Int.self, forKey: .mutualCount) ?? 0
        score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
    }
}

/// "1 mutual friend" / "14 mutual friends"; nil for 0.
public func mutualFriendsText(_ count: Int) -> String? {
    guard count >= 1 else { return nil }
    return count == 1 ? "1 mutual friend" : "\(count) mutual friends"
}

/// A `match_contacts` hit to merge into suggested follows (tier 4). The server keeps no contact
/// store, so contacts are merged on the phone.
public struct ContactMatch: Equatable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let mutualCount: Int

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                mutualCount: Int = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.mutualCount = mutualCount
    }
}

/// Server suggestions with contact matches merged in (ALGORITHMS.md section 5):
/// - a contact the server already suggests keeps its place and gets " · In your contacts";
/// - other contacts go at the bottom as tier 4, ranked by mutual count (most first), reason
///   "N mutual friends · In your contacts" or "In your contacts";
/// - `excluding` (the user, people they follow or asked to follow, blocked accounts) and
///   duplicates never appear.
public func mergingContactMatches(_ suggestions: [SuggestedFollow], contacts: [ContactMatch],
                                  excluding: Set<String> = [], limit: Int = 50) -> [SuggestedFollow] {
    let skip = Set(excluding.map { $0.lowercased() })
    let contactIds = Set(contacts.map { $0.userId.lowercased() })
    var seen = Set<String>()
    var out: [SuggestedFollow] = []
    for s in suggestions {
        let key = s.userId.lowercased()
        guard !skip.contains(key), seen.insert(key).inserted else { continue }
        guard contactIds.contains(key) else { out.append(s); continue }
        out.append(SuggestedFollow(userId: s.userId, username: s.username, displayName: s.displayName,
                                   avatarUrl: s.avatarUrl, tier: s.tier,
                                   reason: s.reason + " · In your contacts",
                                   mutualCount: s.mutualCount, score: s.score))
    }
    let extra = contacts
        .filter { !skip.contains($0.userId.lowercased()) && !seen.contains($0.userId.lowercased()) }
        .enumerated()
        .sorted { a, b in
            a.element.mutualCount != b.element.mutualCount ? a.element.mutualCount > b.element.mutualCount
                                                           : a.offset < b.offset
        }
        .map { $0.element }
    for c in extra {
        guard seen.insert(c.userId.lowercased()).inserted else { continue }
        let reason = mutualFriendsText(c.mutualCount).map { "\($0) · In your contacts" } ?? "In your contacts"
        out.append(SuggestedFollow(userId: c.userId, username: c.username, displayName: c.displayName,
                                   avatarUrl: c.avatarUrl, tier: 4, reason: reason,
                                   mutualCount: c.mutualCount, score: Double(c.mutualCount)))
    }
    return Array(out.prefix(max(limit, 0)))
}

// MARK: - Who was there (`who_was_there_suggestions`)

/// One `who_was_there_suggestions(p_with, p_limit)` row: "Out 6×", "with Sam" or "Mutual".
public struct WhoWasThereSuggestion: Decodable, Equatable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let reason: String
    public let score: Double

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                reason: String, score: Double = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.reason = reason
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case username, reason, score
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        reason = try c.decode(String.self, forKey: .reason)
        score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
    }
}

// MARK: - Ranked feed (`ranked_feed`)

/// The ranking column of a `ranked_feed` row. The row's other columns are the app's feed night
/// (SBNight), decoded separately from the same body.
public struct RankedFeedScore: Decodable, Equatable {
    public let id: String
    public let feedScore: Double

    public init(id: String, feedScore: Double) {
        self.id = id
        self.feedScore = feedScore
    }

    enum CodingKeys: String, CodingKey {
        case id
        case feedScore = "feed_score"
    }
}
