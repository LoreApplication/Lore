import Foundation

// Explore v1 (mockups/people-search R7–R9, behind `LaunchFlags.exploreTab`): the pure logic
// behind the map. Routes from a night's stops, the time control's windows, the sheet's copy,
// the "Try this night" text, and the seam for the server modules that come later (heat, crowd
// routes, trends, the crown). No MapKit here: coordinates are plain numbers, so it all tests
// on a Mac in seconds.
//
// Rules (docs/emotion-guardrails.md, Map / Tonight / explore):
// - Only posted nights. A friend's night is a route once it's posted and public; never a live
//   location, never "out right now".
// - Picks are suggestions from well-known spots, labelled as such, never drawn as heat and never
//   worded as if people went (ExplorePicks.swift).
// - Strangers only as aggregates, and not in v1 at all.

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
    /// The stored night date ("yyyy-MM-dd"). Nil for Picks.
    public let nightDate: String?
    /// The stops with a place, in the night's order. These are drawn.
    public let stops: [ExploreStop]
    /// Every stop's name in order, placed or not, for the card's "A → B → C" line.
    public let stopNames: [String]
    /// "with Kemi": the night's typed company line, for the card. Nil when empty.
    public let withLine: String?
    /// A Pick's loose times ("Music around 9, dinner after 11").
    public let note: String?

    public init(id: String, kind: ExploreRouteKind, nightId: String? = nil, ownerId: String? = nil,
                ownerUsername: String? = nil, ownerDisplayName: String? = nil, ownerAvatarURL: String? = nil,
                title: String, score: Double? = nil, nightDate: String? = nil, stops: [ExploreStop],
                stopNames: [String]? = nil, withLine: String? = nil, note: String? = nil) {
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
                             nightDate: String?, withLine: String? = nil,
                             stops: [ExploreStopInput]) -> ExploreRoute? {
        let drawn = points(stops)
        guard !drawn.isEmpty else { return nil }
        return ExploreRoute(id: id, kind: kind, nightId: nightId, ownerId: ownerId,
                            ownerUsername: ownerUsername, ownerDisplayName: ownerDisplayName,
                            ownerAvatarURL: ownerAvatarURL, title: title, score: score,
                            nightDate: nightDate, stops: drawn,
                            stopNames: ordered(stops).map(\.name), withLine: withLine)
    }

    /// How many stops are drawn at each step of a tapped route's reveal: 1, 2, … n, one leg at
    /// a time. With Reduce Motion the whole route appears at once.
    public static func revealSteps(stopCount: Int, reduceMotion: Bool) -> [Int] {
        guard stopCount > 0 else { return [] }
        return reduceMotion ? [stopCount] : Array(1...stopCount)
    }
}

// MARK: - Time control

/// The sheet's time control: Tonight · This weekend · This month. It filters which posted nights
/// are routes. A night belongs to the night it's dated (nights run to 7 AM).
public enum ExploreTimeWindow: String, CaseIterable, Identifiable {
    case tonight, weekend, month

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .tonight: return "Tonight"
        case .weekend: return "This weekend"
        case .month: return "This month"
        }
    }

    /// The night `now` belongs to ("yyyy-MM-dd"): before 7 AM it is still the night before.
    public static func currentNight(now: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: now)
        let day = calendar.startOfDay(for: now)
        return hour < nightAfterMidnightEndHour ? (calendar.date(byAdding: .day, value: -1, to: day) ?? day) : day
    }

    /// The nights this window covers, as stored dates:
    /// - Tonight: tonight and last night. Nights only show once they're posted, which is usually
    ///   the morning after, so last night is the freshest there is.
    /// - This weekend: Friday to Sunday of this weekend when tonight is one of those nights, else
    ///   the weekend just gone. Never a night after tonight.
    /// - This month: the last 30 nights, tonight included.
    public func nightDates(now: Date, calendar: Calendar = .current) -> Set<String> {
        let tonight = Self.currentNight(now: now, calendar: calendar)
        func day(_ offset: Int) -> Date? { calendar.date(byAdding: .day, value: offset, to: tonight) }
        func stored(_ d: Date) -> String { storedDayString(d, timeZone: calendar.timeZone) }
        switch self {
        case .tonight:
            return Set([day(0), day(-1)].compactMap { $0 }.map(stored))
        case .weekend:
            // `weekday`: 1 Sunday … 6 Friday, 7 Saturday, whatever the calendar's first day.
            let weekday = calendar.component(.weekday, from: tonight)
            let sinceFriday: Int
            switch weekday {
            case 6: sinceFriday = 0
            case 7: sinceFriday = 1
            case 1: sinceFriday = 2
            default: sinceFriday = weekday + 1   // Mon 2 → 3 days since Friday … Thu 5 → 6
            }
            let friday = -sinceFriday
            return Set((friday...min(friday + 2, 0)).compactMap { day($0) }.map(stored))
        case .month:
            return Set((-29...0).compactMap { day($0) }.map(stored))
        }
    }

    /// Whether a night dated `nightDate` ("yyyy-MM-dd") is in this window.
    public func contains(nightDate: String, now: Date, calendar: Calendar = .current) -> Bool {
        nightDates(now: now, calendar: calendar).contains(String(nightDate.prefix(10)))
    }

    /// The oldest night in the window, for the server query's `date=gte.` filter.
    public func earliestNightDate(now: Date, calendar: Calendar = .current) -> String {
        nightDates(now: now, calendar: calendar).min() ?? storedDayString(now, timeZone: calendar.timeZone)
    }
}

/// The routes a window shows: nights dated in the window, newest first, then by score. Picks
/// are not dated and pass through.
public func exploreRoutes(_ routes: [ExploreRoute], in window: ExploreTimeWindow, now: Date,
                          calendar: Calendar = .current) -> [ExploreRoute] {
    let dates = window.nightDates(now: now, calendar: calendar)
    return routes.enumerated().filter { _, r in
        guard let d = r.nightDate else { return r.kind == .pick || r.kind == .crowd }
        return dates.contains(String(d.prefix(10)))
    }.sorted { a, b in
        let da = a.element.nightDate ?? "", db = b.element.nightDate ?? ""
        if da != db { return da > db }
        // A score that isn't a number sorts as no score: NaN compares false both ways, which
        // left the order up to the sort.
        let sa = NightScoreText.sortValue(a.element.score), sb = NightScoreText.sortValue(b.element.score)
        return sa != sb ? sa > sb : a.offset < b.offset
    }.map(\.element)
}

// MARK: - The sheet's copy

/// The peek line: one serif title and one quiet line under it.
public struct ExplorePeekCopy: Equatable {
    public let title: String
    public let subtitle: String

    public init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    /// What the peek says. Never a count of people out, never "right now", never what someone
    /// missed. An empty map is never called quiet: Picks and your own nights fill it.
    public static func make(window: ExploreTimeWindow, friendRoutes: Int, ownRoutes: Int,
                            picks: Int) -> ExplorePeekCopy {
        if friendRoutes > 0 {
            // Posted language only: these nights already happened. Never "out tonight" or "now".
            let title: String
            switch window {
            case .tonight: title = "Your people's latest nights"
            case .weekend: title = "Your people's weekend"
            case .month: title = "Your people's month"
            }
            return ExplorePeekCopy(title: title, subtitle: "Posted nights · tap a glow to see them")
        }
        if picks > 0 {
            return ExplorePeekCopy(title: "Picks to start",
                                   subtitle: ownRoutes > 0 ? "Suggested from well-known spots, plus your own nights"
                                                           : "Suggested from well-known spots")
        }
        if ownRoutes > 0 {
            return ExplorePeekCopy(title: "Your nights, mapped", subtitle: "Tap a line to see the night")
        }
        return ExplorePeekCopy(title: "Your map starts here", subtitle: "Log a night and it shows up here")
    }

    /// The one quiet row for a map without your people's nights (Noah, Dec 14).
    public static let tagRow = "Tag your people in your next night. They'll show up here."
    /// The first-run line, dismissible once.
    public static let firstRunNote = "Only posted nights. Never where anyone is right now."
    /// The label on a Pick's card.
    public static let pickLabel = "A pick · suggested from well-known spots"
    /// The same label where there's one short line for it (the peek's cards and the photo tiles):
    /// it still says the night is a suggestion, and it's never cut to "suggested from well…".
    public static let pickShortLabel = "A pick · suggested"
    /// The label on a crowd route's card (v2): never named, never a face.
    public static func crowdLabel(_ window: ExploreTimeWindow) -> String {
        switch window {
        case .tonight: return "A crowd favorite"
        case .weekend: return "A crowd favorite this weekend"
        case .month: return "A crowd favorite this month"
        }
    }
    /// The search bar's placeholder.
    public static let searchPlaceholder = "Search people, places, nights"

    /// Whether the quiet tag row shows: only while no friend's night is on the map in this window.
    public static func showsTagRow(friendRoutes: Int) -> Bool { friendRoutes == 0 }

    /// The same row, once Explore knows: while the first load is still out (or failed) an empty
    /// map isn't "none of your people posted", so the row waits.
    public static func showsTagRow(friendRoutes: Int, phase: ExploreLoadPhase) -> Bool {
        phase == .loaded && showsTagRow(friendRoutes: friendRoutes)
    }

    /// The peek's title while the first load is out and nothing of your people's is on the map.
    public static let loadingTitle = "Finding your people's nights…"
    public static let loadingSubtitle = "Only posted nights show here"
    /// A failed load, inline: what happened, then what to do.
    public static let loadFailedLine = "Couldn't load your people's nights. Try again."
    /// A place's row was tapped and Apple Maps gave nothing back.
    public static let placeFailedToast = "Couldn't find that place. Try again."

    /// What the peek says for a load `phase`. Loading with none of your people's nights yet
    /// says so, instead of the copy for someone whose people haven't posted.
    public static func make(window: ExploreTimeWindow, friendRoutes: Int, ownRoutes: Int, picks: Int,
                            phase: ExploreLoadPhase) -> ExplorePeekCopy {
        if phase == .loading && friendRoutes == 0 {
            return ExplorePeekCopy(title: loadingTitle, subtitle: loadingSubtitle)
        }
        return make(window: window, friendRoutes: friendRoutes, ownRoutes: ownRoutes, picks: picks)
    }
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

// MARK: - Try this night

/// "Try this night" goes straight to the share sheet with the route, so the group chat does the
/// rest. It's an idea, not a plan. The text names the places, never the person whose night it
/// was, so nothing about them leaves Lore.
/// With Explore v2 on (`LaunchFlags.exploreV2`, on in every build) it is the same "We should do
/// this 🙌" text a night's ••• shares (`TryThisNight.shouldDoMessage`), still without the title (a
/// friend's title can name them) and without a link.
public func exploreTryThisNightText(route: ExploreRoute, shouldDo: Bool = LaunchFlags.exploreV2) -> String {
    let names = route.stopNames.isEmpty ? route.stops.map(\.name) : route.stopNames
    if shouldDo {
        return TryThisNight.shouldDoMessage(title: "", stops: names, nightLink: nil, isPublic: false,
                                            note: route.kind == .pick ? route.note : nil).text
    }
    var lines = ["Try this night: " + names.joined(separator: " → ")]
    if route.kind == .pick, let note = route.note { lines.append(note) }
    lines.append("Found on Lore")
    return lines.joined(separator: "\n")
}

// MARK: - Server modules (v2 seam)

/// The map's server layers that light up once there is enough data: hot places, heat, crowd
/// routes, trends and the weekly crown. v1 draws none of them. Each comes from an aggregate with
/// thresholds in `algo_params` (≥ 3 people per place, crowd routes the next day at the earliest)
/// that returns nothing below its threshold and never returns counts or ids (Ben's v2 data:
/// `popular_spots` with Tonight / This weekend / This month windows, `heat_cells`, `hot_routes`,
/// `trend_lines`). The app shows a layer or a section only when it's non-empty.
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
    /// Plain lines (`trend_lines`: "Rooftops are up this week"), at most two shown.
    public var trends: [String]
    /// The weekly crown's block, if any.
    public var crown: ExploreCoordinate?

    public init(hotPlaces: [HotPlace] = [], heat: [HeatCell] = [], crowdRoutes: [CrowdRoute] = [],
                trends: [String] = [], crown: ExploreCoordinate? = nil) {
        self.hotPlaces = hotPlaces
        self.heat = heat
        self.crowdRoutes = crowdRoutes
        self.trends = trends
        self.crown = crown
    }

    /// v1: nothing from the server.
    public static let none = ExploreServerModules()

    public var isEmpty: Bool {
        hotPlaces.isEmpty && heat.isEmpty && crowdRoutes.isEmpty && trends.isEmpty && crown == nil
    }

    /// Whether Picks step back everywhere: once any real layer has data, the map no longer needs
    /// them to feel alive. (Per area, `ExplorePicks.picks(avoiding:)` already steps them back.)
    public var replacesPicks: Bool { !heat.isEmpty || !crowdRoutes.isEmpty || !hotPlaces.isEmpty }
}

/// Where the server modules come from. v1's source answers `.none`; a later one reads the
/// aggregates. The map and the sheet already ask for them.
public protocol ExploreServerSource {
    func modules(window: ExploreTimeWindow, near region: ExploreRegion) async -> ExploreServerModules
}

/// v1: no server layers yet.
public struct NoExploreServerModules: ExploreServerSource {
    public init() {}
    public func modules(window: ExploreTimeWindow, near region: ExploreRegion) async -> ExploreServerModules { .none }
}
