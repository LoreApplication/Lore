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

/// The rank Profile shows after a load. A failed load (offline, say) keeps the last known
/// rank instead of hiding the row; only the server's own "no bucket" hides it.
public func cityRankAfterLoad(_ fetch: CityRankFetch, current: CityRankBucket?) -> CityRankBucket? {
    switch fetch {
    case .answered(let bucket): return bucket
    case .failed: return current
    }
}
