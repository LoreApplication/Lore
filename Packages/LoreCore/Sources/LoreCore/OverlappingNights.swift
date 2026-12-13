import Foundation

// Overlapping nights (behind `FeatureFlags.overlappingNights`, off): each person keeps their own
// copy of a night, and the copies that share a place and a time link up. This file is the pure
// part: who was at each stop while logging (`StopPeoplePlan`), what a viewer may see of a shared
// night (`OverlapNight.display(for:)`), the top-5 rank rule, the "paths differ?" check, the story
// between stops for the route with faces (`story(at:)`) and the words around them. No UI, no network.

// MARK: - Logging: who was at each stop

/// "Not everyone at every stop?": who was at each stop of a night being logged. People are keys
/// (`WhoIcon.id` in the app). A stop nobody changed has the people of the stop before it, and the
/// first stop starts with everyone on the night.
public struct StopPeoplePlan: Equatable {
    /// Everyone on the night, in the order the icons show.
    public private(set) var everyone: [String]
    /// A stop's own people once it was changed; nil carries the stop before forward.
    private var explicit: [Set<String>?]

    public init(everyone: [String], stopCount: Int) {
        self.everyone = everyone
        explicit = Array(repeating: nil, count: max(0, stopCount))
    }

    public var stopCount: Int { explicit.count }

    /// Who was at `stop`: its own people, else the stop before's (carried forward).
    public func people(at stop: Int) -> Set<String> {
        guard explicit.indices.contains(stop) else { return [] }
        var current = Set(everyone)
        for i in 0...stop {
            if let own = explicit[i] { current = own }
        }
        return current
    }

    public func isThere(_ person: String, at stop: Int) -> Bool { people(at: stop).contains(person) }

    /// The people at `stop`, in `everyone` order.
    public func orderedPeople(at stop: Int) -> [String] {
        let here = people(at: stop)
        return everyone.filter { here.contains($0) }
    }

    /// A tap on a face: changes that stop. Later stops nobody changed follow it (carry forward).
    public mutating func toggle(_ person: String, at stop: Int) {
        guard explicit.indices.contains(stop) else { return }
        var here = people(at: stop)
        if here.contains(person) { here.remove(person) } else { here.insert(person) }
        explicit[stop] = here
    }

    /// "Ben left": not at `stop` or any stop after it, even ones changed by hand.
    public mutating func left(_ person: String, at stop: Int) {
        guard explicit.indices.contains(stop) else { return }
        var here = people(at: stop)
        here.remove(person)
        explicit[stop] = here
        for j in (stop + 1)..<explicit.count where explicit[j] != nil {
            explicit[j]?.remove(person)
        }
    }

    /// "Maya joined": at `stop` and every stop after it, even ones changed by hand.
    public mutating func joined(_ person: String, at stop: Int) {
        guard explicit.indices.contains(stop) else { return }
        var here = people(at: stop)
        here.insert(person)
        explicit[stop] = here
        for j in (stop + 1)..<explicit.count where explicit[j] != nil {
            explicit[j]?.insert(person)
        }
    }

    /// The night's people changed (someone added or removed on "Who was there?"). Someone new was
    /// at every stop until a tap says otherwise; someone removed is off every stop.
    public mutating func setEveryone(_ people: [String]) {
        let old = Set(everyone)
        let new = Set(people)
        let added = new.subtracting(old)
        let removed = old.subtracting(new)
        for i in explicit.indices {
            guard var own = explicit[i] else { continue }
            own.formUnion(added)
            own.subtract(removed)
            explicit[i] = own
        }
        everyone = people
    }

    /// True when the per-stop rows say nothing the whole-night row doesn't.
    public var isEveryoneEverywhere: Bool {
        let all = Set(everyone)
        return explicit.indices.allSatisfy { people(at: $0) == all }
    }

    /// The chips under a stop (never the first): "Ben left" for people at the stop before,
    /// "Maya joined" for people not seen at any stop yet. `isOn` when the stop already says so.
    /// People who moved together share one chip ("Mom and Dad left", "Sam and Ben joined"):
    /// same chip, same state, and at the same stops so far. Someone who left earlier gets no
    /// chip (a tap on their face brings them back).
    public func quickActions(at stop: Int) -> [StopPeopleQuickAction] {
        guard stop >= 1, explicit.indices.contains(stop) else { return [] }
        let sets = (0...stop).map { people(at: $0) }
        let before = sets[stop - 1]
        let here = sets[stop]
        var seen = Set<String>()
        for i in 0..<stop { seen.formUnion(sets[i]) }
        var out: [StopPeopleQuickAction] = []
        var keys: [String] = []
        for p in everyone {
            let kind: StopPeopleQuickAction.Kind
            let isOn: Bool
            if before.contains(p) {
                kind = .left
                isOn = !here.contains(p)
            } else if !seen.contains(p) {
                kind = .joined
                isOn = here.contains(p)
            } else {
                continue
            }
            let path = sets.map { $0.contains(p) ? "1" : "0" }.joined()
            let key = "\(kind == .left ? "L" : "J")\(isOn ? 1 : 0)\(path)"
            if let i = keys.firstIndex(of: key) {
                out[i] = StopPeopleQuickAction(people: out[i].people + [p], kind: kind, isOn: isOn)
            } else {
                keys.append(key)
                out.append(StopPeopleQuickAction(people: [p], kind: kind, isOn: isOn))
            }
        }
        return out
    }

    /// A tap on a chip, for everyone on it. An "on" chip is taken back for this stop and the
    /// ones after it.
    public mutating func apply(_ action: StopPeopleQuickAction, at stop: Int) {
        for person in action.people {
            switch (action.kind, action.isOn) {
            case (.left, false), (.joined, true): left(person, at: stop)
            case (.left, true), (.joined, false): joined(person, at: stop)
            }
        }
    }
}

/// A chip under a stop: "Ben left", "Mom and Dad left", "Maya joined".
public struct StopPeopleQuickAction: Equatable, Hashable {
    public enum Kind: Equatable, Hashable { case left, joined }
    /// Everyone the chip is for, in the night's order.
    public let people: [String]
    public let kind: Kind
    /// The stop already says this (the chip shows a check).
    public let isOn: Bool

    public init(people: [String], kind: Kind, isOn: Bool) {
        self.people = people
        self.kind = kind
        self.isOn = isOn
    }

    public init(person: String, kind: Kind, isOn: Bool) {
        self.init(people: [person], kind: kind, isOn: isOn)
    }

    /// "Ben left", "Mom and Dad left", "Sam, Ben and Maya joined".
    public func title(names: [String]) -> String {
        let who = sharedNightNameList(names)
        return kind == .left ? "\(who) left" : "\(who) joined"
    }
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
    /// They ranked it. The server sends no position outside someone's top 5, only this.
    public var ranked: Bool

    public init(id: String, name: String, avatarUrl: String? = nil, isMe: Bool = false,
                isPrivateCopy: Bool = false, hasOwnNight: Bool = true,
                rankPosition: Int? = nil, rankedNightCount: Int? = nil, ranked: Bool = false) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.isMe = isMe
        self.isPrivateCopy = isPrivateCopy
        self.hasOwnNight = hasOwnNight
        self.rankPosition = rankPosition
        self.rankedNightCount = rankedNightCount
        self.ranked = ranked || rankPosition != nil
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

    /// The rank chip: "#3" for a top-5 night, "Ranked" otherwise, nil when not ranked (or private).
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

    public init(id: String, name: String, category: Category = .other, area: String? = nil,
                timeMinutes: Int? = nil, peopleIds: [String] = [], addedBy: String? = nil,
                isPrivatePlace: Bool = false, privateKind: String? = nil, addStopId: String? = nil,
                isOnMyNight: Bool = false) {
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
                                             rankedNightCount: mePerson.rankedNightCount, ranked: mePerson.ranked))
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
                                         ranked: p.ranked)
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

    /// "All 4, every stop", "Not everyone at every stop", "Just you".
    public var togetherLine: String {
        if people.count <= 1 { return anonymousCount > 0 ? "Someone else was there too" : "Just you" }
        return pathsDiffer ? "Not everyone at every stop" : "All \(people.count), every stop"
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

/// The rank rule from the verdict plan: a position shows when it's in someone's top 5;
/// otherwise their chip just says "Ranked". Nil when there's no rank yet. (Your own rank always
/// shows: `OverlapPerson.rankChip`.)
public let sharedNightRankShowMax = 5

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
    ///   (Someone whose last stop they went to alone just kept going.)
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

        let home = before.subtracting(later)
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
                                 rankPosition: x.rankPosition, rankedNightCount: x.rankedCount, ranked: x.ranked)
        }
        let myId = people.first(where: \.isMe)?.id ?? meKey
        let stops: [OverlapStop] = p.stops.map { s in
            var here = s.people
            if s.mine, let myId, !here.contains(where: { $0.lowercased() == myId.lowercased() }) { here.append(myId) }
            return OverlapStop(id: s.id, name: s.name ?? privatePlaceLabel(area: s.area),
                               category: Category(rawValue: s.category ?? "") ?? .other,
                               area: s.name == nil ? nil : s.area, timeMinutes: s.timeMinutes, peopleIds: here,
                               addedBy: s.addedBy, isPrivatePlace: s.isPrivatePlace,
                               privateKind: s.isPrivatePlace ? "Private place" : nil,
                               addStopId: s.addSourceStopId, isOnMyNight: s.mine)
        }
        self.init(nightId: p.nightId, title: p.title ?? "", date: p.date ?? "", ownerId: p.ownerId ?? "",
                  people: people, stops: stops)
    }
}

// MARK: - Adding a friend's stops to your night

/// "You were at 2 of Sam's stops", "You were at both of these stops", "You were at one of Sam's stops".
public func addToMyNightHeadline(ownerName: String, mine: Int, total: Int) -> String {
    if mine == 2 && total == 2 { return "You were at both of these stops" }
    if mine == total && total > 2 { return "You were at all \(total) of \(possessive(ownerName)) stops" }
    if mine == 1 { return "You were at one of \(possessive(ownerName)) stops" }
    return "You were at \(mine) of \(possessive(ownerName)) stops"
}

/// The big button: one stop is "+ Add to my night"; more is "Add all the stops I was at".
public func addAllTitle(mine: Int) -> String {
    mine <= 1 ? "Add to my night" : "Add all the stops I was at"
}

/// "Added to your Friday night" for a yyyy-MM-dd date ("Added to your night" when it can't tell).
public func addedToNightMessage(date: String) -> String {
    guard let day = statDay(date) else { return "Added to your night" }
    let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    let weekday = storedDayCalendar().component(.weekday, from: day)
    guard names.indices.contains(weekday - 1) else { return "Added to your night" }
    return "Added to your \(names[weekday - 1]) night"
}

private func possessive(_ name: String) -> String {
    let n = name.trimmingCharacters(in: .whitespaces)
    if n.isEmpty { return "their" }
    return n.hasSuffix("s") ? "\(n)'" : "\(n)'s"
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
    public let stopId: String
    public let friendName: String
    public let placeName: String
    public let timeMinutes: Int?

    public init(sourceNightId: String, stopId: String, friendName: String, placeName: String, timeMinutes: Int?) {
        self.sourceNightId = sourceNightId
        self.stopId = stopId
        self.friendName = friendName
        self.placeName = placeName
        self.timeMinutes = timeMinutes
    }

    public var text: String {
        if let t = timeMinutes { return "\(friendName) logged \(placeName) at \(sharedNightClock(t)). You too?" }
        return "\(friendName) logged \(placeName). You too?"
    }
}

/// The stops of `night` someone else logged and tagged `meId` at, that aren't on your own night
/// (`myStopNames`, compared without case). Private places count: you were tagged there.
public func overlapSuggestions(_ night: OverlapNight, meId: String,
                               myStopNames: Set<String>) -> [OverlapSuggestion] {
    let me = meId.lowercased()
    let mine = Set(myStopNames.map { $0.lowercased() })
    let display = night.display(for: me)
    return display.stops.compactMap { stop in
        guard stop.peopleIds.contains(me),
              let by = stop.addedBy?.lowercased(), by != me,
              !mine.contains(stop.name.lowercased()),
              let friend = display.person(by) else { return nil }
        return OverlapSuggestion(sourceNightId: night.nightId, stopId: stop.id, friendName: friend.firstName,
                                 placeName: stop.name, timeMinutes: stop.timeMinutes)
    }
}
