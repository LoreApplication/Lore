import SwiftUI
import LoreCore

// The plain models (Category, Bucket, Venue, Evening, AppDatabase...) and the score helpers
// live in the LoreCore package (Packages/LoreCore). This file keeps the parts that need
// SwiftUI (`Band` has a `Color`) and the sample data.

/// `Category` is also the name of an Objective-C runtime type that Foundation brings in.
/// While `Category` was declared in this module it hid that one; now that it lives in
/// LoreCore, this alias keeps every plain `Category` in the app meaning Lore's.
typealias Category = LoreCore.Category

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

final class IDGen {
    static func next() -> String { UUID().uuidString.lowercased() }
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
