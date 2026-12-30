import Foundation

/// The "Top x% in NYC" rank on Profile (Ben's pick, Dec 14), by nights logged. `my_city_rank()`
/// sends only a bucket, never a raw percentile or count. Below the top half, or while fewer
/// people than its floor (`algo_params.city_rank_min_users`) have a night in NYC, it sends
/// nothing and the row doesn't show. There is never a "bottom" bucket.
/// Ten tiers (Ben's call, Dec 16): Top 1, 2, 5, 10, 15, 20, 25, 30, 40 and 50%. Cases stay in
/// ascending order: `init?(topPercent:)` picks the first one that holds the percent.
public enum CityRankBucket: Int, CaseIterable, Sendable {
    case top1 = 1, top2 = 2, top5 = 5, top10 = 10, top15 = 15, top20 = 20, top25 = 25,
         top30 = 30, top40 = 40, top50 = 50

    /// The smallest bucket that holds `topPercent` (the share of people at or above you, in
    /// percent). Nil past 50%. Mirrors the SQL in `my_city_rank()`.
    public init?(topPercent: Double) {
        guard topPercent.isFinite, topPercent >= 0,
              let bucket = Self.allCases.first(where: { topPercent <= Double($0.rawValue) }) else { return nil }
        self = bucket
    }

    /// "Top 5%".
    public var label: String { "Top \(rawValue)%" }
}

/// "Top 5% in NYC".
public func cityRankLine(_ bucket: CityRankBucket, city: String = "NYC") -> String {
    "\(bucket.label) in \(city)"
}

/// Reads `my_city_rank()`'s reply: `[{"bucket": 5}]`, or the bare object. Nil for no row, a null
/// bucket, or a number that isn't one of the buckets.
public func cityRankBucket(fromRPCBody data: Data) -> CityRankBucket? {
    struct Row: Decodable { let bucket: Int? }
    let decoder = JSONDecoder()
    let row: Row?
    if let rows = try? decoder.decode([Row].self, from: data) {
        row = rows.first
    } else {
        row = try? decoder.decode(Row.self, from: data)
    }
    guard let value = row?.bucket else { return nil }
    return CityRankBucket(rawValue: value)
}

/// One load of `my_city_rank()`: what the server said, or that it said nothing.
public enum CityRankFetch: Equatable, Sendable {
    /// The server answered: a bucket, or nil when it has none for you (the row hides).
    case answered(CityRankBucket?)
    /// Offline, timed out, cancelled or an error reply: no news about the rank.
    case failed
}

/// Reads `my_city_rank()`'s reply as an answer or a failure. A body that isn't the RPC's JSON
/// at all (a captive portal's page with a 200, say) is `.failed`, not "no bucket", so it doesn't
/// hide the row. A row with no bucket, or no row, is `.answered(nil)`.
public func cityRankFetch(fromRPCBody data: Data) -> CityRankFetch {
    struct Row: Decodable { let bucket: Int? }
    let decoder = JSONDecoder()
    if let rows = try? decoder.decode([Row].self, from: data) {
        return .answered(rows.first?.bucket.flatMap(CityRankBucket.init(rawValue:)))
    }
    if let row = try? decoder.decode(Row.self, from: data) {
        return .answered(row.bucket.flatMap(CityRankBucket.init(rawValue:)))
    }
    return .failed
}

/// The last "Top x% in NYC" the server gave this account, kept on this phone so Profile can show
/// it on a cold launch while offline. One key per account; log out removes them all.
public struct CityRankMemory {
    public static let keyPrefix = "profile.cityRank."
    private let defaults: UserDefaults
    private let key: String?

    public init(userId: String?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let userId, !userId.isEmpty { key = Self.keyPrefix + userId.lowercased() } else { key = nil }
    }

    /// The last bucket the server gave, or nil (none yet, or the server said none).
    public var last: CityRankBucket? {
        guard let key, let raw = defaults.object(forKey: key) as? Int else { return nil }
        return CityRankBucket(rawValue: raw)
    }

    /// Keeps the server's answer: a bucket, or nil to forget it ("no bucket").
    public func remember(_ bucket: CityRankBucket?) {
        guard let key else { return }
        if let bucket { defaults.set(bucket.rawValue, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// Log out: every account's kept rank goes.
    public static func removeAll(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

/// The rank Profile shows after a load. A failed load (offline, say) keeps the last known
/// rank instead of hiding the row; only the server's own "no bucket" hides it.
public func cityRankAfterLoad(_ fetch: CityRankFetch, current: CityRankBucket?) -> CityRankBucket? {
    switch fetch {
    case .answered(let bucket): return bucket
    case .failed: return current
    }
}

/// What your own "Top x% in NYC" tile says when you tap it. Friend profiles have their own
/// copy (`FriendCityRankCopy`); this one is in your terms, and says why the tile may hide.
public enum OwnCityRankCopy {
    public static func title(_ bucket: CityRankBucket, city: String = "NYC") -> String {
        cityRankLine(bucket, city: city)
    }

    public static let headline = "This is a rough band of nights out in NYC, not a place on a list."

    /// How the rank works, and why the tile may be missing. The floor is the live
    /// `city_rank_min_users` value (20); this copy does not change that number.
    public static let explainer =
        "Counted from your public nights in the five boroughs. It covers NYC only, and it shows once at least 20 people have a public night there. Below the top half it stays hidden, and there is never a bottom rank. Anyone can turn theirs off in Settings, under Anonymous trends."

    public static let accessibilityHint = "What this means"

    public static let done = "Got it"
}
