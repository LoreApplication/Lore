import Foundation

// Nights people can join (Lore 1.1): a plan made from scratch, days ahead, that anyone with its link
// can say yes to. The stops are stars joined up as a constellation, and everyone who's in lights
// another one. Pure logic; the app draws it (PlanMakerView.swift, PlanInviteView.swift). The server
// side is supabase/migrations/20261228123000_nights_people_can_join.sql, and the web page
// docs/web/plan.html draws the same sky (`PlanSky`).

// MARK: - The sky

/// The sky behind a plan.
public enum PlanLook: String, CaseIterable, Sendable {
    case midnight, dusk, dawn, ember

    /// One this build doesn't know is midnight.
    public init(server: String?) { self = server.flatMap(PlanLook.init(rawValue:)) ?? .midnight }

    /// The gradient from the top down, as hex colors.
    public var stops: [(at: Double, hex: UInt32)] {
        switch self {
        case .midnight: return [(0, 0x070A1E), (0.45, 0x141B45), (0.75, 0x2E2E6B), (1, 0x6A4C8C)]
        case .dusk: return [(0, 0x0F0B2A), (0.34, 0x2B1B55), (0.6, 0x6A3568), (0.8, 0xC9696F), (1, 0xF3AE7C)]
        case .dawn: return [(0, 0x2A2558), (0.35, 0x7A4F86), (0.6, 0xD98A92), (0.82, 0xF8C49A), (1, 0xFBE1BE)]
        case .ember: return [(0, 0x1A0D1C), (0.4, 0x4A1C33), (0.7, 0xA8443C), (1, 0xF0A052)]
        }
    }

    /// For VoiceOver.
    public var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Where the stars go: 0...1 of the sky's width and height.
public enum PlanSky {
    public struct Point: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    /// A star someone lit, and the star it's joined to.
    public struct Lit: Equatable, Sendable {
        public let at: Point
        public let from: Point?
    }

    /// The most stars drawn for people, however many are in.
    public static let maxLit = 12

    /// The stops, from the top down in a zigzag, with room for each name to the right of its star.
    public static func stops(_ count: Int) -> [Point] {
        let xs = [0.24, 0.53, 0.38, 0.55, 0.26, 0.46]
        let few = count <= 3
        let top = few ? 0.32 : 0.22, step = few ? 0.16 : (0.80 - 0.22) / Double(max(1, count - 1))
        return (0..<max(0, count)).map { Point(xs[$0 % xs.count], top + Double($0) * step) }
    }

    /// Clear of the corners, where the buttons are.
    private static let places: [Point] = [
        Point(0.07, 0.27), Point(0.93, 0.33), Point(0.08, 0.46), Point(0.90, 0.56), Point(0.12, 0.70), Point(0.80, 0.76),
        Point(0.32, 0.11), Point(0.94, 0.45), Point(0.22, 0.84), Point(0.93, 0.68), Point(0.52, 0.15), Point(0.17, 0.90),
        Point(0.62, 0.86), Point(0.07, 0.58), Point(0.40, 0.90), Point(0.74, 0.90),
    ]

    /// The first `count` people's stars. Always in the same places, clear of the stops and their names,
    /// each joined to the nearest star that's lit already.
    public static func lit(_ count: Int, stopNames: [String]) -> [Lit] {
        let stops = Self.stops(stopNames.count)
        let free = places.filter { p in
            !zip(stops, stopNames).contains { s, name in
                let isNear = distance(p, s) < 0.08
                let underName = p.x > s.x && p.x < s.x + 0.07 + min(0.42, Double(name.count) * 0.024) && abs(p.y - s.y) < 0.055
                return isNear || underName
            }
        }
        var out: [Lit] = []
        for p in free.prefix(max(0, min(count, maxLit))) {
            let near = (stops + out.map(\.at)).min { distance(p, $0) < distance(p, $1) }
            out.append(Lit(at: p, from: near))
        }
        return out
    }

    private static func distance(_ a: Point, _ b: Point) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }
}

// MARK: - A stop

/// One of a plan's stops: a place, when to be there, and where it is.
public struct InviteStop: Equatable, Sendable, Decodable {
    public var name: String
    public var at: Date?
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    /// The kind of place, as the log keeps it.
    public var category: Category
    /// Someone's place: only its name is ever kept, and the log keeps it private.
    public var isPrivate: Bool

    private enum CodingKeys: String, CodingKey { case name, at, area, lat, lng, cat, home }

    public init(name: String, at: Date? = nil, area: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                category: Category = .other, isPrivate: Bool = false) {
        self.name = name
        self.at = at
        self.area = isPrivate ? nil : area
        self.latitude = isPrivate ? nil : latitude
        self.longitude = isPrivate ? nil : longitude
        self.category = category
        self.isPrivate = isPrivate
    }

    /// Only the name has to be there. Anything else that can't be read is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name).trimmingCharacters(in: .whitespacesAndNewlines)
        at = (try? c.decodeIfPresent(String.self, forKey: .at)).flatMap(ActivityEvent.parseTimestamp)
        area = try? c.decodeIfPresent(String.self, forKey: .area)
        latitude = try? c.decodeIfPresent(Double.self, forKey: .lat)
        longitude = try? c.decodeIfPresent(Double.self, forKey: .lng)
        category = (try? c.decodeIfPresent(String.self, forKey: .cat)).flatMap(Category.init(rawValue:)) ?? .other
        isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .home)) ?? false
    }

    /// The stops in a row, without any that has no name.
    static func list<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [InviteStop] {
        let rows = (try? c.decode([ReadableRow<InviteStop>].self, forKey: key)) ?? []
        return Array(rows.compactMap(\.row).filter { !$0.name.isEmpty }.prefix(PlanJoinRules.maxStops))
    }

    /// As `night_plans.stops` keeps it.
    public var json: [String: Any] {
        var out: [String: Any] = ["name": name, "cat": category.rawValue]
        if let at { out["at"] = ISO8601DateFormatter().string(from: at) }
        if isPrivate { out["home"] = true }
        if let area { out["area"] = area }
        if let latitude, let longitude { out["lat"] = latitude; out["lng"] = longitude }
        return out
    }
}

// MARK: - Times

public enum PlanTime {
    /// "8 PM", "8:30 PM".
    public static func label(_ date: Date, _ calendar: Calendar) -> String {
        WeekRhythm.format(calendar.component(.minute, from: date) == 0 ? "h a" : "h:mm a", date, calendar)
    }

    /// "8:00", beside a star.
    public static func clock(_ date: Date, _ calendar: Calendar) -> String { WeekRhythm.format("h:mm", date, calendar) }

    /// "Wed, Dec 30".
    public static func day(_ date: Date, _ calendar: Calendar) -> String { WeekRhythm.format("EEE, MMM d", date, calendar) }
}

// MARK: - Making one

/// A plan being made: a name, when it starts, up to six stops, and a sky. The stops stay in the order
/// of their times, and the night starts at the first one.
public struct PlanDraft: Equatable {
    public struct Stop: Equatable, Identifiable {
        public let id: String
        public var place: InviteStop
        public var at: Date { place.at ?? .distantPast }
    }

    public static let maxStops = 6
    /// How far ahead a plan can be, as on the server (60 days), less a day so clocks can disagree.
    public static let daysAhead = 59
    /// Between one stop and the next, until you say otherwise.
    static let step: TimeInterval = 75 * 60

    public var name = ""
    public var look: PlanLook
    public private(set) var startsAt: Date
    public private(set) var stops: [Stop] = []
    private var made = 0
    /// The stop whose time is being picked, and the night's start before it was. The wheel says every time
    /// it passes: measured from the start it last made, a plan's one stop moved a day on each time round.
    private var timing: (id: String, from: Date)?

    public static func == (a: PlanDraft, b: PlanDraft) -> Bool {
        a.name == b.name && a.look == b.look && a.startsAt == b.startsAt && a.stops == b.stops
    }

    public init(startsAt: Date, look: PlanLook = .midnight) {
        self.startsAt = startsAt
        self.look = look
    }

    /// "Try this night", and Explore's own plans: their places, one after the other.
    public init(copying plan: NightPlan, startsAt: Date) {
        self.init(startsAt: startsAt)
        for place in plan.stops.prefix(Self.maxStops) {
            add(InviteStop(name: place.name, area: place.area, latitude: place.latitude, longitude: place.longitude))
        }
    }

    /// One of your own, to change it.
    public init(changing invite: PlanInvite, now: Date) {
        self.init(startsAt: invite.startsAt ?? now, look: invite.look)
        name = invite.title
        for stop in invite.stops {
            made += 1
            var place = stop
            place.at = stop.at ?? stops.last.map { $0.at.addingTimeInterval(Self.step) } ?? startsAt
            stops.append(Stop(id: "s\(made)", place: place))
        }
        sort()
    }

    /// The start a new plan opens on: this evening while it's still ahead, else tomorrow's.
    public static func usualStart(now: Date, calendar: Calendar) -> Date {
        func evening(_ day: Date) -> Date {
            calendar.date(bySettingHour: NightPlan.startHour(weekday: calendar.component(.weekday, from: day)),
                          minute: 0, second: 0, of: day) ?? day
        }
        let tonight = evening(now)
        return now < tonight ? tonight : evening(calendar.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    public var isFull: Bool { stops.count >= Self.maxStops }

    /// Adds a place after the last one.
    public mutating func add(_ place: InviteStop) {
        guard !isFull else { return }
        timing = nil
        made += 1
        var place = place
        place.at = stops.last.map { $0.at.addingTimeInterval(Self.step) } ?? startsAt
        stops.append(Stop(id: "s\(made)", place: place))
    }

    /// The whole night moves with its start.
    public mutating func start(at date: Date) {
        let by = date.timeIntervalSince(startsAt)
        timing = nil
        startsAt = date
        for i in stops.indices { stops[i].place.at = stops[i].at.addingTimeInterval(by) }
    }

    /// A stop's time of day. Which day it falls on follows from the night: up to 14 hours after the
    /// start it's later on, past midnight too; anything else is before, and the night starts there.
    public mutating func setTime(_ id: String, to clock: Date, calendar: Calendar) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        func minutes(_ d: Date) -> Int { calendar.component(.hour, from: d) * 60 + calendar.component(.minute, from: d) }
        let start = timing.flatMap { $0.id == id ? $0.from : nil } ?? startsAt
        timing = (id, start)
        let after = (minutes(clock) - minutes(start) + 24 * 60) % (24 * 60)
        let offset = after <= 14 * 60 ? after : after - 24 * 60
        stops[i].place.at = start.addingTimeInterval(Double(offset) * 60)
        sort()
    }

    /// Without the first stop, the rest keep the night's start.
    public mutating func remove(_ id: String) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        timing = nil
        stops.remove(at: i)
        guard i == 0, let first = stops.first else { return }
        let by = startsAt.timeIntervalSince(first.at)
        for j in stops.indices { stops[j].place.at = stops[j].at.addingTimeInterval(by) }
    }

    private mutating func sort() {
        stops = stops.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        if let first = stops.first { startsAt = first.at }
    }

    /// What it's called while you haven't named it: "Wednesday at Bar Pisellino", "Wednesday night".
    public func usualName(calendar: Calendar) -> String {
        let day = WeekRhythm.weekdayName(at: startsAt, calendar: calendar)
        return stops.first.map { "\(day) at \($0.place.name)" } ?? "\(day) night"
    }

    public func title(calendar: Calendar) -> String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return PlanJoinRules.title(typed.isEmpty ? usualName(calendar: calendar) : typed)
    }
}

// MARK: - The invite

/// A plan as whoever opens it sees it (`plan_invite`).
public struct PlanInvite: Equatable, Identifiable, Decodable {
    public let id: String
    /// The code in its link. Only on your own plan.
    public let token: String?
    public let title: String
    public let startsAt: Date?
    public let expiresAt: Date?
    public let stops: [InviteStop]
    public let look: PlanLook
    /// "Juniper Room", when a place hosts it.
    public let host: String?
    public let ownerName: String?
    /// Whoever has the link can join. False on a plan sent from an earlier Lore.
    public let linkJoins: Bool
    public let isMine: Bool
    public var isIn: Bool
    /// You can say yes, or change your mind.
    public let isOpen: Bool
    /// How many stars the server says to light: 12 at most, and none on a hosted plan with few people.
    public let stars: Int
    /// Who's in, as far as you may see.
    public var people: [SBFriend]

    private enum CodingKeys: String, CodingKey {
        case id, token, title, stops, look, host, owner, mine, joined, open, stars, people
        case startsAt = "starts_at", expiresAt = "expires_at", linkJoins = "link_joins"
    }

    public init(id: String, token: String? = nil, title: String, startsAt: Date?, expiresAt: Date? = nil,
                stops: [InviteStop], look: PlanLook = .midnight, host: String? = nil, ownerName: String? = nil,
                linkJoins: Bool = true, isMine: Bool = false, isIn: Bool = false, isOpen: Bool = true, stars: Int = 0,
                people: [SBFriend] = []) {
        self.id = id
        self.token = token
        self.title = title
        self.startsAt = startsAt
        self.expiresAt = expiresAt
        self.stops = stops
        self.look = look
        self.host = host
        self.ownerName = ownerName
        self.linkJoins = linkJoins
        self.isMine = isMine
        self.isIn = isIn
        self.isOpen = isOpen
        self.stars = stars
        self.people = people
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func date(_ key: CodingKeys) throws -> Date? {
            try c.decodeIfPresent(String.self, forKey: key).flatMap(ActivityEvent.parseTimestamp)
        }
        id = try c.decode(String.self, forKey: .id)
        token = try c.decodeIfPresent(String.self, forKey: .token)
        title = try c.decode(String.self, forKey: .title)
        startsAt = try date(.startsAt)
        expiresAt = try date(.expiresAt)
        stops = InviteStop.list(c, .stops)
        look = PlanLook(server: try? c.decodeIfPresent(String.self, forKey: .look))
        host = try c.decodeIfPresent(String.self, forKey: .host)
        ownerName = try c.decodeIfPresent(String.self, forKey: .owner)
        linkJoins = try c.decodeIfPresent(Bool.self, forKey: .linkJoins) ?? false
        isMine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        isIn = try c.decodeIfPresent(Bool.self, forKey: .joined) ?? false
        isOpen = try c.decodeIfPresent(Bool.self, forKey: .open) ?? false
        stars = try c.decodeIfPresent(Int.self, forKey: .stars) ?? 0
        people = ((try? c.decode([ReadableRow<SBFriend>].self, forKey: .people)) ?? []).compactMap(\.row)
    }

    /// Nil when the server answered null: not a plan this person can open.
    public static func decode(_ data: Data) throws -> PlanInvite? {
        try JSONDecoder().decode(PlanInvite?.self, from: data)
    }

    public var link: PlanLink? { token.flatMap(PlanLink.init(token:)) }

    /// The stars to light.
    public var litCount: Int { min(PlanSky.maxLit, max(stars, people.count)) }

    /// You're in, or not any more, before the server's next answer.
    public func answered(isIn: Bool, me: SBFriend?) -> PlanInvite {
        var next = self
        next.isIn = isIn
        if let me {
            next.people.removeAll { $0.id.lowercased() == me.id.lowercased() }
            if isIn { next.people.append(me) }
        }
        return next
    }

    /// The evening is behind us: 12 hours after it starts, as on the server.
    public func isOver(now: Date) -> Bool { startsAt.map { now >= $0.addingTimeInterval(12 * 3600) } ?? false }

    /// The text that goes out with the link.
    public func shareText(calendar: Calendar) -> String? {
        guard let link else { return nil }
        var lines = [title]
        if let host { lines.append(PlanInviteCopy.hosted(host)) }
        if let startsAt { lines.append(PlanTime.day(startsAt, calendar) + ", " + PlanTime.label(startsAt, calendar)) }
        for stop in stops {
            lines.append([stop.at.map { PlanTime.label($0, calendar) }, stop.name].compactMap { $0 }.joined(separator: " "))
        }
        return (lines + ["Join: " + link.urlString]).joined(separator: "\n")
    }
}

// MARK: - Now and next

/// Where the plan is by its own times, once the night has started: the stop that's on, and the one after.
public struct PlanMoment: Equatable, Sendable {
    public let now: Int?
    public let next: Int?

    public init(now: Int?, next: Int?) {
        self.now = now
        self.next = next
    }

    public static func at(_ date: Date, startsAt: Date?, stops: [InviteStop]) -> PlanMoment {
        guard let startsAt, date >= startsAt, date < startsAt.addingTimeInterval(12 * 3600), stops.count > 1,
              stops.allSatisfy({ $0.at != nil }) else { return PlanMoment(now: nil, next: nil) }
        return PlanMoment(now: stops.lastIndex { $0.at.map { $0 <= date } ?? false },
                          next: stops.firstIndex { $0.at.map { $0 > date } ?? false })
    }
}

// MARK: - The morning after

public enum PlanMorning {
    /// The plan you sent for the evening dated `nightDate`, once that evening is over: your log opens
    /// filled in from it. Never someone else's plan, and never tonight's.
    public static func plan(for nightDate: String, in plans: [SentPlan], ownerId: String?, now: Date,
                            calendar: Calendar) -> SentPlan? {
        let night = String(nightDate.prefix(10))
        guard let me = ownerId?.lowercased(), night < WeekRhythm.dayString(now, calendar: calendar) else { return nil }
        let that = plans.filter { plan in
            plan.ownerId.lowercased() == me && plan.isActive(at: now)
                && plan.startsAt.map { WeekRhythm.dayString($0, calendar: calendar) == night } ?? false
        }
        // Two for one evening: the one people said yes to.
        return that.max { ($0.joiners.count, $0.places.count) < ($1.joiners.count, $1.places.count) }
    }
}

// MARK: - The copy

public enum PlanInviteCopy {
    public static let make = "Plan a night"
    public static let makeLine = "Pick a day and send the link"
    public static let sectionKicker = "people join from the link"
    public static let theSky = "the sky"
    public static let addStop = "Add a stop"
    public static let send = "Send it"
    public static let sending = "Making the link…"
    public static let save = "Save"
    public static let imIn = "I'm in"
    public static let cantMakeIt = "Can't make it"
    public static let youreIn = "You're in"
    public static let change = "Change it"
    public static let code = "Show a code to scan"
    public static let codeTitle = "Scan to open the plan"
    public static let codeLine = "Anyone who scans it can join."
    public static let whosIn = "Who's in"
    public static let removeFine = "Taking someone off is quiet. The link won't let them back on."
    public static let theNight = "When does it start?"
    public static let takeOffStop = "Take it off"
    public static let over = "This night has been."
    public static let sendFailed = "Couldn't make the link. Check your connection and try again."
    public static let saveFailed = "Couldn't save that. Try again."
    public static let joinFailed = "Couldn't reach Lore. Try again."
    public static let full = "This plan is full."
    public static let gone = "This plan isn't open to join any more."
    public static let nobodyYet = "Each yes lights a star."

    public static func hosted(_ host: String) -> String { "Hosted by \(host)" }

    /// "noah's planning a night". Your own needs no name.
    public static func kicker(_ invite: PlanInvite) -> String {
        if invite.isMine { return "your plan" }
        return invite.ownerName.map { "\(inviteFirstName($0))'s planning a night".lowercased() } ?? "a night out"
    }

    /// "wed, dec 30 · 8 pm".
    public static func when(_ startsAt: Date, calendar: Calendar) -> String {
        "\(PlanTime.day(startsAt, calendar)) \u{00B7} \(PlanTime.label(startsAt, calendar))".lowercased()
    }

    /// "Sam, Ava and Jo are in". Past three it's "and others": never a number.
    public static func whosIn(_ people: [SBFriend], me: String?) -> String? {
        let isMe = { (p: SBFriend) in p.id.lowercased() == me?.lowercased() }
        var names = people.filter { !isMe($0) }.map { inviteFirstName(whoName(of: $0)) }
        if people.contains(where: isMe) { names.insert("You", at: 0) }
        switch names.count {
        case 0: return nil
        case 1: return names[0] == "You" ? "You're in" : "\(names[0]) is in"
        case 2, 3: return sharedNightNameList(names) + " are in"
        default: return names.prefix(2).joined(separator: ", ") + " and others are in"
        }
    }

    /// Who can see that you said yes, under the button.
    public static func whoSees(_ invite: PlanInvite) -> String {
        if let host = invite.host { return "\(host) never sees who's in. Friends who open the plan do." }
        if invite.linkJoins { return "People who open the link in Lore see that you're in." }
        return "Only whoever sent it sees that you're in."
    }

    /// "now Dante · next Smalls, 11 PM", by the plan's own times.
    public static func moment(_ m: PlanMoment, stops: [InviteStop], calendar: Calendar) -> String? {
        let now = m.now.map { "now \(stops[$0].name)" }
        let next = m.next.map { i in "next \(stops[i].name)" + (stops[i].at.map { ", " + PlanTime.label($0, calendar) } ?? "") }
        let line = [now, next].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return line.isEmpty ? nil : line
    }

    /// The whole sky for VoiceOver: "Bar Pisellino at 8 PM, then Dante at 9:30 PM".
    public static func route(_ stops: [InviteStop], calendar: Calendar) -> String {
        stops.map { s in s.name + (s.at.map { " at " + PlanTime.label($0, calendar) } ?? "") }.joined(separator: ", then ")
    }

    public static let hostedStaysPrivate = "On a hosted plan, who's in stays private."
}
