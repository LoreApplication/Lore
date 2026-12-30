import Foundation

// The place page: everything Lore knows about one place, opened from Lists, Want to try, your top
// 10s and search. Pure logic only: which nights were at this place (two bars with one name are
// never mixed), which of them this person may see, which photos lead, and what shows when a part
// is empty. The views are LoreApp/Views/PlacePageView.swift; loading is LoreApp/PlaceNights.swift.

// MARK: - A place

/// A place to open: a name, and whatever else is known about where it is.
public struct PlaceRef: Equatable, Hashable, Identifiable, Sendable {
    public let name: String
    /// A place id, when the source has one. Most don't (iOS 17's MapKit has none).
    public let placeId: String?
    /// Both or neither, and always a real spot.
    public let latitude: Double?
    public let longitude: Double?
    /// "West Village", when the source knows it.
    public let area: String?
    /// Your own stop it was opened from: that visit always belongs, wherever it was saved.
    public let stopId: String?
    /// Someone's home: no map, no Maps link and no Save, and never matched to anywhere else.
    public let isPrivate: Bool

    public init(name: String, placeId: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                area: String? = nil, stopId: String? = nil, isPrivate: Bool = false) {
        self.name = UserLists.cleanName(name)
        self.placeId = placeId.flatMap { $0.isEmpty ? nil : $0 }
        if !isPrivate, let latitude, let longitude, ListsMap.isUsable(latitude: latitude, longitude: longitude) {
            self.latitude = latitude
            self.longitude = longitude
        } else {
            self.latitude = nil
            self.longitude = nil
        }
        let cleanArea = area.map(UserLists.cleanName)
        self.area = (cleanArea?.isEmpty ?? true) ? nil : cleanArea
        self.stopId = stopId
        self.isPrivate = isPrivate
    }

    public var coordinate: ExploreCoordinate? {
        guard let latitude, let longitude else { return nil }
        return ExploreCoordinate(latitude: latitude, longitude: longitude)
    }

    /// One key per place, for its photo on a list.
    public var id: String {
        let spot = coordinate.map { String(format: "%.4f,%.4f", $0.latitude, $0.longitude) } ?? ""
        return [PlaceMatch.key(name), placeId ?? "", spot, stopId ?? ""].joined(separator: "|")
    }
}

// MARK: - Nights

/// One stop of a night, as matching needs it.
public struct PlaceStop: Equatable, Codable, Sendable {
    public let stopId: String?
    /// Its place in the night.
    public let order: Int
    public let name: String
    /// The stored category ("Drinks") and subtype ("Wine bar").
    public let category: String?
    public let subtype: String?
    public let area: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(stopId: String?, order: Int, name: String, category: String? = nil, subtype: String? = nil,
                area: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.stopId = stopId
        self.order = order
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isPrivate: Bool { PrivatePlace.isPrivate(subtype: subtype) }

    public var coordinate: ExploreCoordinate? {
        guard let latitude, let longitude else { return nil }
        let c = ExploreCoordinate(latitude: latitude, longitude: longitude)
        return c.isValid ? c : nil
    }
}

/// A night, yours or a friend's.
public struct PlaceNight: Equatable, Codable, Identifiable, Sendable {
    public struct Owner: Equatable, Codable, Sendable {
        public let id: String
        public let name: String
        public let photoURL: String?

        public init(id: String, name: String, photoURL: String? = nil) {
            self.id = id
            self.name = name
            self.photoURL = photoURL
        }
    }

    public let id: String
    /// Nil on your own night.
    public let owner: Owner?
    public let title: String
    /// Stored "yyyy-MM-dd".
    public let date: String
    /// "Only me".
    public let isPrivate: Bool
    public let stops: [PlaceStop]
    /// The whole night was one stop, so a photo of the night is a photo of the place.
    public let isOneStop: Bool

    public init(id: String, owner: Owner?, title: String, date: String, isPrivate: Bool = false,
                stops: [PlaceStop]) {
        self.init(id: id, owner: owner, title: title, date: date, isPrivate: isPrivate, stops: stops,
                  isOneStop: stops.count == 1)
    }

    init(id: String, owner: Owner?, title: String, date: String, isPrivate: Bool, stops: [PlaceStop],
         isOneStop: Bool) {
        self.id = id
        self.owner = owner
        self.title = title
        self.date = date
        self.isPrivate = isPrivate
        self.stops = stops
        self.isOneStop = isOneStop
    }

    public var isYours: Bool { owner == nil }

    /// Your own nights, from the library on this phone.
    public static func own(_ db: AppDatabase) -> [PlaceNight] {
        db.evenings.values.map { ev in
            let stops = ev.stopIds.enumerated().compactMap { order, id -> PlaceStop? in
                guard let v = db.items[id] else { return nil }
                return PlaceStop(stopId: v.id, order: order, name: v.name, category: v.category.rawValue,
                                 subtype: v.subtype, area: v.area, latitude: v.latitude, longitude: v.longitude)
            }
            return PlaceNight(id: ev.id, owner: nil, title: ev.title, date: ev.date, stops: stops)
        }
    }
}

/// A night at the place, with its stops there.
public struct PlaceVisit: Equatable, Identifiable, Sendable {
    public let night: PlaceNight
    public let stops: [PlaceStop]
    public var id: String { night.id }

    public init(night: PlaceNight, stops: [PlaceStop]) {
        self.night = night
        self.stops = stops
    }
}

// MARK: - Who may see what

public enum PlacePrivacy {
    /// The friends' nights a place page may use. The server already refuses private and blocked
    /// ones; this keeps them out of anything loaded before that changed too. Someone's home is
    /// taken off the night, so it's never matched to a bar with its name.
    /// - `me`, `blocked`: any case.
    public static func friendsNights(_ nights: [PlaceNight], me: String?, blocked: Set<String>) -> [PlaceNight] {
        let blocked = Set(blocked.map { $0.lowercased() })
        let me = me?.lowercased()
        return nights.compactMap { night in
            guard let owner = night.owner, !night.isPrivate else { return nil }
            let ownerId = owner.id.lowercased()
            guard ownerId != me, !blocked.contains(ownerId) else { return nil }
            let stops = night.stops.filter { !$0.isPrivate }
            guard !stops.isEmpty else { return nil }
            return PlaceNight(id: night.id, owner: owner, title: night.title, date: night.date,
                              isPrivate: false, stops: stops, isOneStop: night.isOneStop)
        }
    }
}

// MARK: - The same place

public enum PlaceMatch {
    /// How far apart two pins for one place can be: sources disagree by a building or two.
    public static let sameSpotMeters = 150.0

    /// A name's key: case, accents, spacing and curly apostrophes don't matter.
    public static func key(_ name: String) -> String {
        ListsShelves.nameKey(name.replacingOccurrences(of: "\u{2019}", with: "'"))
    }

    static func near(_ a: ExploreCoordinate, _ b: ExploreCoordinate) -> Bool {
        a.distance(to: b) <= sameSpotMeters
    }

    /// Whether two saved places are one. The same id is; the same name is only within a short
    /// walk. With no spot on one side, the name is all there is, unless their ids differ.
    public static func same(_ a: PlaceRef, _ b: PlaceRef) -> Bool {
        if a.isPrivate || b.isPrivate { return a.stopId != nil && a.stopId == b.stopId }
        if let x = a.placeId, let y = b.placeId, x == y { return true }
        guard key(a.name) == key(b.name) else { return false }
        if let x = a.coordinate, let y = b.coordinate { return near(x, y) }
        return a.placeId == nil || b.placeId == nil
    }
}

/// Every stop of a set of nights by name, so a page of places finds its nights quickly.
public struct PlaceIndex {
    private struct Entry {
        let night: Int
        let stop: PlaceStop
    }

    private let nights: [PlaceNight]
    private let byName: [String: [Entry]]

    public init(nights: [PlaceNight]) {
        self.nights = nights
        var byName: [String: [Entry]] = [:]
        for (i, night) in nights.enumerated() {
            for stop in night.stops { byName[PlaceMatch.key(stop.name), default: []].append(Entry(night: i, stop: stop)) }
        }
        self.byName = byName
    }

    /// The stops at `place`, and where it is. A stop with a spot has to be near it. A stop with
    /// none belongs only while every known place of that name is this one.
    private func resolve(_ place: PlaceRef) -> (entries: [Entry], at: ExploreCoordinate?) {
        let all = byName[PlaceMatch.key(place.name)] ?? []
        let opened = all.filter { place.stopId != nil && $0.stop.stopId == place.stopId }
        if place.isPrivate { return (opened, nil) }
        let named = all.filter { !$0.stop.isPrivate }
        let spots = named.compactMap(\.stop.coordinate)
        var anchor = place.coordinate ?? opened.first?.stop.coordinate
        if anchor == nil, let first = spots.first, spots.allSatisfy({ PlaceMatch.near($0, first) }) { anchor = first }
        let oneSpot = spots.allSatisfy { spot in anchor.map { PlaceMatch.near(spot, $0) } ?? false }
        let entries = named.filter { entry in
            if let id = place.stopId, entry.stop.stopId == id { return true }
            guard let spot = entry.stop.coordinate else { return oneSpot }
            return anchor.map { PlaceMatch.near(spot, $0) } ?? false
        }
        return (entries, anchor)
    }

    /// The nights at `place`, newest first.
    public func visits(to place: PlaceRef) -> [PlaceVisit] {
        var stops: [Int: [PlaceStop]] = [:]
        for entry in resolve(place).entries { stops[entry.night, default: []].append(entry.stop) }
        return stops.map { PlaceVisit(night: nights[$0.key], stops: $0.value) }.sorted {
            $0.night.date != $1.night.date ? $0.night.date > $1.night.date : $0.night.id < $1.night.id
        }
    }

    /// `place` with what the nights there know about it: its spot and its neighborhood.
    public func filled(_ place: PlaceRef) -> PlaceRef {
        guard !place.isPrivate else { return place }
        let found = resolve(place)
        var area = place.area
        if area == nil {
            let known = found.entries.compactMap { $0.stop.area }.map(UserLists.cleanName)
            area = known.first { !$0.isEmpty }
        }
        if area == nil, let at = found.at { area = ExploreNeighbourhoods.area(for: at).name }
        return PlaceRef(name: place.name, placeId: place.placeId, latitude: found.at?.latitude,
                        longitude: found.at?.longitude, area: area, stopId: place.stopId)
    }

    /// The kind of place, for its color and glyph: what a night there says, else the curated
    /// place with this name.
    public func type(of place: PlaceRef) -> ExplorePlaceType {
        if let stop = resolve(place).entries.first(where: { $0.stop.category != nil })?.stop {
            return ExplorePlaceType.from(category: stop.category, subtype: stop.subtype)
        }
        guard !place.isPrivate else { return .other }
        return ExplorePlaceFinder.recommendation(name: place.name, area: place.area,
                                                 in: NightRecommendationCatalog.newYork.all)
            .map { ExplorePlaceType($0.category) } ?? .other
    }
}

// MARK: - Photos

/// A photo on a night, as the server stores it.
public struct PlacePhotoRow: Equatable, Sendable {
    public let nightId: String
    public let stopId: String?
    public let url: String

    public init(nightId: String, stopId: String?, url: String) {
        self.nightId = nightId
        self.stopId = stopId
        self.url = url
    }
}

/// A stop's id on the server, to tell which photos were taken there.
public struct PlaceStopRow: Equatable, Sendable {
    public let id: String
    public let nightId: String
    public let name: String
    public let order: Int?

    public init(id: String, nightId: String, name: String, order: Int?) {
        self.id = id
        self.nightId = nightId
        self.name = name
        self.order = order
    }
}

/// A photo of the place, and whose night it's from (nil for yours).
public struct PlacePhoto: Equatable, Sendable {
    public let url: String
    public let ownerId: String?

    public init(url: String, ownerId: String?) {
        self.url = url
        self.ownerId = ownerId
    }
}

public enum PlacePhotos {
    /// The most the page pages through.
    public static let pageLimit = 30

    /// The photos taken at the place, newest night first and newest within a night. A photo of the
    /// whole night counts only when that night was this one stop: on a longer night it could be
    /// from anywhere. `rows` are oldest first, as the server sends them.
    public static func newestFirst(visits: [PlaceVisit], rows: [PlacePhotoRow], stops: [PlaceStopRow]) -> [PlacePhoto] {
        let rowsByNight = Dictionary(grouping: rows) { $0.nightId.lowercased() }
        let stopsByNight = Dictionary(grouping: stops) { $0.nightId.lowercased() }
        var seen: Set<String> = []
        var out: [PlacePhoto] = []
        for visit in visits {
            let night = visit.night.id.lowercased()
            let here = stopIds(of: visit, among: stopsByNight[night] ?? [])
            for row in (rowsByNight[night] ?? []).reversed() {
                let isHere = row.stopId.map { here.contains($0.lowercased()) } ?? visit.night.isOneStop
                guard isHere, !row.url.isEmpty, seen.insert(row.url).inserted else { continue }
                out.append(PlacePhoto(url: row.url, ownerId: StorageObjectRef.nightPhotoAdder(row.url) ?? visit.night.owner?.id))
            }
        }
        return out
    }

    /// The server's ids for a visit's stops. By name; by place in the night too when the name is
    /// on that night twice.
    private static func stopIds(of visit: PlaceVisit, among rows: [PlaceStopRow]) -> Set<String> {
        let names = Set(visit.stops.map { PlaceMatch.key($0.name) })
        var found = rows.filter { names.contains(PlaceMatch.key($0.name)) }
        if found.count > visit.stops.count {
            let orders = Set(visit.stops.map(\.order))
            found = found.filter { row in row.order.map { orders.contains($0) } ?? false }
        }
        return Set(found.map { $0.id.lowercased() }).union(visit.stops.compactMap { $0.stopId?.lowercased() })
    }
}

// MARK: - What the page shows

public enum PlacePage {
    /// What fills the top of the page.
    public enum Top: Equatable, Sendable {
        case photos
        /// Photos may still be on their way: the place's color holds the space.
        case loading
        case map
        /// No photo and no spot: the place's color and glyph.
        case mark
    }

    public static func top(photoCount: Int, loading: Bool, hasSpot: Bool) -> Top {
        if photoCount > 0 { return .photos }
        if loading { return .loading }
        return hasSpot ? .map : .mark
    }

    /// The small map sits under the photos. Without photos the map is the top already.
    public static func showsSmallMap(_ top: Top, hasSpot: Bool) -> Bool { top == .photos && hasSpot }

    /// Your nights, then your friends', each newest first.
    public static func nights(_ visits: [PlaceVisit]) -> [PlaceNight] {
        let all = visits.map(\.night)
        return all.filter(\.isYours) + all.filter { !$0.isYours }
    }

    /// Under a night's title: its date, with whose it is on a friend's.
    public static func nightLine(_ night: PlaceNight, now: Date = Date(), locale: Locale = .current) -> String {
        [night.owner?.name ?? "", formatNightDate(night.date, now: now, locale: locale)]
            .filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    public static let title = "Place"
    public static let nightsTitle = "Nights here"
    public static let mapsTitle = "Open in Apple Maps"
    public static let friendsFailed = "Couldn't load your friends' nights here."

    // MARK: Where it stands

    /// Your best score here, and its place in your top 10.
    public struct Standing: Equatable, Sendable {
        public let score: Double?
        /// "#2 of your bars".
        public let line: String?
    }

    /// Nil until stop scores unlock, and for a place you haven't been. The rank shows only inside
    /// a top 10, and never says a place came last.
    public static func standing(stopIds: Set<String>, db: AppDatabase, scores: [String: Double],
                                scoresVisible: Bool) -> Standing? {
        guard scoresVisible, !stopIds.isEmpty else { return nil }
        var line: String? = nil
        for kind in ListShelfKind.allCases where line == nil {
            let shelf = ListsShelves.shelf(kind, db: db, scores: scores)
            guard let spot = shelf.topTen.first(where: { stopIds.contains($0.venueId) }),
                  spot.rank == 1 || spot.rank < shelf.count else { continue }
            line = "#\(spot.rank) of your \(kind.plural)"
        }
        let score = stopIds.compactMap { scores[$0] }.max()
        return score == nil && line == nil ? nil : Standing(score: score, line: line)
    }

    // MARK: Saving

    public static let wantToTry = "Want to try"

    /// Everything the place is saved to, Want to try first.
    public static func savedOn(_ place: PlaceRef, wantToTry open: [PlaceRef],
                               lists: [(name: String, places: [PlaceRef])]) -> [String] {
        var names: [String] = []
        if open.contains(where: { PlaceMatch.same(place, $0) }) { names.append(wantToTry) }
        for list in lists where list.places.contains(where: { PlaceMatch.same(place, $0) }) { names.append(list.name) }
        return names
    }

    public static func saveTitle(savedOn: [String]) -> String { savedOn.isEmpty ? "Save" : "Saved" }

    /// What VoiceOver reads for the button: "Save", or "Saved to Want to try, Next bar crawl".
    public static func saveSpoken(savedOn: [String]) -> String {
        savedOn.isEmpty ? "Save" : "Saved to \(savedOn.joined(separator: ", "))"
    }

    /// Want to try keeps one open place per name, so a second bar with that name is refused.
    public static func otherPlaceLine(_ name: String) -> String {
        "Another place called \(name) is already on \(wantToTry)."
    }

    /// Taking a place off from the Save sheet would lose what was written on it.
    public static let hasNoteLine = "It has your note on it. Remove it from the \(wantToTry) list itself."
}

// MARK: - Apple Maps

public enum AppleMapsLink {
    /// Opens Apple Maps on the place: its name at its spot, or a search for it when there's no
    /// spot. Nil without a name.
    public static func url(for place: PlaceRef) -> URL? {
        guard !place.isPrivate, !place.name.isEmpty, var parts = URLComponents(string: "https://maps.apple.com/")
        else { return nil }
        if let at = place.coordinate {
            parts.queryItems = [URLQueryItem(name: "q", value: place.name),
                                URLQueryItem(name: "ll", value: String(format: "%.6f,%.6f", at.latitude, at.longitude))]
        } else {
            let text = [place.name, place.area].compactMap { $0 }.joined(separator: ", ")
            parts.queryItems = [URLQueryItem(name: "q", value: text)]
        }
        // URLComponents leaves "+" alone, and Maps reads it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// Opens Apple Maps on directions through these spots in order (iOS 18.4 and later). Nil with
    /// fewer than two.
    public static func directions(through spots: [ExploreCoordinate]) -> URL? {
        guard spots.count >= 2, var parts = URLComponents(string: "https://maps.apple.com/directions") else { return nil }
        let last = spots.count - 1
        parts.queryItems = spots.enumerated().map { i, at in
            let name = i == 0 ? "source" : i == last ? "destination" : "waypoint"
            return URLQueryItem(name: name, value: String(format: "%.6f,%.6f", at.latitude, at.longitude))
        }
        return parts.url
    }
}
