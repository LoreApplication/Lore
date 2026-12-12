import Foundation

// Overlapping nights (behind `FeatureFlags.overlappingNights`, off): each person keeps their own
// copy of a night, and the copies that share a place and a time link up. This file is the pure
// part: who was at each stop while logging (`StopPeoplePlan`), what a viewer may see of a shared
// night (`SharedNight.display(for:)`), the top-5 rank rule, the "paths differ?" check, the lanes
// of the night map (`NightLanes`) and the words around them. No UI, no network.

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
public struct SharedNightPerson: Identifiable, Hashable {
    public let id: String
    public var name: String
    public var avatarUrl: String?
    public var isMe: Bool
    /// Their own copy is private: they show as "Someone else who was there", with no name, lane,
    /// stops or rank.
    public var isPrivateCopy: Bool
    /// They logged the night, or added a stop of it to theirs. Someone only tagged by others has
    /// no lane of their own; they show on the stops they were tagged at.
    public var hasOwnNight: Bool
    /// Where this night sits in their own ranking (1 = their best). Nil until they rank it.
    public var rankPosition: Int?
    /// How many nights they've ranked ("of 24").
    public var rankedNightCount: Int?

    public init(id: String, name: String, avatarUrl: String? = nil, isMe: Bool = false,
                isPrivateCopy: Bool = false, hasOwnNight: Bool = true,
                rankPosition: Int? = nil, rankedNightCount: Int? = nil) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.isMe = isMe
        self.isPrivateCopy = isPrivateCopy
        self.hasOwnNight = hasOwnNight
        self.rankPosition = rankPosition
        self.rankedNightCount = rankedNightCount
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
    public var rankChip: String? {
        isPrivateCopy ? nil : sharedNightRankChip(position: rankPosition)
    }
}

/// One stop of a shared night: the copies' stops at the same place and time, merged.
public struct SharedNightStop: Identifiable, Hashable {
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

    public init(id: String, name: String, category: Category = .other, area: String? = nil,
                timeMinutes: Int? = nil, peopleIds: [String] = [], addedBy: String? = nil,
                isPrivatePlace: Bool = false, privateKind: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.area = area
        self.timeMinutes = timeMinutes
        self.peopleIds = peopleIds
        self.addedBy = addedBy
        self.isPrivatePlace = isPrivatePlace
        self.privateKind = privateKind
    }
}

/// A night and every linked copy of it, as the server sends it to one viewer.
public struct SharedNight: Equatable {
    public var nightId: String
    public var title: String
    /// yyyy-MM-dd.
    public var date: String
    /// Whose night this is.
    public var ownerId: String
    public var people: [SharedNightPerson]
    public var stops: [SharedNightStop]

    public init(nightId: String, title: String, date: String, ownerId: String,
                people: [SharedNightPerson], stops: [SharedNightStop]) {
        self.nightId = nightId
        self.title = title
        self.date = date
        self.ownerId = ownerId
        self.people = people
        self.stops = stops
    }

    /// What `meId` sees. People only see what they shared with you:
    /// - private places (house parties) only for the people tagged there;
    /// - other people only when they were at a stop with you;
    /// - a stop you weren't at only when everyone at it was at a stop with you (a friend going on
    ///   alone shows in their lane; another group's dinner never shows);
    /// - private copies only as a count ("Someone else who was there"): no name, stops or lane.
    public func display(for meId: String) -> SharedNightDisplay {
        let me = meId.lowercased()
        let privateIds = Set(people.filter { $0.isPrivateCopy && $0.id.lowercased() != me }
                                   .map { $0.id.lowercased() })
        // A stop with nobody on it belongs to whoever added it (the owner, for old stops).
        func ids(_ stop: SharedNightStop) -> [String] {
            let raw = stop.peopleIds.isEmpty ? [stop.addedBy ?? ownerId] : stop.peopleIds
            var seen = Set<String>()
            return raw.map { $0.lowercased() }.filter { !privateIds.contains($0) && seen.insert($0).inserted }
        }
        let known = stops.filter { !$0.isPrivatePlace || ids($0).contains(me) }
        var together = Set<String>()
        for stop in known {
            let here = ids(stop)
            if here.contains(me) { together.formUnion(here) }
        }
        together.remove(me)

        var visible: [(index: Int, stop: SharedNightStop)] = []
        for (i, stop) in known.enumerated() {
            let here = ids(stop)
            guard here.contains(me) || (!here.isEmpty && here.allSatisfy { together.contains($0) }) else { continue }
            var out = stop
            out.peopleIds = here
            visible.append((i, out))
        }
        visible.sort { a, b in
            let ka = nightTimelineKey(a.stop.timeMinutes ?? 20 * 60)
            let kb = nightTimelineKey(b.stop.timeMinutes ?? 20 * 60)
            return ka == kb ? a.index < b.index : ka < kb
        }
        let shownStops = visible.map { $0.stop }

        let mePerson = people.first { $0.id.lowercased() == me }
            ?? SharedNightPerson(id: me, name: "You", isMe: true)
        var shownPeople = [SharedNightPerson]()
        shownPeople.append(SharedNightPerson(id: me, name: mePerson.name, avatarUrl: mePerson.avatarUrl, isMe: true,
                                             isPrivateCopy: false, hasOwnNight: mePerson.hasOwnNight,
                                             rankPosition: mePerson.rankPosition,
                                             rankedNightCount: mePerson.rankedNightCount))
        func firstStop(_ id: String) -> Int {
            shownStops.firstIndex { $0.peopleIds.contains(id) } ?? Int.max
        }
        let others = people.enumerated()
            .filter { together.contains($0.element.id.lowercased()) && !$0.element.isPrivateCopy }
            .sorted { a, b in
                let fa = firstStop(a.element.id.lowercased()), fb = firstStop(b.element.id.lowercased())
                return fa == fb ? a.offset < b.offset : fa < fb
            }
            .map { pair -> SharedNightPerson in
                let p = pair.element
                return SharedNightPerson(id: p.id.lowercased(), name: p.name, avatarUrl: p.avatarUrl, isMe: false,
                                         isPrivateCopy: false, hasOwnNight: p.hasOwnNight,
                                         rankPosition: p.rankPosition, rankedNightCount: p.rankedNightCount)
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

/// A shared night as one viewer sees it (see `SharedNight.display(for:)`). Ids are lowercased.
public struct SharedNightDisplay: Equatable {
    public let meId: String
    public let title: String
    public let date: String
    /// You first, then the others in the order they turn up on the route.
    public let people: [SharedNightPerson]
    /// Private copies: "Someone else who was there", never named, never a lane.
    public let anonymousCount: Int
    /// The route, in night order, each stop's people limited to `people`.
    public let stops: [SharedNightStop]

    public init(meId: String, title: String, date: String, people: [SharedNightPerson],
                anonymousCount: Int, stops: [SharedNightStop]) {
        self.meId = meId
        self.title = title
        self.date = date
        self.people = people
        self.anonymousCount = anonymousCount
        self.stops = stops
    }

    /// Anyone else on it: the night page shows its shared section only then.
    public var hasLinkedFriends: Bool { people.count > 1 || anonymousCount > 0 }

    /// Lanes only when paths actually differ.
    public var pathsDiffer: Bool { sharedNightPathsDiffer(people: people, stops: stops) }

    public func person(_ id: String) -> SharedNightPerson? {
        let key = id.lowercased()
        return people.first { $0.id == key }
    }

    /// The people at a stop, in `people` order.
    public func people(at stop: SharedNightStop) -> [SharedNightPerson] {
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
    public func caption(for stop: SharedNightStop) -> String {
        let here = people(at: stop)
        let others = here.filter { !$0.isMe }.map(\.firstName)
        let withMe = here.contains { $0.isMe }
        if others.isEmpty { return withMe ? "Just you" : "" }
        if !withMe && others.count == 1 { return "Just \(others[0])" }
        return sharedNightNameList(others + (withMe ? ["you"] : []))
    }

    /// Each person's path: "Sam: Dante, Pacha", in `people` order.
    public var pathLines: [String] {
        people.map { p in
            let names = stops.filter { $0.peopleIds.contains(p.id) }.map(\.name)
            return "\(p.shownName): \(names.isEmpty ? "no stops" : names.joined(separator: ", "))"
        }
    }

    /// What VoiceOver reads for the night map: "Sam: Dante, Pacha. You: Pacha, Le Bain."
    public var pathsAccessibilityText: String {
        pathLines.joined(separator: ". ") + "."
    }
}

/// The rank rule from the verdict plan: a position shows when it's in someone's top 5;
/// otherwise their chip just says "Ranked". Nil when there's no rank yet.
public let sharedNightRankShowMax = 5

public func sharedNightRankChip(position: Int?, showMax: Int = sharedNightRankShowMax) -> String? {
    guard let position, position >= 1 else { return nil }
    return position <= showMax ? "#\(position)" : "Ranked"
}

/// True when not everyone was at every stop. One person, or no stops, never differs.
public func sharedNightPathsDiffer(people: [SharedNightPerson], stops: [SharedNightStop]) -> Bool {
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

// MARK: - The night map's lanes

/// A subway-style map: one coloured line per person, top to bottom through the stops, joining
/// where people met up and splitting where someone left. At most `maxLanes` lines (you plus the
/// people who shared the most stops with you); the rest are "+N more" and stay on each stop's
/// avatars. Only people with a night of their own get a lane.
public struct NightLanes: Equatable {
    public struct Lane: Equatable, Identifiable {
        public let id: String
        public let name: String
        /// Into the app's lane palette; you are 0.
        public let colorIndex: Int
        /// The rows (stops) this person was at, in order.
        public let rows: [Int]
        public var firstRow: Int { rows.first ?? 0 }
        public var lastRow: Int { rows.last ?? 0 }
    }

    /// Where a lane crosses a row, in lane widths from the row's centre. `present` lanes meet at
    /// the stop's station; the others are somewhere else at the time and pass beside it.
    public struct Point: Equatable {
        public let lane: Int
        public let x: Double
        public let present: Bool
    }

    public static let defaultMaxLanes = 5

    public let lanes: [Lane]
    public let rowCount: Int
    /// For each row, the lanes active on it (between their first and last stop).
    public let points: [[Point]]
    /// People with a night of their own who didn't get a lane ("+N more").
    public let hidden: [SharedNightPerson]

    public init(_ display: SharedNightDisplay, maxLanes: Int = NightLanes.defaultMaxLanes) {
        let stops = display.stops
        func rows(of id: String) -> [Int] {
            stops.indices.filter { stops[$0].peopleIds.contains(id) }
        }
        let me = display.people.first { $0.isMe }
        let mine = Set(me.map { rows(of: $0.id) } ?? [])
        let candidates: [SharedNightPerson] = display.people.enumerated()
            .filter { !$0.element.isMe && $0.element.hasOwnNight && !rows(of: $0.element.id).isEmpty }
            .sorted { a, b in
                let ra = rows(of: a.element.id), rb = rows(of: b.element.id)
                let sa = ra.filter { mine.contains($0) }.count, sb = rb.filter { mine.contains($0) }.count
                if sa != sb { return sa > sb }
                let fa = ra.first ?? 0, fb = rb.first ?? 0
                if fa != fb { return fa < fb }
                return a.offset < b.offset
            }
            .map { $0.element }
        var laned: [SharedNightPerson] = []
        if let me, !rows(of: me.id).isEmpty { laned.append(me) }
        let room = max(0, maxLanes - laned.count)
        laned.append(contentsOf: candidates.prefix(room))
        // Lanes keep the order people show in, so lines sit beside the same neighbours.
        let order = display.people.map(\.id)
        laned.sort { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
        // Colours follow each person's place on the night (you are 0), so a face, a chip and a
        // line of the same person always match.
        let laneList: [Lane] = laned.enumerated().map { i, p in
            Lane(id: p.id, name: p.shownName, colorIndex: order.firstIndex(of: p.id) ?? i, rows: rows(of: p.id))
        }

        var all: [[Point]] = []
        for r in stops.indices {
            let active = laneList.indices.filter { laneList[$0].firstRow <= r && r <= laneList[$0].lastRow }
            let here = active.filter { laneList[$0].rows.contains(r) }
            let away = active.filter { !laneList[$0].rows.contains(r) }
            var row: [Point] = []
            let k = Double(here.count)
            for (i, lane) in here.enumerated() {
                row.append(Point(lane: lane, x: Double(i) - (k - 1) / 2, present: true))
            }
            for (j, lane) in away.enumerated() {
                let x = here.isEmpty ? Double(j) - Double(away.count - 1) / 2 : (k - 1) / 2 + 1.5 + Double(j)
                row.append(Point(lane: lane, x: x, present: false))
            }
            all.append(row.sorted { $0.lane < $1.lane })
        }
        lanes = laneList
        rowCount = stops.count
        points = all
        hidden = Array(candidates.dropFirst(room))
    }

    public func point(lane: Int, row: Int) -> Point? {
        guard points.indices.contains(row) else { return nil }
        return points[row].first { $0.lane == lane }
    }

    /// The station's span at a row (the present lanes' x range), or 0...0 when nobody with a lane
    /// was there.
    public func station(row: Int) -> ClosedRange<Double> {
        guard points.indices.contains(row) else { return 0...0 }
        let xs = points[row].filter(\.present).map(\.x)
        guard let lo = xs.min(), let hi = xs.max() else { return 0...0 }
        return lo...hi
    }

    /// The widest any lane reaches from the centre, for sizing the map's column.
    public var maxReach: Double {
        points.flatMap { $0 }.map { abs($0.x) }.max() ?? 0
    }

    /// What changed at a row: "Ben went home", "Maya joined", for the stop's caption.
    public func notes(row: Int) -> [String] {
        guard row > 0, row < rowCount else { return [] }
        var out: [String] = []
        let home = lanes.filter { $0.lastRow == row - 1 }.map(\.name)
        let joined = lanes.filter { $0.firstRow == row }.map(\.name)
        if !home.isEmpty { out.append("\(sharedNightNameList(home)) went home") }
        if !joined.isEmpty { out.append("\(sharedNightNameList(joined)) joined") }
        return out
    }

    /// "+3 more", or nil.
    public var moreLabel: String? { hidden.isEmpty ? nil : "+\(hidden.count) more" }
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
public func overlapSuggestions(_ night: SharedNight, meId: String,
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
