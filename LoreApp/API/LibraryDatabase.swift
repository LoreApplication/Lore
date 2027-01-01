import Foundation
import LoreCore

// Turning your nights on the server into the phone's library.

/// The signed-in user's nights, rebuilt into the app's local database.
struct MyLibrary {
    let db: AppDatabase
    /// False when the server has not had the rank migration applied yet.
    let rankingColumnsAvailable: Bool
    /// Every night loaded, oldest first, with the friend's night it was ranked from.
    /// Nil when the select couldn't ask for `tagged_from_night_id`: the links are unknown,
    /// so `RankedCopies` keeps its cache as is.
    var copyLinks: [RankedCopyLink]? = nil
}

/// Builds the local database from the server's nights and nested stops.
/// Nights sort by `rank_index` (missing last, then `created_at`). Stops in each
/// category sort by `category_rank` (missing last, then `sort_order`, then id).
/// Each loaded night with the friend's night it was ranked from (nil on old rows and own nights).
func libraryCopyLinks(_ nights: [SBNight]) -> [RankedCopyLink] {
    nights.map { RankedCopyLink(nightId: $0.id, taggedFromNightId: $0.taggedFromNightId) }
}

func buildLibraryDatabase(_ nights: [SBNight]) -> AppDatabase {
    var db = emptyDatabase()

    let sortedNights = nights.enumerated().sorted { a, b in
        switch (a.element.rankIndex, b.element.rankIndex) {
        case let (x?, y?) where x != y: return x < y
        case (.some, .none): return true
        case (.none, .some): return false
        default:
            if a.element.createdAt != b.element.createdAt { return a.element.createdAt < b.element.createdAt }
            return a.offset < b.offset
        }
    }.map { $0.element }

    struct StopKey { let id: String; let rank: Int?; let sort: Int }
    var perCategory: [Category: [StopKey]] = [:]

    for n in sortedNights {
        let bucket = n.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
        let stops = (n.stops ?? []).enumerated().sorted { a, b in
            let sa = a.element.sortOrder ?? Int.max, sb = b.element.sortOrder ?? Int.max
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map { $0.element }

        var stopIds: [String] = []
        for (i, s) in stops.enumerated() {
            let sid = (s.id?.isEmpty == false ? s.id! : IDGen.next())
            let category = Category(rawValue: s.category) ?? .other
            let sBucket = s.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
            db.items[sid] = Venue(id: sid, name: s.name, category: category, eveningId: n.id,
                                  bucket: sBucket, subtype: s.subtype, area: s.area, price: nil,
                                  timeMinutes: s.timeMinutes,
                                  latitude: s.latitude, longitude: s.longitude,
                                  leftMinutes: i == stops.count - 1 ? NightEnd.kept(s.leftMinutes, after: s.timeMinutes) : nil)
            if s.highlight { db.highlights.insert(sid) }
            perCategory[category, default: []].append(
                StopKey(id: sid, rank: s.categoryRank, sort: s.sortOrder ?? i))
            stopIds.append(sid)
        }

        db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                    stopIds: stopIds, serverScore: bucket == nil ? n.score : nil,
                                    loggedAt: supabaseDate(n.createdAt),
                                    privacy: n.visibility == "private" ? .onlyMe : nil)
        if let b = bucket { db.eveningBucket[n.id] = b }
    }

    // The saved order is the order. Do not regroup by bucket here: a Fine night
    // saved between two Loved nights must load between them.
    db.eveningRank = sortedNights.map { $0.id }

    for c in Category.allCases {
        let keys = (perCategory[c] ?? []).sorted { a, b in
            switch (a.rank, b.rank) {
            case let (x?, y?) where x != y: return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.sort != b.sort ? a.sort < b.sort : a.id < b.id
            }
        }
        db.catRanks[c] = keys.map { $0.id }
    }
    return db
}
