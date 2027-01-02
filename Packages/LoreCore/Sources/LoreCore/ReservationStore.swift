import Foundation

// Where reservations are kept (docs/universe/reservations.md, section 10): the protocol, the rules
// every implementation is held to, and the in-memory store that tests, screenshots and the Debug demo
// use. The app's on-phone store (`LocalReservationStore`, Part 3) and a future server store follow the
// same rules, so one set of tests covers them all. Nothing here reaches a network.

// MARK: - The boundary

public enum ReservationEvent: Equatable, Sendable {
    case saved(Reservation), changed(Reservation), cancelled(Reservation), removed(id: String)
}

public protocol ReservationStore: Sendable {
    /// Yours, and the ones on plans you are on.
    func reservations(for userId: String) async throws -> [Reservation]
    /// As `viewer` may see it: the booker gets everything, anyone else never gets the confirmation
    /// number, the manage link or the name on the booking. Nil for someone who isn't on the plan.
    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation?
    func save(_ reservation: Reservation) async throws -> Reservation
    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation
    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation
    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation
    func markLogged(_ id: String, nightId: String) async throws
    func remove(_ id: String, by userId: String) async throws
    /// The revision `userId` has seen, so "Moved to 8:30 PM" shows once.
    func seenRevision(_ id: String, userId: String) async -> Int
    func markSeen(_ id: String, revision: Int, userId: String) async
    func events() -> AsyncStream<ReservationEvent>
}

public enum ReservationStoreError: Error, Equatable { case notFound, notYours, invalid, over }

// MARK: - The rules every store shares

/// What a store may do, as pure functions, so every implementation is held to the same tests:
/// only the booker changes, cancels or removes; a cancelled or past reservation can't be changed; every
/// change bumps `revision` and records `lastChange`; anyone but the booker never receives the
/// confirmation's private details.
public enum ReservationStoreRules {

    /// Ids are compared without case, as everywhere a user id meets another (a UUID's case varies).
    public static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    public static func isBooker(_ userId: String, of reservation: Reservation) -> Bool {
        same(userId, reservation.bookedBy)
    }

    /// As `viewer` may see it: everything for the booker, and for anyone else never the number, the
    /// manage link or the name on the booking (decision D3).
    public static func asSeen(_ reservation: Reservation, by viewer: String) -> Reservation {
        guard !isBooker(viewer, of: reservation) else { return reservation }
        var out = reservation
        out.confirmation = reservation.confirmation.forGroup
        return out
    }

    /// True when `viewer` may see `reservation`: its booker, or someone on the plan it is on.
    /// `members` is everyone on each plan (its owner and the people who are in), by plan id.
    public static func canSee(_ reservation: Reservation, viewer: String, members: [String: [String]]) -> Bool {
        if isBooker(viewer, of: reservation) { return true }
        guard let planId = reservation.planId else { return false }
        return members[planId]?.contains { same($0, viewer) } ?? false
    }

    /// Yours, and the ones on plans you are on, soonest first, each as you may see it.
    public static func listed(_ all: [Reservation], for userId: String, members: [String: [String]]) -> [Reservation] {
        all.filter { canSee($0, viewer: userId, members: members) }
            .map { asSeen($0, by: userId) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    /// The reservation on a plan as `viewer` may see it: a booked one before a cancelled one, then the
    /// soonest. Nil when there is none, or `viewer` isn't on the plan.
    public static func onPlan(_ planId: String, in all: [Reservation], viewer: String,
                              members: [String: [String]]) -> Reservation? {
        all.filter { $0.planId == planId && canSee($0, viewer: viewer, members: members) }
            .sorted { a, b in
                if a.status.isCancelled != b.status.isCancelled { return !a.status.isCancelled }
                return (a.startsAt, a.id) < (b.startsAt, b.id)
            }
            .first
            .map { asSeen($0, by: viewer) }
    }

    /// `new` as it is kept. A reservation that is already there can only be saved over by its booker,
    /// and never loses a revision. A new one, or a new time, has to be within `ReservationRules`' window.
    public static func saving(_ new: Reservation, over existing: Reservation?, now: Date) throws -> Reservation {
        if let existing, !isBooker(new.bookedBy, of: existing) { throw ReservationStoreError.notYours }
        guard ReservationRules.problems(new).isEmpty else { throw ReservationStoreError.invalid }
        if existing?.startsAt != new.startsAt, !ReservationRules.isValidStart(new.startsAt, now: now) {
            throw ReservationStoreError.invalid
        }
        var out = new
        out.notes = ReservationRules.notes(new.notes)
        if let existing { out.revision = max(existing.revision, new.revision) }
        return out
    }

    /// `reservation` on a plan. Only its booker, and only while it is booked and ahead.
    public static func attaching(_ reservation: Reservation, toPlan planId: String, by userId: String,
                                 now: Date) throws -> Reservation {
        try mustBeAhead(reservation, by: userId, now: now)
        guard !planId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReservationStoreError.invalid }
        var out = reservation
        out.planId = planId
        return out
    }

    /// A new time, a new party size, or both. Only the booker, only while it is booked and ahead. The
    /// revision goes up and `lastChange` says what moved. Nothing new is no change at all.
    public static func changing(_ reservation: Reservation, startsAt: Date?, partySize: Int?, by userId: String,
                                at now: Date) throws -> Reservation {
        try mustBeAhead(reservation, by: userId, now: now)
        let start = startsAt ?? reservation.startsAt, party = partySize ?? reservation.partySize
        let moved = start != reservation.startsAt, resized = party != reservation.partySize
        guard ReservationRules.isValidParty(party), !moved || ReservationRules.isValidStart(start, now: now) else {
            throw ReservationStoreError.invalid
        }
        guard moved || resized else { return reservation }
        var out = reservation
        out.startsAt = start
        out.partySize = party
        out.revision += 1
        out.lastChange = ReservationChange(kind: moved ? .time : .partySize,
                                           from: moved ? reservation.startsAt : nil, to: moved ? start : nil,
                                           fromParty: resized ? reservation.partySize : nil, toParty: resized ? party : nil,
                                           at: now, revision: out.revision)
        out.updatedAt = now
        return out
    }

    /// Cancelled, by its booker, while it is booked and ahead. The number, the manage link and the name
    /// on the booking go with it.
    public static func cancelling(_ reservation: Reservation, by userId: String, at now: Date) throws -> Reservation {
        try mustBeAhead(reservation, by: userId, now: now)
        var out = reservation
        out.status = .cancelled(at: now)
        out.revision += 1
        out.lastChange = ReservationChange(kind: .cancelled, from: reservation.startsAt, at: now, revision: out.revision)
        out.confirmation = reservation.confirmation.forGroup
        out.updatedAt = now
        return out
    }

    /// The night it became. The private details are no longer needed, so they go. A cancelled
    /// reservation was never a night.
    public static func logging(_ reservation: Reservation, nightId: String) throws -> Reservation {
        guard !reservation.status.isCancelled else { throw ReservationStoreError.over }
        guard !nightId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReservationStoreError.invalid }
        var out = reservation
        out.status = .logged(nightId: nightId)
        out.confirmation = reservation.confirmation.forGroup
        return out
    }

    /// Only the booker takes a reservation off the phone, at any time.
    public static func checkRemoving(_ reservation: Reservation, by userId: String) throws {
        guard isBooker(userId, of: reservation) else { throw ReservationStoreError.notYours }
    }

    /// Throws unless `userId` booked it (`notYours`) and it is still booked and not over (`over`).
    static func mustBeAhead(_ reservation: Reservation, by userId: String, now: Date) throws {
        guard isBooker(userId, of: reservation) else { throw ReservationStoreError.notYours }
        guard reservation.status.isBooked, !reservation.isOver(now: now) else { throw ReservationStoreError.over }
    }
}

// MARK: - Telling listeners

/// One stream in, any number of listeners out. `stream()` is listening from the moment it returns, so
/// nothing sent after it is lost, and each listener gets everything in the order it was sent. A listener
/// is forgotten when the task reading its stream is cancelled, and when the broadcast finishes.
public final class ReservationBroadcast<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [UUID: AsyncStream<Element>.Continuation] = [:]

    public init() {}

    public func stream() -> AsyncStream<Element> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Element>.makeStream()
        lock.lock()
        listeners[id] = continuation
        lock.unlock()
        continuation.onTermination = { [weak self] _ in self?.forget(id) }
        return stream
    }

    public func send(_ element: Element) {
        lock.lock()
        let all = Array(listeners.values)
        lock.unlock()
        for listener in all { listener.yield(element) }
    }

    /// Ends every listener's stream.
    public func finish() {
        lock.lock()
        let all = Array(listeners.values)
        listeners = [:]
        lock.unlock()
        for listener in all { listener.finish() }
    }

    public var listenerCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return listeners.count
    }

    private func forget(_ id: UUID) {
        lock.lock()
        listeners[id] = nil
        lock.unlock()
    }
}

// MARK: - The in-memory store

/// A whole store in memory, for LoreCore tests, app tests, screenshots and the Debug demo. It takes
/// seed reservations and who is on each plan, so "everyone on the plan" can be played by several
/// viewers against one store.
public actor InMemoryReservationStore: ReservationStore {
    private var rows: [String: Reservation]
    private var members: [String: [String]]
    /// The revision each person has seen, by reservation id, then by lowercased user id.
    private var seen: [String: [String: Int]]
    private let now: @Sendable () -> Date
    private let broadcast = ReservationBroadcast<ReservationEvent>()

    /// - Parameters:
    ///   - reservations: what is already kept, taken as it is.
    ///   - members: everyone on each plan (its owner and the people who are in), by plan id.
    ///   - seen: the revision each person has already seen, by reservation id, then user id.
    ///   - now: the store's clock, for the calls that aren't handed a time.
    public init(reservations: [Reservation] = [], members: [String: [String]] = [:],
                seen: [String: [String: Int]] = [:], now: @escaping @Sendable () -> Date = { Date() }) {
        self.rows = Dictionary(reservations.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.members = members
        self.seen = seen.mapValues { byUser in
            Dictionary(byUser.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: max)
        }
        self.now = now
    }

    // MARK: Reading

    public func reservations(for userId: String) async throws -> [Reservation] {
        ReservationStoreRules.listed(Array(rows.values), for: userId, members: members)
    }

    public func reservation(onPlan planId: String, viewer: String) async throws -> Reservation? {
        ReservationStoreRules.onPlan(planId, in: Array(rows.values), viewer: viewer, members: members)
    }

    // MARK: Writing

    public func save(_ reservation: Reservation) async throws -> Reservation {
        let kept = try ReservationStoreRules.saving(reservation, over: rows[reservation.id], now: now())
        rows[kept.id] = kept
        see(kept.id, revision: kept.revision, userId: kept.bookedBy)
        broadcast.send(.saved(kept))
        return kept
    }

    public func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation {
        let kept = try ReservationStoreRules.attaching(try row(id), toPlan: planId, by: userId, now: now())
        rows[id] = kept
        broadcast.send(.changed(kept))
        return kept
    }

    public func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation {
        let before = try row(id)
        let kept = try ReservationStoreRules.changing(before, startsAt: startsAt, partySize: partySize, by: userId, at: at)
        guard kept != before else { return kept }
        rows[id] = kept
        see(id, revision: kept.revision, userId: kept.bookedBy)
        broadcast.send(.changed(kept))
        return kept
    }

    public func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation {
        let kept = try ReservationStoreRules.cancelling(try row(id), by: userId, at: at)
        rows[id] = kept
        see(id, revision: kept.revision, userId: kept.bookedBy)
        broadcast.send(.cancelled(kept))
        return kept
    }

    public func markLogged(_ id: String, nightId: String) async throws {
        let kept = try ReservationStoreRules.logging(try row(id), nightId: nightId)
        rows[id] = kept
        broadcast.send(.changed(kept))
    }

    public func remove(_ id: String, by userId: String) async throws {
        try ReservationStoreRules.checkRemoving(try row(id), by: userId)
        rows[id] = nil
        seen[id] = nil
        broadcast.send(.removed(id: id))
    }

    // MARK: Seen

    public func seenRevision(_ id: String, userId: String) async -> Int {
        seen[id]?[userId.lowercased()] ?? 0
    }

    /// Only ever forward: seeing revision 2 after 3 leaves it at 3. Nothing is kept for a reservation
    /// that isn't here.
    public func markSeen(_ id: String, revision: Int, userId: String) async {
        guard rows[id] != nil else { return }
        see(id, revision: revision, userId: userId)
    }

    public nonisolated func events() -> AsyncStream<ReservationEvent> { broadcast.stream() }

    // MARK: For tests and the demo

    /// Who is on a plan: its owner and the people who are in.
    public func setMembers(_ userIds: [String], onPlan planId: String) {
        members[planId] = userIds
    }

    /// Every row as it is kept, soonest first. Not what any one person may see: for tests.
    public func everything() -> [Reservation] {
        rows.values.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    // MARK: Inside

    private func row(_ id: String) throws -> Reservation {
        guard let row = rows[id] else { throw ReservationStoreError.notFound }
        return row
    }

    private func see(_ id: String, revision: Int, userId: String) {
        let key = userId.lowercased()
        seen[id, default: [:]][key] = max(seen[id]?[key] ?? 0, revision)
    }
}
