import Foundation

/// Every list Explore's screen draws, worked out together from what has loaded.
///
/// These were computed properties built on each other, so one redraw rebuilt the whole night
/// library several times, and dragging the sheet redraws on every tick. The screen keeps one of
/// these (`LastAnswer`) until something it was made from changes.
public struct ExploreRouteLists {
    /// The friends' nights Explore shows, and what it calls them (`ExploreLatest`).
    public let latest: ExploreLatest
    /// The same nights in the row's order: the one that leads, then newest first. The pager's too.
    public let browse: [ExploreRoute]
    /// Where friends have been, from every night of theirs that's loaded (`ExploreFriendPlace`).
    public let places: [ExploreFriendPlace]
    /// All your own nights with a place.
    public let own: [ExploreRoute]
    /// Every night the map can draw: an open area's nights come in this order.
    public let all: [ExploreRoute]
    public let allIds: [String]
    /// The glowing areas: bright where you've logged a night, dim where only others have.
    public let highlights: [ExploreHighlight]

    /// The first card.
    public var lead: ExploreRoute? { browse.first }

    /// - Parameters:
    ///   - friends: your friends' nights in the area.
    ///   - own: your own nights, every one.
    ///   - reach: the area Explore is about.
    ///   - leadId: the night that leads (`ExploreLead`), when it's one of those shown.
    public init(friends: [ExploreRoute], own: [ExploreRoute], modules: ExploreServerModules, now: Date,
                reach: ExploreReach? = nil, leadId: String? = nil, calendar: Calendar = .current) {
        let latest = ExploreLatest.make(friends, now: now, calendar: calendar)
        let lead = latest.nights.filter { $0.id == leadId }
        let crowd = modules.crowdMapRoutes()
        self.latest = latest
        browse = ExploreBrowse.order([lead, latest.nights])
        places = ExploreFriendPlace.make(friends, in: reach)
        self.own = own
        all = ExploreBrowse.order([browse, friends, crowd, own])
        allIds = all.map(\.id)
        highlights = ExploreHighlights.make(routes: friends + own + crowd, heat: modules.heat)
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
