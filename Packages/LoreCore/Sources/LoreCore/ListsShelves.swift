import Foundation

// The Lists tab (Profile v2, "The Menu" in the style of "Map Room"). Pure logic only: which spots
// go on each shelf (bars, restaurants, clubs) and in what order, which one is on screen, what the
// menu and the map say, and how the map frames its pins. The views live in LoreApp/Views/ListsHomeView.swift.
//
// A shelf is one of the user's own ranked lists (the Spots ranking, `AppDatabase.catRanks`):
// bars are the Drinks list, restaurants the Dinner list, clubs the Club list. Nothing here
// compares the user with anyone else.

/// One shelf on the Lists tab, left to right.
public enum ListShelfKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case bars, restaurants, clubs

    public var id: String { rawValue }

    /// The ranked list the shelf shows (a stop's category when it was logged).
    public var category: Category {
        switch self {
        case .bars: return .drinks
        case .restaurants: return .dinner
        case .clubs: return .club
        }
    }

    /// "bars", "restaurants", "clubs".
    public var plural: String { rawValue }

    /// The card's title: "Top bars".
    public var title: String { "Top \(plural)" }

    /// What an empty shelf says: an invitation, never a failure.
    public var emptyLine: String { "Log a few \(plural) and your top 10 shows up here." }
}

/// One place on a shelf.
public struct ListShelfSpot: Equatable, Identifiable, Sendable {
    /// 1 for the best. Ranks are 1, 2, 3... in the list's order, even when two scores are equal.
    public let rank: Int
    /// The local venue id of the best-ranked visit (opens the place page).
    public let venueId: String
    public let name: String
    public let area: String?
    /// The spot's 0–10 score, or nil when it has none.
    public let score: Double?
    public let latitude: Double?
    public let longitude: Double?

    public var id: String { venueId }

    public init(rank: Int, venueId: String, name: String, area: String? = nil, score: Double? = nil,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.rank = rank
        self.venueId = venueId
        self.name = name
        self.area = area
        self.score = score
        self.latitude = latitude
        self.longitude = longitude
    }

    /// True when the spot has a real coordinate to pin.
    public var isLocated: Bool {
        guard let lat = latitude, let lng = longitude else { return false }
        return ListsMap.isUsable(latitude: lat, longitude: lng)
    }
}

/// One shelf: every place on that list, best first, each place once.
public struct ListShelf: Equatable, Identifiable, Sendable {
    public let kind: ListShelfKind
    public let spots: [ListShelfSpot]

    public var id: ListShelfKind { kind }

    public init(kind: ListShelfKind, spots: [ListShelfSpot]) {
        self.kind = kind
        self.spots = spots
    }

    public var isEmpty: Bool { spots.isEmpty }
    public var count: Int { spots.count }

    /// The top 10: the rows on the menu, and what the map pins.
    public var topTen: [ListShelfSpot] { Array(spots.prefix(ListsShelves.topCount)) }

    /// The card's count badge ("10"), or nil on an empty shelf.
    public var countBadge: String? { isEmpty ? nil : "\(count)" }

    /// What VoiceOver reads for the badge: "10 bars", "1 club".
    public var countSpoken: String {
        count == 1 ? "1 \(String(kind.plural.dropLast()))" : "\(count) \(kind.plural)"
    }

    /// "See all 14" when the menu leaves some out. "See list" when every place is already on it:
    /// "See all 3" under all three promised more. Nil on an empty shelf.
    public var seeAllLabel: String? {
        if isEmpty { return nil }
        return count > ListsShelves.topCount ? "See all \(count)" : "See list"
    }
}

public enum ListsShelves {
    /// Rows on the menu and pins on the map ("Your top 10s").
    public static let topCount = 10

    /// The shelf for one kind, from the user's own ranking. Order is the ranked list's
    /// (`catRanks`), best first; equal scores keep that order. A place visited on several nights
    /// shows once, at its best-ranked visit. Ids with no stop behind them are skipped, and so is a
    /// stop you haven't ranked beside ones you have: it has no place in the order yet.
    public static func shelf(_ kind: ListShelfKind, db: AppDatabase, scores: [String: Double]) -> ListShelf {
        var seen: Set<String> = []
        var spots: [ListShelfSpot] = []
        let ids = db.catRanks[kind.category] ?? []
        let anyRanked = ids.contains { db.items[$0]?.bucket != nil }
        for id in ids {
            guard let v = db.items[id], v.bucket != nil || !anyRanked else { continue }
            let key = nameKey(v.name)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let area = v.area?.trimmingCharacters(in: .whitespacesAndNewlines)
            spots.append(ListShelfSpot(rank: spots.count + 1, venueId: v.id,
                                       name: v.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       area: (area?.isEmpty ?? true) ? nil : area,
                                       score: scores[id], latitude: v.latitude, longitude: v.longitude))
        }
        return ListShelf(kind: kind, spots: spots)
    }

    /// Bars, restaurants and clubs, in that order (always all three, empty or not).
    public static func shelves(db: AppDatabase, scores: [String: Double]) -> [ListShelf] {
        ListShelfKind.allCases.map { shelf($0, db: db, scores: scores) }
    }

    /// True when no shelf has anything yet.
    public static func allEmpty(_ shelves: [ListShelf]) -> Bool { shelves.allSatisfy(\.isEmpty) }

    /// The shelf cards that show: a shelf shows once it has 1 ranked place. With nothing ranked
    /// yet, just the first one, as the invitation (with "Log last night →" under it).
    public static func shown(_ shelves: [ListShelf]) -> [ListShelf] {
        let filled = shelves.filter { !$0.isEmpty }
        return filled.isEmpty ? Array(shelves.prefix(1)) : filled
    }

    /// The category on screen, out of the ones that show (`shown`): the one picked, by its chip or
    /// by swiping, else the first. A pick that has gone (its last place was deleted) falls back too.
    /// The chips, the menu and the map all read this, so they can't disagree.
    public static func selected(_ shown: [ListShelf], picked: ListShelfKind?) -> ListShelf? {
        shown.first { $0.kind == picked } ?? shown.first
    }

    /// The empty shelves folded into one line under the cards: "No clubs yet", "No restaurants or
    /// clubs yet". Nil when every shelf has something, or when none does (the one card says it).
    public static func foldedLine(_ shelves: [ListShelf]) -> String? {
        guard !allEmpty(shelves) else { return nil }
        let empty = shelves.filter(\.isEmpty).map(\.kind.plural)
        guard let last = empty.last else { return nil }
        let names = empty.count == 1 ? last : empty.dropLast().joined(separator: ", ") + " or " + last
        return "No \(names) yet"
    }

    /// The same place, whatever the case, accents or spacing ("Bar  pisellino" = "Bar Pisellino").
    public static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// What VoiceOver reads for a row: "1, Bar Pisellino, West Village, 9.4". `scoreText` is what the
    /// row shows (a number, or Loved it / It was fine / Not great while scores are hidden); a
    /// missing area or score is left out.
    public static func spokenRow(_ spot: ListShelfSpot, scoreText: String?) -> String {
        [String(spot.rank), spot.name, spot.area, scoreText].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

// MARK: - The map

/// One numbered pin: the spot's rank on its shelf.
public struct ListsMapPin: Equatable, Identifiable, Sendable {
    public let number: Int
    public let venueId: String
    public let name: String
    public let latitude: Double
    public let longitude: Double

    public var id: String { venueId }

    /// What VoiceOver reads: "1, Bar Pisellino".
    public var accessibilityLabel: String { "\(number), \(name)" }

    public init(number: Int, venueId: String, name: String, latitude: Double, longitude: Double) {
        self.number = number
        self.venueId = venueId
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A map region: center and span in degrees.
public struct ListsMapRegion: Equatable, Sendable {
    public let centerLatitude: Double
    public let centerLongitude: Double
    public let latitudeDelta: Double
    public let longitudeDelta: Double

    public init(centerLatitude: Double, centerLongitude: Double, latitudeDelta: Double, longitudeDelta: Double) {
        self.centerLatitude = centerLatitude
        self.centerLongitude = centerLongitude
        self.latitudeDelta = latitudeDelta
        self.longitudeDelta = longitudeDelta
    }
}

/// What the map shows for the category on screen: its numbered pins, and where it's framed.
public struct ListsMapScene: Equatable, Sendable {
    public let pins: [ListsMapPin]
    public let region: ListsMapRegion

    public init(pins: [ListsMapPin], region: ListsMapRegion) {
        self.pins = pins
        self.region = region
    }
}

public enum ListsMap {
    /// The map behind the status bar takes this much of the screen's height, within limits: enough
    /// left over the menu on a small phone, and not a wall of map on a big one.
    public static let screenShare = 0.4
    public static let minimumHeight = 250.0
    public static let maximumHeight = 400.0

    public static func height(screen: Double) -> Double {
        guard screen.isFinite else { return minimumHeight }
        return min(maximumHeight, max(minimumHeight, screen * screenShare))
    }

    /// The map for the category on screen. Its pins are that category's own, never another's, so
    /// their numbers always match the rows under it. A category with no locations keeps the map
    /// where another one's places are, with no pins. Nil (the map hides) when no ranked place has
    /// a location.
    public static func scene(_ shelves: [ListShelf], selected: ListShelfKind?) -> ListsMapScene? {
        guard let framed = shelfForMap(shelves, preferred: selected), let region = region(for: pins(for: framed))
        else { return nil }
        let own = shelves.first { $0.kind == selected } ?? framed
        return ListsMapScene(pins: pins(for: own), region: region)
    }

    /// Room around the pins, as a share of their spread, so none sits on the map's edge.
    public static let padding = 1.6
    /// The tightest the map zooms (about 1.3 km of latitude), so one pin isn't street level.
    public static let minimumSpan = 0.012

    /// A coordinate worth pinning: in range and not the 0,0 an unresolved place can carry.
    public static func isUsable(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && !(latitude == 0 && longitude == 0)
    }

    /// The shelf's top 10 that have a location, each numbered with its rank on the shelf (so
    /// a pin's number matches the card's row even when a place in between has no location).
    public static func pins(for shelf: ListShelf) -> [ListsMapPin] {
        shelf.topTen.compactMap { spot in
            guard spot.isLocated, let lat = spot.latitude, let lng = spot.longitude else { return nil }
            return ListsMapPin(number: spot.rank, venueId: spot.venueId, name: spot.name,
                               latitude: lat, longitude: lng)
        }
    }

    /// The shelf the map is framed on: the one asked for (the category on screen) when it has a
    /// pin, else the first shelf that has one, else nil (the map hides).
    public static func shelfForMap(_ shelves: [ListShelf], preferred: ListShelfKind?) -> ListShelf? {
        if let preferred, let shelf = shelves.first(where: { $0.kind == preferred }), !pins(for: shelf).isEmpty {
            return shelf
        }
        return shelves.first { !pins(for: $0).isEmpty }
    }

    /// A region that fits every pin with some room around them, or nil with no pins.
    public static func region(for pins: [ListsMapPin]) -> ListsMapRegion? {
        guard let first = pins.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLng = first.longitude, maxLng = first.longitude
        for p in pins.dropFirst() {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude)
        }
        return ListsMapRegion(centerLatitude: (minLat + maxLat) / 2,
                              centerLongitude: (minLng + maxLng) / 2,
                              latitudeDelta: min(180, max(minimumSpan, (maxLat - minLat) * padding)),
                              longitudeDelta: min(360, max(minimumSpan, (maxLng - minLng) * padding)))
    }

    /// How far a pin moves from its place, in points: right and down are positive.
    public struct Nudge: Equatable, Sendable {
        public let dx: Double
        public let dy: Double
    }

    /// The closest two pins' centers get, in points: near enough to touch, with both numbers in view.
    public static let pinGap = 21.0

    /// Small moves that keep every pin's number readable on a map `width` x `height` points:
    /// places a block apart drew one pin on top of the other, hiding its number. Pins closer than
    /// `pinGap` are pushed apart evenly along the line between them; the rest stay put and aren't
    /// in the answer. Keyed by `venueId`.
    public static func nudges(for pins: [ListsMapPin], width: Double, height: Double) -> [String: Nudge] {
        guard pins.count > 1, let region = region(for: pins), width > 0, height > 0 else { return [:] }
        // Points per degree of latitude. A degree of longitude is shorter by cos(latitude), and
        // the map shows the whole region, so the tighter side sets the scale.
        let squeeze = max(cos(region.centerLatitude * .pi / 180), 0.01)
        let scale = min(height / region.latitudeDelta, width / (region.longitudeDelta * squeeze))
        let start: [(x: Double, y: Double)] = pins.map { pin in
            (x: (pin.longitude - region.centerLongitude) * squeeze * scale,
             y: (region.centerLatitude - pin.latitude) * scale)
        }
        var spots = start
        for _ in 0..<200 {
            var moved = false
            for i in spots.indices {
                for j in spots.indices where j > i {
                    var dx = spots[j].x - spots[i].x
                    var dy = spots[j].y - spots[i].y
                    var distance = (dx * dx + dy * dy).squareRoot()
                    guard distance < pinGap - 0.01 else { continue }
                    // The same spot twice: side by side.
                    if distance < 0.001 { dx = 1; dy = 0; distance = 0.001 }
                    let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
                    let push = (pinGap - distance) / 2
                    spots[i].x -= dx / length * push
                    spots[i].y -= dy / length * push
                    spots[j].x += dx / length * push
                    spots[j].y += dy / length * push
                    moved = true
                }
            }
            if !moved { break }
        }
        var out: [String: Nudge] = [:]
        for (i, pin) in pins.enumerated() {
            let dx = spots[i].x - start[i].x, dy = spots[i].y - start[i].y
            if abs(dx) > 0.01 || abs(dy) > 0.01 { out[pin.venueId] = Nudge(dx: dx, dy: dy) }
        }
        return out
    }

    /// What VoiceOver reads for the map as a whole: "Map of your top bars, 4 pinned".
    public static func accessibilitySummary(_ shelf: ListShelf) -> String {
        let n = pins(for: shelf).count
        return "Map of your top \(shelf.kind.plural), \(n == 0 ? "none" : "\(n)") pinned"
    }
}

// MARK: - Saved

public enum ListsSaved {
    /// The Want to try row's count ("18"), or nil when there are none or it isn't known yet:
    /// no "0" sitting there like a to-do.
    public static func wantToTryCount(_ openCount: Int?) -> String? {
        guard let openCount, openCount > 0 else { return nil }
        return "\(openCount)"
    }

    /// The line under "Want to try".
    public static func wantToTrySubtitle(_ openCount: Int?) -> String {
        guard let openCount, openCount > 0 else { return "Places you want to go" }
        return "Places you saved"
    }

    /// What VoiceOver reads for the row: "Want to try, 18 places".
    public static func wantToTrySpoken(_ openCount: Int?) -> String {
        guard let openCount, openCount > 0 else { return "Want to try" }
        return openCount == 1 ? "Want to try, 1 place" : "Want to try, \(openCount) places"
    }
}
