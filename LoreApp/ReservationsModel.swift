import Foundation
import SwiftUI
import LoreCore

// Reservations in the app (universe/reservations, docs/universe/reservations.md). Not for 1.1: every
// entry point is behind a `LaunchFlags.reservation…` switch, and all four are off in every build.
//
// Part 3 (share a reservation, and it becomes a planned night): `LocalReservationStore` (the signed-in
// person's own reservations, on the phone only, with the confirmation details in the Keychain),
// `Reservations` (the @MainActor model, in the style of `WeekPlans`), `ReservationImportRouter` and
// `FlowState.fill(from: Reservation)`.
//
// Part 4 (group reservations, reminders, change and cancel): `Reservations` gains what a plan's page
// needs (`sight(onPlan:)`, `markSeen`, `change`, `cancel`, `askToChange`), the one reminder a person can
// ask for on a reservation (`setReminder`, `reconcileReminders`), and `listen()`, which follows the
// store's `events()` so a change by the booker reaches everyone else's page. Part 5 adds the requests.
//
// Nothing in this feature reaches the server or the network in this phase. A reservation only leaves
// the phone as the stop of a plan the person chose to make, through the plan maker that is there today.

// MARK: - The on-phone store

/// A store that can be emptied at log out.
protocol ReservationStoreClearing: Sendable {
    /// Forgets one account's reservations, or everyone's when `userId` is nil.
    func clear(userId: String?) async
}

/// The real store for this phase: the signed-in person's own reservations as JSON in Application
/// Support, one file per account id. The confirmation number, the manage link and the name on the
/// booking are never in that file: they are in the Keychain (decision D3), and leave it when the
/// reservation is cancelled, logged or removed, and at log out. Held to `ReservationStoreRules`, as
/// the in-memory store is. No network.
actor LocalReservationStore: ReservationStore, ReservationStoreClearing {
    static let shared = LocalReservationStore()
    /// Its own Keychain service, apart from the session's.
    static let keychainService = "com.noahbutler.LoreApp.reservations"

    /// One account's file: its rows without their private details, and the revision it has seen of each.
    private struct Book: Codable {
        var rows: [Reservation] = []
        var seen: [String: Int] = [:]
    }

    /// What only the booker has, as the Keychain keeps it.
    private struct Secrets: Codable {
        var number: String?
        var manageURL: URL?
        var nameOnBooking: String?
    }

    private let directory: URL
    private let secrets: SecretStore
    private let now: @Sendable () -> Date
    private let broadcast = ReservationBroadcast<ReservationEvent>()
    private var books: [String: Book] = [:]

    /// - Parameters:
    ///   - directory: where the files go. Tests pass a temporary folder.
    ///   - secrets: the Keychain. Tests pass an in-memory fake.
    init(directory: URL? = nil, secrets: SecretStore = KeychainStore(service: LocalReservationStore.keychainService),
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory ?? Self.usualDirectory
        self.secrets = secrets
        self.now = now
    }

    private static var usualDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Reservations", isDirectory: true)
    }

    // MARK: Reading

    func reservations(for userId: String) async throws -> [Reservation] {
        ReservationStoreRules.listed(whole(userId), for: userId, members: [:])
    }

    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation? {
        ReservationStoreRules.onPlan(planId, in: whole(viewer), viewer: viewer, members: [:])
    }

    // MARK: Writing

    func save(_ reservation: Reservation) async throws -> Reservation {
        let account = reservation.bookedBy
        var book = book(account)
        let existing = book.rows.first { $0.id == reservation.id }.map { withSecrets($0, account: account) }
        let kept = try ReservationStoreRules.saving(reservation, over: existing, now: now())
        // The private details first: a row whose number couldn't be kept safe isn't kept at all.
        try keepSecrets(of: kept, account: account)
        book.rows.removeAll { $0.id == kept.id }
        book.rows.append(stripped(kept))
        book.seen[kept.id] = max(book.seen[kept.id] ?? 0, kept.revision)
        try write(book, account: account)
        broadcast.send(.saved(kept))
        return kept
    }

    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation {
        let kept = try ReservationStoreRules.attaching(try row(id, account: userId), toPlan: planId, by: userId, now: now())
        try replace(kept, account: userId)
        broadcast.send(.changed(kept))
        return kept
    }

    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation {
        let before = try row(id, account: userId)
        let kept = try ReservationStoreRules.changing(before, startsAt: startsAt, partySize: partySize, by: userId, at: at)
        guard kept != before else { return kept }
        try replace(kept, account: userId, sees: true)
        broadcast.send(.changed(kept))
        return kept
    }

    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation {
        let kept = try ReservationStoreRules.cancelling(try row(id, account: userId), by: userId, at: at)
        try replace(kept, account: userId, sees: true)
        forgetSecrets(of: id, account: userId)
        broadcast.send(.cancelled(kept))
        return kept
    }

    func markLogged(_ id: String, nightId: String) async throws {
        guard let account = accounts().first(where: { account in book(account).rows.contains { $0.id == id } }) else {
            throw ReservationStoreError.notFound
        }
        let kept = try ReservationStoreRules.logging(try row(id, account: account), nightId: nightId)
        try replace(kept, account: account)
        forgetSecrets(of: id, account: account)
        broadcast.send(.changed(kept))
    }

    func remove(_ id: String, by userId: String) async throws {
        try ReservationStoreRules.checkRemoving(try row(id, account: userId), by: userId)
        var book = book(userId)
        book.rows.removeAll { $0.id == id }
        book.seen[id] = nil
        try write(book, account: userId)
        forgetSecrets(of: id, account: userId)
        broadcast.send(.removed(id: id))
    }

    // MARK: Seen

    func seenRevision(_ id: String, userId: String) async -> Int { book(userId).seen[id] ?? 0 }

    func markSeen(_ id: String, revision: Int, userId: String) async {
        var book = book(userId)
        guard book.rows.contains(where: { $0.id == id }), revision > (book.seen[id] ?? 0) else { return }
        book.seen[id] = revision
        try? write(book, account: userId)
    }

    nonisolated func events() -> AsyncStream<ReservationEvent> { broadcast.stream() }

    // MARK: Log out

    func clear(userId: String?) async {
        for account in userId.map({ [Self.key($0)] }) ?? accounts() {
            for row in book(account).rows { forgetSecrets(of: row.id, account: account) }
            try? FileManager.default.removeItem(at: file(account))
            books[Self.key(account)] = nil
        }
    }

    // MARK: Inside

    /// An account id as a file's name and a Keychain key: lowercased, and nothing but what a UUID has.
    private static func key(_ userId: String) -> String {
        String(userId.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(64))
    }

    private static let filePrefix = "reservations-"

    private func file(_ account: String) -> URL {
        directory.appendingPathComponent(Self.filePrefix + Self.key(account) + ".json")
    }

    /// Every account with a file here.
    private func accounts() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix(Self.filePrefix) && $0.hasSuffix(".json") }
            .map { String($0.dropFirst(Self.filePrefix.count).dropLast(5)) }.sorted()
    }

    private func book(_ account: String) -> Book {
        let key = Self.key(account)
        if let book = books[key] { return book }
        let read = (try? Data(contentsOf: file(account))).flatMap { try? JSONDecoder().decode(Book.self, from: $0) } ?? Book()
        books[key] = read
        return read
    }

    private func write(_ book: Book, account: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var kept = book
        kept.rows = book.rows.map(stripped)
        try JSONEncoder().encode(kept).write(to: file(account), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        books[Self.key(account)] = kept
    }

    /// A row as the file keeps it: never the number, the manage link or the name on the booking.
    private func stripped(_ row: Reservation) -> Reservation {
        var out = row
        out.confirmation = row.confirmation.forGroup
        return out
    }

    /// One account's rows, each with its private details back from the Keychain.
    private func whole(_ account: String) -> [Reservation] {
        book(account).rows.map { withSecrets($0, account: account) }
    }

    private func row(_ id: String, account: String) throws -> Reservation {
        guard let row = book(account).rows.first(where: { $0.id == id }) else { throw ReservationStoreError.notFound }
        return withSecrets(row, account: account)
    }

    /// Puts a changed row in its file. The Keychain is left as it is: a change never alters the
    /// private details, so a Keychain that can't be read just now loses nothing.
    private func replace(_ row: Reservation, account: String, sees: Bool = false) throws {
        var book = book(account)
        guard let i = book.rows.firstIndex(where: { $0.id == row.id }) else { throw ReservationStoreError.notFound }
        book.rows[i] = stripped(row)
        if sees { book.seen[row.id] = max(book.seen[row.id] ?? 0, row.revision) }
        try write(book, account: account)
    }

    private func secretKey(_ id: String, account: String) -> String { Self.key(account) + "." + id }

    /// A Keychain that can't be read (the phone hasn't been unlocked since it restarted) shows the row
    /// without its private details, which is all a friend would ever see of it.
    private func withSecrets(_ row: Reservation, account: String) -> Reservation {
        guard row.status.isBooked, let data = try? secrets.read(secretKey(row.id, account: account)),
              let kept = try? JSONDecoder().decode(Secrets.self, from: data) else { return row }
        var out = row
        out.confirmation.number = kept.number
        out.confirmation.manageURL = kept.manageURL
        out.confirmation.nameOnBooking = kept.nameOnBooking
        return out
    }

    private func keepSecrets(of row: Reservation, account: String) throws {
        let key = secretKey(row.id, account: account)
        guard row.status.isBooked, row.confirmation.hasPrivateDetails else { return try secrets.delete(key) }
        let kept = Secrets(number: row.confirmation.number, manageURL: row.confirmation.manageURL,
                           nameOnBooking: row.confirmation.nameOnBooking)
        try secrets.write(try JSONEncoder().encode(kept), for: key)
    }

    private func forgetSecrets(of id: String, account: String) {
        try? secrets.delete(secretKey(id, account: account))
    }
}

// MARK: - The model

/// Your reservations, as the app holds them. In the style of `WeekPlans`: shared, read again after
/// every change, and every call a quiet no when the flag is off or nobody is signed in. With every
/// flag off `Reservations.shared` is never made by anything a person can reach.
@MainActor
final class Reservations: ObservableObject {
    static let shared = Reservations()

    /// Yours, and (once there is a server) the ones on plans you are on. Soonest first.
    @Published private(set) var mine: [Reservation] = []

    /// Goes up each time the store says something changed (`listen()`): a page that shows a reservation
    /// reads it again, which is how a booker's change reaches everyone else on the plan.
    @Published private(set) var changes = 0

    let flags: ReservationFlags
    let calendar: Calendar
    private let store: any ReservationStore
    /// Where a Lore table's request lives. Nil until Part 5 gives the app one: a Lore table is then just
    /// a table, and asking to change it is a quiet no.
    private let requests: (any ReservationRequestStore)?
    private let reminders: any ReservationReminderScheduling
    private let wishes: ReservationReminderWishes
    private let me: () -> String?
    private let myName: () -> String?
    private let clock: () -> Date
    /// Goes up at log out, so a read that was under way can't bring the last account's back.
    private var turn = 0
    private let listening = Listening()

    /// The task that follows the store's events. It ends with the model.
    private final class Listening {
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    /// - Parameters:
    ///   - requests: the store a Lore table's request is in (Part 5). Tests pass a made-up one.
    ///   - reminders: the phone's notifications. Tests pass `FakeReservationReminderScheduler`.
    ///   - wishes: which reservations this person asked to be reminded of. Tests pass their own defaults.
    ///   - mine: what is shown before the first read. Screenshots and tests pass made-up ones.
    init(store: any ReservationStore = LocalReservationStore.shared, requests: (any ReservationRequestStore)? = nil,
         reminders: any ReservationReminderScheduling = ReservationReminderScheduler(),
         wishes: ReservationReminderWishes = ReservationReminderWishes(), flags: ReservationFlags = .launch,
         me: @escaping () -> String? = { SupabaseAPI.shared.userId }, myName: @escaping () -> String? = { nil },
         now: @escaping () -> Date = Date.init, calendar: Calendar = .current, mine: [Reservation] = []) {
        self.store = store
        self.requests = requests
        self.reminders = reminders
        self.wishes = wishes
        self.flags = flags
        self.me = me
        self.myName = myName
        self.clock = now
        self.calendar = calendar
        self.mine = mine
    }

    var now: Date { clock() }
    var myId: String? { me() }

    /// Reads them again. A store that can't be read leaves the list as it was.
    func refresh() async {
        guard flags.any, let me = me() else {
            if !mine.isEmpty { mine = [] }
            return
        }
        let read = turn
        guard let fresh = try? await store.reservations(for: me), read == turn else { return }
        if fresh != mine { mine = fresh }
    }

    /// The ones that wait under "Your plans" as rows of their own: yours, still booked, still ahead,
    /// and not on a plan. `livePlanIds` is the plans you have open, once they have been read (nil until
    /// then): a reservation whose plan is gone waits as a row again.
    func waiting(livePlanIds: Set<String>? = nil) -> [Reservation] {
        guard flags.importing, let me = me() else { return [] }
        let now = clock()
        return mine.filter { r in
            guard r.status.isBooked, ReservationStoreRules.isBooker(me, of: r), !r.isOver(now: now) else { return false }
            guard let planId = r.planId else { return true }
            return livePlanIds.map { !$0.contains(planId) } ?? false
        }
    }

    // MARK: Keeping one

    /// Keeps what was read, with the review page's answers. Nil when something is still missing, the
    /// flag is off, or nobody is signed in.
    func keep(_ parsed: ParsedReservation, edits: ReservationEdits) async -> Reservation? {
        guard flags.importing, let me = me(),
              let new = edits.reservation(from: parsed, id: UUID().uuidString.lowercased(), bookedBy: me,
                                          bookedByName: myName(), now: clock(), calendar: calendar),
              let kept = try? await store.save(new) else { return nil }
        await refresh()
        return kept
    }

    /// The reservation on a plan, as you may see it.
    func onPlan(_ planId: String) async -> Reservation? {
        guard flags.any, let me = me() else { return nil }
        return try? await store.reservation(onPlan: planId, viewer: me)
    }

    /// Ties each reservation to the plan it became (`ReservationPlan.planId`). The plan maker reports
    /// nothing when a plan is saved, so this runs whenever the list of plans you sent changes.
    func bind(toSentPlans plans: [SentPlan]) async {
        guard flags.importing, let me = me(), !plans.isEmpty else { return }
        let now = clock()
        var bound = false
        for r in mine where r.status.isBooked && ReservationStoreRules.isBooker(me, of: r) && !r.isOver(now: now) {
            if let planId = r.planId, plans.contains(where: { $0.id == planId }) { continue }
            guard let planId = ReservationPlan.planId(for: r, in: plans),
                  (try? await store.attach(r.id, toPlan: planId, by: me)) != nil else { continue }
            bound = true
        }
        if bound { await refresh() }
    }

    /// "Add to …": puts the reservation's stop on one of your open plans, at its time, and ties the two.
    /// False when the plan couldn't be read or saved. The reservation is kept either way.
    func add(_ reservation: Reservation, to plan: SentPlan, plans: WeekPlans) async -> Bool {
        guard flags.importing, let me = me() else { return false }
        do {
            guard let invite = try await plans.invite(planId: plan.id),
                  let draft = ReservationPlan.adding(reservation, to: invite, now: clock(), calendar: calendar) else { return false }
            _ = try await plans.save(draft, planId: plan.id)
            _ = try await store.attach(reservation.id, toPlan: plan.id, by: me)
            await refresh()
            return true
        } catch {
            return false
        }
    }

    // MARK: A change or a cancellation shared later

    /// What a shared or pasted mail does to what is kept.
    func step(for parsed: ParsedReservation) -> ReservationMerge.Step {
        guard flags.importing, let me = me() else { return .new }
        return ReservationMerge.step(for: parsed, in: mine, bookedBy: me, now: clock(), calendar: calendar)
    }

    /// Does it. True when there was nothing to do, or it was done.
    func apply(_ step: ReservationMerge.Step) async -> Bool {
        guard flags.importing, let me = me() else { return false }
        do {
            switch step {
            case .new, .already, .nothingToCancel:
                return true
            case .change(let target, let startsAt, let partySize):
                _ = try await store.change(target.id, startsAt: startsAt, partySize: partySize, by: me, at: clock())
            case .cancel(let target):
                _ = try await store.cancel(target.id, by: me, at: clock())
                // On a plan it stays, cancelled, for the plan's page to say so. Off one, it just goes.
                if target.planId == nil { try await store.remove(target.id, by: me) }
            }
            await refresh()
            await reconcileReminders()
            return true
        } catch {
            return false
        }
    }

    /// Takes a kept reservation off the phone.
    func remove(_ reservation: Reservation) async -> Bool {
        guard flags.importing, let me = me(), (try? await store.remove(reservation.id, by: me)) != nil else { return false }
        await dropReminder(for: reservation.id)
        await refresh()
        return true
    }

    // MARK: The morning after

    /// The saved nights, as far as a reservation needs to know them.
    static func nights(in db: AppDatabase) -> [ReservationMorning.Night] {
        db.evenings.values.map { night in
            ReservationMorning.Night(id: night.id, date: night.date, stopNames: night.stopIds.compactMap { db.items[$0]?.name })
        }
    }

    /// The reservations whose evening has been and is a saved night now.
    private func logged(in nights: [ReservationMorning.Night]) -> [(reservation: Reservation, nightId: String)] {
        guard let me = me() else { return [] }
        let today = WeekRhythm.dayString(clock(), calendar: calendar)
        return mine.compactMap { r in
            guard r.status.isBooked, ReservationStoreRules.isBooker(me, of: r),
                  WeekRhythm.dayString(r.startsAt, calendar: calendar) < today,
                  let nightId = ReservationMorning.loggedNight(for: r, in: nights, calendar: calendar) else { return nil }
            return (r, nightId)
        }
    }

    /// Marks each reservation that became a saved night as logged: it leaves "Your plans", and its
    /// confirmation number leaves the Keychain.
    func markLogged(from nights: [ReservationMorning.Night]) async {
        guard flags.importing else { return }
        let done = logged(in: nights)
        guard !done.isEmpty else { return }
        for (reservation, nightId) in done { try? await store.markLogged(reservation.id, nightId: nightId) }
        await refresh()
        await reconcileReminders()
    }

    /// The reservation you booked for the evening dated `nightDate`, now that it is over and isn't a
    /// saved night yet: with no plan and no draft, the log opens filled in from it (`AddFlowView.init`).
    /// The ones that are saved nights by now are marked logged on the way.
    static func lastNights(for nightDate: String, in db: AppDatabase, model given: Reservations? = nil) -> Reservation? {
        let model = given ?? .shared
        guard model.flags.importing else { return nil }
        let nights = Self.nights(in: db)
        let done = Set(model.logged(in: nights).map(\.reservation.id))
        if !done.isEmpty { Task { await model.markLogged(from: nights) } }
        return ReservationMorning.reservation(for: nightDate, in: model.mine.filter { !done.contains($0.id) },
                                              ownerId: model.me(), now: model.clock(), calendar: model.calendar)
    }

    // MARK: On a plan, for everyone on it (Part 4)

    /// Follows the store's `events()`: after each one your reservations are read again, reminders are
    /// reconciled and `changes` goes up. A plan's page calls it when it first shows a reservation. With
    /// every flag off nothing is listened to.
    func listen() {
        guard flags.any, listening.task == nil else { return }
        let events = store.events()
        listening.task = Task { [weak self] in
            for await _ in events {
                guard let self else { return }
                await self.refresh()
                await self.reconcileReminders()
                self.changes += 1
            }
        }
    }

    /// The reservation on a plan as you see it, with its card. Nil when the plan has none, when you
    /// aren't on the plan, and when reservations on plans are off.
    func sight(onPlan planId: String, calendar shown: Calendar? = nil) async -> ReservationSight? {
        guard flags.onPlans, let me = me(), let reservation = try? await store.reservation(onPlan: planId, viewer: me) else { return nil }
        let seen = await store.seenRevision(reservation.id, userId: me)
        var request: ReservationRequest?
        if reservation.provider == .lore, let requests { request = try? await requests.request(onPlan: planId) }
        return ReservationSight(reservation: reservation, request: request, seenRevision: seen, viewer: me, now: clock(),
                                calendar: shown ?? calendar)
    }

    /// You have opened it: "Moved to 8:30 PM" has been said, and is now just the time.
    func markSeen(_ reservation: Reservation) async {
        guard flags.onPlans, let me = me() else { return }
        await store.markSeen(reservation.id, revision: reservation.revision, userId: me)
    }

    /// What a change from the plan's page came to.
    struct ChangeOutcome {
        /// The reservation as it is kept now.
        var reservation: Reservation
        var effects: ReservationEffects
        /// The plan as it was saved, when its first stop followed the table.
        var savedPlan: PlanInvite?
        /// The plan's stop should have followed and couldn't be saved. The table itself is updated.
        var planNotMoved = false
    }

    /// The booker's new time, new party size, or both, for a table booked on one of the sites (they
    /// change the real booking there first: Lore can't). Everything that follows is
    /// `ReservationGroup.effects`: the revision goes up and everyone else's card says so once, the plan's
    /// first stop follows the table when the plan is yours, and a reminder moves with it. Nil when it
    /// couldn't be changed.
    /// - Parameter plan: the plan it is on, as the page that shows it has it.
    func change(_ reservation: Reservation, startsAt: Date?, partySize: Int?, plan: PlanInvite? = nil,
                plans: WeekPlans? = nil) async -> ChangeOutcome? {
        guard flags.onPlans, let me = me(),
              let kept = try? await store.change(reservation.id, startsAt: startsAt, partySize: partySize, by: me, at: clock())
        else { return nil }
        var outcome = ChangeOutcome(reservation: kept, effects: ReservationGroup.effects(of: kept, plan: plan, viewer: me, calendar: calendar))
        // Nothing new is no change: nothing follows.
        if kept != reservation, outcome.effects.planStopMovesTo != nil, let plan, let plans,
           let draft = ReservationGroup.planDraft(following: kept, plan: plan, now: clock(), calendar: calendar) {
            if let saved = try? await plans.save(draft, planId: plan.id) {
                outcome.savedPlan = saved
            } else {
                outcome.planNotMoved = true
            }
        }
        await refresh()
        await reconcileReminders(knowing: [kept])
        return outcome
    }

    /// The booker cancels. The reservation stays on its plan, marked cancelled, for everyone's page to
    /// say so, and the plan and its stop are left alone: the night can still happen. Its reminder goes,
    /// and so do the number and the manage link (the store's rules). Nil when it couldn't be cancelled.
    func cancel(_ reservation: Reservation) async -> Reservation? {
        guard flags.onPlans, let me = me(),
              let kept = try? await store.cancel(reservation.id, by: me, at: clock()) else { return nil }
        await refresh()
        await reconcileReminders(knowing: [kept])
        return kept
    }

    /// Takes a cancelled reservation off its plan and off the phone: only its booker can.
    func takeOff(_ reservation: Reservation) async -> Bool {
        guard flags.onPlans, let me = me(), (try? await store.remove(reservation.id, by: me)) != nil else { return false }
        await dropReminder(for: reservation.id)
        await refresh()
        return true
    }

    /// A table asked for through Lore: the change is a new ask to the bar (`askToChange` on its request),
    /// and the confirmed table stays as it is until the bar answers. False when there is no request to
    /// ask on, which is always until Part 5 gives the app a request store.
    func askToChange(_ reservation: Reservation, startsAt: Date?, partySize: Int?) async -> Bool {
        guard flags.onPlans, flags.requests, let me = me(), reservation.provider == .lore,
              ReservationStoreRules.isBooker(me, of: reservation), let requests, let planId = reservation.planId,
              let request = try? await requests.request(onPlan: planId),
              (try? await requests.send(.askToChange(time: startsAt, partySize: partySize), on: request.id, draft: nil,
                                        by: .guest, at: clock())) != nil else { return false }
        changes += 1
        return true
    }

    // MARK: The one reminder a person can ask for (Part 4, behind the reminders flag)

    /// Where this reservation's reminder stands, for the row that holds its switch. Nil when there is no
    /// row to show: reminders are off, nobody is signed in, or the table is cancelled or has been.
    func reminderStanding(for reservation: Reservation) async -> ReservationReminderRules.Standing? {
        guard flags.reminders, me() != nil, reservation.status.isBooked, !reservation.isOver(now: clock()) else { return nil }
        return ReservationReminderRules.standing(of: reservation, isWanted: wishes.contains(reservation.id),
                                                 pending: await reminders.pending(),
                                                 authorization: await reminders.authorization(), now: clock())
    }

    /// The switch "Remind me 2 hours before", turned on or off by the person, for themselves, on this
    /// phone. Turning it on when iOS hasn't asked yet brings iOS's own prompt. If notifications are off
    /// the answer says so, and nothing else happens. Returns where it stands afterwards.
    @discardableResult
    func setReminder(_ on: Bool, for reservation: Reservation) async -> ReservationReminderRules.Standing? {
        guard flags.reminders, me() != nil, reservation.status.isBooked, !reservation.isOver(now: clock()) else { return nil }
        guard on else {
            await dropReminder(for: reservation.id)
            return await reminderStanding(for: reservation)
        }
        guard ReservationReminderRules.fireDate(for: reservation, now: clock()) != nil else { return .tooClose }
        var allowed = await reminders.authorization()
        if allowed == .notAsked { allowed = await reminders.ask() }
        guard allowed == .allowed else {
            wishes.set(reservation.id, wanted: false)
            return .notAllowed
        }
        wishes.set(reservation.id, wanted: true)
        await reconcileReminders(knowing: [reservation])
        return await reminderStanding(for: reservation)
    }

    /// The wish for one reservation's reminder goes, and so does the reminder if it was set.
    private func dropReminder(for reservationId: String) async {
        guard flags.reminders, wishes.contains(reservationId) else { return }
        wishes.set(reservationId, wanted: false)
        await reminders.cancel(ids: [ReservationReminder.id(for: reservationId)])
    }

    /// Sets what should be set and takes away what should go (`ReservationReminderRules.reconcile`): a
    /// change moves a reminder, a cancellation removes it, and under one push a day a day that has
    /// another Lore notification gets none. Runs after every change, and whenever the store says
    /// something changed. While nothing has been asked for it asks the phone nothing: whatever drops a
    /// wish takes its reminder with it (`dropReminder`).
    /// - Parameter known: reservations as they stand now, in case the store's list is a step behind.
    func reconcileReminders(knowing known: [Reservation] = []) async {
        guard flags.reminders, let me = me(), !wishes.all.isEmpty else { return }
        let read = turn
        let pending = await reminders.pending()
        // A store that can't be read says nothing about what is gone: leave what is set alone.
        guard var all = try? await store.reservations(for: me), read == turn else { return }
        for reservation in known {
            all.removeAll { $0.id == reservation.id }
            all.append(reservation)
        }
        let now = clock()
        // A wish for a table that is gone, cancelled or over is no longer a wish.
        wishes.keep(only: Set(all.filter { $0.status.isBooked && !$0.isOver(now: now) }.map(\.id)))
        let plan = ReservationReminderRules.reconcile(reservations: all, wanted: wishes.all, pending: pending,
                                                      others: await reminders.otherLorePushes(), now: now, calendar: calendar)
        if !plan.cancel.isEmpty { await reminders.cancel(ids: plan.cancel) }
        guard !plan.schedule.isEmpty, await reminders.authorization() == .allowed else { return }
        for reminder in plan.schedule { try? await reminders.schedule(reminder) }
    }

    // MARK: Log out

    /// Signed out: nothing here is the next account's. The list empties at once, a shared reservation
    /// that was still waiting to be shown is forgotten, the store's files and Keychain entries go, and
    /// so does every reminder that was asked for.
    @discardableResult
    func clear() -> Task<Void, Never> {
        turn += 1
        mine = []
        ReservationImportRouter.shared.request = nil
        // The phone is only asked about reminders when one was ever asked for here.
        let asked = flags.reminders && !wishes.all.isEmpty
        wishes.clear()
        let store = self.store, reminders = self.reminders
        return Task {
            await (store as? ReservationStoreClearing)?.clear(userId: nil)
            guard asked else { return }
            let set = await reminders.pending().map(\.id)
            if !set.isEmpty { await reminders.cancel(ids: set) }
        }
    }
}

// MARK: - A reservation as one person sees it on a plan

/// The reservation on a plan as the person looking may see it, and the card the page draws for it.
struct ReservationSight: Equatable {
    var reservation: Reservation
    /// The Lore request behind it, when it was asked for through Lore.
    var request: ReservationRequest?
    /// The revision this person has seen.
    var seenRevision: Int
    /// The person looking booked it.
    var isBooker: Bool
    var card: ReservationCard

    init(reservation: Reservation, request: ReservationRequest? = nil, seenRevision: Int, viewer: String, now: Date,
         calendar: Calendar) {
        self.reservation = reservation
        self.request = request
        self.seenRevision = seenRevision
        self.isBooker = ReservationStoreRules.isBooker(viewer, of: reservation)
        self.card = ReservationGroup.card(reservation, request: request, viewer: viewer, seenRevision: seenRevision, now: now,
                                          calendar: calendar)
    }
}

// MARK: - A shared reservation, waiting to be shown

/// What the import sheet opens on.
struct ReservationImportRequest: Identifiable {
    enum Start {
        /// "Add a reservation": the paste page, empty.
        case paste
        /// From the share sheet (`lore://reservation?…`).
        case shared(SharedReservation)
        /// A kept reservation's row.
        case kept(Reservation)
    }

    let id = UUID()
    let start: Start
}

/// Holds a `lore://reservation` link until RootView can show its review page (signed in, nothing else
/// on screen), as `MapsSaveRouter` holds a shared place. A second one replaces the first.
@MainActor
final class ReservationImportRouter: ObservableObject {
    static let shared = ReservationImportRouter()
    @Published var request: ReservationImportRequest?

    func open(_ shared: SharedReservation) { request = ReservationImportRequest(start: .shared(shared)) }

    /// The request, handed over once.
    func take() -> ReservationImportRequest? {
        defer { request = nil }
        return request
    }
}

// MARK: - The morning after

extension FlowState {
    /// Your reservation as last night's log: its venue as the one stop, at the table's time, there to
    /// change. It mirrors `fill(from: SentPlan)`: Lore filled the stop in, so it goes with the night's
    /// date like anything else it fills in (`LogDateChange`). The night gets no name from it, and
    /// nobody is on it.
    mutating func fill(from reservation: Reservation, calendar: Calendar = .current) {
        let at = calendar.dateComponents([.hour, .minute], from: reservation.startsAt)
        var stop = StopDraft(tmpId: IDGen.next(), name: reservation.venue.name, category: reservation.venue.category,
                             area: reservation.venue.area, pending: false,
                             timeMinutes: (at.hour ?? 20) * 60 + (at.minute ?? 0),
                             latitude: reservation.venue.latitude, longitude: reservation.venue.longitude)
        stop.fill = LogStopFill(night: date)
        stops = [stop]
    }
}
