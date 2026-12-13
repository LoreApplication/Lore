import Foundation

// The Together card on a friend's profile: how many nights you've been out together, and how
// alike your taste is in the spots you've both been to. Worked out on the phone from what is
// loaded (your library, and the friend's nights the profile has fetched so far). A later server
// call can replace it; the app reads these numbers through one provider, so only that changes.

// MARK: - Nights together

/// Counts the nights you and a friend were out together. One night counts once, whichever way
/// it is known:
/// - `myNightsTaggingThem`: your nights that tag them (the night or one of its stops).
/// - `theirNightsTaggingMe`: their loaded nights that tag you.
/// - `myCopySources`: for each of your "Rank it too" copies, the friend's night it was ranked
///   from (`nights.tagged_from_night_id`), by your copy's id.
/// - `theirNightIds`: their loaded nights. A copy counts when its original is one of these.
///
/// A copy and its original are the same night, so your copy of a night that tagged you counts
/// once, and so does a copy you also tagged them on.
public func togetherNightCount(myNightsTaggingThem: [String], theirNightsTaggingMe: [String],
                               myCopySources: [String: String], theirNightIds: [String]) -> Int {
    togetherNightIds(myNightsTaggingThem: myNightsTaggingThem, theirNightsTaggingMe: theirNightsTaggingMe,
                     myCopySources: myCopySources, theirNightIds: theirNightIds).count
}

/// The nights behind `togetherNightCount`, lowercased: the friend's night id for a copy or a
/// night of theirs, your night's id for one of yours.
public func togetherNightIds(myNightsTaggingThem: [String], theirNightsTaggingMe: [String],
                             myCopySources: [String: String], theirNightIds: [String]) -> Set<String> {
    let sources = Dictionary(myCopySources.map { ($0.key.lowercased(), $0.value.lowercased()) },
                             uniquingKeysWith: { first, _ in first })
    let theirs = Set(theirNightIds.map { $0.lowercased() })
    var out = Set<String>()
    for id in theirNightsTaggingMe { out.insert(id.lowercased()) }
    for (_, source) in sources where theirs.contains(source) { out.insert(source) }
    for id in myNightsTaggingThem {
        let key = id.lowercased()
        out.insert(sources[key] ?? key)
    }
    return out
}

// MARK: - Taste match

/// A spot someone ranked, for taste match: its name and area, and the band they put it in
/// (`Bucket`). A spot with no band isn't compared.
public struct TasteSpot: Equatable {
    public let name: String
    public let area: String?
    public let bucket: Bucket?

    public init(name: String, area: String?, bucket: Bucket?) {
        self.name = name
        self.area = area
        self.bucket = bucket
    }
}

/// How alike two people's taste is, over the spots both have ranked.
public struct TasteMatch: Equatable {
    /// Spots both have ranked (matched by name and area).
    public let matched: Int
    /// Of those, the ones both put in the same band.
    public let sameBand: Int
    /// Spots both loved, as you named them: the most visited first (your visits plus theirs),
    /// then by name, so the same lists always give the same order.
    public let bothLoved: [String]

    public init(matched: Int, sameBand: Int, bothLoved: [String]) {
        self.matched = matched
        self.sameBand = sameBand
        self.bothLoved = bothLoved
    }

    /// The ring is hidden below this many shared spots: two can't say much about taste.
    public static let minimumMatched = 3

    /// The share of shared spots in the same band, 0 to 100, rounded. Nil (no ring) under
    /// `minimumMatched` shared spots.
    public var percent: Int? {
        guard matched >= Self.minimumMatched else { return nil }
        return Int((Double(sameBand) / Double(matched) * 100).rounded())
    }
}

/// A spot's matching key: the name and the area, lowercased, without accents, punctuation or
/// extra spaces ("Los Tacos No. 1", "Chelsea Market" → "los tacos no 1", "chelsea market").
public func tasteKey(_ text: String?) -> String {
    guard let text else { return "" }
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                              locale: Locale(identifier: "en_US_POSIX"))
        .lowercased()
        .replacingOccurrences(of: "&", with: " and ")
    let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    return String(cleaned).split(separator: " ").joined(separator: " ")
}

/// Compares your ranked spots with a friend's. Two spots are the same place when their names
/// match (`tasteKey`) and so do their areas; a spot with no area matches that name in any
/// area, since older stops were saved without one. A place ranked more than once counts once,
/// at its best band. Spots without a band are skipped. `bothLoved` is sorted by
/// `sortedBothLoved`, never by the order the spots came in (a dictionary's, on the phone).
public func tasteMatch(mine: [TasteSpot], theirs: [TasteSpot]) -> TasteMatch {
    struct Place {
        var name: String
        var area: String
        var bucket: Bucket
        var visits: Int
    }
    func collapse(_ spots: [TasteSpot]) -> [Place] {
        var places: [Place] = []
        var index: [String: Int] = [:]
        for spot in spots {
            guard let bucket = spot.bucket else { continue }
            let name = tasteKey(spot.name)
            guard !name.isEmpty else { continue }
            let area = tasteKey(spot.area)
            let key = name + "|" + area
            if let i = index[key] {
                if bucket.rank < places[i].bucket.rank { places[i].bucket = bucket }
                places[i].visits += 1
            } else {
                index[key] = places.count
                places.append(Place(name: spot.name, area: area, bucket: bucket, visits: 1))
            }
        }
        return places
    }
    let theirPlaces = collapse(theirs)
    var matched = 0, same = 0
    var loved: [(name: String, visits: Int)] = []
    var used = Set<Int>()
    for place in collapse(mine) {
        let key = tasteKey(place.name)
        guard let j = theirPlaces.indices.first(where: { j in
            !used.contains(j) && tasteKey(theirPlaces[j].name) == key
                && (place.area.isEmpty || theirPlaces[j].area.isEmpty || place.area == theirPlaces[j].area)
        }) else { continue }
        used.insert(j)
        matched += 1
        if theirPlaces[j].bucket == place.bucket {
            same += 1
            if place.bucket == .loved { loved.append((place.name, place.visits + theirPlaces[j].visits)) }
        }
    }
    return TasteMatch(matched: matched, sameBand: same, bothLoved: sortedBothLoved(loved))
}

/// The order of "You both loved …": most visits first (yours plus theirs), then by name
/// (case and accents ignored, then as written), so it is the same on every render.
public func sortedBothLoved(_ places: [(name: String, visits: Int)]) -> [String] {
    places.sorted { a, b in
        if a.visits != b.visits { return a.visits > b.visits }
        let ka = tasteKey(a.name), kb = tasteKey(b.name)
        if ka != kb { return ka < kb }
        return a.name < b.name
    }.map { $0.name }
}

/// "You both loved Dante and Los Tacos No. 1." Up to two names, then "and N more". Nil when
/// you both loved nothing in common.
public func bothLovedLine(_ names: [String]) -> String? {
    switch names.count {
    case 0: return nil
    case 1: return "You both loved \(names[0])."
    case 2: return "You both loved \(names[0]) and \(names[1])."
    default:
        let more = names.count - 2
        return "You both loved \(names[0]), \(names[1]) and \(more) more."
    }
}

// MARK: - The card

/// Everything the Together card shows.
public struct TogetherStats: Equatable {
    public let nightsTogether: Int
    /// Nil while it can't be known (a private account you don't follow).
    public let taste: TasteMatch?

    public init(nightsTogether: Int, taste: TasteMatch?) {
        self.nightsTogether = nightsTogether
        self.taste = taste
    }

    public static let none = TogetherStats(nightsTogether: 0, taste: nil)

    /// "Nights out together", or "Night out together" for one.
    public var nightsLabel: String { nightsTogether == 1 ? "Night out together" : "Nights out together" }

    /// The ring's percentage, or nil to leave the ring off.
    public var ringPercent: Int? { taste?.percent }

    /// The card shows when there's a night together or a taste match to show.
    public var showsCard: Bool { nightsTogether > 0 || ringPercent != nil }
}
