import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the store boundary. The app and the rules talk to
// these protocols; the only implementation on this branch keeps everything on the device.
// Five small protocols, not one big one: each later part declares its own in its own
// `LocalCrawlStore+….swift`, so nobody edits another's. docs/universe/bar-crawls.md, section 5.4.

public protocol CrawlPlanStoring: Sendable {
    /// The viewer's own crawls: hosting, going, waitlisted, asked. Soonest first.
    func crawls(for viewer: CrawlViewer) async throws -> [CrawlSnapshot]
    func crawl(id: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot?
    /// By the code in its link: the only way in for someone who isn't on it.
    func crawl(token: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot?
    /// Makes a crawl (`id` nil) or changes one of the organizer's own.
    func save(_ draft: CrawlDraft, id: String?, by organizer: CrawlPerson) async throws -> CrawlPlan
    func cancel(id: String, by personId: String) async throws
}

public enum CrawlStoreError: Error, Equatable, Sendable {
    /// No crawl with that id.
    case notFound
    /// It's someone else's crawl, or a bar the person doesn't speak for.
    case notYours
    /// It's over or cancelled, so it can't be changed.
    case closed
    /// The draft can't be sent as it is.
    case problems([CrawlDraftProblem])
    /// The store couldn't be reached (`FailingCrawlStore`).
    case unavailable
}

/// Makes ids in the shape the server's are (a UUID, lowercased). A crawl's link code is its own
/// fresh id without the dashes.
public typealias CrawlIdMaker = @Sendable () -> String

/// Ids that count up from 1, for tests and seed data: the same run makes the same ids.
public final class CrawlSerialIds: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0
    private let prefix: String

    /// `prefix` is the first 24 characters of each id: everything but the last group.
    public init(prefix: String = "0de00000-0000-4000-8000-") { self.prefix = prefix }

    public func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        made += 1
        let hex = String(made, radix: 16)
        return prefix + String(repeating: "0", count: max(0, 12 - hex.count)) + hex
    }

    /// As a `CrawlIdMaker`.
    public var maker: CrawlIdMaker { { [self] in self.next() } }
}

/// The only store on this branch: a `CrawlWorld` held on the device. Thin on purpose: every
/// change goes through one door (`change`), and the rules it applies are pure and tested without
/// it, so a later server store only has to carry the same actions to its own functions.
public actor LocalCrawlStore: CrawlPlanStoring {
    public private(set) var world: CrawlWorld
    /// The clock, passed in so tests are exact.
    public nonisolated let now: @Sendable () -> Date
    private let makeId: CrawlIdMaker
    /// Told after every change, with the world as it is now: the app writes its file from here.
    private let onChange: (@Sendable (CrawlWorld) -> Void)?

    public init(world: CrawlWorld = .empty, now: @escaping @Sendable () -> Date = { Date() },
                makeId: @escaping CrawlIdMaker = { UUID().uuidString.lowercased() },
                onChange: (@Sendable (CrawlWorld) -> Void)? = nil) {
        self.world = world
        self.now = now
        self.makeId = makeId
        self.onChange = onChange
    }

    /// The one internal door every part's conformance changes the world through
    /// (`LocalCrawlStore+RSVP.swift` and the rest). A body that throws changes nothing.
    func change<T>(_ body: (inout CrawlWorld) throws -> T) rethrows -> T {
        var next = world
        let out = try body(&next)
        if next != world {
            world = next
            onChange?(next)
        }
        return out
    }

    /// A fresh id, and a fresh link code, from the maker passed in.
    func newId() -> String { makeId() }

    func newToken() -> String {
        let id = makeId()
        return CrawlLink.token(fromId: id) ?? id
    }

    /// Starts over from another world: the seed, or nothing at sign-out.
    public func replace(with world: CrawlWorld) {
        change { $0 = world }
    }

    // MARK: CrawlPlanStoring

    public func crawls(for viewer: CrawlViewer) throws -> [CrawlSnapshot] {
        let now = self.now()
        return world.plans
            .filter { CrawlVisibility.isListed($0, in: world, for: viewer, now: now) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
            .compactMap { CrawlVisibility.snapshot(of: $0, in: world, for: viewer, now: now) }
    }

    public func crawl(id: String, for viewer: CrawlViewer) throws -> CrawlSnapshot? {
        world.plan(id: id).flatMap { CrawlVisibility.snapshot(of: $0, in: world, for: viewer, now: now()) }
    }

    public func crawl(token: String, for viewer: CrawlViewer) throws -> CrawlSnapshot? {
        world.plan(token: token).flatMap { CrawlVisibility.snapshot(of: $0, in: world, for: viewer, now: now()) }
    }

    public func save(_ draft: CrawlDraft, id: String?, by organizer: CrawlPerson) throws -> CrawlPlan {
        let now = self.now()
        let existing = try id.map { id -> CrawlPlan in
            guard let plan = world.plan(id: id) else { throw CrawlStoreError.notFound }
            guard crawlSameId(plan.organizerId, organizer.id) else { throw CrawlStoreError.notYours }
            guard !plan.isCancelled, !plan.isOver(now: now) else { throw CrawlStoreError.closed }
            return plan
        }
        // Nobody names a bar as host unless they may speak for it.
        if let venue = draft.host.venue, !world.speaks(organizer.id, for: venue.id) { throw CrawlStoreError.notYours }
        // Who hosts can't change once anyone else is on it. Each of them joined knowing who'd see: on a
        // bar's crawl that's friends and a number, and whoever set it up sees no more than the bar
        // (`CrawlVisibility.organizerOfABarsCrawlSees`). Handing the crawl to "You" would show them everyone.
        if let existing, !CrawlHostRules.sameHost(existing.host, draft.host),
           world.roster(of: existing.id).rsvps.contains(where: { rsvp in
               !crawlSameId(rsvp.person.id, existing.organizerId) && rsvp.status != .left && rsvp.status != .takenOff
           }) {
            throw CrawlStoreError.problems([.hostIsSet])
        }

        let stops = draft.crawlStops
        // The walks the draft was timed with, or the grid rule's when it has none for the route as it is.
        let legs = draft.hasAllLegs ? draft.legs : ((try? GridWalkEstimator.legs(between: stops)) ?? [])
        // The host has a place, and counts.
        let going = existing.map { world.roster(of: $0.id).going.count } ?? 1
        let problems = draft.problems(legs: legs, going: going)
        guard problems.isEmpty else { throw CrawlStoreError.problems(problems) }

        var plan = CrawlPlan(id: existing?.id ?? newId(), token: existing?.token ?? newToken(),
                             name: draft.title(calendar: storedDayCalendar(timeZone: TimeZone(identifier: draft.timeZoneId) ?? .current)),
                             startsAt: draft.startsAt, timeZoneId: draft.timeZoneId, look: draft.look, host: draft.host,
                             organizerId: existing?.organizerId ?? organizer.id, stops: stops, legs: legs,
                             access: draft.access, spotCap: draft.spotCap, asks21: draft.asks21,
                             createdAt: existing?.createdAt ?? now)
        // A partner bar named for the first time gets its own link code.
        for i in plan.stops.indices where plan.stops[i].partner?.token.isEmpty == true {
            plan.stops[i].partner?.token = newToken()
        }
        let saved = plan
        change { world in
            if let at = world.plans.firstIndex(where: { crawlSameId($0.id, saved.id) }) {
                world.plans[at] = saved
                // More room, or no limit now: whoever has waited longest moves up (`CrawlRSVPEngine`, Part 3).
                world.setRoster(CrawlRSVPEngine.settle(world.roster(of: saved.id), plan: saved, now: now).roster, of: saved.id)
            } else {
                world.plans.append(saved)
                // Whoever makes it is going, first in line. Making it is their own yes to 21 and over.
                world.rosters[saved.id] = CrawlRoster(rsvps: [
                    CrawlRSVP(person: organizer, status: .going, order: 1, confirmed21At: saved.asks21 ? now : nil),
                ])
            }
            if world.person(id: organizer.id) == nil { world.people.append(organizer) }
        }
        return saved
    }

    public func cancel(id: String, by personId: String) throws {
        guard let plan = world.plan(id: id) else { throw CrawlStoreError.notFound }
        guard crawlSameId(plan.organizerId, personId) else { throw CrawlStoreError.notYours }
        guard !plan.isCancelled else { return }
        let now = self.now()
        change { world in
            guard let at = world.plans.firstIndex(where: { crawlSameId($0.id, id) }) else { return }
            world.plans[at].cancelledAt = now
        }
    }
}

/// Throws on every call: for the "put it back when the store said no" tests, in both suites.
/// Each later part adds its own protocol to it, beside its `LocalCrawlStore` conformance.
public struct FailingCrawlStore: CrawlPlanStoring {
    public let error: CrawlStoreError

    public init(error: CrawlStoreError = .unavailable) { self.error = error }

    public func crawls(for viewer: CrawlViewer) async throws -> [CrawlSnapshot] { throw error }
    public func crawl(id: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot? { throw error }
    public func crawl(token: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot? { throw error }
    public func save(_ draft: CrawlDraft, id: String?, by organizer: CrawlPerson) async throws -> CrawlPlan { throw error }
    public func cancel(id: String, by personId: String) async throws { throw error }
}
