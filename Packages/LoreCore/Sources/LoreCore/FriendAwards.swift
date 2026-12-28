import Foundation

// Year in review's "you and your people": up to three true lines about you and the friends you went
// out with. Only from your own nights, only about people you follow who are tagged on them. An award
// with too little behind it isn't there, and nothing says so. No line ranks one friend against
// another, counts who came least, or says how a night went when it wasn't a good one.

public struct AwardStop: Equatable {
    public let id: String
    public let name: String
    /// A bar or a club.
    public let isBar: Bool
    /// Someone's place: never named.
    public let isPrivate: Bool
    /// Time of day in minutes. Nil when the stop has none.
    public let minutes: Int?

    public init(id: String, name: String, isBar: Bool, isPrivate: Bool = false, minutes: Int? = nil) {
        self.id = id.lowercased()
        self.name = name
        self.isBar = isBar
        self.isPrivate = isPrivate
        self.minutes = minutes
    }
}

public struct AwardPerson: Equatable {
    public let id: String
    /// First name.
    public let name: String
    /// The stops they were at. Nil: the whole night.
    public let stopIds: Set<String>?

    public init(id: String, name: String, stopIds: Set<String>? = nil) {
        self.id = id.lowercased()
        self.name = name
        self.stopIds = stopIds.map { Set($0.map { $0.lowercased() }) }
    }

    func wasAt(_ stop: AwardStop) -> Bool { stopIds?.contains(stop.id) ?? true }
}

public struct AwardNight: Equatable {
    public let title: String
    /// "yyyy-MM-dd".
    public let date: String
    /// Your score for it. Nil: not ranked.
    public let score: Double?
    public let isLoved: Bool
    /// Only me: never in anything that's shared.
    public let isOnlyMe: Bool
    public let stops: [AwardStop]
    public let people: [AwardPerson]

    public init(title: String, date: String, score: Double?, isLoved: Bool, isOnlyMe: Bool = false,
                stops: [AwardStop], people: [AwardPerson]) {
        self.title = title
        self.date = String(date.prefix(10))
        self.score = score
        self.isLoved = isLoved
        self.isOnlyMe = isOnlyMe
        self.stops = stops
        self.people = people
    }
}

public struct FriendAward: Equatable, Identifiable {
    public enum Kind: String { case loyal, latest, best }
    public let kind: Kind
    /// "Most loyal bar"
    public let label: String
    /// "Smalls"
    public let value: String
    /// "6 nights with Sam"
    public let detail: String

    public var id: String { kind.rawValue }
    public var spoken: String { "\(label): \(value), \(detail)" }
}

public enum FriendAwards {
    public static let title = "you and your people"
    public static func shareTitle(year: Int) -> String { "you and your people, \(year)" }

    /// The same place with the same friend on this many nights.
    public static let loyalNights = 3
    /// Ranked nights in the year before one can be its best.
    public static let bestOf = 3

    /// The year's awards, most telling first. `nights` are that year's.
    public static func awards(_ nights: [AwardNight]) -> [FriendAward] {
        [loyal(nights), latest(nights), best(nights)].compactMap { $0 }
    }

    /// What Share sends: worked out again without the Only me nights, and only the lines that are
    /// still true of the whole year. A best night that isn't the best, or a bar that only leads
    /// because the real one is private, stays out.
    public static func shareable(_ nights: [AwardNight]) -> [FriendAward] {
        let all = awards(nights)
        return awards(nights.filter { !$0.isOnlyMe }).filter { award in
            all.contains { $0.kind == award.kind && $0.label == award.label && $0.value == award.value
                && (award.kind == .loyal || $0.detail == award.detail) }
        }
    }

    // MARK: Most loyal bar

    /// The place you've been to on the most nights with one friend. Friends who were there on exactly
    /// the same nights are named together.
    private static func loyal(_ nights: [AwardNight]) -> FriendAward? {
        struct Pair { var place: String; var person: String; var dates: Set<String> }
        var pairs: [String: Pair] = [:]
        var places: [String: (name: String, isBar: Bool)] = [:]
        var names: [String: String] = [:]
        for night in nights.sorted(by: { $0.date < $1.date }) {
            for stop in night.stops where !stop.isPrivate {
                let place = tasteKey(stop.name)
                guard !place.isEmpty else { continue }
                // The newest spelling.
                places[place] = (stop.name, stop.isBar)
                for person in night.people where person.wasAt(stop) && !person.name.isEmpty {
                    names[person.id] = person.name
                    pairs[place + "|" + person.id, default: Pair(place: place, person: person.id, dates: [])]
                        .dates.insert(night.date)
                }
            }
        }
        // A tie goes to the more recent, then by name, so it's the same every time.
        let top = pairs.values.max { a, b in
            if a.dates.count != b.dates.count { return a.dates.count < b.dates.count }
            let la = a.dates.max() ?? "", lb = b.dates.max() ?? ""
            if la != lb { return la < lb }
            return (a.place, a.person) > (b.place, b.person)
        }
        guard let top, top.dates.count >= loyalNights, let place = places[top.place] else { return nil }
        let together = pairs.values.filter { $0.place == top.place && $0.dates == top.dates }
            .compactMap { names[$0.person] }.sorted()
        return FriendAward(kind: .loyal, label: place.isBar ? "Most loyal bar" : "Most loyal spot", value: place.name,
                           detail: "\(top.dates.count) nights with \(personFromNames(together))")
    }

    // MARK: Latest stop

    /// The latest stop with a friend at it, once it's past midnight. A stop's time is when you got
    /// there, so it says "stop", not when the night ended.
    private static func latest(_ nights: [AwardNight]) -> FriendAward? {
        var found: (key: Int, date: String, stop: AwardStop, people: [String])?
        for night in nights {
            for stop in night.stops {
                guard let minutes = stop.minutes else { continue }
                let key = nightTimelineKey(minutes)
                let people = night.people.filter { $0.wasAt(stop) && !$0.name.isEmpty }.map(\.name)
                guard key >= 24 * 60, !people.isEmpty else { continue }
                if let best = found, (best.key, best.date) >= (key, night.date) { continue }
                found = (key, night.date, stop, people)
            }
        }
        guard let found else { return nil }
        let with = "with \(personFromNames(found.people))"
        return FriendAward(kind: .latest, label: "Latest stop", value: fullClockLabel(found.stop.minutes ?? 0),
                           detail: found.stop.isPrivate ? with : "\(found.stop.name) \(with)")
    }

    // MARK: Best night

    /// The year's best-ranked night, when you loved it and a friend was on it.
    private static func best(_ nights: [AwardNight]) -> FriendAward? {
        let ranked = nights.filter { $0.score != nil }
        guard ranked.count >= bestOf, let top = ranked.compactMap(\.score).max() else { return nil }
        let first = ranked.filter { $0.score == top }
        // Two at the top: neither is the best.
        guard first.count == 1, first[0].isLoved else { return nil }
        let people = first[0].people.map(\.name).filter { !$0.isEmpty }
        let title = first[0].title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !people.isEmpty, !title.isEmpty else { return nil }
        return FriendAward(kind: .best, label: "Best night", value: title, detail: "with \(personFromNames(people))")
    }
}
