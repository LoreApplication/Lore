import Foundation

/// `db` without the night `id` and everything on it: its stops (from the items, each category's
/// ranking and the highlights), its place in the night ranking, its bucket and its tags. The
/// other nights and stops keep their order. Unchanged when there is no such night.
public func removingNight(_ id: String, from db: AppDatabase) -> AppDatabase {
    guard let night = db.evenings[id] else { return db }
    var next = db
    for stop in night.stopIds {
        if let venue = next.items[stop] {
            next.catRanks[venue.category]?.removeAll { $0 == stop }
        }
        next.items.removeValue(forKey: stop)
        next.highlights.remove(stop)
    }
    next.evenings.removeValue(forKey: id)
    next.eveningRank.removeAll { $0 == id }
    next.eveningBucket.removeValue(forKey: id)
    next.nightTags.removeValue(forKey: id)
    return next
}
