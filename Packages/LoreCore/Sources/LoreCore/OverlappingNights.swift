import Foundation

// Overlapping nights (behind `LaunchFlags.overlappingNights`, on): each person keeps their own
// copy of a night, and the copies that share a place and a time link up. Each person's path comes
// from their own night, so the person logging only ever says one thing: when the night became a
// different group ("New group from here", `NightGroups`). This file is the pure part: that split,
// what a viewer may see of a shared night (`OverlapNight.display(for:)`), the top-5 rank rule and
// the verdict line, the story between stops (`story(at:)`), the "both at Le Bain" moment and the
// words around them. No UI, no network.

// MARK: - Logging: "New group from here"

/// A night that was two groups: dinner with Mom and Dad, then Pacha with Sam and Ben. Stops before
/// `splitAt` (in night order) had the first group, stops from it on had the second. People are
/// keys (`WhoIcon.id` in the app). Late arrivals, early exits and "kept going" are never entered
/// here: they come from friends' own nights. With no split, nothing per stop is saved.
public struct NightGroups: Equatable {
    public enum Group: Equatable { case first, second }

    /// The first stop of the new group, in night order. Nil: one group all night.
    public private(set) var splitAt: Int?
    private var first: [String] = []
    private var second: [String] = []

    public init() {}

    public var isSplit: Bool { splitAt != nil }

    /// "New group from here" before stop `stop` (never the first). Everyone on the night so far
    /// stays with the first group; the new one starts empty.
    public mutating func split(at stop: Int, everyone: [String]) {
        guard stop >= 1 else { return }
        splitAt = stop
        first = everyone
        second = []
    }

    /// Undo: one group all night again. Nobody leaves the night.
    public mutating func unsplit() {
        splitAt = nil
        first = []
        second = []
    }

    /// Who's in `group`, in `everyone`'s order (the night's people now). With no split the first
    /// group is everyone and the second is nobody.
    public func people(in group: Group, everyone: [String]) -> [String] {
        guard isSplit else { return group == .first ? everyone : [] }
        let members = Set(group == .first ? first : second)
        return everyone.filter(members.contains)
    }

    /// Someone added from a group's row (they may be in both: Sam at dinner and at Pacha).
    public mutating func add(_ person: String, to group: Group) {
        guard isSplit else { return }
        switch group {
        case .first: if !first.contains(person) { first.append(person) }
        case .second: if !second.contains(person) { second.append(person) }
        }
    }

    /// Someone taken off a group's row. True when they're in neither group now, so they come off
    /// the night too (always true with no split).
    @discardableResult
    public mutating func remove(_ person: String, from group: Group) -> Bool {
        guard isSplit else { return true }
        switch group {
        case .first: first.removeAll { $0 == person }
        case .second: second.removeAll { $0 == person }
        }
        return !first.contains(person) && !second.contains(person)
    }

    /// Who was at each of `stopCount` stops (night order). Nil with one group all night: the
    /// night's own tags already say it.
    public func peopleByStop(stopCount: Int, everyone: [String]) -> [[String]]? {
        guard let splitAt, stopCount > splitAt else { return nil }
        let a = people(in: .first, everyone: everyone), b = people(in: .second, everyone: everyone)
        return (0..<stopCount).map { $0 < splitAt ? a : b }
    }
}

/// A group's heading on "Who was there?": "At Lucien", "Lucien to Le Bain".
public func nightGroupTitle(_ stopNames: [String]) -> String {
    guard let first = stopNames.first else { return "" }
    guard stopNames.count > 1, let last = stopNames.last else { return "At \(first)" }
    return "\(first) to \(last)"
}

// MARK: - A shared night

/// Someone on a shared night, as `fetchSharedNight` returns them.
public struct OverlapPerson: Identifiable, Hashable {
    public let id: String
    public var name: String
    public var avatarUrl: String?
    public var isMe: Bool
    /// Their own copy is private: they show as "Someone else who was there", with no name, stops,
    /// story line or rank.
    public var isPrivateCopy: Bool
    /// They logged the night, or added a stop of it to theirs. Someone only tagged by others has
    /// no night of their own; they show on the stops they were tagged at.
    public var hasOwnNight: Bool
    /// Where this night sits in their own ranking (1 = their best). Nil until they rank it.
    public var rankPosition: Int?
    /// How many nights they've ranked ("of 24").
    public var rankedNightCount: Int?
    /// They ranked it. The server sends no position outside someone's top 10, only this.
    public var ranked: Bool
    /// Their own copy of the night, when they have one.
    public var nightId: String?

    public init(id: String, name: String, avatarUrl: String? = nil, isMe: Bool = false,
                isPrivateCopy: Bool = false, hasOwnNight: Bool = true,
                rankPosition: Int? = nil, rankedNightCount: Int? = nil, ranked: Bool = false,
                nightId: String? = nil) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.isMe = isMe
        self.isPrivateCopy = isPrivateCopy
        self.hasOwnNight = hasOwnNight
        self.rankPosition = rankPosition
        self.rankedNightCount = rankedNightCount
        self.ranked = ranked || rankPosition != nil
        self.nightId = nightId
    }

    /// "Sam" for "Sam Kim".
    public var firstName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(separator: " ").first.map(String.init) ?? trimmed
    }

    /// "You" for the viewer, else the first name.
    public var shownName: String { isMe ? "You" : firstName }

    /// Up to two letters for an avatar without a photo.
    public var initials: String {
        if isMe { return "You".prefix(1).uppercased() }
        let words = name.split(separator: " ").filter { !$0.isEmpty }
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first }
        let out = String(letters).uppercased()
        return out.isEmpty ? "?" : out
    }

    /// The rank chip: "#3" for a top-10 night, "Ranked" otherwise, nil when not ranked (or private).
    /// Your own always shows its place.
    public var rankChip: String? {
        if isPrivateCopy { return nil }
        if isMe, let p = rankPosition, p >= 1 { return "#\(p)" }
        return sharedNightRankChip(position: rankPosition) ?? (ranked ? "Ranked" : nil)
    }
}

/// One stop of a shared night: the copies' stops at the same place and time, merged.
public struct OverlapStop: Identifiable, Hashable {
    public let id: String
    public var name: String
    public var category: Category
    public var area: String?
    /// Minutes since midnight.
    public var timeMinutes: Int?
    /// Who was here (person ids).
    public var peopleIds: [String]
    /// Whose night the stop came from.
    public var addedBy: String?
    /// A house party or someone's home: its name, area and people are only for those tagged there.
    public var isPrivatePlace: Bool
    /// "House party".
    public var privateKind: String?
    /// What "+ Add to my night" sends for this stop (the server's source stop), when it isn't `id`.
    public var addStopId: String?
    /// You already have this stop on your night.
    public var isOnMyNight: Bool
    /// "Cocktail bar".
    public var subtype: String?
    /// Where it is. Never set for a private place.
    public var latitude: Double?
    public var longitude: Double?
    /// Your own stop behind this row, when you have one.
    public var myStopId: String?

    public init(id: String, name: String, category: Category = .other, area: String? = nil,
                timeMinutes: Int? = nil, peopleIds: [String] = [], addedBy: String? = nil,
                isPrivatePlace: Bool = false, privateKind: String? = nil, addStopId: String? = nil,
                isOnMyNight: Bool = false, subtype: String? = nil, latitude: Double? = nil,
                longitude: Double? = nil, myStopId: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.area = area
        self.timeMinutes = timeMinutes
        self.peopleIds = peopleIds
        self.addedBy = addedBy
        self.isPrivatePlace = isPrivatePlace
        self.privateKind = privateKind
        self.addStopId = addStopId
        self.isOnMyNight = isOnMyNight
        self.subtype = subtype
        self.latitude = latitude
        self.longitude = longitude
        self.myStopId = myStopId
    }

    /// Under the name: "Drinks", or "Private place" for one you know the name of. Nil when the name is
    /// hidden: "A private place" has said it.
    public var kindLine: String? {
        guard isPrivatePlace else { return category.label }
        return name.hasPrefix(privatePlaceLabel(area: nil)) ? nil : privateKind ?? "Private place"
    }
}

/// A night and every linked copy of it, as the server sends it to one viewer.
public struct OverlapNight: Equatable {
    public var nightId: String
    public var title: String
    /// yyyy-MM-dd.
    public var date: String
    /// Whose night this is.
    public var ownerId: String
    public var people: [OverlapPerson]
    public var stops: [OverlapStop]

    public init(nightId: String, title: String, date: String, ownerId: String,
                people: [OverlapPerson], stops: [OverlapStop]) {
        self.nightId = nightId
        self.title = title
        self.date = date
        self.ownerId = ownerId
        self.people = people
        self.stops = stops
    }

    /// What `meId` sees. People only see what they shared with you:
    /// - a private place (a house party) you weren't tagged at is "A private place in Bed-Stuy",
    ///   with no name or people;
    /// - other people only when they were at a stop with you;
    /// - a stop you weren't at only when everyone at it was at a stop with you (a friend going on
    ///   alone still shows; another group's dinner never shows);
    /// - private copies only as a count ("Someone else who was there"): no name, stops or story.
    public func display(for meId: String) -> SharedNightDisplay {
        let me = meId.lowercased()
        let privateIds = Set(people.filter { $0.isPrivateCopy && $0.id.lowercased() != me }
                                   .map { $0.id.lowercased() })
        // A stop with nobody on it belongs to whoever added it (the owner, for old stops).
        func ids(_ stop: OverlapStop) -> [String] {
            let raw = stop.peopleIds.isEmpty ? [stop.addedBy ?? ownerId] : stop.peopleIds
            var seen = Set<String>()
            return raw.map { $0.lowercased() }.filter { !privateIds.contains($0) && seen.insert($0).inserted }
        }
        var together = Set<String>()
        for stop in stops {
            let here = ids(stop)
            if here.contains(me) { together.formUnion(here) }
        }
        together.remove(me)

        var visible: [(index: Int, stop: OverlapStop)] = []
        for (i, stop) in stops.enumerated() {
            let here = ids(stop)
            guard here.contains(me) || (!here.isEmpty && here.allSatisfy { together.contains($0) }) else { continue }
            var out = stop
            out.peopleIds = here
            if stop.isPrivatePlace && !here.contains(me) {
                out.name = privatePlaceLabel(area: stop.area)
                out.area = nil
                out.subtype = nil
                out.latitude = nil
                out.longitude = nil
                out.peopleIds = []
            }
            visible.append((i, out))
        }
        visible.sort { a, b in
            let ka = nightTimelineKey(a.stop.timeMinutes ?? 20 * 60)
            let kb = nightTimelineKey(b.stop.timeMinutes ?? 20 * 60)
            return ka == kb ? a.index < b.index : ka < kb
        }
        let shownStops = visible.map { $0.stop }

        let mePerson = people.first { $0.id.lowercased() == me }
            ?? OverlapPerson(id: me, name: "You", isMe: true)
        var shownPeople = [OverlapPerson]()
        shownPeople.append(OverlapPerson(id: me, name: mePerson.name, avatarUrl: mePerson.avatarUrl, isMe: true,
                                             isPrivateCopy: false, hasOwnNight: mePerson.hasOwnNight,
                                             rankPosition: mePerson.rankPosition,
                                             rankedNightCount: mePerson.rankedNightCount, ranked: mePerson.ranked,
                                             nightId: mePerson.nightId))
        func firstStop(_ id: String) -> Int {
            shownStops.firstIndex { $0.peopleIds.contains(id) } ?? Int.max
        }
        let others = people.enumerated()
            .filter { together.contains($0.element.id.lowercased()) && !$0.element.isPrivateCopy }
            .sorted { a, b in
                let fa = firstStop(a.element.id.lowercased()), fb = firstStop(b.element.id.lowercased())
                return fa == fb ? a.offset < b.offset : fa < fb
            }
            .map { pair -> OverlapPerson in
                let p = pair.element
                return OverlapPerson(id: p.id.lowercased(), name: p.name, avatarUrl: p.avatarUrl, isMe: false,
                                         isPrivateCopy: false, hasOwnNight: p.hasOwnNight,
                                         rankPosition: p.rankPosition, rankedNightCount: p.rankedNightCount,
                                         ranked: p.ranked, nightId: p.nightId)
            }
        shownPeople.append(contentsOf: others)
        // A viewer who sees only part of the night gets a title built from their stops: the
        // night's own title could name the other group ("Dad's 60th").
        let partial = shownStops.count < stops.count && me != ownerId.lowercased()
        let shownTitle = partial ? sharedNightAutoTitle(shownStops.map(\.name)) : title
        return SharedNightDisplay(meId: me, title: shownTitle, date: date, people: shownPeople,
                                  anonymousCount: privateIds.count, stops: shownStops)
    }
}

/// A shared night as one viewer sees it (see `OverlapNight.display(for:)`). Ids are lowercased.
public struct SharedNightDisplay: Equatable {
    public let meId: String
    public let title: String
    public let date: String
    /// You first, then the others in the order they turn up on the route.
    public let people: [OverlapPerson]
    /// Private copies: "Someone else who was there", never named, never in the story.
    public let anonymousCount: Int
    /// The route, in night order, each stop's people limited to `people`.
    public let stops: [OverlapStop]

    public init(meId: String, title: String, date: String, people: [OverlapPerson],
                anonymousCount: Int, stops: [OverlapStop]) {
        self.meId = meId
        self.title = title
        self.date = date
        self.people = people
        self.anonymousCount = anonymousCount
        self.stops = stops
    }

    /// Anyone else on it: the night page shows its shared section only then.
    public var hasLinkedFriends: Bool { people.count > 1 || anonymousCount > 0 }

    /// Story lines only when paths actually differ; otherwise the route is today's.
    public var pathsDiffer: Bool { sharedNightPathsDiffer(people: people, stops: stops) }

    public func person(_ id: String) -> OverlapPerson? {
        let key = id.lowercased()
        return people.first { $0.id == key }
    }

    /// The people at a stop, in `people` order.
    public func people(at stop: OverlapStop) -> [OverlapPerson] {
        people.filter { stop.peopleIds.contains($0.id) }
    }

    /// "You, Sam, Ben and Maya"
    public var peopleLine: String {
        sharedNightNameList(people.map(\.shownName))
    }

    /// "Sam and Ben", "Sam, Ben and you", "Just Sam" for one stop.
    public func caption(for stop: OverlapStop) -> String {
        let here = people(at: stop)
        let others = here.filter { !$0.isMe }.map(\.firstName)
        let withMe = here.contains { $0.isMe }
        if others.isEmpty { return withMe ? "Just you" : "" }
        if !withMe && others.count == 1 { return "Just \(others[0])" }
        return sharedNightNameList(others + (withMe ? ["you"] : []))
    }

    /// True when you were at this stop.
    public func isMine(_ stop: OverlapStop) -> Bool { stop.peopleIds.contains(meId) }

    /// What VoiceOver reads for a stop: "Pacha, 1:15 AM, with Sam, Ben and Maya".
    public func accessibilityLabel(for stop: OverlapStop) -> String {
        var parts = [stop.name]
        if let t = stop.timeMinutes { parts.append(sharedNightClock(t)) }
        let others = people(at: stop).filter { !$0.isMe }.map(\.firstName)
        if !others.isEmpty { parts.append("with " + sharedNightNameList(others)) }
        return parts.joined(separator: ", ")
    }

    /// The faces stacked on a stop's row: at most `limit`, and how many more ("+2").
    public func faces(at stop: OverlapStop, limit: Int = 4) -> (shown: [OverlapPerson], more: Int) {
        let here = people(at: stop)
        return (Array(here.prefix(limit)), max(0, here.count - limit))
    }
}

/// The rank rule: a position shows when it's in someone's top 10 (`FriendRank.showMax`; it was
/// the verdict plan's top 5 until Dec 19 2026); otherwise their chip just says "Ranked". Nil
/// when there's no rank yet. (Your own rank always shows: `OverlapPerson.rankChip`.)
public let sharedNightRankShowMax = FriendRank.showMax

public func sharedNightRankChip(position: Int?, showMax: Int = sharedNightRankShowMax) -> String? {
    guard let position, position >= 1 else { return nil }
    return position <= showMax ? "#\(position)" : "Ranked"
}

/// True when not everyone was at every stop. One person, or no stops, never differs.
public func sharedNightPathsDiffer(people: [OverlapPerson], stops: [OverlapStop]) -> Bool {
    guard people.count > 1, !stops.isEmpty else { return false }
    let everyone = Set(people.map { $0.id.lowercased() })
    return stops.contains { Set($0.peopleIds.map { $0.lowercased() }) != everyone }
}

/// A title from stop names: "Pacha", "Pacha, then Joe's Pizza" (first and last stop).
public func sharedNightAutoTitle(_ names: [String]) -> String {
    guard let first = names.first else { return "" }
    guard names.count > 1, let last = names.last else { return first }
    return "\(first), then \(last)"
}

/// "Sam", "Sam and Ben", "Sam, Ben and Maya".
public func sharedNightNameList(_ names: [String]) -> String {
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: - The verdict line

public extension SharedNightDisplay {
    /// One plain sentence instead of a row of rank chips: "Sam's #1. Your #2.", lowest number
    /// first. A friend's place shows only inside their top 10 (your own always shows); the best one
    /// is named. "Sam's #1. Yours too." on a tie. Nil when nobody has a place to show.
    var verdict: String? { verdictParts.map { $0.text } }

    /// The verdict as VoiceOver reads it: "Sam's number 1. Your number 2."
    var verdictSpoken: String? { verdictParts.map { $0.spoken } }

    private var verdictParts: (text: String, spoken: String)? {
        let mine = people.first(where: \.isMe)?.rankPosition.flatMap { $0 >= 1 ? $0 : nil }
        var best: (name: String, place: Int)?
        for p in people where !p.isMe && !p.isPrivateCopy {
            guard let place = p.rankPosition, place >= 1, place <= sharedNightRankShowMax else { continue }
            if best == nil || place < best!.place { best = (possessiveName(p.firstName), place) }
        }
        func line(_ who: String, _ place: Int) -> (String, String) {
            ("\(who) #\(place).", "\(who) number \(place).")
        }
        switch (best, mine) {
        case let (b?, m?) where b.place == m:
            let f = line(b.name, b.place)
            return (f.0 + " Yours too.", f.1 + " Yours too.")
        case let (b?, m?):
            let f = line(b.name, b.place), y = line("Your", m)
            return b.place < m ? (f.0 + " " + y.0, f.1 + " " + y.1) : (y.0 + " " + f.0, y.1 + " " + f.1)
        case let (b?, nil):
            let f = line(b.name, b.place)
            return (f.0, f.1)
        case let (nil, m?):
            let y = line("Your", m)
            return (y.0, y.1)
        default:
            return nil
        }
    }

    /// The full list behind the verdict: everyone named, with "#1", "Ranked" or "Not ranked yet".
    var rankList: [SharedRankRow] {
        people.filter { !$0.isPrivateCopy }.map { SharedRankRow(person: $0, rank: $0.rankChip ?? "Not ranked yet") }
    }
}

/// One row of the full rank list.
public struct SharedRankRow: Identifiable, Equatable {
    public let person: OverlapPerson
    /// "#1", "Ranked" or "Not ranked yet".
    public let rank: String
    public var id: String { person.id }
}

// MARK: - The moment two nights link

/// "You and Sam were both at Le Bain": shown once, when your night links with a friend's (after
/// `link_my_night`, or after adding their stops). Always a pair: you and one friend.
public struct OverlapMoment: Equatable {
    public let me: OverlapPerson
    /// The friend who logged the same stop (their own night, or the one you added from).
    public let friend: OverlapPerson
    public let place: String

    public init(me: OverlapPerson, friend: OverlapPerson, place: String) {
        self.me = me
        self.friend = friend
        self.place = place
    }

    /// "You and Sam were both at Le Bain".
    public var text: String { "You and \(friend.firstName) were both at \(place)" }
}

public extension SharedNightDisplay {
    /// The first stop you shared with a friend who logged it too (someone only tagged doesn't
    /// count: nothing linked), and the first such friend. Nil when there is none.
    var moment: OverlapMoment? {
        guard let me = people.first(where: \.isMe) else { return nil }
        for stop in stops where isMine(stop) {
            if let friend = people(at: stop).first(where: { !$0.isMe && $0.hasOwnNight }) {
                return OverlapMoment(me: me, friend: friend, place: stop.name)
            }
        }
        return nil
    }
}

/// "Sam's", "Chris'".
func possessiveName(_ name: String) -> String {
    let n = name.trimmingCharacters(in: .whitespaces)
    if n.isEmpty { return "Their" }
    return n.hasSuffix("s") ? "\(n)'" : "\(n)'s"
}

// MARK: - The story between stops

/// One line of a shared night's story, for the route with faces: "You got here · 10:15 PM",
/// "Ben headed home", "Maya joined" between stops, and "Sam and Ben started here" or
/// "Sam kept going" under a stop you weren't at.
public struct NightStoryEvent: Equatable {
    public enum Kind: Equatable {
        /// The night began at a stop you weren't at: "Sam and Ben started here".
        case startedHere
        /// You got there after the night began: "You got here · 10:15 PM".
        case arrived
        /// Someone else turned up for the first time: "Maya joined".
        case joined
        /// Their night ended at the stop before: "Ben headed home".
        case left
        /// A stop only one person went on to: "Sam kept going".
        case keptGoing
    }

    public let kind: Kind
    /// Who, as person ids in the night's order.
    public let people: [String]
    /// When it happened, when known.
    public let timeMinutes: Int?

    public init(kind: Kind, people: [String], timeMinutes: Int? = nil) {
        self.kind = kind
        self.people = people
        self.timeMinutes = timeMinutes
    }

    /// Shown under the stop's name rather than as a line before the stop.
    public var isStopCaption: Bool { kind == .startedHere || kind == .keptGoing }

    /// The line, with `names` for `people` ("You" for you).
    public func text(names: [String]) -> String {
        let who = sharedNightNameList(names)
        let line: String
        switch kind {
        case .startedHere: line = "\(who) started here"
        case .arrived: line = names == ["You"] ? "You got here" : "\(who) got here"
        case .joined: line = "\(who) joined"
        case .left: line = "\(who) headed home"
        case .keptGoing: line = "\(who) kept going"
        }
        return timeMinutes.map { "\(line) · \(sharedNightClock($0))" } ?? line
    }
}

public extension SharedNightDisplay {
    /// The story at stop `index` (in `stops`): lines before it and its caption. Nothing when
    /// everyone was together all night: the route is today's, with the faces once at the top.
    ///
    /// - The first stop, if you weren't there: who started there.
    /// - Someone whose last stop was the one before, shared with others: they headed home.
    ///   (Someone whose last stop they went to alone just kept going.) Only you, when a private
    ///   place you can't see comes later: a friend may have gone there.
    /// - A stop one person went on to alone from a shared one: they kept going.
    /// - Your first stop after the start: you got here, at its time.
    /// - Anyone else's first stop after the start: they joined.
    func story(at index: Int) -> [NightStoryEvent] {
        guard pathsDiffer, stops.indices.contains(index) else { return [] }
        let order = people.map(\.id)
        func ordered(_ ids: Set<String>) -> [String] { order.filter { ids.contains($0) } }
        func at(_ i: Int) -> Set<String> { Set(stops[i].peopleIds) }
        let here = at(index)
        var out: [NightStoryEvent] = []
        if index == 0 {
            if !here.contains(meId), !here.isEmpty {
                out.append(NightStoryEvent(kind: .startedHere, people: ordered(here)))
            }
            return out
        }
        let before = at(index - 1)
        var later = Set<String>()
        for i in index..<stops.count { later.formUnion(at(i)) }
        var earlier = Set<String>()
        for i in 0..<index { earlier.formUnion(at(i)) }

        var home = before.subtracting(later)
        // Who went on to a private place you can't see isn't shown, so nobody else is said to have
        // gone home before one. You know where you were.
        if stops[index...].contains(where: { $0.isPrivatePlace && $0.peopleIds.isEmpty }) {
            home.formIntersection([meId])
        }
        if before.count >= 2, !home.isEmpty {
            out.append(NightStoryEvent(kind: .left, people: ordered(home)))
        }
        if here.count == 1, let solo = here.first, before.contains(solo), before.count >= 2 {
            out.append(NightStoryEvent(kind: .keptGoing, people: [solo]))
        }
        let firstTime = here.subtracting(earlier)
        if firstTime.contains(meId) {
            out.append(NightStoryEvent(kind: .arrived, people: [meId], timeMinutes: stops[index].timeMinutes))
        }
        let joined = firstTime.subtracting([meId])
        if !joined.isEmpty {
            out.append(NightStoryEvent(kind: .joined, people: ordered(joined)))
        }
        return out
    }

    /// The names for an event's people: "You" for you, else first names.
    func names(_ event: NightStoryEvent) -> [String] {
        event.people.compactMap { person($0)?.shownName }
    }
}

// MARK: - From the server

public extension OverlapNight {
    /// The screens' model from `shared_night`'s payload, for `me`. The server has already applied
    /// visibility; `display(for:)` applies it again, so a screen never relies on one side alone.
    /// A private place you weren't at comes with no name: it reads "A private place in Bed-Stuy".
    init(payload p: SharedNightPayload, me: String?) {
        let meKey = me?.lowercased()
        let people: [OverlapPerson] = p.people.enumerated().map { i, x in
            let id = x.userId ?? "private-\(i)"
            return OverlapPerson(id: id, name: x.name ?? x.username ?? "", avatarUrl: x.avatarUrl,
                                 isMe: x.isMe || (meKey != nil && id.lowercased() == meKey),
                                 isPrivateCopy: x.isPrivate || x.userId == nil,
                                 hasOwnNight: x.hasOwnNight || x.nightId != nil,
                                 rankPosition: x.rankPosition, rankedNightCount: x.rankedCount, ranked: x.ranked,
                                 nightId: x.nightId)
        }
        let myId = people.first(where: \.isMe)?.id ?? meKey
        let stops: [OverlapStop] = p.stops.map { s in
            var here = s.people
            if s.mine, let myId, !here.contains(where: { $0.lowercased() == myId.lowercased() }) { here.append(myId) }
            return OverlapStop(id: s.id, name: s.name ?? privatePlaceLabel(area: s.area),
                               category: Category(rawValue: s.category ?? "") ?? .other,
                               area: s.area, timeMinutes: s.timeMinutes, peopleIds: here,
                               addedBy: s.addedBy, isPrivatePlace: s.isPrivatePlace,
                               privateKind: s.isPrivatePlace ? "Private place" : nil,
                               addStopId: s.addSourceStopId, isOnMyNight: s.mine,
                               subtype: s.subtype, latitude: s.latitude, longitude: s.longitude,
                               myStopId: s.mine ? s.stopId : nil)
        }
        self.init(nightId: p.nightId, title: p.title ?? "", date: p.date ?? "", ownerId: p.ownerId ?? "",
                  people: people, stops: stops)
    }
}

// MARK: - Adding a friend's stops to your night

/// The one button on a friend's night: "Add the 2 stops I was at", "Add the stop I was at".
public func addAllTitle(mine: Int) -> String {
    mine <= 1 ? "Add the stop I was at" : "Add the \(mine) stops I was at"
}

/// "Added to your Friday night" for a yyyy-MM-dd date ("Added to your night" when it can't tell).
public func addedToNightMessage(date: String) -> String {
    guard let day = statDay(date) else { return "Added to your night" }
    let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    let weekday = storedDayCalendar().component(.weekday, from: day)
    guard names.indices.contains(weekday - 1) else { return "Added to your night" }
    return "Added to your \(names[weekday - 1]) night"
}

/// "11:40 PM", "10 PM".
public func sharedNightClock(_ minutes: Int) -> String {
    let m = ((minutes % (24 * 60)) + 24 * 60) % (24 * 60)
    let h24 = m / 60
    let mm = m % 60
    var h12 = h24 % 12
    if h12 == 0 { h12 = 12 }
    let ampm = h24 < 12 ? "AM" : "PM"
    return mm == 0 ? "\(h12) \(ampm)" : String(format: "%d:%02d %@", h12, mm, ampm)
}

// MARK: - Morning suggestions

/// "Sam logged Pacha at 11:40 PM. You too?": a stop a friend logged and tagged you at that isn't
/// on your night yet. One tap adds it (`addStopToMyNight`).
public struct OverlapSuggestion: Equatable, Identifiable {
    public var id: String { stopId }
    /// The night the stop is on (the friend's).
    public let sourceNightId: String
    /// The stop to copy: one a friend logged (`OverlapStop.addStopId`).
    public let stopId: String
    /// The place on the shared night, whoever's copy of it is shown. What "Not me" is about.
    public let groupId: String
    public let friendName: String
    public let placeName: String
    public let timeMinutes: Int?
    /// The night's date (yyyy-MM-dd), for "Added to your Friday night" before the server answers.
    public let date: String

    public init(sourceNightId: String, stopId: String, friendName: String, placeName: String, timeMinutes: Int?,
                date: String = "", groupId: String? = nil) {
        self.sourceNightId = sourceNightId
        self.stopId = stopId
        self.groupId = groupId ?? stopId
        self.friendName = friendName
        self.placeName = placeName
        self.timeMinutes = timeMinutes
        self.date = date
    }

    /// "Sam logged Bar Pisellino. You too?"
    public var text: String { "\(friendName) logged \(placeName). You too?" }
}

/// The stops of `night` someone else logged and tagged `meId` at, that aren't linked to your own
/// night. Private places count: you were tagged there.
///
/// `autoLink` is Settings > Privacy > "Link my nights with friends automatically" (Ben's pick,
/// Dec 13). On (the default), a place already on your night (`myStopNames`, compared without
/// case) was linked automatically or deliberately left alone, so only stops you didn't log are
/// asked about. Off, this is the ask-first flow: a place you logged too is asked about as well
/// (Add links your stop to theirs), until it's linked.
public func overlapSuggestions(_ night: OverlapNight, meId: String,
                               myStopNames: Set<String>, autoLink: Bool = true) -> [OverlapSuggestion] {
    let me = meId.lowercased()
    let mine = Set(myStopNames.map { $0.lowercased() })
    let display = night.display(for: me)
    return display.stops.compactMap { stop in
        guard stop.peopleIds.contains(me),
              let by = stop.addedBy?.lowercased(), by != me,
              !stop.isOnMyNight,
              !autoLink || !mine.contains(stop.name.lowercased()),
              let friend = display.person(by) else { return nil }
        // The server copies a stop someone logged. The group's own id is another stop when several
        // people logged the place, and adding that one was refused.
        return OverlapSuggestion(sourceNightId: night.nightId, stopId: stop.addStopId ?? stop.id,
                                 friendName: friend.firstName, placeName: stop.name, timeMinutes: stop.timeMinutes,
                                 date: night.date, groupId: stop.id)
    }
}

// MARK: - Linking automatically (Ben's pick, Dec 13)

/// Settings > Privacy: the switch for linking overlapping nights without asking.
public enum AutoLinkNightsCopy {
    public static let title = "Link my nights with friends automatically"
    /// Under the switch. Says what on and off do, and that Leave is always there.
    public static let footer = "When you and a friend log the same place around the same time, your nights link on their own. You can leave a shared night in one tap. Off: we ask you first."
    /// The note after Leave, with Undo.
    public static let left = "You left this shared night"
    /// Leave's button.
    public static let leave = "Leave"
    public static let leaveHint = "Unlinks your night from your friends' nights"
    /// A Leave that didn't reach the server: the shared night is back.
    public static let leaveFailed = "Couldn't leave yet. Try again."
}
