import Foundation

// Explore v1 (mockups/people-search R7–R9, behind `LaunchFlags.exploreTab`): the pure logic
// behind the map. Routes from a night's stops, the sheet's copy, and the server's layers (heat,
// popular places, crowd routes). No MapKit here: coordinates are plain numbers, so it all tests on
// a Mac in seconds. Which nights and places show is ExploreFriends.swift.
//
// Rules (docs/emotion-guardrails.md, Map / Tonight / explore):
// - Only posted nights. A friend's night is a route once it's posted and public; never a live
//   location, never "out right now".
// - Suggestions (Picks, spots, shelves) are never drawn as heat and never worded as if people went
//   (ExplorePicks, ExploreSuggestions, ExploreRecShelves).
// - Strangers only as aggregates.

// MARK: - Coordinates

/// A point on the map, in degrees.
public struct ExploreCoordinate: Equatable, Hashable, Codable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Finite, in range, and not (0, 0): a place MapKit never resolved is sometimes stored as zeros.
    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
            && !(latitude == 0 && longitude == 0)
    }

    /// Great-circle distance in meters (haversine).
    public func distance(to other: ExploreCoordinate) -> Double {
        let r = 6_371_000.0
        let p1 = latitude * .pi / 180, p2 = other.latitude * .pi / 180
        let dp = (other.latitude - latitude) * .pi / 180
        let dl = (other.longitude - longitude) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}

/// The map's camera: a center and a span, in degrees.
public struct ExploreRegion: Equatable {
    public let center: ExploreCoordinate
    public let latitudeDelta: Double
    public let longitudeDelta: Double

    public init(center: ExploreCoordinate, latitudeDelta: Double, longitudeDelta: Double) {
        self.center = center
        self.latitudeDelta = latitudeDelta
        self.longitudeDelta = longitudeDelta
    }

    /// This place from as high as `last` was, where all of it fits from there and isn't lost in it: going
    /// from one night to the next, the map slides over instead of zooming in and out each time.
    public func keeping(_ last: ExploreRegion?) -> ExploreRegion {
        guard let last, last.latitudeDelta >= latitudeDelta, last.longitudeDelta >= longitudeDelta,
              last.latitudeDelta <= latitudeDelta * 2.2, last.longitudeDelta <= longitudeDelta * 2.2 else { return self }
        return ExploreRegion(center: center, latitudeDelta: last.latitudeDelta, longitudeDelta: last.longitudeDelta)
    }

    /// Lower Manhattan to North Brooklyn, as the mockups frame it. Lore launches in New York.
    public static let newYork = ExploreRegion(center: ExploreCoordinate(latitude: 40.7230, longitude: -73.9800),
                                              latitudeDelta: 0.075, longitudeDelta: 0.06)

    /// The smallest region that holds every valid coordinate, padded by `padding` (1.5 = half
    /// again) and never tighter than `minimumDelta` (a single stop stays readable). Nil when
    /// there is nothing to fit.
    public static func fitting(_ coordinates: [ExploreCoordinate], padding: Double = 1.5,
                               minimumDelta: Double = 0.012) -> ExploreRegion? {
        let valid = coordinates.filter(\.isValid)
        guard let first = valid.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLng = first.longitude, maxLng = first.longitude
        for c in valid.dropFirst() {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLng = min(minLng, c.longitude); maxLng = max(maxLng, c.longitude)
        }
        let center = ExploreCoordinate(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        return ExploreRegion(center: center,
                             latitudeDelta: max((maxLat - minLat) * padding, minimumDelta),
                             longitudeDelta: max((maxLng - minLng) * padding, minimumDelta)).clamped
    }

    /// The tallest and widest a region may be. MapKit refuses a region taller than 180° or wider
    /// than 360° ("Invalid Region", which ends the app), and padding a fit of two nights on
    /// different continents went past both.
    public static let maxLatitudeDelta = 170.0
    public static let maxLongitudeDelta = 350.0
    /// The tightest a region may be: MapKit also refuses a span of zero.
    public static let minDelta = 0.0005

    /// This region as MapKit can always show it: spans inside the limits, the top and bottom
    /// edges on the globe, the centre's longitude between -180 and 180. A region with a number
    /// that isn't finite becomes New York.
    public var clamped: ExploreRegion {
        guard center.latitude.isFinite, center.longitude.isFinite,
              latitudeDelta.isFinite, longitudeDelta.isFinite else { return .newYork }
        let lat = min(max(latitudeDelta, Self.minDelta), Self.maxLatitudeDelta)
        let lng = min(max(longitudeDelta, Self.minDelta), Self.maxLongitudeDelta)
        let half = lat / 2
        let centerLat = min(max(center.latitude, -90 + half), 90 - half)
        var centerLng = center.longitude.truncatingRemainder(dividingBy: 360)
        if centerLng > 180 { centerLng -= 360 }
        if centerLng < -180 { centerLng += 360 }
        return ExploreRegion(center: ExploreCoordinate(latitude: centerLat, longitude: centerLng),
                             latitudeDelta: lat, longitudeDelta: lng)
    }
}

// MARK: - Routes

/// One stop as it comes from a night: the feed's `stops(*)` or your own library.
public struct ExploreStopInput: Equatable {
    public let name: String
    public let sortOrder: Int?
    public let timeMinutes: Int?
    public let latitude: Double?
    public let longitude: Double?
    /// The stop's place type (`ExplorePlaceType.rawValue`) or its stored category ("Dinner").
    public let category: String?

    public init(name: String, sortOrder: Int? = nil, timeMinutes: Int? = nil,
                latitude: Double? = nil, longitude: Double? = nil, category: String? = nil) {
        self.name = name
        self.sortOrder = sortOrder
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.category = category
    }

    public var coordinate: ExploreCoordinate? {
        guard let latitude, let longitude else { return nil }
        let c = ExploreCoordinate(latitude: latitude, longitude: longitude)
        return c.isValid ? c : nil
    }
}

/// A stop drawn on the map.
public struct ExploreStop: Equatable, Hashable {
    public let name: String
    public let coordinate: ExploreCoordinate
    public let timeMinutes: Int?
    /// The stop's place type (`ExplorePlaceType.rawValue`), or a category it can be read from
    /// ("Drinks", a MapKit point-of-interest category). Nil when unknown.
    public let category: String?

    public init(name: String, coordinate: ExploreCoordinate, timeMinutes: Int? = nil, category: String? = nil) {
        self.name = name
        self.coordinate = coordinate
        self.timeMinutes = timeMinutes
        self.category = category
    }

    /// The glyph's type.
    public var placeType: ExplorePlaceType { ExplorePlaceType.from(category: category) }
}

public enum ExploreRouteKind: String, Equatable {
    /// One of your people's public posted nights: a rose line with their face at the first stop.
    case friend
    /// One of your own past nights: a faint line, no face.
    case mine
    /// An auto Pick: a dotted gold line, labelled as a suggestion.
    case pick
    /// A crowd route from the server (`hot_routes`, v2): a dotted amber line, never named, no face.
    case crowd
}

extension ExploreRoute {
    /// A Pick or a crowd route: nobody's night, so it can stay open when the lists no longer have it.
    public var isSuggested: Bool { kind == .pick || kind == .crowd }
}

/// A night (or a Pick) as a route on the map.
public struct ExploreRoute: Identifiable, Equatable {
    public let id: String
    public let kind: ExploreRouteKind
    /// The server night id, for friend and own nights.
    public let nightId: String?
    /// The night's owner, for a friend's night: their face opens their profile.
    public let ownerId: String?
    public let ownerUsername: String?
    public let ownerDisplayName: String?
    public let ownerAvatarURL: String?
    public let title: String
    public let score: Double?
    /// The stored night date ("yyyy-MM-dd"). Nil for a Pick or a crowd route.
    public let nightDate: String?
    /// The stops with a place, in the night's order. These are drawn.
    public let stops: [ExploreStop]
    /// Every stop's name in order, placed or not, for the card's "A → B → C" line.
    public let stopNames: [String]
    /// "with Kemi": the night's typed company line, for the card. Nil when empty.
    public let withLine: String?
    /// A crowd route's bucket ("10+ people did this one this month"), or a Pick's loose times ("Music
    /// around 9, dinner after 11").
    public let note: String?
    /// A friend's night: its place among their own nights (1 is their best). Shown only where
    /// `FriendRank` lets it.
    public let ownerRank: Int?
    /// A friend's night you're tagged on.
    public let includesYou: Bool
    /// Whoever posted it and everyone tagged on it: how bright its line is (`ExploreLine`). Never shown.
    public let peopleCount: Int

    public init(id: String, kind: ExploreRouteKind, nightId: String? = nil, ownerId: String? = nil,
                ownerUsername: String? = nil, ownerDisplayName: String? = nil, ownerAvatarURL: String? = nil,
                title: String, score: Double? = nil, nightDate: String? = nil, stops: [ExploreStop],
                stopNames: [String]? = nil, withLine: String? = nil, note: String? = nil,
                ownerRank: Int? = nil, includesYou: Bool = false, peopleCount: Int = 1) {
        self.id = id
        self.kind = kind
        self.nightId = nightId
        self.ownerId = ownerId
        self.ownerUsername = ownerUsername
        self.ownerDisplayName = ownerDisplayName
        self.ownerAvatarURL = ownerAvatarURL
        self.title = title
        self.score = score
        self.nightDate = nightDate
        self.stops = stops
        self.stopNames = stopNames ?? stops.map(\.name)
        let trimmed = withLine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.withLine = trimmed.isEmpty ? nil : trimmed
        self.note = note
        self.ownerRank = ownerRank
        self.includesYou = includesYou
        self.peopleCount = max(1, peopleCount)
    }

    /// Where the face sits: the first stop.
    public var start: ExploreCoordinate? { stops.first?.coordinate }

    /// The name on the card: the display name's first word, else the username.
    public var ownerShortName: String {
        let display = ownerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let first = display.split(separator: " ").first, !first.isEmpty { return String(first) }
        return ownerUsername ?? ""
    }

    /// "Noodle Bar → Song Room → Insa".
    public var stopsLine: String { stopNames.joined(separator: " → ") }
}

public enum ExploreRouteBuilder {
    /// Two stops closer than this are the same place on the map (one dot, no zero-length leg).
    public static let samePlaceMeters = 15.0

    /// A night's stops in the night's order: by `sortOrder` when every stop has one, otherwise by
    /// time on the night's timeline (after-midnight times last; untimed stops at 8 PM, as the
    /// night page does). Ties keep the given order.
    public static func ordered(_ stops: [ExploreStopInput]) -> [ExploreStopInput] {
        let indexed = Array(stops.enumerated())
        if !stops.isEmpty, stops.allSatisfy({ $0.sortOrder != nil }) {
            return indexed.sorted { a, b in
                a.element.sortOrder! != b.element.sortOrder! ? a.element.sortOrder! < b.element.sortOrder!
                                                             : a.offset < b.offset
            }.map(\.element)
        }
        return indexed.sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes ?? 20 * 60)
            let kb = nightTimelineKey(b.element.timeMinutes ?? 20 * 60)
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)
    }

    /// The drawable stops: ordered, only those with a valid place, and a stop at the same place
    /// as the one before it merged into it.
    public static func points(_ stops: [ExploreStopInput]) -> [ExploreStop] {
        var out: [ExploreStop] = []
        for s in ordered(stops) {
            guard let c = s.coordinate else { continue }
            if let last = out.last, last.coordinate.distance(to: c) < samePlaceMeters { continue }
            out.append(ExploreStop(name: s.name, coordinate: c, timeMinutes: s.timeMinutes, category: s.category))
        }
        return out
    }

    /// A route for a night, or nil when none of its stops has a place (nothing to draw).
    public static func route(id: String, kind: ExploreRouteKind, nightId: String?, ownerId: String? = nil,
                             ownerUsername: String? = nil, ownerDisplayName: String? = nil,
                             ownerAvatarURL: String? = nil, title: String, score: Double?,
                             nightDate: String?, withLine: String? = nil, ownerRank: Int? = nil,
                             includesYou: Bool = false, peopleCount: Int = 1, stops: [ExploreStopInput]) -> ExploreRoute? {
        let drawn = points(stops)
        guard !drawn.isEmpty else { return nil }
        return ExploreRoute(id: id, kind: kind, nightId: nightId, ownerId: ownerId,
                            ownerUsername: ownerUsername, ownerDisplayName: ownerDisplayName,
                            ownerAvatarURL: ownerAvatarURL, title: title, score: score,
                            nightDate: nightDate, stops: drawn,
                            stopNames: ordered(stops).map(\.name), withLine: withLine,
                            ownerRank: ownerRank, includesYou: includesYou, peopleCount: peopleCount)
    }

    /// How many stops are drawn at each step of a tapped route's reveal: 1, 2, … n, one leg at
    /// a time. With Reduce Motion the whole route appears at once.
    public static func revealSteps(stopCount: Int, reduceMotion: Bool) -> [Int] {
        guard stopCount > 0 else { return [] }
        return reduceMotion ? [stopCount] : Array(1...stopCount)
    }
}

// MARK: - The sheet's copy

/// What Explore says. Never a count of people out, never "right now", never what someone missed.
public enum ExplorePeekCopy {
    /// The sheet's title, which always agrees with the time control: the time it's on, or, on all time,
    /// whose nights these are and no time at all (each card has its own date). With no friend's night, what
    /// the row holds instead (`first`, its first card), else what this page becomes.
    public static func title(_ time: ExploreTimeFilter, first: ExploreRouteKind? = nil, phase: ExploreLoadPhase) -> String {
        let allTime = time.window == .allTime
        if !time.latest.nights.isEmpty { return allTime ? latestTitle : time.window.title }
        if phase == .loading { return loadingTitle }
        switch first {
        case .pick?, .crowd?: return picksTitle
        case .mine?: return allTime ? ownTitle : time.window.title
        case .friend?, nil: return placesTitle
        }
    }

    /// Under the title: that the time you picked had nothing, so these are from longer ago, or whose nights
    /// they are where the title hasn't said. Nil when there's nothing to add: suggested cards say what
    /// they are themselves.
    public static func subtitle(_ time: ExploreTimeFilter, row: [ExploreRoute]) -> String? {
        if time.isWidened && time.friends.isEmpty && !time.own.isEmpty {
            return "None of yours from " + time.asked.title.lowercased() + ", so the map goes further back"
        }
        let allTime = time.window == .allTime
        if row.first?.kind == .mine { return allTime ? nil : ExploreSection.yours.title }
        guard row.contains(where: { $0.kind == .friend }) else { return nil }
        if time.isWidened { return "None from " + time.asked.title.lowercased() + ", so this goes further back" }
        let suggested = row.contains { $0.kind == .pick || $0.kind == .crowd }
        if allTime { return suggested ? "And some nights to try" : nil }
        return suggested ? "Your friends' nights, then some to try" : "Your friends' nights"
    }

    /// The same for VoiceOver, which has no faces beside it: "Your friends' nights, last night".
    public static func spokenTitle(_ time: ExploreTimeFilter, first: ExploreRouteKind? = nil, phase: ExploreLoadPhase) -> String {
        let words = title(time, first: first, phase: phase)
        return time.latest.nights.isEmpty || time.window == .allTime ? words : "Your friends' nights, \(words.lowercased())"
    }

    /// Over friends' nights from any time.
    public static let latestTitle = "Latest from friends"
    /// Over your own nights in the row, where Lore has nothing to suggest. The list has all of them.
    static let ownTitle = "Your nights around here"
    /// What VoiceOver calls the time control; its window is read after it.
    public static let timeLabel = "Nights from"
    /// Over the places friends have been, and over the page before there are any.
    public static let placesTitle = "Where your friends go"
    /// Under it when no friend's night is here: what Explore becomes.
    public static let emptyLine = "When friends post a night around here, it shows up on this map."
    public static let findFriends = "Find friends"
    /// Over the row when suggested nights are all it has.
    public static let picksTitle = "Nights to try"
    /// Over the same nights in the list, under Places to try.
    public static let picksShelfTitle = "Lore's picks"
    /// The label on a Pick's card: it always says the night is a suggestion.
    public static let pickShortLabel = "A pick · suggested"
    /// At the foot of the list.
    public static let foot = "Only posted nights. Never where anyone is right now."
    /// The label on a crowd route's card (v2): never named, never a face.
    public static let crowdLabel = "A crowd favorite"
    /// The search bar's placeholder.
    public static let searchPlaceholder = "Search people, places, nights"
    /// While the first load is out and nothing of your friends' is on the map.
    public static let loadingTitle = "Finding your friends' nights"
    /// A failed load, inline: what happened, then what to do.
    public static let loadFailedLine = "Couldn't load your friends' nights. Try again."
}

/// Where Explore's first load of your people's nights stands.
public enum ExploreLoadPhase: Equatable {
    /// The first load hasn't come back yet.
    case loading
    /// A load came back (with nights or without).
    case loaded
    /// The last load failed. Whatever was loaded before stays on the map.
    case failed

    public static func make(hasLoaded: Bool, loadFailed: Bool) -> ExploreLoadPhase {
        if loadFailed { return .failed }
        return hasLoaded ? .loaded : .loading
    }
}

/// The card's second line: "Sam · Sat · with Kemi". It says when the night happened: "Last
/// night" for the night before tonight, else its weekday (a week or more back: "Dec 6"). Never
/// "tonight" or "now": a posted night is never shown as live.
public func exploreCardByline(route: ExploreRoute, now: Date = Date(), calendar: Calendar = .current) -> String {
    var parts: [String] = []
    if route.kind == .friend, !route.ownerShortName.isEmpty { parts.append(route.ownerShortName) }
    if route.kind == .mine { parts.append("You") }
    if let when = exploreCardWhen(nightDate: route.nightDate, now: now, calendar: calendar) { parts.append(when) }
    if let with = route.withLine { parts.append("with \(with)") }
    return parts.joined(separator: " · ")
}

/// When a posted night happened, for its card: "Last night" for the night before tonight, its
/// weekday for the rest of the past week ("Thu"), else its day ("Dec 6"). A night from another
/// year carries the year ("Dec 6, 2025"): your own nights fill the list from any time, and a
/// bare "Dec 6" read as this month's. A night dated after tonight (a wrong date, or a phone in
/// another time zone) shows its day, never a bare weekday that reads as one already gone.
/// Never "tonight" or "now". Nil when the night has no readable date.
public func exploreCardWhen(nightDate: String?, now: Date = Date(), calendar: Calendar = .current) -> String? {
    guard let d = nightDate, let date = storedDayDate(String(d.prefix(10)), timeZone: calendar.timeZone) else { return nil }
    let tonight = ExploreTimeWindow.currentNight(now: now, calendar: calendar)
    let lastNight = calendar.date(byAdding: .day, value: -1, to: tonight) ?? tonight
    if calendar.isDate(date, inSameDayAs: lastNight) { return "Last night" }
    let days = calendar.dateComponents([.day], from: date, to: tonight).day ?? 0
    let stored = storedDayCalendar(timeZone: calendar.timeZone)
    let otherYear = stored.component(.year, from: date) != stored.component(.year, from: tonight)
    let format = days >= 0 && days < 7 ? "EEE" : (otherYear ? "MMM d, yyyy" : "MMM d")
    return DateLabelFormatters.shared.string(date, format, locale: Locale(identifier: "en_US_POSIX"), calendar: stored)
}

// MARK: - Server modules

/// The map's server layers that light up once there is enough data: popular places, heat and crowd
/// routes, over the last month. Each comes from an aggregate with thresholds in `algo_params` (≥ 3
/// people per place, crowd routes the next day at the earliest) that returns nothing below its
/// threshold and never returns counts or ids (`popular_spots`, `heat_cells`, `hot_routes`). The app
/// shows a layer only when it's non-empty.
public struct ExploreServerModules: Equatable {
    /// A hot place: a public business, by name (`popular_spots`).
    public struct HotPlace: Equatable, Identifiable {
        public let name: String
        public let coordinate: ExploreCoordinate?
        public let area: String?
        /// The server's category ("Drinks"), for the tile's glyph. Nil when it sent none.
        public let category: String?
        public init(name: String, coordinate: ExploreCoordinate?, area: String? = nil, category: String? = nil) {
            self.name = name
            self.coordinate = coordinate
            self.area = area
            self.category = category
        }

        /// The glyph's type: the category's, else a plain place.
        public var placeType: ExplorePlaceType { ExplorePlaceType.from(category: category) }

        /// The place's own key, the same whatever its position in the answer: its name (case
        /// and spacing aside) and where it is to about 10 m. A tile keyed by its position kept
        /// the last window's photo under the next window's name.
        public var id: String {
            let words = name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard let c = coordinate else { return words + "@-" }
            return words + String(format: "@%.4f,%.4f", c.latitude, c.longitude)
        }
    }

    /// A lit cell (`heat_cells`): where light spills along the streets.
    public struct HeatCell: Equatable {
        public let coordinate: ExploreCoordinate
        /// 1...3, a bucket, never a count.
        public let strength: Int
        public init(coordinate: ExploreCoordinate, strength: Int) {
            self.coordinate = coordinate
            self.strength = min(max(strength, 1), 3)
        }
    }

    /// An unnamed route many people did (`hot_routes`). No names, no faces.
    public struct CrowdRoute: Equatable {
        public let stops: [ExploreStop]
        /// "10+" when the server sends a bucket; nil otherwise.
        public let bucket: String?
        /// "Dinner, then a bar", from the stops' categories. Nil when they don't say.
        public let title: String?
        public init(stops: [ExploreStop], bucket: String? = nil, title: String? = nil) {
            self.stops = stops
            self.bucket = bucket
            self.title = title
        }
    }

    public var hotPlaces: [HotPlace]
    public var heat: [HeatCell]
    public var crowdRoutes: [CrowdRoute]
    /// "Loved this week in the West Village". Nil until enough people are behind it.
    public var loved: CityPulse?

    public init(hotPlaces: [HotPlace] = [], heat: [HeatCell] = [], crowdRoutes: [CrowdRoute] = [],
                loved: CityPulse? = nil) {
        self.hotPlaces = hotPlaces
        self.heat = heat
        self.crowdRoutes = crowdRoutes
        self.loved = loved
    }

    public static let none = ExploreServerModules()

    public var isEmpty: Bool { hotPlaces.isEmpty && heat.isEmpty && crowdRoutes.isEmpty && loved == nil }
}

/// Where the server modules come from.
public protocol ExploreServerSource {
    func modules(near region: ExploreRegion) async -> ExploreServerModules
}
