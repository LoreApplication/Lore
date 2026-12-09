import SwiftUI

enum Category: String, CaseIterable, Identifiable, Codable {
    case dinner = "Dinner", drinks = "Drinks", club = "Club"
    case activity = "Activity", coffee = "Coffee", other = "Other"
    var id: String { rawValue }
    var label: String { rawValue }
    var icon: String {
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

enum Bucket: String, Codable {
    case loved, fine, meh
    var rank: Int { switch self { case .loved: return 0; case .fine: return 1; case .meh: return 2 } }
}

struct Band {
    let key: Bucket
    let label: String
    let hi: Double
    let lo: Double
    let color: Color
}

/// Label, color, and score range for a bucket. The range comes from `RankingConfig`.
func band(for bucket: Bucket, config: RankingConfig = .standard) -> Band {
    let r = config.range(for: bucket)
    switch bucket {
    case .loved: return Band(key: .loved, label: "Loved it", hi: r.high, lo: r.low, color: Theme.loved)
    case .fine: return Band(key: .fine, label: "It was fine", hi: r.high, lo: r.low, color: Theme.fine)
    case .meh: return Band(key: .meh, label: "Not great", hi: r.high, lo: r.low, color: Theme.meh)
    }
}

func bandForScore(_ s: Double?, config: RankingConfig = .standard) -> Band {
    guard let s = s else { return band(for: .fine, config: config) }
    if s >= config.lovedLow { return band(for: .loved, config: config) }
    if s >= config.fineLow { return band(for: .fine, config: config) }
    return band(for: .meh, config: config)
}

/// Band to display. While scores are hidden the picked bucket is shown; once they are
/// visible the band follows the number as before. With no bucket it falls back to the score.
func displayBand(bucket: Bucket?, score: Double?, scoresVisible: Bool) -> Band {
    if !scoresVisible, let b = bucket { return band(for: b) }
    return bandForScore(score)
}

struct Venue: Identifiable, Codable {
    let id: String
    var name: String
    var category: Category
    var eveningId: String
    var bucket: Bucket?
    var subtype: String?
    var area: String?
    var price: Int?
    /// Minutes since midnight on the night's timeline (optional for older data).
    var timeMinutes: Int? = nil
    /// Where the place is, when MapKit resolved it (nil for older data and unresolved names).
    var latitude: Double? = nil
    var longitude: Double? = nil
}

struct Evening: Identifiable, Codable {
    let id: String
    var title: String
    var person: String
    var date: String
    var stopIds: [String]
    /// Score the server sent for a night that has no local bucket (legacy rows).
    var serverScore: Double? = nil
}

/// A Lore account tagged on a night, or on one of its stops. `stopId` is nil
/// for the whole night; otherwise the stop's venue id on a local night, or its
/// `stops.id` on a tag read back from the server.
struct NightTag: Hashable {
    let friend: SBFriend
    let stopId: String?
}

final class IDGen {
    static func next() -> String { UUID().uuidString.lowercased() }
}

struct AppDatabase {
    var items: [String: Venue] = [:]
    var evenings: [String: Evening] = [:]
    var catRanks: [Category: [String]] = [:]
    var highlights: Set<String> = []
    var eveningRank: [String] = []
    var eveningBucket: [String: Bucket] = [:]
    /// Friend tags by evening id. The only copy for nights whose id isn't a uuid.
    var nightTags: [String: [NightTag]] = [:]
}

/// Given an ordered (best -> worst, bucket-contiguous) list of (id, bucket), returns id -> score.
func computeScores(_ ordered: [(id: String, bucket: Bucket)],
                   config: RankingConfig = .standard,
                   recencyFactor: [String: Double] = [:]) -> [String: Double] {
    RankingEngine.scores(items: ordered.map { RankedItem(id: $0.id, bucket: $0.bucket) },
                         config: config, recencyFactor: recencyFactor, friendFactor: [:])
}

/// Score for every ranked stop in the database, per category list.
/// A recency factor (from the parent night's date) is passed only when `recencyWeight != 0`.
func venueScoresFor(_ db: AppDatabase, config: RankingConfig = .standard) -> [String: Double] {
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

/// Weighted stop average for one night ("its stops average" hint).
func stopAverage(_ ev: Evening, scores: [String: Double], highlights: Set<String>,
                 config: RankingConfig = .standard) -> Double {
    var wsum = 0.0, w = 0.0
    for sid in ev.stopIds {
        let wt = highlights.contains(sid) ? config.highlightWeight : config.unhighlightedWeight
        wsum += (scores[sid] ?? 0) * wt
        w += wt
    }
    return w > 0 ? RankingEngine.roundScore(wsum / w, config: config) : 0
}

/// Night scores from bucket + rank, blended with the stop average when
/// `nightScoreFromStopsWeight != 0`. Nights with no bucket keep their server score.
func eveningScoresFor(_ db: AppDatabase, config: RankingConfig = .standard) -> [String: Double] {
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
func rankedNightCount(_ db: AppDatabase) -> Int {
    db.evenings.keys.filter { db.eveningBucket[$0] != nil }.count
}

/// Stops that have a bucket, across every category. Counted separately from nights.
func rankedStopCount(_ db: AppDatabase) -> Int {
    db.items.values.filter { $0.bucket != nil }.count
}

/// All categories present, no nights. The starting point for a signed-in account.
func emptyDatabase() -> AppDatabase {
    var db = AppDatabase()
    for c in Category.allCases { db.catRanks[c] = [] }
    return db
}

func seedDatabase() -> AppDatabase {
    var db = AppDatabase()
    for c in Category.allCases { db.catRanks[c] = [] }

    func mke(_ id: String, _ title: String, _ person: String, _ date: String) {
        db.evenings[id] = Evening(id: id, title: title, person: person, date: date, stopIds: [])
    }
    @discardableResult
    func mk(_ name: String, _ category: Category, _ eveningId: String, _ bucket: Bucket,
            _ subtype: String? = nil, _ area: String? = nil, _ price: Int? = nil) -> String {
        let id = IDGen.next()
        db.items[id] = Venue(id: id, name: name, category: category, eveningId: eveningId, bucket: bucket, subtype: subtype, area: area, price: price)
        db.evenings[eveningId]?.stopIds.append(id)
        return id
    }

    mke("e1", "Rooftop & ramen", "Maya", "May 3")
    mke("e2", "Museum, then martinis", "Sam", "Apr 19")
    mke("e3", "Park day & pastries", "Jordan", "Apr 6")

    let ippudo    = mk("Ippudo", .dinner, "e1", .loved, "Ramen", "Hayes Valley, SF", 2)
    let westlight = mk("Westlight", .drinks, "e1", .loved, "Cocktail bar", "Williamsburg, BK", 3)
    let sfmoma    = mk("SFMOMA", .activity, "e2", .loved, "Museum", "SoMa, SF", 2)
    let trickdog  = mk("Trick Dog", .drinks, "e2", .fine, "Cocktail bar", "Mission, SF", 3)
    let tartine   = mk("Tartine", .other, "e2", .loved, "Bakery", "Mission, SF", 2)
    let dolores   = mk("Dolores Park", .activity, "e3", .loved, "Outdoors", "Mission, SF", 1)
    let reveille  = mk("Reveille", .coffee, "e3", .fine, "Cafe", "Jackson Sq, SF", 1)

    db.catRanks[.dinner] = [ippudo]
    db.catRanks[.drinks] = [westlight, trickdog]
    db.catRanks[.club] = []
    db.catRanks[.activity] = [dolores, sfmoma]
    db.catRanks[.coffee] = [reveille]
    db.catRanks[.other] = [tartine]

    db.highlights = [westlight, tartine, dolores]
    db.eveningRank = ["e1", "e2", "e3"]
    db.eveningBucket = ["e1": .loved, "e2": .loved, "e3": .fine]

    return db
}

func formatDateLabel(_ s: String) -> String {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return s }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return s }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    guard let date = Calendar.current.date(from: comps) else { return s }
    let f = DateFormatter()
    f.dateFormat = "MMM d"
    return f.string(from: date)
}

func priceStr(_ p: Int?) -> String {
    guard let p = p, p > 0 else { return "" }
    return String(repeating: "$", count: max(1, min(4, p)))
}

func todayLabel() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: Date())
}

/// Where a time falls in a night's order. After-midnight times (before 5:00) sort after
/// the rest of the night, so 1:00 AM comes after 11:00 PM. Every timeline sort uses this.
func nightTimelineKey(_ minutes: Int) -> Int {
    minutes < 5 * 60 ? minutes + 24 * 60 : minutes
}
