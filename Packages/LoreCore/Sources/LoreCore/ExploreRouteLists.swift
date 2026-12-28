import Foundation

/// Every list Explore's screen draws, worked out together from what has loaded.
///
/// These were computed properties built on each other, so one redraw rebuilt the whole night
/// library several times, and dragging the sheet redraws on every tick. The screen keeps one of
/// these (`LastAnswer`) until something it was made from changes.
public struct ExploreRouteLists {
    /// The stretch of time the control at the top is on.
    public let time: ExploreTimeFilter
    /// The control has something to choose between: a friend's night, from any time.
    public let hasTime: Bool
    /// The friends' nights the row shows, and what it calls them (`ExploreLatest`).
    public let latest: ExploreLatest
    /// The low sheet's row: those nights, the one that leads first. With too few to swipe through,
    /// the suggested ones follow; with neither, your own around here (`yours`).
    public let browse: [ExploreRoute]
    /// Your friends' nights in the list: the ones before the row's, or the row's when that's all.
    public let people: [ExploreRoute]
    /// Where friends have been, from their nights in that time (`ExploreFriendPlace`).
    public let places: [ExploreFriendPlace]
    /// Lore's suggested nights, nearest first.
    public let picks: [ExploreRoute]
    /// The crowd's favorite nights, nearest first.
    public let crowd: [ExploreRoute]
    /// Your own nights in the list, newest first. Only where there would be nothing else at all (no friend's
    /// night, and nothing Lore can suggest there): Explore is everyone else's nights, and yours are on Lists
    /// and your profile (Noah, Dec 27).
    public let yours: [ExploreRoute]
    /// All your own nights with a place, from any time. They choose the area Explore is about; they aren't
    /// on the map or in the list, except as in `yours`.
    public let own: [ExploreRoute]
    /// Every night the map can draw: an open area's nights come in this order.
    public let all: [ExploreRoute]
    public let allIds: [String]
    /// The glowing areas: where your friends' and the crowd's nights are.
    public let highlights: [ExploreHighlight]

    /// The first card.
    public var lead: ExploreRoute? { browse.first }

    /// The night the map opens on: the first card's. When that's only a suggestion, you've logged nights and
    /// something glows around them, nil: it opens on where you go out. With nothing glowing, the suggestion's
    /// route is better than empty streets.
    public var opening: ExploreRoute? {
        guard let lead else { return nil }
        switch lead.kind {
        case .friend, .mine: return lead
        case .pick, .crowd: return own.isEmpty || highlights.isEmpty ? lead : nil
        }
    }

    /// The most of your own nights listed.
    public static let mostOwn = 10

    /// - Parameters:
    ///   - friends: your friends' nights in the area.
    ///   - own: your own nights, every one.
    ///   - picks: Lore's suggested nights in the area.
    ///   - window: what the time control asks for.
    ///   - reach: the area Explore is about.
    ///   - leadId: the night that leads (`ExploreLead`), when it's one of those shown.
    ///   - loaded: false until the first load is over. The row waits for your friends' nights rather
    ///     than show others first.
    public init(friends: [ExploreRoute], own: [ExploreRoute], picks: [ExploreRoute] = [], modules: ExploreServerModules,
                now: Date, window: ExploreTimeWindow = .allTime, reach: ExploreReach? = nil, leadId: String? = nil, loaded: Bool = true,
                calendar: Calendar = .current) {
        let crowd = Self.nearestFirst(modules.crowdMapRoutes(), to: reach?.center)
        let picks = Self.nearestFirst(picks, to: reach?.center)
        // Yours, only when that's all there is.
        let mine = loaded && friends.isEmpty && crowd.isEmpty && picks.isEmpty ? own : []
        let time = ExploreTimeFilter.make(friends: friends, own: mine, asked: window, now: now, calendar: calendar)
        let latest = time.latest
        hasTime = !friends.isEmpty || !mine.isEmpty
        self.time = time
        let lead = latest.nights.filter { $0.id == leadId }
        let ownLatest = ExploreLatest.newestFirst(time.own)
        var row = [lead, latest.nights]
        if loaded, latest.nights.count < ExploreLatest.enough { row += [crowd, picks] }
        if loaded, row.allSatisfy(\.isEmpty) {
            row = [Array(ownLatest.filter { reach?.includes($0) ?? true }.prefix(Self.mostOwn))]
        }
        let inRow = Set(latest.nights.map(\.id))
        let earlier = ExploreLatest.newestFirst(time.friends).filter { !inRow.contains($0.id) }
        self.latest = latest
        browse = ExploreBrowse.order(row)
        people = earlier.isEmpty ? latest.nights : earlier
        places = ExploreFriendPlace.make(time.friends, in: reach)
        self.picks = picks
        self.crowd = crowd
        yours = Array(ownLatest.prefix(Self.mostOwn))
        self.own = own
        all = ExploreBrowse.order([browse, time.friends, crowd, time.own, picks])
        allIds = all.map(\.id)
        // The crowd's light is from the whole last month: it isn't last night's or this week's.
        let isWide = time.window == .month || time.window == .allTime
        highlights = ExploreHighlights.make(routes: time.friends + time.own + (isWide ? crowd : []),
                                            heat: isWide ? modules.heat : [])
    }

    /// The nights to swipe through around an open one: the row's, else its section's.
    public func pager(for id: String?) -> [ExploreRoute] {
        [browse, people, crowd, picks, yours].first { $0.contains { $0.id == id } } ?? browse
    }

    /// By where each starts; as they came with no middle to measure from.
    static func nearestFirst(_ routes: [ExploreRoute], to center: ExploreCoordinate?) -> [ExploreRoute] {
        guard let center, center.isValid else { return routes }
        func meters(_ route: ExploreRoute) -> Double {
            route.stops.first.map { $0.coordinate.distance(to: center) } ?? .infinity
        }
        let measured = routes.map { (route: $0, meters: meters($0)) }.enumerated()
        let sorted = measured.sorted { a, b in
            a.element.meters != b.element.meters ? a.element.meters < b.element.meters : a.offset < b.offset
        }
        return sorted.map { $0.element.route }
    }
}

/// Which day it is, and which night (`ExploreTimeWindow.currentNight`), where the phone is. Plain
/// arithmetic: it's part of a question asked many times in one screen update.
public struct ExploreDay: Equatable {
    /// Days since 1970, on the phone's own clock.
    public let day: Int
    /// The same for the night: before 7 AM it's still the one before.
    public let night: Int
    public let timeZone: TimeZone

    public init(_ now: Date, timeZone: TimeZone = .current) {
        let wallClock = now.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: now))
        day = Int((wallClock / 86_400).rounded(.down))
        night = Int(((wallClock - Double(nightAfterMidnightEndHour) * 3_600) / 86_400).rounded(.down))
        self.timeZone = timeZone
    }
}
