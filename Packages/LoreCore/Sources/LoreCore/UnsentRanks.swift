import Foundation

/// Your rankings as they stood when a write of them was sent, kept on disk until one lands, so a
/// re-rank made offline survives closing the app. On the next launch it goes back in over the
/// library that loaded, and is sent.
///
/// What this phone kept wins over a re-rank made on another phone meanwhile, as it does while the
/// app stays open. Nights and stops the server has that this order never knew keep their place as
/// near as the ratings allow.
public struct UnsentRanks: Codable, Equatable {
    public let ownerId: String
    public let savedAt: Date
    /// Ranked nights, best first.
    var nights: [String]
    var nightBuckets: [String: Bucket]
    /// Ranked stops by category (its raw value), best first.
    var stops: [String: [String]]
    var stopBuckets: [String: Bucket]

    /// The rankings in `db`. Nights and stops without a rating have no place to keep.
    public init(ownerId: String, db: AppDatabase, savedAt: Date) {
        self.ownerId = ownerId
        self.savedAt = savedAt
        nights = db.eveningRank.filter { db.eveningBucket[$0] != nil }
        nightBuckets = Dictionary(uniqueKeysWithValues: Set(nights).map { ($0, db.eveningBucket[$0]!) })
        var stops: [String: [String]] = [:]
        var buckets: [String: Bucket] = [:]
        for (category, ids) in db.catRanks {
            let ranked = ids.filter { db.items[$0]?.bucket != nil }
            guard !ranked.isEmpty else { continue }
            stops[category.rawValue] = ranked
            for id in ranked { buckets[id] = db.items[id]?.bucket }
        }
        self.stops = stops
        stopBuckets = buckets
    }

    /// Puts this order into a library that just loaded. A night or stop no longer in it is skipped,
    /// and so is a stop whose category changed since.
    public func apply(to db: inout AppDatabase) {
        for id in nights where db.evenings[id] != nil {
            if let b = nightBuckets[id] { db.eveningBucket[id] = b }
        }
        let kept = nights.filter { db.evenings[$0] != nil }
        let buckets = db.eveningBucket
        db.eveningRank = Self.merge(kept: kept, server: db.eveningRank) { buckets[$0] }

        for (raw, ids) in stops {
            guard let category = Category(rawValue: raw) else { continue }
            let kept = ids.filter { db.items[$0]?.category == category }
            for id in kept { if let b = stopBuckets[id] { db.items[id]?.bucket = b } }
            let items = db.items
            db.catRanks[category] = Self.merge(kept: kept, server: db.catRanks[category] ?? []) { items[$0]?.bucket }
        }
    }

    /// `kept` in its own order, then everything else the server lists, each near its place there
    /// (`bucketedInsertIndex`). Whatever has no rating goes last.
    private static func merge(kept: [String], server: [String], bucket: (String) -> Bucket?) -> [String] {
        var order = kept
        let known = Set(kept)
        var unrated: [String] = []
        for (i, id) in server.enumerated() where !known.contains(id) {
            guard let b = bucket(id) else { unrated.append(id); continue }
            order.insert(id, at: bucketedInsertIndex(preferred: i, bucket: b, in: order.map(bucket)))
        }
        return order + unrated
    }
}
