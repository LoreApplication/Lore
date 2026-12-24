import Foundation

// Which of the nights Explore shows (`ExploreLatest`) is its first card, with its route already on the
// map (Noah, Dec 23 2026). The rest follow newest first.
//
// A friend's night can lead when all of this holds:
//   - two or more stops on the map, every one of them in the area Explore is about;
//   - you weren't on it, and haven't opened it in the last two weeks;
//   - nothing says they didn't love it (a score under 7);
//   - it didn't lead yesterday.
// Then, in this order: nights that haven't led this week; the people closest to you (the people
// web's rings); then points for how high they ranked it, a photo, somewhere to go out from Thursday
// to Saturday, and a little of the day's shuffle, so tomorrow's is another.
//
// The day's pick stays the day's pick. Only posted public nights reach Explore, and blocked people's
// never do. When none can lead, the newest is first.

/// What the phone remembers for it, by lowercased night id. Days are the week's own
/// (`WeekRhythm.dayString`: they change at 5 AM).
public struct ExploreLeadMemory: Codable, Equatable, Sendable {
    /// The day each night was last opened.
    public private(set) var opened: [String: String] = [:]
    /// The day each night last led.
    public private(set) var led: [String: String] = [:]
    private var day = ""
    private var picked: [String] = []

    /// The most nights kept in each list.
    static let limit = 300

    public init() {}

    public mutating func open(_ nightId: String, on day: String) {
        opened[nightId.lowercased()] = day
        Self.trim(&opened)
    }

    /// `day`'s picks so far.
    func picks(on day: String) -> [String] { self.day == day ? picked : [] }

    mutating func pick(_ nightId: String, on day: String) {
        if self.day != day {
            self.day = day
            picked = []
        }
        if !picked.contains(nightId) { picked.append(nightId) }
    }

    mutating func lead(_ nightId: String, on day: String) {
        led[nightId] = day
        Self.trim(&led)
    }

    private static func trim(_ days: inout [String: String]) {
        guard days.count > limit, let oldest = days.min(by: { $0.value < $1.value })?.key else { return }
        days[oldest] = nil
    }
}

public enum ExploreLead {
    /// A night opened this many days ago can lead again.
    static let openedDays = 14
    /// A night that led this many days ago has rested.
    static let restDays = 7
    /// Under this they didn't love it.
    static let lovedScore = 7.0

    /// What the choice is made from besides the nights.
    public struct Facts {
        public var now: Date
        public var calendar: Calendar
        /// The area Explore is about.
        public var reach: ExploreReach
        /// Nights out with each person, by lowercased user id.
        public var nightsTogether: [String: Int]
        /// Nights with a photo on this phone, by lowercased id.
        public var withPhotos: Set<String>
        /// Nights you have your own copy of, by lowercased id.
        public var yourCopies: Set<String>

        public init(now: Date, calendar: Calendar = .current, reach: ExploreReach, nightsTogether: [String: Int] = [:],
                    withPhotos: Set<String> = [], yourCopies: Set<String> = []) {
            self.now = now
            self.calendar = calendar
            self.reach = reach
            self.nightsTogether = nightsTogether
            self.withPhotos = withPhotos
            self.yourCopies = yourCopies
        }

        var day: String { WeekRhythm.dayString(now, calendar: calendar) }
        /// Thursday to Saturday.
        var isGoingOutNight: Bool {
            let weekday = calendar.component(.weekday, from: WeekRhythm.lensDay(now, calendar: calendar))
            return (5...7).contains(weekday)
        }
    }

    // MARK: Choosing

    /// The night to lead with, out of `nights`: today's pick while it can still lead, else a new one.
    public static func choose(from nights: [ExploreRoute], facts: Facts, memory: inout ExploreLeadMemory) -> ExploreRoute? {
        let day = facts.day
        let possible = nights.filter { canLead($0, facts: facts) }
        for id in memory.picks(on: day) {
            // Opened since: it's still today's.
            if let same = possible.first(where: { key($0) == id }) { return same }
        }
        let known = memory
        let fresh = possible.filter { isFresh($0, day: day, memory: known) }
        let places: [Place] = fresh.map { place(of: $0, facts: facts, memory: known) }
        guard let first = places.indices.min(by: { places[$0].comes(before: places[$1]) }) else { return nil }
        let chosen = fresh[first]
        if let id = key(chosen) {
            memory.pick(id, on: day)
            memory.lead(id, on: day)
        }
        return chosen
    }

    private static func key(_ night: ExploreRoute) -> String? { night.nightId?.lowercased() }

    static func canLead(_ night: ExploreRoute, facts: Facts) -> Bool {
        guard night.kind == .friend, let id = key(night), night.stops.count >= 2 else { return false }
        guard !night.includesYou, !facts.yourCopies.contains(id) else { return false }
        if let score = night.score, score.isFinite, score < lovedScore { return false }
        return night.stops.allSatisfy { facts.reach.includes($0.coordinate) }
    }

    private static func isFresh(_ night: ExploreRoute, day: String, memory: ExploreLeadMemory) -> Bool {
        guard let id = key(night) else { return false }
        if let opened = memory.opened[id], daysAgo(opened, day) < openedDays { return false }
        if let led = memory.led[id], daysAgo(led, day) < 2 { return false }
        return true
    }

    /// Whole days from `then` to `day`; a day that can't be read, or one still to come, is today.
    private static func daysAgo(_ then: String, _ day: String) -> Int { max(0, SeenAgain.days(from: then, to: day) ?? 0) }

    // MARK: The order

    private struct Place {
        let rested: Bool
        /// 0 is closest.
        let ring: Int
        let points: Double
        let id: String

        func comes(before other: Place) -> Bool {
            if rested != other.rested { return rested }
            if ring != other.ring { return ring < other.ring }
            if points != other.points { return points > other.points }
            return id < other.id
        }
    }

    private static func place(of night: ExploreRoute, facts: Facts, memory: ExploreLeadMemory) -> Place {
        let id = key(night) ?? night.id
        let ledDaysAgo = memory.led[id].map { daysAgo($0, facts.day) } ?? restDays
        return Place(rested: ledDaysAgo >= restDays, ring: ring(night, facts), points: points(night, facts), id: id)
    }

    private static func ring(_ night: ExploreRoute, _ facts: Facts) -> Int {
        let nights = facts.nightsTogether[(night.ownerId ?? "").lowercased()] ?? 0
        guard nights > 0 else { return 3 }
        switch PeopleRing.forNights(nights) {
        case .inner: return 0
        case .middle: return 1
        case .outer: return 2
        }
    }

    static func points(_ night: ExploreRoute, _ facts: Facts) -> Double {
        let id = key(night) ?? night.id
        var p = SeenAgain.shuffle(id, day: facts.day)
        if let rank = night.ownerRank, FriendRank.shows(rank) {
            p += rank <= 3 ? 6 : 4
        } else if let score = night.score, score >= 8.5 {
            p += 2
        }
        if facts.withPhotos.contains(id) { p += 2 }
        if facts.isGoingOutNight, night.stops.contains(where: { goingOut.contains($0.placeType) }) { p += 3 }
        return p
    }

    private static let goingOut: Set<ExplorePlaceType> = [.cocktailBar, .wineBar, .pub, .dive, .club, .rooftop]
}
