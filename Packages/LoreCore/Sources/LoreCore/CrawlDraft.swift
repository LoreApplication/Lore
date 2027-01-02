import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the crawl being made. Its stops are in the order they
// were put in by hand (a plan's are sorted by time, `PlanDraft`), and number 3 to 8.
// docs/universe/bar-crawls.md, section 10, Part 1.

/// Why a crawl can't be sent yet.
public enum CrawlDraftProblem: Equatable, Hashable, Sendable {
    /// Fewer than three bars.
    case tooFewStops
    /// More than eight.
    case tooManyStops
    /// This stop's time is before the one before it.
    case outOfOrder(stopId: String)
    /// There isn't time to walk to this stop from the one before: the walk takes `walkMinutes`.
    case notEnoughTimeToWalk(stopId: String, walkMinutes: Int)
    /// This stop has no spot on the map, so there's no route through it.
    case noSpot(stopId: String)
    /// The cap is under how many are already going. Lowering it never takes anyone off.
    case capBelowGoing(cap: Int, going: Int)
    /// The cap isn't between `CrawlRules.minCap` and `CrawlRules.maxCap`.
    case capOutOfRange(cap: Int)
    /// A bar hosts it, and the bar isn't a stop on the route.
    case hostNotOnRoute
    /// A bar's crawl is always a link crawl: a bar never sees who asks, so it can't say yes to anyone.
    case barHostNeedsLink
    /// Who hosts can't change once anyone else is on the crawl: each of them joined knowing who'd
    /// see (a bar's crawl shows names to friends only). Only the store can tell (`LocalCrawlStore.save`).
    case hostIsSet
}

/// A crawl being made: a name, when it starts, 3 to 8 bars in order with a time at each, who hosts
/// it, and how people join. The night starts at the first bar.
public struct CrawlDraft: Equatable, Sendable {
    public struct Stop: Equatable, Identifiable, Sendable {
        public let id: String
        public var place: CrawlPlace
        public var arrivesAt: Date
        public var partner: CrawlPartnerSlot?
        /// Its time was set by hand, so `retime` leaves it alone.
        public var timeIsSet: Bool

        public init(id: String, place: CrawlPlace, arrivesAt: Date, partner: CrawlPartnerSlot? = nil, timeIsSet: Bool = false) {
            self.id = id
            self.place = place
            self.arrivesAt = arrivesAt
            self.partner = partner
            self.timeIsSet = timeIsSet
        }

        /// As the saved crawl keeps it.
        public var stop: CrawlStop { CrawlStop(id: id, place: place, arrivesAt: arrivesAt, partner: partner) }
    }

    public var name = ""
    public var look: PlanLook
    public var host: CrawlHost
    public var access: CrawlAccess = .link
    public var spotCap: Int?
    /// On unless turned off.
    public var asks21 = true
    /// The time zone its times are written in: the crawl's own, wherever the phone is later.
    public var timeZoneId: String
    public private(set) var startsAt: Date
    public private(set) var stops: [Stop] = []
    /// The walks `retime` was last given, for the stops still next to each other.
    public private(set) var legs: [CrawlLeg] = []
    private var made = 0

    public static func == (a: CrawlDraft, b: CrawlDraft) -> Bool {
        a.name == b.name && a.look == b.look && a.host == b.host && a.access == b.access && a.spotCap == b.spotCap
            && a.asks21 == b.asks21 && a.timeZoneId == b.timeZoneId && a.startsAt == b.startsAt && a.stops == b.stops
            && a.legs == b.legs
    }

    public init(startsAt: Date, host: CrawlHost, look: PlanLook = .midnight,
                timeZoneId: String = TimeZone.current.identifier) {
        self.startsAt = startsAt
        self.host = host
        self.look = look
        self.timeZoneId = timeZoneId
    }

    /// One of your own, to change it. Every time it has was agreed, so each counts as set by hand.
    public init(changing plan: CrawlPlan) {
        self.init(startsAt: plan.startsAt, host: plan.host, look: plan.look, timeZoneId: plan.timeZoneId)
        name = plan.name
        access = plan.access
        spotCap = plan.spotCap
        asks21 = plan.asks21
        stops = plan.stops.enumerated().map { i, stop in
            // The first stop's time is the start itself.
            Stop(id: stop.id, place: stop.place, arrivesAt: stop.arrivesAt, partner: stop.partner, timeIsSet: i > 0)
        }
        made = stops.count
        legs = plan.legs
        pruneLegs()
    }

    /// The start a new crawl opens on: this evening while it's still ahead, else tomorrow's (`PlanDraft.usualStart`).
    public static func usualStart(now: Date, calendar: Calendar) -> Date { PlanDraft.usualStart(now: now, calendar: calendar) }

    /// How far ahead a crawl can be, as a plan.
    public static let daysAhead = PlanDraft.daysAhead

    public var isFull: Bool { stops.count >= CrawlRules.maxStops }

    /// The stops as the saved crawl keeps them.
    public var crawlStops: [CrawlStop] { stops.map(\.stop) }

    // MARK: Changing it

    /// Adds a bar after the last one, a usual stay later. Refused past eight. Returns the new stop's id.
    @discardableResult
    public mutating func add(_ place: CrawlPlace) -> String? {
        guard !isFull, !place.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var id: String
        repeat {
            made += 1
            id = "s\(made)"
        } while stops.contains(where: { $0.id == id })
        let at = stops.last.map { $0.arrivesAt.addingTimeInterval(Double(CrawlRules.usualStay) * 60) } ?? startsAt
        stops.append(Stop(id: id, place: place, arrivesAt: at))
        return id
    }

    /// Without the first stop, the rest keep the night's start, as `PlanDraft.remove`.
    public mutating func remove(_ id: String) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops.remove(at: i)
        pruneLegs()
        if i == 0, let first = stops.first {
            let by = startsAt.timeIntervalSince(first.arrivesAt)
            for j in stops.indices { stops[j].arrivesAt = stops[j].arrivesAt.addingTimeInterval(by) }
            stops[0].timeIsSet = false
        } else {
            flow()
        }
    }

    /// Puts a stop at `index` in the order. A time set by hand stays with its stop. The first
    /// stop is always the start of the night, so a stop moved to the front takes the start's time,
    /// and the one that was first follows on like any other.
    public mutating func move(_ id: String, to index: Int) {
        guard let from = stops.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(stops.count - 1, index))
        guard from != to else { return }
        let stop = stops.remove(at: from)
        stops.insert(stop, at: to)
        pruneLegs()
        flow()
    }

    /// The whole night moves with its start, as `PlanDraft.start(at:)`.
    public mutating func start(at date: Date) {
        let by = date.timeIntervalSince(startsAt)
        startsAt = date
        for i in stops.indices { stops[i].arrivesAt = stops[i].arrivesAt.addingTimeInterval(by) }
    }

    /// A stop's time of day, set by hand. Which day it falls on follows from the night: up to 14
    /// hours after the start it's later on, past midnight too; anything else is before the start,
    /// which `problems` then says. The first stop's time is the start: the whole night moves with it.
    public mutating func setArrival(_ id: String, to clock: Date, calendar: Calendar) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        func minutes(_ d: Date) -> Int { calendar.component(.hour, from: d) * 60 + calendar.component(.minute, from: d) }
        let after = (minutes(clock) - minutes(startsAt) + 24 * 60) % (24 * 60)
        let offset = after <= 14 * 60 ? after : after - 24 * 60
        let time = startsAt.addingTimeInterval(Double(offset) * 60)
        if i == 0 {
            start(at: time)
        } else {
            stops[i].arrivesAt = time
            stops[i].timeIsSet = true
            flow()
        }
    }

    /// Names a partner bar at a stop, or takes it off with nil. The same bar again keeps its answer;
    /// another bar starts as asked. Its link's code is made when the crawl is saved.
    public mutating func setPartner(_ venue: CrawlVenue?, at id: String) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        guard let venue else {
            stops[i].partner = nil
            return
        }
        if let now = stops[i].partner, crawlSameId(now.venue.id, venue.id) { return }
        stops[i].partner = CrawlPartnerSlot(venue: venue)
    }

    /// Every time not set by hand: the one before, plus a usual stay, plus the walk. The walks are
    /// kept, for the stops that are still next to each other.
    public mutating func retime(legs: [CrawlLeg]) {
        self.legs = legs
        pruneLegs()
        flow()
    }

    /// The walk between two stops that are next to each other, from the walks last given.
    public func leg(from a: String, to b: String) -> CrawlLeg? {
        legs.first { $0.fromStopId == a && $0.toStopId == b }
    }

    /// Whether the kept walks cover the whole route as it is now.
    public var hasAllLegs: Bool { stops.count < 2 || legs.count == stops.count - 1 }

    private mutating func pruneLegs() {
        legs = zip(stops, stops.dropFirst()).compactMap { a, b in leg(from: a.id, to: b.id) }
    }

    /// The first stop is at the start. After it, each time that wasn't set by hand follows from the one before.
    private mutating func flow() {
        guard !stops.isEmpty else { return }
        stops[0].arrivesAt = startsAt
        stops[0].timeIsSet = false
        for i in stops.indices.dropFirst() where !stops[i].timeIsSet {
            let walk = leg(from: stops[i - 1].id, to: stops[i].id)?.walkMinutes ?? 0
            stops[i].arrivesAt = stops[i - 1].arrivesAt.addingTimeInterval(Double(CrawlRules.usualStay + walk) * 60)
        }
    }

    // MARK: What's wrong with it

    /// Everything that stops this crawl being sent, in the order it reads down the page. `legs`
    /// are the walks between the stops as they are now; `going` is how many are already going
    /// (the host included), for a crawl that's being changed.
    public func problems(legs: [CrawlLeg], going: Int) -> [CrawlDraftProblem] {
        var out: [CrawlDraftProblem] = []
        if stops.count < CrawlRules.minStops { out.append(.tooFewStops) }
        if stops.count > CrawlRules.maxStops { out.append(.tooManyStops) }
        for stop in stops where stop.place.coordinate == nil { out.append(.noSpot(stopId: stop.id)) }
        for (before, stop) in zip(stops, stops.dropFirst()) {
            if stop.arrivesAt < before.arrivesAt {
                out.append(.outOfOrder(stopId: stop.id))
            } else if let leg = legs.first(where: { $0.fromStopId == before.id && $0.toStopId == stop.id }),
                      stop.arrivesAt.timeIntervalSince(before.arrivesAt) < Double(leg.walkMinutes) * 60 {
                out.append(.notEnoughTimeToWalk(stopId: stop.id, walkMinutes: leg.walkMinutes))
            }
        }
        if let cap = spotCap {
            if !(CrawlRules.minCap...CrawlRules.maxCap).contains(cap) {
                out.append(.capOutOfRange(cap: cap))
            } else if cap < going {
                out.append(.capBelowGoing(cap: cap, going: going))
            }
        }
        if let venue = host.venue {
            if !stops.contains(where: { venue.isAt($0.place) }) { out.append(.hostNotOnRoute) }
            if access == .approval { out.append(.barHostNeedsLink) }
        }
        return out
    }

    // MARK: Its name

    /// What it's called while you haven't named it: "Saturday's crawl".
    public func usualName(calendar: Calendar) -> String {
        "\(WeekRhythm.weekdayName(at: startsAt, calendar: calendar))'s crawl"
    }

    public func title(calendar: Calendar) -> String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return PlanJoinRules.title(typed.isEmpty ? usualName(calendar: calendar) : typed)
    }
}
