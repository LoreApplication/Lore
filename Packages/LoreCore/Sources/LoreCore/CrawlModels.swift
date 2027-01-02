import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1). A bar crawl is a night people can join (`PlanInvite`)
// with more structure: 3 to 8 bars in order, a time at each, a walking route, a host who can be a bar,
// a list of who's coming with a cap, a live mode on the night, and a shared night afterwards.
//
// This file is the data for every phase, so the later parts can be built side by side against
// fixtures; the behavior (the engines) comes with each part. Nothing here reaches a server: the
// app and LoreCore talk to protocols with local implementations (`CrawlStore.swift`) and seed data
// (`CrawlSeed.swift`). docs/universe/bar-crawls.md, section 5.1.

/// `PlanLook` is a `String` enum, so the compiler writes this, and PlanInvite.swift isn't touched.
extension PlanLook: Codable {}

// MARK: - The constants

public enum CrawlRules {
    public static let minStops = 3
    public static let maxStops = 8
    /// Minutes at each bar, until a time is set by hand.
    public static let usualStay = 45
    public static let minCap = 2
    public static let maxCap = 60
    /// Hours after the start that a crawl stays open, as a night people can join (`PlanInvite.isOver`).
    public static let openFor = 12
    /// A bar is told how many are coming in steps of this. 1 is the exact number; 5 would round to the nearest five (G5).
    public static let partnerHeadcountStep = 1
    /// The most photos one person adds to a crawl's roll.
    public static let photosEach = 30
    /// A crawl, and everything about its night, goes two days after it starts.
    public static let keptFor: TimeInterval = 2 * 24 * 3600

    /// The number a bar on the route is told: how many are going, to the nearest `step`.
    public static func headcount(_ going: Int, step: Int = partnerHeadcountStep) -> Int {
        guard step > 1 else { return max(0, going) }
        return Int((Double(max(0, going)) / Double(step)).rounded()) * step
    }
}

/// Ids are compared as the server compares them: without case.
func crawlSameId(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

// MARK: - People and places

/// Someone on a crawl. `userId` is nil for someone who asked on the web, with no account.
public struct CrawlPerson: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public var userId: String?
    public var name: String
    public var username: String?
    public var avatarURL: String?

    public init(id: String, userId: String? = nil, name: String, username: String? = nil, avatarURL: String? = nil) {
        self.id = id
        self.userId = userId
        self.name = name
        self.username = username
        self.avatarURL = avatarURL
    }

    public init(_ friend: SBFriend) {
        self.init(id: friend.id, userId: friend.id, name: whoName(of: friend), username: friend.username,
                  avatarURL: friend.avatarUrl)
    }

    /// "Sam", for the lines other people read.
    public var firstName: String { inviteFirstName(name) }

    /// For the views that draw an `SBFriend` (faces, `PlanInviteCopy.whosIn`).
    public var friend: SBFriend {
        SBFriend(id: id, username: username ?? "", displayName: name, avatarUrl: avatarURL)
    }
}

/// A bar that hosts a crawl, or is a partner on its route: a venue (`VenueInfo`).
public struct CrawlVenue: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var area: String?
    public var latitude: Double
    public var longitude: Double

    public init(id: String, name: String, area: String? = nil, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
    }

    public init(_ venue: VenueInfo) {
        self.init(id: venue.id, name: venue.name, latitude: venue.latitude, longitude: venue.longitude)
    }

    public var coordinate: CrawlCoordinate { CrawlCoordinate(latitude: latitude, longitude: longitude) }

    /// The bar as a stop on the route.
    public var place: CrawlPlace {
        CrawlPlace(name: name, area: area, latitude: latitude, longitude: longitude, category: .drinks)
    }

    /// How far a stop's pin can be from the bar's own and still be the bar.
    static let sameSpot = 150.0

    /// Whether a stop is this bar: the same name, and the same spot when the stop has one.
    public func isAt(_ place: CrawlPlace) -> Bool {
        guard whoKey(place.name) == whoKey(name) else { return false }
        guard let spot = place.coordinate else { return true }
        return spot.meters(to: coordinate) <= Self.sameSpot
    }
}

/// A stop's place. Never someone's place: a private place can't be on a crawl.
public struct CrawlPlace: Equatable, Hashable, Codable, Sendable {
    public var name: String
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    public var category: Category

    public init(name: String, area: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                category: Category = .drinks) {
        self.name = name
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.category = category
    }

    /// From the stop search (`PlanStopSearch` gives an `InviteStop`). Nil for a private place, or one with no name.
    public init?(_ stop: InviteStop) {
        let name = stop.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stop.isPrivate, !name.isEmpty else { return nil }
        self.init(name: name, area: stop.area, latitude: stop.latitude, longitude: stop.longitude, category: stop.category)
    }

    /// Its spot on the map, when it has one.
    public var coordinate: CrawlCoordinate? {
        guard let latitude, let longitude else { return nil }
        return CrawlCoordinate(latitude: latitude, longitude: longitude)
    }

    /// As a plan's stop, for the views and the log that take one. Never private.
    public var inviteStop: InviteStop { inviteStop(at: nil) }

    public func inviteStop(at time: Date?) -> InviteStop {
        InviteStop(name: name, at: time, area: area, latitude: latitude, longitude: longitude, category: category)
    }
}

/// Who hosts a crawl: a person, or a bar ("Hosted by Juniper Room").
public enum CrawlHost: Equatable, Codable, Sendable {
    case person(CrawlPerson)
    case bar(CrawlVenue)

    public var name: String {
        switch self {
        case .person(let person): return person.name
        case .bar(let venue): return venue.name
        }
    }

    public var venue: CrawlVenue? {
        if case .bar(let venue) = self { return venue }
        return nil
    }

    public var person: CrawlPerson? {
        if case .person(let person) = self { return person }
        return nil
    }
}

/// A partner bar at a stop: asked, then confirmed by the bar from its own link.
public struct CrawlPartnerSlot: Equatable, Codable, Sendable {
    public enum Status: String, Codable, Sendable { case asked, confirmed }

    public var venue: CrawlVenue
    /// The code in the bar's own link. Empty on a draft until it's saved, and for anyone but the host and that bar.
    public var token: String
    public var status: Status
    public var confirmedAt: Date?

    public init(venue: CrawlVenue, token: String = "", status: Status = .asked, confirmedAt: Date? = nil) {
        self.venue = venue
        self.token = token
        self.status = status
        self.confirmedAt = confirmedAt
    }
}

public struct CrawlStop: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var place: CrawlPlace
    public var arrivesAt: Date
    public var partner: CrawlPartnerSlot?

    public init(id: String, place: CrawlPlace, arrivesAt: Date, partner: CrawlPartnerSlot? = nil) {
        self.id = id
        self.place = place
        self.arrivesAt = arrivesAt
        self.partner = partner
    }
}

public enum CrawlAccess: String, Codable, Sendable {
    /// Whoever has the link, as a night people can join.
    case link
    /// "Ask to join": the host says yes.
    case approval
}

// MARK: - The crawl

public struct CrawlPlan: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    /// The code in its link. Empty for anyone but the host.
    public var token: String
    public var name: String
    public var startsAt: Date
    public var timeZoneId: String
    public var look: PlanLook
    public var host: CrawlHost
    /// The person who made it. On a bar's crawl, someone who may speak for the bar.
    public var organizerId: String
    public var stops: [CrawlStop]
    public var legs: [CrawlLeg]
    public var access: CrawlAccess
    /// Room for this many, the host included. Nil: no limit.
    public var spotCap: Int?
    /// Joining asks "I'm 21 or older" first.
    public var asks21: Bool
    public var createdAt: Date
    public var cancelledAt: Date?

    public init(id: String, token: String, name: String, startsAt: Date, timeZoneId: String, look: PlanLook = .midnight,
                host: CrawlHost, organizerId: String, stops: [CrawlStop], legs: [CrawlLeg] = [],
                access: CrawlAccess = .link, spotCap: Int? = nil, asks21: Bool = true, createdAt: Date,
                cancelledAt: Date? = nil) {
        self.id = id
        self.token = token
        self.name = name
        self.startsAt = startsAt
        self.timeZoneId = timeZoneId
        self.look = look
        self.host = host
        self.organizerId = organizerId
        self.stops = stops
        self.legs = legs
        self.access = access
        self.spotCap = spotCap
        self.asks21 = asks21
        self.createdAt = createdAt
        self.cancelledAt = cancelledAt
    }

    /// The crawl's own time zone: its times read the same wherever the phone is.
    public var timeZone: TimeZone { TimeZone(identifier: timeZoneId) ?? .current }

    /// The calendar its times are written in.
    public var calendar: Calendar { storedDayCalendar(timeZone: timeZone) }

    /// Nil when there's no token to show: anyone's view but the host's.
    public var link: CrawlLink? { CrawlLink(token: token) }

    public var isCancelled: Bool { cancelledAt != nil }

    /// The evening is behind us: 12 hours after it starts, as `PlanInvite.isOver`.
    public func isOver(now: Date) -> Bool { now >= startsAt.addingTimeInterval(Double(CrawlRules.openFor) * 3600) }

    /// Two days after it starts it's gone, with everything about its night.
    public func isGone(now: Date) -> Bool { now >= startsAt.addingTimeInterval(CrawlRules.keptFor) }

    /// The walk from a stop to the one after it, when it's known.
    public func leg(from stopId: String) -> CrawlLeg? { legs.first { $0.fromStopId == stopId } }

    /// Metres on foot from the first bar to the last.
    public var totalMeters: Double { legs.reduce(0) { $0 + $1.meters } }

    /// The stop that is the host bar, on a bar's crawl.
    public var hostStop: CrawlStop? {
        guard let venue = host.venue else { return nil }
        return stops.first { venue.isAt($0.place) }
    }

    /// Whether a bar has anything to do with this crawl: it hosts it, or is a partner at a stop.
    public func involves(venueId: String) -> Bool {
        if let venue = host.venue, crawlSameId(venue.id, venueId) { return true }
        return stops.contains { $0.partner.map { crawlSameId($0.venue.id, venueId) } ?? false }
    }

    /// The crawl as a night people can join, for the views that draw a `PlanInvite`: its name, its
    /// stops with their times, its sky and its host line. No people and no token: a `CrawlSnapshot`
    /// fills those in for whoever is looking (`CrawlSnapshot.asInvite`).
    public var asInvite: PlanInvite {
        PlanInvite(id: id, title: name, startsAt: startsAt,
                   expiresAt: startsAt.addingTimeInterval(Double(CrawlRules.openFor) * 3600),
                   stops: stops.map { $0.place.inviteStop(at: $0.arrivesAt) }, look: look,
                   host: host.venue?.name, ownerName: host.person?.name,
                   linkJoins: access == .link, isOpen: !isCancelled)
    }
}

// MARK: - Who's coming

public enum CrawlRSVPStatus: String, Codable, Sendable {
    case asked, going, waitlisted, turnedDown, left, takenOff
}

public struct CrawlRSVP: Equatable, Codable, Sendable {
    public enum Via: String, Codable, Sendable { case app, web }

    public var person: CrawlPerson
    public var status: CrawlRSVPStatus
    /// When they first asked: the waitlist's order.
    public var order: Int
    /// The tap on "I'm 21 or older", as a time. Never a birthday.
    public var confirmed21At: Date?
    public var via: Via
    /// They turned on the host's "Time to move" notes.
    public var moveNotes: Bool

    public init(person: CrawlPerson, status: CrawlRSVPStatus, order: Int, confirmed21At: Date? = nil,
                via: Via = .app, moveNotes: Bool = false) {
        self.person = person
        self.status = status
        self.order = order
        self.confirmed21At = confirmed21At
        self.via = via
        self.moveNotes = moveNotes
    }
}

public struct CrawlRoster: Equatable, Codable, Sendable {
    public var rsvps: [CrawlRSVP]

    public init(rsvps: [CrawlRSVP] = []) { self.rsvps = rsvps }

    private func inOrder(_ status: CrawlRSVPStatus) -> [CrawlRSVP] {
        rsvps.filter { $0.status == status }.sorted { $0.order < $1.order }
    }

    /// In the order they first asked.
    public var going: [CrawlRSVP] { inOrder(.going) }
    public var waitlist: [CrawlRSVP] { inOrder(.waitlisted) }
    public var asked: [CrawlRSVP] { inOrder(.asked) }

    public func rsvp(for personId: String) -> CrawlRSVP? { rsvps.first { crawlSameId($0.person.id, personId) } }

    public func isGoing(_ personId: String) -> Bool { rsvp(for: personId)?.status == .going }

    /// The place in line the next person to ask takes.
    public var nextOrder: Int { (rsvps.map(\.order).max() ?? 0) + 1 }
}

// MARK: - The night

/// A tap on "I'm here". Never the phone's location.
public struct CrawlCheckIn: Equatable, Codable, Sendable {
    public var personId: String
    public var stopId: String
    public var at: Date

    public init(personId: String, stopId: String, at: Date) {
        self.personId = personId
        self.stopId = stopId
        self.at = at
    }
}

/// "Running late", only ever set by the person themselves. `meetsAtStopId` nil: just running late.
public struct CrawlLateNote: Equatable, Codable, Sendable {
    public var personId: String
    public var meetsAtStopId: String?
    public var at: Date

    public init(personId: String, meetsAtStopId: String?, at: Date) {
        self.personId = personId
        self.meetsAtStopId = meetsAtStopId
        self.at = at
    }
}

/// One "Time to move", from the host.
public struct CrawlMove: Equatable, Codable, Sendable {
    public var toStopId: String
    public var sentBy: String
    public var at: Date

    public init(toStopId: String, sentBy: String, at: Date) {
        self.toStopId = toStopId
        self.sentBy = sentBy
        self.at = at
    }
}

/// Where the crawl is. The crawl has a place; people don't.
public struct CrawlLiveState: Equatable, Codable, Sendable {
    public enum Phase: Equatable, Codable, Sendable {
        case notStarted
        case at(stopIndex: Int)
        case walking(toStopIndex: Int)
        case over
    }

    public var phase: Phase
    /// When that phase began.
    public var since: Date
    public var checkIns: [CrawlCheckIn]
    public var late: [CrawlLateNote]
    public var moves: [CrawlMove]

    public init(phase: Phase = .notStarted, since: Date, checkIns: [CrawlCheckIn] = [], late: [CrawlLateNote] = [],
                moves: [CrawlMove] = []) {
        self.phase = phase
        self.since = since
        self.checkIns = checkIns
        self.late = late
        self.moves = moves
    }
}

// MARK: - The morning after

/// A photo on the crawl's roll. `ref` is a local file or a seed asset's name: nothing is uploaded.
public struct CrawlPhoto: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var personId: String
    public var stopId: String?
    public var takenAt: Date
    public var ref: String
    /// When the host hid it from the roll (Part 5). It stays its owner's: they still see it, and
    /// can take it back. Nil: it's on the roll.
    public var hiddenAt: Date?

    public init(id: String, personId: String, stopId: String?, takenAt: Date, ref: String, hiddenAt: Date? = nil) {
        self.id = id
        self.personId = personId
        self.stopId = stopId
        self.takenAt = takenAt
        self.ref = ref
        self.hiddenAt = hiddenAt
    }

    public var isHidden: Bool { hiddenAt != nil }
}

/// How the crawl was for one person: the same gut as the App Clip's, and a favorite stop.
/// `ClipGut` is a plain value (three cases, no references); it isn't marked `Sendable` in AppClip.swift,
/// and that file isn't this branch's to edit, so the promise is made here.
public struct CrawlTake: Equatable, Codable, @unchecked Sendable {
    public var personId: String
    public var gut: ClipGut
    public var favoriteStopId: String?

    public init(personId: String, gut: ClipGut, favoriteStopId: String? = nil) {
        self.personId = personId
        self.gut = gut
        self.favoriteStopId = favoriteStopId
    }
}

/// What someone's log opens with the morning after: nothing is saved until they save it.
public struct CrawlNightSeed: Equatable, Codable, Sendable {
    public struct Stop: Equatable, Codable, Sendable {
        public var place: CrawlPlace
        /// Minutes after midnight, as the log keeps a stop's time.
        public var minutes: Int

        public init(place: CrawlPlace, minutes: Int) {
            self.place = place
            self.minutes = minutes
        }
    }

    public var crawlId: String
    /// The evening it started, "yyyy-MM-dd".
    public var nightDate: String
    public var title: String
    public var stops: [Stop]
    /// Faces to tap on "Who was there?". Nobody is tagged until the person saving taps.
    public var people: [CrawlPerson]
    /// The ones of `people` to pre-pick there: only people they follow (`PlanJoinRules.preselected`,
    /// Part 5). Still just a suggestion until they save.
    public var prepickedIds: [String]

    public init(crawlId: String, nightDate: String, title: String, stops: [Stop], people: [CrawlPerson] = [],
                prepickedIds: [String] = []) {
        self.crawlId = crawlId
        self.nightDate = nightDate
        self.title = title
        self.stops = stops
        self.people = people
        self.prepickedIds = prepickedIds
    }
}

/// Which night someone saved after a crawl: their own, made by their own taps (G7). The crawl
/// keeps it so the recap can say whose sides are in. On the server this is the existing shared
/// night (`nights.tagged_from_night_id`), not a crawl table.
public struct CrawlSavedNight: Equatable, Codable, Sendable {
    public var personId: String
    public var nightId: String
    public var savedAt: Date

    public init(personId: String, nightId: String, savedAt: Date) {
        self.personId = personId
        self.nightId = nightId
        self.savedAt = savedAt
    }
}

// MARK: - The local world

/// Everything the local store holds: the whole of bar crawls on this branch, on the device.
public struct CrawlWorld: Equatable, Codable, Sendable {
    public var plans: [CrawlPlan]
    /// By crawl id.
    public var rosters: [String: CrawlRoster]
    public var live: [String: CrawlLiveState]
    public var photos: [String: [CrawlPhoto]]
    public var takes: [String: [CrawlTake]]
    /// By crawl id: which night each person saved after it (Part 5).
    public var nights: [String: [CrawlSavedNight]]
    public var people: [CrawlPerson]
    /// Person id -> the people they follow.
    public var follows: [String: Set<String>]
    public var venues: [CrawlVenue]
    /// Venue id -> the people who may speak for it.
    public var managers: [String: [String]]

    public init(plans: [CrawlPlan] = [], rosters: [String: CrawlRoster] = [:], live: [String: CrawlLiveState] = [:],
                photos: [String: [CrawlPhoto]] = [:], takes: [String: [CrawlTake]] = [:], people: [CrawlPerson] = [],
                follows: [String: Set<String>] = [:], venues: [CrawlVenue] = [], managers: [String: [String]] = [:],
                nights: [String: [CrawlSavedNight]] = [:]) {
        self.plans = plans
        self.rosters = rosters
        self.live = live
        self.photos = photos
        self.takes = takes
        self.nights = nights
        self.people = people
        self.follows = follows
        self.venues = venues
        self.managers = managers
    }

    public static let empty = CrawlWorld()

    private enum CodingKeys: String, CodingKey {
        case plans, rosters, live, photos, takes, nights, people, follows, venues, managers
    }

    /// As the compiler would write it, but a file from before Part 5 has no saved nights, and still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plans = try c.decode([CrawlPlan].self, forKey: .plans)
        rosters = try c.decode([String: CrawlRoster].self, forKey: .rosters)
        live = try c.decode([String: CrawlLiveState].self, forKey: .live)
        photos = try c.decode([String: [CrawlPhoto]].self, forKey: .photos)
        takes = try c.decode([String: [CrawlTake]].self, forKey: .takes)
        nights = try c.decodeIfPresent([String: [CrawlSavedNight]].self, forKey: .nights) ?? [:]
        people = try c.decode([CrawlPerson].self, forKey: .people)
        follows = try c.decode([String: Set<String>].self, forKey: .follows)
        venues = try c.decode([CrawlVenue].self, forKey: .venues)
        managers = try c.decode([String: [String]].self, forKey: .managers)
    }

    /// As the compiler would write it, but for who follows whom: a set has no order of its own, so
    /// it's written sorted, and the same world is always the same bytes.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(plans, forKey: .plans)
        try c.encode(rosters, forKey: .rosters)
        try c.encode(live, forKey: .live)
        try c.encode(photos, forKey: .photos)
        try c.encode(takes, forKey: .takes)
        try c.encode(nights, forKey: .nights)
        try c.encode(people, forKey: .people)
        try c.encode(follows.mapValues { $0.sorted() }, forKey: .follows)
        try c.encode(venues, forKey: .venues)
        try c.encode(managers, forKey: .managers)
    }

    public func plan(id: String) -> CrawlPlan? { plans.first { crawlSameId($0.id, id) } }

    public func plan(token: String) -> CrawlPlan? {
        guard let link = CrawlLink(token: token) else { return nil }
        return plans.first { $0.token == link.token }
    }

    public func roster(of crawlId: String) -> CrawlRoster {
        rosters.first { crawlSameId($0.key, crawlId) }?.value ?? CrawlRoster()
    }

    public func person(id: String) -> CrawlPerson? { people.first { crawlSameId($0.id, id) } }

    public func venue(id: String) -> CrawlVenue? { venues.first { crawlSameId($0.id, id) } }

    /// Whether one person follows another.
    public func follows(_ personId: String, _ otherId: String) -> Bool {
        let followed = follows.first { crawlSameId($0.key, personId) }?.value ?? []
        return followed.contains { crawlSameId($0, otherId) }
    }

    /// Whether a person may speak for a bar.
    public func speaks(_ personId: String, for venueId: String) -> Bool {
        let people = managers.first { crawlSameId($0.key, venueId) }?.value ?? []
        return people.contains { crawlSameId($0, personId) }
    }

    /// As the file on the phone keeps it. Keys are sorted, so the same world is the same bytes.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decoded(from data: Data) throws -> CrawlWorld {
        try JSONDecoder().decode(CrawlWorld.self, from: data)
    }
}

// MARK: - Who's looking, and what they may see

public enum CrawlViewer: Equatable, Sendable {
    case signedOut
    case person(String)
    /// A bar, from its own link.
    case venue(String)
}

/// A crawl as far as one viewer may see it (`CrawlVisibility.snapshot`).
public struct CrawlSnapshot: Identifiable, Equatable, Sendable {
    public var plan: CrawlPlan
    /// The viewer's own place on it. Someone turned down reads as still asked: a no is silent.
    public var mine: CrawlRSVP?
    public var isHost: Bool
    /// Who's going, as far as this viewer may see.
    public var people: [CrawlPerson]
    /// The host only.
    public var asked: [CrawlRSVP]
    public var waitlist: [CrawlRSVP]
    public var isFull: Bool
    /// Only for someone going, and only while the crawl is on.
    public var live: CrawlLiveState?
    /// How many are coming: for a bar on the route (and whoever speaks for a bar that hosts). Never who.
    public var headcount: Int?
    /// The viewer is waiting, and first in line ("You're next"). Their place is words, never a number (G1).
    public var isNext: Bool

    public var id: String { plan.id }

    public init(plan: CrawlPlan, mine: CrawlRSVP? = nil, isHost: Bool = false, people: [CrawlPerson] = [],
                asked: [CrawlRSVP] = [], waitlist: [CrawlRSVP] = [], isFull: Bool = false, live: CrawlLiveState? = nil,
                headcount: Int? = nil, isNext: Bool = false) {
        self.plan = plan
        self.mine = mine
        self.isHost = isHost
        self.people = people
        self.asked = asked
        self.waitlist = waitlist
        self.isFull = isFull
        self.live = live
        self.headcount = headcount
        self.isNext = isNext
    }

    /// The crawl as a `PlanInvite`, with what this viewer may see filled in: for the views that draw one.
    public var asInvite: PlanInvite {
        let base = plan.asInvite
        return PlanInvite(id: base.id, token: isHost ? plan.link?.token : nil, title: base.title, startsAt: base.startsAt,
                          expiresAt: base.expiresAt, stops: base.stops, look: base.look, host: base.host,
                          ownerName: base.ownerName, linkJoins: base.linkJoins, isMine: isHost,
                          isIn: isHost || mine?.status == .going, isOpen: base.isOpen, stars: people.count,
                          people: people.map(\.friend))
    }
}
