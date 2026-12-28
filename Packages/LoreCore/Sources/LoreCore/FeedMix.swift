import Foundation

// What can take the feed's one spot (`FeedExtras`), and what each says (Noah, Dec 23 2026: "we need to
// have trending nights and friend recommendations mixed in the feed").
//
// - "People you might know".
// - "Popular with your friends": one friend's night, already in the feed, moved up to the spot.
// - A night many people did, as places only ("Trending in the West Village"). Until enough people use
//   Lore the server has none.
//
// Lore shows nights only to followers and the people tagged on them: nothing here is a stranger's
// night. Rules and words only; the app's side is LoreApp/Views/FeedMixViews.swift.

public enum FeedMix {
    public static let mostPeople = 12

    // MARK: Popular with your friends

    /// A night as the count reads it.
    public struct Buzz: Equatable {
        public let id: String
        public let nightDate: String
        public let isMine: Bool
        /// Reactions, without yours, and comments.
        public let total: Int
        /// How many people you follow reacted, its owner aside.
        public let friends: Int

        public init(id: String, nightDate: String, isMine: Bool, total: Int, friends: Int) {
            self.id = id
            self.nightDate = nightDate
            self.isMine = isMine
            self.total = total
            self.friends = friends
        }
    }

    static let popularTotal = 3
    /// The label says "your friends": two of them, not one person's three comments.
    static let popularFriends = 2
    static let popularDays = 7

    /// The friends' night of the last 7 days with the most reactions and comments, the first in the
    /// feed on a tie. Nil when none has enough. Never yours.
    public static func popular(_ nights: [Buzz], now: Date, calendar: Calendar) -> String? {
        let since = WeekRhythm.dayString(now, offset: -popularDays, calendar: calendar)
        let enough = nights.filter {
            !$0.isMine && String($0.nightDate.prefix(10)) >= since && $0.total >= popularTotal && $0.friends >= popularFriends
        }
        let most = enough.map(\.total).max()
        return enough.first { $0.total == most }?.id
    }

    /// `ids` with the popular night up at `spot`, counted from 0. One already higher stays where it is.
    static func raise(_ popular: String?, in ids: [String], to spot: Int = FeedExtras.spot) -> [String] {
        guard let popular, let at = ids.firstIndex(of: popular), at > max(spot, 0) else { return ids }
        var out = ids
        out.insert(out.remove(at: at), at: max(spot, 0))
        return out
    }

    // MARK: People you might know

    /// `suggested` in its order, each once, without anyone in `leavingOut` (people you follow, blocked,
    /// yourself).
    public static func people(_ suggested: [String], leavingOut: Set<String>) -> [String] {
        var seen = Set(leavingOut.map { $0.lowercased() })
        return Array(suggested.filter { seen.insert($0.lowercased()).inserted }.prefix(mostPeople))
    }

    static let restDays = 7

    /// Whether the row is put away: for a week from the day its X was tapped.
    public static func peopleRest(putAway day: String?, today: String) -> Bool {
        guard let day, let days = SeenAgain.days(from: day, to: today) else { return false }
        return (0..<restDays).contains(days)
    }

    // MARK: Trending

    /// The crowd's busiest route around where you go out.
    public static func trending(_ crowd: [ExploreRoute]) -> ExploreRoute? {
        crowd.first { $0.kind == .crowd && $0.stops.count >= 2 }
    }

    // MARK: The feed's nights

    /// The feed's nights, top to bottom.
    public static func nights(in items: [WeekFeedItem]) -> [(id: String, band: WeekFeedBand)] {
        items.compactMap { item in
            if case .night(let id, let band) = item { return (id, band) }
            return nil
        }
    }

    /// The new ones, where the popular night can be: not Monday's tiles, nor the nights you've seen.
    public static func newNights(in items: [WeekFeedItem]) -> Set<String> {
        Set(nights(in: items).filter { $0.band == .recent || $0.band == .unseen }.map(\.id))
    }

    /// Whether this night can still be moved up and labelled: a new one that hasn't been on screen.
    public static func canRaise(_ nightId: String, in items: [WeekFeedItem], reached: Int) -> Bool {
        guard newNights(in: items).contains(nightId),
              let at = nights(in: items).firstIndex(where: { $0.id == nightId }) else { return false }
        return at >= reached
    }
}

public enum FeedMixCopy {
    public static let popular = "Popular with your friends"
    public static let putAwayPeople = "Hide people you might know"
    public static let putAwayPeopleHint = "Hides this for a week"

    /// "Trending in the West Village", or Explore's own label where the area has no name.
    public static func trending(_ route: ExploreRoute) -> String {
        guard let area = ExploreNeighbourhoods.area(of: route)?.name else { return ExplorePeekCopy.crowdLabel }
        return "Trending " + WeekRhythm.inArea(area)
    }

    /// "Dinner, then a bar". A route named only by its stops, which the card lists anyway, takes the
    /// crowd's label.
    public static func trendingTitle(_ route: ExploreRoute) -> String {
        route.title == route.stopsLine ? ExplorePeekCopy.crowdLabel : route.title
    }
}
