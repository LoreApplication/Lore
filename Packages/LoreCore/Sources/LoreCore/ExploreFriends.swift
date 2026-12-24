import Foundation

// Explore answers one question: where have my friends been going? (Noah, Dec 23 2026.) Two rules, both
// from the posted nights already loaded for the area Explore is about: which of them to show, one at a
// time, and the places they add up to. Only nights you can read get here (`ExploreRouteFilter`, the
// server's own rules), and nobody's home does.

// MARK: - Which nights

/// How far back Explore looks: what the time control at the top offers (`ExploreTimeFilter`), and the
/// stretch the row takes its nights from (`ExploreLatest`).
public enum ExploreTimeWindow: CaseIterable, Hashable, Sendable {
    case lastNight, week, month, allTime

    /// What it's called in the control.
    public var title: String {
        switch self {
        case .lastNight: return "Last night"
        case .week: return "This week"
        case .month: return "This month"
        case .allTime: return "All time"
        }
    }

    /// The night `now` belongs to: before 7 AM it is still the night before.
    public static func currentNight(now: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: now)
        let day = calendar.startOfDay(for: now)
        return hour < nightAfterMidnightEndHour ? (calendar.date(byAdding: .day, value: -1, to: day) ?? day) : day
    }

    /// The nights it covers, as stored dates, none after tonight. Nil: any night. "This week" is the
    /// last seven nights, so on a Monday it still has the weekend.
    public func nightDates(now: Date, calendar: Calendar = .current) -> Set<String>? {
        let tonight = Self.currentNight(now: now, calendar: calendar)
        let back: ClosedRange<Int>
        switch self {
        case .lastNight: back = 1...1
        case .week: back = 0...6
        case .month: back = 0...(max(1, storedDayCalendar(timeZone: calendar.timeZone).component(.day, from: tonight)) - 1)
        case .allTime: return nil
        }
        return Set(back.map { Self.stored(tonight, nightsBack: $0, calendar: calendar) })
    }

    /// The oldest night to ask the server for ("yyyy-MM-dd"): any. It sends the newest first, up to its
    /// limit. A month's worth left the map bare for someone whose few friends posted before that.
    public static let earliestNight = "1970-01-01"

    /// The first of the last 31 nights: Lore's picks step back from what friends did since then.
    public static func recentNight(now: Date, calendar: Calendar = .current) -> String {
        stored(currentNight(now: now, calendar: calendar), nightsBack: 30, calendar: calendar)
    }

    private static func stored(_ night: Date, nightsBack n: Int, calendar: Calendar) -> String {
        storedDayString(calendar.date(byAdding: .day, value: -n, to: night) ?? night, timeZone: calendar.timeZone)
    }
}

/// Your friends' newest nights, and the shortest stretch of time that holds enough of them.
public struct ExploreLatest: Equatable {
    public let window: ExploreTimeWindow
    /// Newest first.
    public let nights: [ExploreRoute]

    /// Enough to swipe through.
    public static let enough = 3

    /// Last night, then this week, then this month, then all of them: the first with at least `enough`
    /// nights, or with all there are. The newest night is always in it, so one posted already tonight
    /// is never hidden behind "last night".
    public static func make(_ nights: [ExploreRoute], now: Date, calendar: Calendar = .current) -> ExploreLatest {
        let sorted = newestFirst(nights)
        let all = ExploreLatest(window: .allTime, nights: sorted)
        let tonight = storedDayString(ExploreTimeWindow.currentNight(now: now, calendar: calendar), timeZone: calendar.timeZone)
        // A night dated after tonight (a wrong date) isn't the newest.
        guard let newest = sorted.compactMap(day).first(where: { $0 <= tonight }) else {
            return all
        }
        for window in ExploreTimeWindow.allCases {
            guard let dates = window.nightDates(now: now, calendar: calendar), dates.contains(newest) else { continue }
            let kept = sorted.filter { night in day(night).map { dates.contains($0) } ?? false }
            if kept.count >= enough || kept.count == sorted.count { return ExploreLatest(window: window, nights: kept) }
        }
        return all
    }

    static func day(_ night: ExploreRoute) -> String? { night.nightDate.map { String($0.prefix(10)) } }

    /// By date, then by score, then as they came. One with no date goes last.
    static func newestFirst(_ nights: [ExploreRoute]) -> [ExploreRoute] {
        nights.enumerated().sorted { a, b in
            let da = day(a.element) ?? "", db = day(b.element) ?? ""
            if da != db { return da > db }
            // A score that isn't a number sorts as no score: NaN compares false both ways, which
            // left the order up to the sort.
            let sa = NightScoreText.sortValue(a.element.score), sb = NightScoreText.sortValue(b.element.score)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }
}

/// Which nights Explore is about, on the map and in the sheet: the time control's.
///
/// It opens on all time, so someone with a few friends, or none, sees everything there is, with the row
/// still leading with the latest (`ExploreLatest`). A shorter stretch with nothing in it opens up to the
/// next one that has something, and the sheet says so: never an empty map, and never last week's night
/// under "last night".
public struct ExploreTimeFilter: Equatable {
    /// What was asked for, and what's shown.
    public let asked: ExploreTimeWindow
    public let window: ExploreTimeWindow
    public let friends: [ExploreRoute]
    public let own: [ExploreRoute]
    /// The row's: all of a stretch you picked, else the latest of everything.
    public let latest: ExploreLatest

    public var isWidened: Bool { asked != window }

    /// Whether each card says when it was: not under "last night", which has said it for all of them.
    /// VoiceOver always hears it (`ExploreNightWords.spoken`).
    public var cardsSayWhen: Bool { window != .lastNight }

    public static func make(friends: [ExploreRoute], own: [ExploreRoute], asked: ExploreTimeWindow = .allTime, now: Date,
                            calendar: Calendar = .current) -> ExploreTimeFilter {
        // Friends' nights decide; yours do when there are none of theirs.
        let deciding = friends.isEmpty ? own : friends
        let wider = ExploreTimeWindow.allCases.drop { $0 != asked }
        let window = wider.first { !within($0, deciding, now: now, calendar: calendar).isEmpty } ?? .allTime
        let shown = within(window, friends, now: now, calendar: calendar)
        let latest = window == .allTime ? ExploreLatest.make(shown, now: now, calendar: calendar)
            : ExploreLatest(window: window, nights: ExploreLatest.newestFirst(shown))
        return ExploreTimeFilter(asked: asked, window: window, friends: shown,
                                 own: within(window, own, now: now, calendar: calendar), latest: latest)
    }

    private static func within(_ window: ExploreTimeWindow, _ nights: [ExploreRoute], now: Date,
                               calendar: Calendar) -> [ExploreRoute] {
        guard let dates = window.nightDates(now: now, calendar: calendar) else { return nights }
        return nights.filter { night in ExploreLatest.day(night).map { dates.contains($0) } ?? false }
    }
}

/// The words on a friend's night.
public enum ExploreNightWords {
    /// Whose it is, or "A friend" when their profile didn't load.
    public static func owner(_ night: ExploreRoute) -> String {
        night.ownerShortName.isEmpty ? "A friend" : night.ownerShortName
    }

    /// Who and when, on a small card: "Sam · Sat · with Maya", or "Sam with Maya" where the title has said
    /// when (`ExploreTimeFilter.cardsSayWhen`).
    public static func byline(_ night: ExploreRoute, saysWhen: Bool, saysWith: Bool = true, now: Date,
                              calendar: Calendar = .current) -> String {
        if saysWhen, !saysWith, night.kind == .friend {
            let when = exploreCardWhen(nightDate: night.nightDate, now: now, calendar: calendar)
            return [owner(night), when].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if saysWhen || night.kind != .friend { return exploreCardByline(route: night, now: now, calendar: calendar) }
        return owner(night) + (night.withLine.map { " with \($0)" } ?? "")
    }

    /// Where it goes, on a small card: "Dante, then Smalls".
    public static func stopsLine(_ night: ExploreRoute) -> String {
        night.stopNames.filter { !$0.isEmpty }.prefix(2).joined(separator: ", then ")
    }

    /// The whole card in one sentence, for VoiceOver: "Sam with Maya, Last night. WV Holiday Bar Crawl.
    /// Dante, then Smalls."
    public static func spoken(_ night: ExploreRoute, now: Date, calendar: Calendar = .current) -> String {
        let who = owner(night) + (night.withLine.map { " with \($0)" } ?? "")
        let when = exploreCardWhen(nightDate: night.nightDate, now: now, calendar: calendar)
        let parts = [[who, when].compactMap { $0 }.joined(separator: ", "), night.title,
                     night.stopNames.joined(separator: ", then ")]
        return parts.filter { !$0.isEmpty }.map { $0 + "." }.joined(separator: " ")
    }
}

// MARK: - Where they go

/// A friend who has been to a place.
public struct ExploreFriend: Equatable, Identifiable {
    public let id: String
    /// Their first name, or their username. Empty when their profile didn't load.
    public let name: String
    public let avatarURL: String?

    public init(id: String, name: String, avatarURL: String? = nil) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
    }
}

/// A place friends have been, from the nights they posted.
public struct ExploreFriendPlace: Equatable, Identifiable {
    public let name: String
    public let coordinate: ExploreCoordinate
    /// Each friend once, the latest to go first.
    public private(set) var friends: [ExploreFriend]
    /// The latest night anyone went ("yyyy-MM-dd").
    public let lastNight: String

    init(name: String, coordinate: ExploreCoordinate, friends: [ExploreFriend], lastNight: String) {
        self.name = name
        self.coordinate = coordinate
        self.friends = friends
        self.lastNight = lastNight
    }

    public var id: String {
        WeekPlace.key(name) + String(format: "@%.4f,%.4f", coordinate.latitude, coordinate.longitude)
    }

    /// The place as Explore opens it.
    public var place: WeekPlace {
        WeekPlace(name: name, area: coordinate.nearestNeighborhood, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// "Sam and Ava have been". Never how many, and never when: nobody is there now.
    public var line: String {
        let names = friends.map(\.name).filter { !$0.isEmpty }
        guard let first = names.first else { return "A friend has been" }
        guard friends.count > 1 else { return "\(first) has been" }
        // More than three, or one whose name isn't known.
        if friends.count > 3 || names.count < friends.count {
            return names.prefix(2).joined(separator: ", ") + " and others have been"
        }
        return joinedNames(names) + " have been"
    }

    /// Two stops with one name this close are the same place; farther apart, two branches.
    static let sameMeters = 200.0

    /// The places on friends' `nights` that are in `reach`: the most different friends first, then the
    /// latest visit, then by name.
    public static func make(_ nights: [ExploreRoute], in reach: ExploreReach?) -> [ExploreFriendPlace] {
        var places: [ExploreFriendPlace] = []
        // Where each name's places are in `places`.
        var named: [String: [Int]] = [:]
        for night in ExploreLatest.newestFirst(nights) where night.kind == .friend {
            guard let owner = night.ownerId?.lowercased(), !owner.isEmpty else { continue }
            let friend = ExploreFriend(id: owner, name: night.ownerShortName, avatarURL: night.ownerAvatarURL)
            for stop in night.stops where reach?.includes(stop.coordinate) ?? true {
                let key = WeekPlace.key(stop.name)
                guard !key.isEmpty else { continue }
                let known = named[key] ?? []
                if let i = known.first(where: { places[$0].coordinate.distance(to: stop.coordinate) <= sameMeters }) {
                    if !places[i].friends.contains(where: { $0.id == owner }) { places[i].friends.append(friend) }
                } else {
                    named[key, default: []].append(places.count)
                    places.append(ExploreFriendPlace(name: stop.name, coordinate: stop.coordinate, friends: [friend],
                                                     lastNight: String((night.nightDate ?? "").prefix(10))))
                }
            }
        }
        return places.sorted { a, b in
            if a.friends.count != b.friends.count { return a.friends.count > b.friends.count }
            if a.lastNight != b.lastNight { return a.lastNight > b.lastNight }
            return a.id < b.id
        }
    }
}
