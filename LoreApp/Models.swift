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

let BANDS: [Bucket: Band] = [
    .loved: Band(key: .loved, label: "Loved it", hi: 10.0, lo: 7.0, color: Theme.rose),
    .fine:  Band(key: .fine, label: "It was fine", hi: 6.9, lo: 4.0, color: Theme.amber),
    .meh:   Band(key: .meh, label: "Not great", hi: 3.9, lo: 1.0, color: Theme.muted),
]

func bandForScore(_ s: Double?) -> Band {
    guard let s = s else { return BANDS[.fine]! }
    if s >= 7 { return BANDS[.loved]! }
    if s >= 4 { return BANDS[.fine]! }
    return BANDS[.meh]!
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
}

struct Evening: Identifiable, Codable {
    let id: String
    var title: String
    var person: String
    var date: String
    var stopIds: [String]
}

/// A Lore account tagged on a night, or on one of its stops. `stopId` is nil
/// for the whole night; otherwise the stop's venue id on a local night, or its
/// `stops.id` on a tag read back from the server.
struct NightTag: Hashable {
    let friend: SBFriend
    let stopId: String?
}

final class IDGen {
    static var n = 1000
    static func next() -> String { n += 1; return "id\(n)" }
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
func computeScores(_ ordered: [(id: String, bucket: Bucket)]) -> [String: Double] {
    var counts: [Bucket: Int] = [.loved: 0, .fine: 0, .meh: 0]
    for it in ordered { counts[it.bucket, default: 0] += 1 }
    var seen: [Bucket: Int] = [.loved: 0, .fine: 0, .meh: 0]
    var out: [String: Double] = [:]
    for it in ordered {
        let band = BANDS[it.bucket]!
        let k = counts[it.bucket] ?? 1
        let j = seen[it.bucket] ?? 0
        seen[it.bucket] = j + 1
        let score = k <= 1 ? band.hi : band.hi - (band.hi - band.lo) * (Double(j) / Double(k))
        out[it.id] = (score * 10).rounded() / 10
    }
    return out
}

/// [start, end) range for a bucket within an ordered list.
func bucketRange(_ ordered: [(id: String, bucket: Bucket)], _ bucket: Bucket) -> (Int, Int) {
    let r = bucket.rank
    var start = 0, end = 0
    for it in ordered {
        let ir = it.bucket.rank
        if ir < r { start += 1 }
        if ir <= r { end += 1 }
    }
    return (start, end)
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
