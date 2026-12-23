import Foundation

/// Every list of nights Explore's screen draws, worked out together from what has loaded.
///
/// These were computed properties built on each other, so one redraw rebuilt the whole night
/// library several times, and dragging the sheet redraws on every tick. The screen keeps one of
/// these (`LastAnswer`) until something it was made from changes.
public struct ExploreRouteLists {
    /// Your people's nights in the window.
    public let friends: [ExploreRoute]
    /// All your own nights with a place.
    public let own: [ExploreRoute]
    /// Your own nights in the window.
    public let ownInWindow: [ExploreRoute]
    public let picks: [ExploreRoute]
    public let crowd: [ExploreRoute]
    /// People you follow with a posted night.
    public let postingFriends: Int
    /// "From your people" and "Your nights", filled from other windows while the city layers have
    /// nothing (`ExploreListOrder.filled`).
    public let peopleListed: [ExploreRoute]
    public let yoursListed: [ExploreRoute]
    /// Every night on screen, and what the map can draw. `peopleListed` is in it, so a night the
    /// list filled in from another window opens with its line and pins.
    public let all: [ExploreRoute]
    public let allIds: [String]
    /// Every night, in the sheet's order, nearest first on Near me: the peek's row and the pager.
    public let browse: [ExploreRoute]
    /// `browse`, then whatever else is on the map: the order an open area's nights come in.
    public let everyInOrder: [ExploreRoute]
    /// The window's glowing areas. Picks never light one.
    public let highlights: [ExploreHighlight]

    /// - Parameters:
    ///   - allFriends: your people's nights from every window.
    ///   - own: your own nights, every one.
    ///   - layersAnswerWindow: false while another window's server layers are still the ones held.
    ///     Then they're unknown, not empty, so the lists wait rather than fill in and un-fill.
    ///   - near: where you are, on Near me.
    ///   - reach: the area Explore is about: nights in your own neighborhoods lead each list.
    public init(allFriends: [ExploreRoute], own: [ExploreRoute], picks: [ExploreRoute],
                modules: ExploreServerModules, layersAnswerWindow: Bool, window: ExploreTimeWindow,
                now: Date, near: ExploreCoordinate? = nil, reach: ExploreReach? = nil,
                calendar: Calendar = .current) {
        func led(_ routes: [ExploreRoute]) -> [ExploreRoute] { reach?.leading(routes) ?? routes }
        let friends = led(exploreRoutes(allFriends, in: window, now: now, calendar: calendar))
        let ownInWindow = exploreRoutes(own, in: window, now: now, calendar: calendar)
        let crowd = led(modules.crowdMapRoutes(window: window))
        let ledPicks = led(picks)
        let cityLayersEmpty = layersAnswerWindow
            && modules.hotPlaces.isEmpty && crowd.isEmpty && modules.trends.isEmpty
        let people = ExploreListOrder.filled(inWindow: friends, all: led(allFriends), cityLayersEmpty: cityLayersEmpty)
        let yours = Array(ExploreListOrder.filled(inWindow: ownInWindow, all: own,
                                                  cityLayersEmpty: cityLayersEmpty).prefix(10))
        let posting = ExploreListOrder.postingFriends(allFriends)
        let all = people + own + ledPicks + crowd
        let browse = ExploreBrowse.order(
            ExploreListOrder.browseGroups(postingFriends: posting, people: people, crowd: crowd,
                                          picks: ledPicks, yours: yours), near: near)
        self.friends = friends
        self.own = own
        self.ownInWindow = ownInWindow
        self.picks = ledPicks
        self.crowd = crowd
        self.postingFriends = posting
        self.peopleListed = people
        self.yoursListed = yours
        self.all = all
        self.allIds = all.map(\.id)
        self.browse = browse
        self.everyInOrder = ExploreBrowse.order([browse, all])
        self.highlights = ExploreHighlights.make(routes: friends + ownInWindow + crowd, heat: modules.heat)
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
