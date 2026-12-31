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
    public var emptyLine: String { "Rank a few \(plural) and your top 10 shows up here." }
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

    /// The stop a Lists row re-ranks: the visit the shelf shows (`spot.venueId`). A place visited
    /// on several nights is listed once, at its best-ranked visit, so that is the ranking the row
    /// stands for. Nil when re-rank is off, or the stop isn't in the rankings.
    public static func rerankStopId(for spot: ListShelfSpot, db: AppDatabase, rerankEnabled: Bool) -> String? {
        guard rerankEnabled, db.items[spot.venueId] != nil else { return nil }
        return spot.venueId
    }

    /// True when Lists should show Re-rank: re-rank is on, and this shelf has a place that can be re-ranked.
    public static func offersRerank(on shelf: ListShelf, db: AppDatabase, rerankEnabled: Bool) -> Bool {
        shelf.spots.contains { rerankStopId(for: $0, db: db, rerankEnabled: rerankEnabled) != nil }
    }

    /// The same place, whatever the case, accents or spacing ("Bar  pisellino" = "Bar Pisellino").
    public static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// What VoiceOver reads for a row: "1, Bar Pisellino, West Village, 9.4". `scoreText` is what the
    /// row shows (a number, or Loved it / It was fine / Not great while scores are hidden); a
    /// missing area, history or score is left out.
    public static func spokenRow(_ spot: ListShelfSpot, history: String? = nil, scoreText: String?) -> String {
        [String(spot.rank), spot.name, spot.area, history, scoreText].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

// MARK: - Your nights at a place

/// What a place on Lists remembers: how many of your own nights were there, and the last one.
/// Friends' nights never count here: the tab is yours.
public struct ListPlaceHistory: Equatable, Sendable {
    public let nights: Int
    /// The last night's stored day and name.
    public let lastDate: String
    public let lastTitle: String

    /// From a place's nights, newest first (`PlaceIndex.visits`). Nil with none of yours.
    public static func make(_ visits: [PlaceVisit]) -> ListPlaceHistory? {
        let yours = visits.filter(\.night.isYours)
        guard let last = yours.first else { return nil }
        return ListPlaceHistory(nights: yours.count, lastDate: last.night.date,
                                lastTitle: UserLists.cleanName(last.night.title))
    }

    /// Under a place's name: "3 nights, last Dec 18", or "1 night, Dec 18".
    public func line(now: Date = Date(), calendar: Calendar = .current) -> String {
        let count = nights == 1 ? "1 night" : "\(nights) nights"
        guard let day = day(now: now, calendar: calendar) else { return count }
        return nights == 1 ? "\(count), \(day)" : "\(count), last \(day)"
    }

    /// Under the map, for the pin tapped: "Last there Dec 18 · WV Holiday Bar Crawl".
    public func lastLine(now: Date = Date(), calendar: Calendar = .current) -> String {
        let when = day(now: now, calendar: calendar).map { "Last there \($0)" }
        return [when, lastTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// "Dec 18", with its year when that isn't this one. Nil when it can't be read.
    private func day(now: Date, calendar: Calendar) -> String? {
        guard let date = storedDayDate(String(lastDate.prefix(10)), timeZone: calendar.timeZone) else { return nil }
        let stored = storedDayCalendar(timeZone: calendar.timeZone)
        let sameYear = stored.component(.year, from: date) == stored.component(.year, from: now)
        return DateLabelFormatters.shared.string(date, sameYear ? "MMM d" : "MMM d, yyyy",
                                                 locale: Locale(identifier: "en_US_POSIX"), calendar: stored)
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

/// The part of the map that shows, in points: from the status bar down to where its foot fades into the
/// page. Apple's Maps logo and Legal link, and the button that opens the map, have the foot of it,
/// `marks` tall.
public struct ListsMapArea: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let marks: Double

    /// How far a pin's center keeps from the top and sides, and from the marks. Both are more than
    /// half the biggest pin (`ListsMap.pinSide`).
    public static let edge = 18.0
    public static let marksEdge = 14.0

    public init(width: Double, height: Double, marks: Double) {
        // Before the first layout there's no size yet.
        self.width = width.isFinite ? max(1, width) : 1
        self.height = height.isFinite ? max(1, height) : 1
        self.marks = marks
    }

    /// Where a pin's center can be. The middle, on a map too small for any room.
    private var roomX: ClosedRange<Double> {
        width > 2 * Self.edge ? Self.edge...(width - Self.edge) : (width / 2)...(width / 2)
    }
    private var roomY: ClosedRange<Double> {
        let foot = height - marks - Self.marksEdge
        return foot > Self.edge ? Self.edge...foot : (height / 2)...(height / 2)
    }

    var roomWidth: Double { max(1, roomX.upperBound - roomX.lowerBound) }
    var roomHeight: Double { max(1, roomY.upperBound - roomY.lowerBound) }
    var middleX: Double { (roomX.lowerBound + roomX.upperBound) / 2 }
    var middleY: Double { (roomY.lowerBound + roomY.upperBound) / 2 }

    /// The closest place to `x` or `y` that a pin's center can be.
    func pinX(_ x: Double) -> Double { min(max(x, roomX.lowerBound), roomX.upperBound) }
    func pinY(_ y: Double) -> Double { min(max(y, roomY.lowerBound), roomY.upperBound) }
}

/// Places on the flat map, in points from the area's top left, framed so every pin is in its room.
/// Mercator, like Apple's map.
struct ListsMapProjection {
    /// Room left around the pins, as a share of their spread.
    static let slack = 1.1

    private let area: ListsMapArea
    /// Points per degree of longitude.
    private let scale: Double
    /// The longitude and the Mercator latitude at the area's top left.
    private let left: Double
    private let top: Double

    init?(fitting pins: [ListsMapPin], in area: ListsMapArea) {
        let xs = pins.map(\.longitude), ys = pins.map { Self.mercator($0.latitude) }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        // Never closer than `ListsMap.minimumSpan`, which is also what frames a single pin.
        let middle = Self.latitude((minY + maxY) / 2)
        let closest = area.height * max(cos(middle * .pi / 180), 0.01) / ListsMap.minimumSpan
        let scale = min(closest,
                        area.roomWidth / max((maxX - minX) * Self.slack, 1e-9),
                        area.roomHeight / max((maxY - minY) * Self.slack, 1e-9))
        self.area = area
        self.scale = scale
        left = (minX + maxX) / 2 - area.middleX / scale
        top = (minY + maxY) / 2 + area.middleY / scale
    }

    /// A map showing `region` across the area's width, wherever it was moved to.
    init?(showing region: ListsMapRegion, in area: ListsMapArea) {
        guard region.longitudeDelta.isFinite, region.longitudeDelta > 0 else { return nil }
        self.area = area
        scale = area.width / region.longitudeDelta
        left = region.centerLongitude - region.longitudeDelta / 2
        top = Self.mercator(region.centerLatitude) + area.height / 2 / scale
    }

    /// What's at a point: the other way round from `point`.
    func place(x: Double, y: Double) -> (latitude: Double, longitude: Double) {
        (latitude: Self.latitude(top - y / scale), longitude: left + x / scale)
    }

    func point(latitude: Double, longitude: Double) -> (x: Double, y: Double) {
        (x: (longitude - left) * scale, y: (top - Self.mercator(latitude)) * scale)
    }

    /// What the whole area shows, and the `above` points of map over it, behind the status bar.
    func region(above: Double = 0) -> ListsMapRegion {
        let north = Self.latitude(top + max(0, above) / scale), south = Self.latitude(top - area.height / scale)
        return ListsMapRegion(centerLatitude: (north + south) / 2,
                              centerLongitude: min(180, max(-180, left + area.width / scale / 2)),
                              latitudeDelta: north - south,
                              longitudeDelta: min(360, area.width / scale))
    }

    private static func mercator(_ latitude: Double) -> Double {
        asinh(tan(min(85, max(-85, latitude)) * .pi / 180)) * 180 / .pi
    }

    private static func latitude(_ mercator: Double) -> Double {
        atan(sinh(mercator * .pi / 180)) * 180 / .pi
    }
}

public enum ListsMap {
    /// How much of the folded map shows under the status bar, on every phone. Taller at accessibility
    /// sizes, with the words around it.
    public static func stripHeight(accessibilityText: Bool) -> Double { accessibilityText ? 240 : 200 }

    /// How much of `visible` (the page between the status bar and the nav) the open map takes. The list's
    /// start stays on screen under it.
    public static let openShare = 0.7

    /// The open map's height: never shorter than the folded one.
    public static func openHeight(visible: Double, accessibilityText: Bool) -> Double {
        let strip = stripHeight(accessibilityText: accessibilityText)
        return visible.isFinite ? max(strip, (visible * openShare).rounded()) : strip
    }

    /// The map for the category on screen. Its pins are that category's own, never another's, so
    /// their numbers always match the rows under it. A category with no locations keeps the map
    /// where another one's places are, with no pins. Nil (the map hides) when no ranked place has
    /// a location.
    /// `above` is how much more map there is over `area`, behind the status bar, where no pin goes.
    public static func scene(_ shelves: [ListShelf], selected: ListShelfKind?, in area: ListsMapArea,
                             above: Double = 0) -> ListsMapScene? {
        guard let framed = shelfForMap(shelves, preferred: selected),
              let region = ListsMapProjection(fitting: pins(for: framed), in: area)?.region(above: above)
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

    /// How wide a pin is drawn, outline and all, in points: small enough for ten apart on the strip.
    public static func pinSide(_ number: Int) -> Double { number == 1 ? 24 : 20 }

    /// The map between two pins pushed apart, so none touch.
    public static let pinSpace = 2.0

    /// The closest the centers of the pins numbered `a` and `b` get, in points.
    public static func pinGap(_ a: Int, _ b: Int) -> Double { (pinSide(a) + pinSide(b)) / 2 + pinSpace }

    /// Small moves that keep every pin whole on the map in `area`: places a block apart drew one pin
    /// on top of the other, hiding its number. Pins closer than their `pinGap` are pushed apart
    /// evenly along the line between them, and never out of the area's pin room, so a pushed
    /// pin can't land on Apple's marks either. The rest stay put and aren't in the answer. Keyed by
    /// `venueId`.
    public static func nudges(for pins: [ListsMapPin], in area: ListsMapArea) -> [String: Nudge] {
        guard let map = ListsMapProjection(fitting: pins, in: area) else { return [:] }
        return nudges(for: pins, on: map, keptIn: area)
    }

    /// The pins where they're drawn: each at its place, moved just enough that none touch. `shown` is
    /// what the map shows once it has been moved or zoomed, when only the pins' own spacing counts; nil is
    /// the map as `scene` framed it.
    public static func drawnPins(_ pins: [ListsMapPin], in area: ListsMapArea, shown: ListsMapRegion? = nil) -> [ListsMapPin] {
        guard let map = shown.map({ ListsMapProjection(showing: $0, in: area) }) ?? ListsMapProjection(fitting: pins, in: area)
        else { return pins }
        let moves = nudges(for: pins, on: map, keptIn: shown == nil ? area : nil)
        return pins.map { pin in
            guard let move = moves[pin.venueId] else { return pin }
            let at = map.point(latitude: pin.latitude, longitude: pin.longitude)
            let to = map.place(x: at.x + move.dx, y: at.y + move.dy)
            return ListsMapPin(number: pin.number, venueId: pin.venueId, name: pin.name,
                               latitude: to.latitude, longitude: to.longitude)
        }
    }

    private static func nudges(for pins: [ListsMapPin], on map: ListsMapProjection,
                               keptIn area: ListsMapArea?) -> [String: Nudge] {
        guard pins.count > 1 else { return [:] }
        let start = pins.map { map.point(latitude: $0.latitude, longitude: $0.longitude) }
        var spots = start
        /// Back inside the room. What a pin on its edge can't move outward it moves along the edge
        /// instead, so a straight line of pins folds rather than piling up there.
        func keepInside(_ i: Int) {
            guard let area else { return }
            let side = i.isMultiple(of: 2) ? 1.0 : -1.0
            let x = area.pinX(spots[i].x), y = area.pinY(spots[i].y)
            let lostX = abs(spots[i].x - x), lostY = abs(spots[i].y - y)
            spots[i] = (x: area.pinX(x + lostY * side), y: area.pinY(y + lostX * side))
        }
        for _ in 0..<400 {
            var moved = false
            for i in spots.indices {
                for j in spots.indices where j > i {
                    let gap = pinGap(pins[i].number, pins[j].number)
                    var dx = spots[j].x - spots[i].x
                    var dy = spots[j].y - spots[i].y
                    var distance = (dx * dx + dy * dy).squareRoot()
                    guard distance < gap - 0.01 else { continue }
                    // The same spot twice: side by side.
                    if distance < 0.001 { dx = 1; dy = 0; distance = 0.001 }
                    let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
                    let push = (gap - distance) / 2
                    spots[i].x -= dx / length * push
                    spots[i].y -= dy / length * push
                    spots[j].x += dx / length * push
                    spots[j].y += dy / length * push
                    keepInside(i)
                    keepInside(j)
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

// MARK: - The page as it scrolls

public enum ListsPage {
    /// How far the page scrolls before the ground behind the clock and battery is solid: before the
    /// first pin, chip or row gets there.
    public static let backingDistance = 12.0
    /// The same with the map at the top, which has its own shade behind the clock: slower, so the map
    /// doesn't snap to a solid bar.
    public static let mapBackingDistance = 40.0

    /// How solid that ground is, 0 to 1, with the page scrolled down by `offset`. Clear at rest and
    /// when pulled down past the top, when nothing is behind the status bar.
    public static func statusBarBacking(offset: Double, overMap: Bool = false) -> Double {
        guard offset.isFinite else { return 0 }
        return min(1, max(0, offset / (overMap ? mapBackingDistance : backingDistance)))
    }

    /// Where the page scrolls when another category's menu takes this one's place, or nil to stay
    /// exactly where it is. `menuTop` is the offset with the chips just under the status bar;
    /// `oldFoot` and `newFoot` are how far down the page each menu ends.
    ///
    /// It stays when the chips are in view, and when the new menu still fills the screen as the old
    /// one did. Otherwise a shorter menu would end above the screen or partway up it, with what was
    /// under it pulled into its place: the page goes to that menu's start instead.
    public static func offsetAfterSwitch(offset: Double, visibleHeight: Double, menuTop: Double,
                                         oldFoot: Double, newFoot: Double) -> Double? {
        guard offset > menuTop, newFoot < min(oldFoot, offset + visibleHeight) else { return nil }
        return menuTop
    }

    /// The least the page's content is tall while there are categories to switch between: enough for
    /// the chips to stay under the status bar whichever is up. Without it, a short menu left the page
    /// too short for where it was scrolled, and it dropped back.
    public static func minimumHeight(menuTop: Double, visibleHeight: Double, categories: Int) -> Double {
        categories > 1 ? menuTop + visibleHeight : 0
    }
}

// MARK: - Saved

public enum ListsSaved {
    /// Whether Lists has the row: something is saved, or was imported and waits in Review, or the saved
    /// places couldn't be read.
    public static func isShown(rows: Int, failed: Bool, inReview: Int) -> Bool { rows > 0 || failed || inReview > 0 }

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
