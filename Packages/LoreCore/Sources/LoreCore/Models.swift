import Foundation

public enum Category: String, CaseIterable, Identifiable, Codable, Sendable {
    case dinner = "Dinner", drinks = "Drinks", club = "Club"
    case activity = "Activity", coffee = "Coffee", other = "Other"
    public var id: String { rawValue }
    public var label: String { rawValue }
    public var icon: String {
        switch self {
        case .dinner: return "fork.knife"
        case .drinks: return "wineglass"
        case .club: return "music.note"
        case .activity: return "ticket"
        case .coffee: return "cup.and.saucer"
        case .other: return "ellipsis.circle"
        }
    }
}

public enum Bucket: String, Codable, Sendable {
    case loved, fine, meh
    public var rank: Int { switch self { case .loved: return 0; case .fine: return 1; case .meh: return 2 } }
}

public struct Venue: Identifiable, Codable {
    public let id: String
    public var name: String
    public var category: Category
    public var eveningId: String
    public var bucket: Bucket?
    public var subtype: String?
    public var area: String?
    public var price: Int?
    /// Minutes since midnight on the night's timeline (optional for older data).
    public var timeMinutes: Int? = nil
    /// Where the place is, when MapKit resolved it (nil for older data and unresolved names).
    public var latitude: Double? = nil
    public var longitude: Double? = nil
    /// When the night's last stop ended (`NightEnd`). Nil on every other stop, and when it isn't known.
    public var leftMinutes: Int? = nil

    public init(id: String, name: String, category: Category, eveningId: String,
                bucket: Bucket? = nil, subtype: String? = nil, area: String? = nil,
                price: Int? = nil, timeMinutes: Int? = nil,
                latitude: Double? = nil, longitude: Double? = nil, leftMinutes: Int? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.eveningId = eveningId
        self.bucket = bucket
        self.subtype = subtype
        self.area = area
        self.price = price
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.leftMinutes = leftMinutes
    }
}

public struct Evening: Identifiable, Codable {
    public let id: String
    public var title: String
    public var person: String
    public var date: String
    public var stopIds: [String]
    /// Score the server sent for a night that has no local bucket (legacy rows).
    public var serverScore: Double? = nil
    /// When the night was logged (the server's `created_at`), or nil when unknown. A night
    /// logged after midnight keeps the add flow's default date of that day, so this tells
    /// which night it's about (`nightOfDate`).
    public var loggedAt: Date? = nil
    /// "Only me" (`NightPrivacy`). Nil: shared.
    public var privacy: NightPrivacy? = nil

    public init(id: String, title: String, person: String, date: String, stopIds: [String],
                serverScore: Double? = nil, loggedAt: Date? = nil, privacy: NightPrivacy? = nil) {
        self.id = id
        self.title = title
        self.person = person
        self.date = date
        self.stopIds = stopIds
        self.serverScore = serverScore
        self.loggedAt = loggedAt
        self.privacy = privacy
    }
}

/// A Lore account the signed-in user follows: who the tag picker offers, and
/// who a night's tag row shows.
public struct SBFriend: Codable, Identifiable, Hashable {
    public let id: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    enum CodingKeys: String, CodingKey {
        case id, username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }

    public init(id: String, username: String, displayName: String?, avatarUrl: String?) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
    }
}

/// A Lore account tagged on a night, or on one of its stops. `stopId` is nil
/// for the whole night; otherwise the stop's venue id on a local night, or its
/// `stops.id` on a tag read back from the server.
public struct NightTag: Hashable {
    public let friend: SBFriend
    public let stopId: String?

    public init(friend: SBFriend, stopId: String?) {
        self.friend = friend
        self.stopId = stopId
    }
}

public struct AppDatabase {
    public var items: [String: Venue] = [:]
    public var evenings: [String: Evening] = [:]
    public var catRanks: [Category: [String]] = [:]
    public var highlights: Set<String> = []
    public var eveningRank: [String] = []
    public var eveningBucket: [String: Bucket] = [:]
    /// Friend tags by evening id. The only copy for nights whose id isn't a uuid.
    public var nightTags: [String: [NightTag]] = [:]
    /// Which load of the server's library this came from. A ranking works on a copy, which keeps the
    /// number: when it no longer matches the app's, the library landed meanwhile, and only what was
    /// ranked may be taken from the copy (`SavedCopyRanks`).
    public var libraryStamp = 0

    public init(items: [String: Venue] = [:], evenings: [String: Evening] = [:],
                catRanks: [Category: [String]] = [:], highlights: Set<String> = [],
                eveningRank: [String] = [], eveningBucket: [String: Bucket] = [:],
                nightTags: [String: [NightTag]] = [:]) {
        self.items = items
        self.evenings = evenings
        self.catRanks = catRanks
        self.highlights = highlights
        self.eveningRank = eveningRank
        self.eveningBucket = eveningBucket
        self.nightTags = nightTags
    }
}

/// Given an ordered (best -> worst, bucket-contiguous) list of (id, bucket), returns id -> score.
public func computeScores(_ ordered: [(id: String, bucket: Bucket)],
                          config: RankingConfig = .standard,
                          recencyFactor: [String: Double] = [:]) -> [String: Double] {
    RankingEngine.scores(items: ordered.map { RankedItem(id: $0.id, bucket: $0.bucket) },
                         config: config, recencyFactor: recencyFactor, friendFactor: [:])
}

/// Score for every ranked stop in the database, per category list.
/// A recency factor (from the parent night's date) is passed only when `recencyWeight != 0`.
public func venueScoresFor(_ db: AppDatabase, config: RankingConfig = .standard) -> [String: Double] {
    var out: [String: Double] = [:]
    for (_, ids) in db.catRanks {
        let ordered = ids.compactMap { id -> (id: String, bucket: Bucket)? in
            guard let v = db.items[id], let b = v.bucket else { return nil }
            return (id, b)
        }
        var recency: [String: Double] = [:]
        if config.recencyWeight != 0 {
            for it in ordered {
                guard let v = db.items[it.id], let ev = db.evenings[v.eveningId] else { continue }
                recency[it.id] = RankingEngine.recencyFactor(for: ev.date, config: config)
            }
        }
        out.merge(computeScores(ordered, config: config, recencyFactor: recency)) { _, new in new }
    }
    return out
}

/// Weighted stop average for one night ("its stops average" hint). A stop with no score (not
/// ranked) isn't counted, rather than counted as a zero.
public func stopAverage(_ ev: Evening, scores: [String: Double], highlights: Set<String>,
                        config: RankingConfig = .standard) -> Double {
    var wsum = 0.0, w = 0.0
    for sid in ev.stopIds {
        guard let score = scores[sid] else { continue }
        let wt = highlights.contains(sid) ? config.highlightWeight : config.unhighlightedWeight
        wsum += score * wt
        w += wt
    }
    return w > 0 ? RankingEngine.roundScore(wsum / w, config: config) : 0
}

/// Night scores from bucket + rank, blended with the stop average when
/// `nightScoreFromStopsWeight != 0`. Nights with no bucket keep their server score.
public func eveningScoresFor(_ db: AppDatabase, config: RankingConfig = .standard) -> [String: Double] {
    let ordered = db.eveningRank.compactMap { id -> (id: String, bucket: Bucket)? in
        guard let b = db.eveningBucket[id] else { return nil }
        return (id, b)
    }
    var recency: [String: Double] = [:]
    if config.recencyWeight != 0 {
        for it in ordered {
            if let ev = db.evenings[it.id] {
                recency[it.id] = RankingEngine.recencyFactor(for: ev.date, config: config)
            }
        }
    }
    var out = computeScores(ordered, config: config, recencyFactor: recency)
    if config.nightScoreFromStopsWeight != 0 {
        let vs = venueScoresFor(db, config: config)
        for (id, ranked) in out {
            guard let ev = db.evenings[id] else { continue }
            let avg = stopAverage(ev, scores: vs, highlights: db.highlights, config: config)
            out[id] = RankingEngine.blendedNightScore(ranked: ranked, stopAverage: avg, config: config)
        }
    }
    for ev in db.evenings.values where db.eveningBucket[ev.id] == nil {
        if let s = ev.serverScore { out[ev.id] = s }
    }
    return out
}

/// Nights that have a bucket (Loved / Fine / Meh). Counted separately from stops.
public func rankedNightCount(_ db: AppDatabase) -> Int {
    db.evenings.keys.filter { db.eveningBucket[$0] != nil }.count
}

/// Stops that have a bucket, across every category. Counted separately from nights.
public func rankedStopCount(_ db: AppDatabase) -> Int {
    db.items.values.filter { $0.bucket != nil }.count
}

/// All categories present, no nights. The starting point for a signed-in account.
public func emptyDatabase() -> AppDatabase {
    var db = AppDatabase()
    for c in Category.allCases { db.catRanks[c] = [] }
    return db
}
