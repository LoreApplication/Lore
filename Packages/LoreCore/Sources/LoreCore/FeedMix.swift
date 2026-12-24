import Foundation

// What's mixed in among the feed's nights (Noah, Dec 23 2026: "we need to have trending nights and
// friend recommendations mixed in the feed").
//
// - "People you might know", one row after the 2nd night.
// - "Popular with your friends": one friend's night, already in the feed, moved up to 3rd.
// - After the 5th night, a night many people did, as places only ("Trending in the West Village").
//   Until enough people use Lore the server has none, and one Lore pick takes the spot, called that.
//
// Lore shows nights only to followers and the people tagged on them: nothing here is a stranger's
// night. Nothing lands above a night you've already reached, so the feed never moves as you read.
// Rules and words only; the app's side is LoreApp/Views/FeedMixViews.swift.

public struct FeedMix: Equatable {
    /// The one thing after the 5th night.
    public enum Extra: Equatable {
        /// An unnamed route from the server (`hot_routes`): places, never people.
        case crowd(ExploreRoute)
        case pick(WeekPlace)
    }

    /// Who the row shows, by id. Empty for no row.
    public var people: [String]
    /// The friend's night labelled "Popular with your friends".
    public var popular: String?
    public var extra: Extra?

    public init(people: [String] = [], popular: String? = nil, extra: Extra? = nil) {
        self.people = people
        self.popular = popular
        self.extra = extra
    }

    /// The row of people comes after this many nights.
    public static let peopleAfter = 2
    /// The trending night, or the pick, after this many.
    public static let extraAfter = 5
    /// At least this many nights between two things mixed in.
    public static let gap = 3
    /// The popular night is 3rd in its band, or higher if it already was.
    static let popularSpot = 2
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

    /// `ids` with the popular night up at 3rd. One already higher stays where it is.
    static func raise(_ popular: String?, in ids: [String]) -> [String] {
        guard let popular, let at = ids.firstIndex(of: popular), at > popularSpot else { return ids }
        var out = ids
        out.insert(out.remove(at: at), at: popularSpot)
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

    // MARK: Trending, or a Lore pick

    /// What goes after the 5th night: the crowd's busiest route around where you go out, else a Lore
    /// pick. No pick in a feed that soon ends on the shelf of them.
    public static func extra(crowd: [ExploreRoute], picks: [WeekPlace], nights: Int) -> Extra? {
        guard nights >= extraAfter else { return nil }
        if let route = crowd.first(where: { $0.kind == .crowd && $0.stops.count >= 2 }) { return .crowd(route) }
        guard nights >= extraAfter * 2 else { return nil }
        return picks.first.map(Extra.pick)
    }

    // MARK: Holding still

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

    /// What was already there stays. Something new joins only below what's been on screen: `reached` is
    /// how many nights down the feed has got, and `items` is the feed as it is now.
    public func settled(with new: FeedMix, items: [WeekFeedItem], reached: Int) -> FeedMix {
        var out = self
        if out.people.isEmpty, reached <= Self.peopleAfter { out.people = new.people }
        if out.extra == nil, reached <= Self.extraAfter { out.extra = new.extra }
        let nights = Self.nights(in: items)
        if !nights.contains(where: { $0.id == out.popular }) { out.popular = nil }
        if out.popular == nil, let id = new.popular, let at = nights.firstIndex(where: { $0.id == id }),
           let first = nights.firstIndex(where: { $0.band == nights[at].band }),
           reached <= min(at, first + Self.popularSpot) {
            out.popular = id
        }
        return out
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

    /// Under a pick's name: "In the West Village".
    public static func pickLine(_ place: WeekPlace) -> String {
        guard let area = place.area, !area.isEmpty else { return "" }
        let line = WeekRhythm.inArea(area)
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}
