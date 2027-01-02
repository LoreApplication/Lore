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
// store's `events()` so a change by the booker reaches everyone else's page.
//
// Part 5 (Lore-native requests): `Reservations` gains asking a partner bar for a table (`ask`), the
// asker's answers (`answer`), what a plan's page and a bar's page show of a request (`planAsk`,
// `venueAsk`), and it follows the request store's `changes()`, so the bar's answer reaches the asker and
// everyone on the plan as it is given. A confirmed request's table is kept as a reservation (`settle`).
// The bar's side is made up in this phase: the shared model's request store has no bars in it.
//
// Part 6 (end to end): a new time read from a shared "updated" mail moves the first stop of the table's
// plan too (`apply(_:plans:)`), as a change made on the plan's own page always did.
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
    /// The app's own. Requests need a bar's side, and in this phase that side is made up: with the
    /// requests flag on, the shared model's request store is an empty one, with no partner bars in it,
    /// so no real venue's page ever offers a table. The store with bars in it comes with the schema.
    static let shared = Reservations(requests: ReservationFlags.launch.requests ? InMemoryReservationRequestStore() : nil)

    /// Yours, and (once there is a server) the ones on plans you are on. Soonest first.
    @Published private(set) var mine: [Reservation] = []

    /// What you have asked of partner bars, soonest first (Part 5).
    @Published private(set) var asks: [ReservationRequest] = []

    /// Goes up each time the store says something changed (`listen()`): a page that shows a reservation
    /// reads it again, which is how a booker's change reaches everyone else on the plan.
    @Published private(set) var changes = 0

    let flags: ReservationFlags
    let calendar: Calendar
    private let store: any ReservationStore
    /// Where requests to partner bars live. With none, a Lore table is just a table, nothing can be
    /// asked of a bar, and asking to change one is a quiet no.
    private let requests: (any ReservationRequestStore)?
    /// Where a bar's set times come from (a crawl's stops). With none, a bar has only its hours.
    private let slotSource: (any ReservableSlotSource)?
    private let reminders: any ReservationReminderScheduling
    private let wishes: ReservationReminderWishes
    private let me: () -> String?
    private let myName: () -> String?
    private let clock: () -> Date
    /// Goes up at log out, so a read that was under way can't bring the last account's back.
    private var turn = 0
    private let listening = Listening()

    /// The tasks that follow the two stores. They end with the model.
    private final class Listening {
        var task: Task<Void, Never>?
        var requests: Task<Void, Never>?
        deinit {
            task?.cancel()
            requests?.cancel()
        }
    }

    /// - Parameters:
    ///   - requests: the store requests to partner bars are in. Tests and screenshots pass one with
    ///     made-up bars in it.
    ///   - slots: a bar's set times. Tests and screenshots pass `SeedSlotSource`.
    ///   - reminders: the phone's notifications. Tests pass `FakeReservationReminderScheduler`.
    ///   - wishes: which reservations this person asked to be reminded of. Tests pass their own defaults.
    ///   - mine: what is shown before the first read. Screenshots and tests pass made-up ones.
    init(store: any ReservationStore = LocalReservationStore.shared, requests: (any ReservationRequestStore)? = nil,
         slots: (any ReservableSlotSource)? = nil,
         reminders: any ReservationReminderScheduling = ReservationReminderScheduler(),
         wishes: ReservationReminderWishes = ReservationReminderWishes(), flags: ReservationFlags = .launch,
         me: @escaping () -> String? = { SupabaseAPI.shared.userId }, myName: @escaping () -> String? = { nil },
         now: @escaping () -> Date = Date.init, calendar: Calendar = .current, mine: [Reservation] = []) {
        self.store = store
        self.requests = requests
        self.slotSource = slots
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
    /// - Parameter plans: your plans, so that a table's own plan can follow a new time (`movePlan`).
    func apply(_ step: ReservationMerge.Step, plans: WeekPlans? = nil) async -> Bool {
        guard flags.importing, let me = me() else { return false }
        do {
            switch step {
            case .new, .already, .nothingToCancel:
                return true
            case .change(let target, let startsAt, let partySize):
                let kept = try await store.change(target.id, startsAt: startsAt, partySize: partySize, by: me, at: clock())
                await movePlan(following: kept, plans: plans, me: me)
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

    /// A new time that came in a shared mail moves the table's plan as one set on the plan's own page
    /// does (`change`): the plan's first stop follows the table, when the plan is yours and that stop is
    /// the table's venue. A plan that can't be read or saved is left as it was. The table is updated
    /// either way, and the plan's page shows the table's own time.
    private func movePlan(following kept: Reservation, plans: WeekPlans?, me: String) async {
        guard flags.onPlans, let plans, let planId = kept.planId,
              let plan = try? await plans.invite(planId: planId),
              ReservationGroup.effects(of: kept, plan: plan, viewer: me, calendar: calendar).planStopMovesTo != nil,
              let draft = ReservationGroup.planDraft(following: kept, plan: plan, now: clock(), calendar: calendar) else { return }
        _ = try? await plans.save(draft, planId: planId)
    }

    /// Takes a kept reservation off the phone. A table asked for through Lore is the bar's to know
    /// about: the bar is told first, and if it can't be told the table stays where it is.
    func remove(_ reservation: Reservation) async -> Bool {
        guard flags.importing, let me = me(), await tellVenue(isOff: reservation, me: me),
              (try? await store.remove(reservation.id, by: me)) != nil else { return false }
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
        guard flags.any else { return }
        if listening.task == nil {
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
        // Part 5: the bar's answer, as it is given. The asker's phone keeps the table in step, and every
        // page that shows the request reads it again.
        if flags.requests, let requests, listening.requests == nil {
            let steps = requests.changes()
            listening.requests = Task { [weak self] in
                for await request in steps {
                    guard let self else { return }
                    await self.settle(request)
                    await self.refreshAsks()
                    self.changes += 1
                }
            }
        }
    }

    /// The reservation on a plan as you see it, with its card. Nil when the plan has none, when you
    /// aren't on the plan, and when reservations on plans are off.
    func sight(onPlan planId: String, calendar shown: Calendar? = nil) async -> ReservationSight? {
        guard flags.onPlans, let me = me(), let reservation = try? await store.reservation(onPlan: planId, viewer: me) else { return nil }
        let seen = await store.seenRevision(reservation.id, userId: me)
        var request: ReservationRequest?
        if reservation.provider == .lore, flags.requests, let requests, let found = try? await requests.request(onPlan: planId) {
            request = await lapsed(found)
        }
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
    ///
    /// A table asked for through Lore: the bar is told first ("Juniper Room is told"). If it can't be
    /// told, nothing is cancelled.
    func cancel(_ reservation: Reservation) async -> Reservation? {
        guard flags.onPlans, let me = me(), await tellVenue(isOff: reservation, me: me) else { return nil }
        var done = try? await store.cancel(reservation.id, by: me, at: clock())
        if done == nil, reservation.provider == .lore {
            // The bar was told, and `settle` (following the request) got to the table first.
            done = (try? await store.reservations(for: me))?.first { $0.id == reservation.id && $0.status.isCancelled }
        }
        guard let kept = done else { return nil }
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
    /// ask on, or the bar can't be asked for that (outside its hours, more than it takes).
    func askToChange(_ reservation: Reservation, startsAt: Date?, partySize: Int?) async -> Bool {
        guard flags.onPlans, flags.requests, let me = me(), reservation.provider == .lore,
              ReservationStoreRules.isBooker(me, of: reservation), let requests,
              let request = await request(behind: reservation, me: me),
              (try? await requests.send(.askToChange(time: startsAt, partySize: partySize), on: request.id, draft: nil,
                                        by: .guest, at: clock())) != nil else { return false }
        changes += 1
        return true
    }

    // MARK: Asking a partner bar for a table (Part 5, behind the requests flag)

    /// What a request page hands over.
    struct Ask: Equatable {
        var partner: ReservablePartner
        var startsAt: Date
        var partySize: Int
        /// All the bar learns about who (decision D2).
        var firstName: String
        var note: String? = nil
        /// A set time, when the ask is for one.
        var slot: ReservableSlot? = nil
        /// The plan the table is for, when it was asked from a plan's page.
        var planId: String? = nil
    }

    /// Your own first name, when it is known: what the request page starts from.
    var myFirstName: String? {
        guard let name = myName()?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return inviteFirstName(name)
    }

    /// The bar with this venue id, when it takes requests. Nil for every venue while the flag is off.
    func partner(venueId: String) async -> ReservablePartner? {
        guard flags.requests, me() != nil, let requests else { return nil }
        return await requests.partners().first { $0.id == venueId && $0.takesRequests }
    }

    /// A bar's set times that evening (a crawl's stop there), soonest first.
    func slots(at partner: ReservablePartner, on day: Date) async -> [ReservableSlot] {
        guard flags.requests, let slotSource else { return [] }
        return await slotSource.slots(partnerId: partner.id, on: day)
    }

    /// Reads what you have asked again: what has lapsed is lapsed, and each table is kept in step.
    func refreshAsks() async {
        guard flags.requests, let me = me(), let requests else {
            if !asks.isEmpty { asks = [] }
            return
        }
        let read = turn
        guard let found = try? await requests.requests(for: me), read == turn else { return }
        var fresh: [ReservationRequest] = []
        for request in found { fresh.append(await lapsed(request)) }
        guard read == turn else { return }
        if fresh != asks { asks = fresh }
    }

    /// Sends the ask. The bar gets a first name, the time, how many and the note, and nothing else
    /// (`PartnerDeskRow`). A problem says why it couldn't go out as it was.
    func ask(_ ask: Ask) async -> Result<ReservationRequest, ReservationRequestProblem> {
        guard flags.requests, let me = me(), let requests else { return .failure(.notFound) }
        let draft = ReservationRequestRules.draft(id: UUID().uuidString.lowercased(), partner: ask.partner, slot: ask.slot,
                                                  planId: ask.planId, requestedBy: me, firstName: ask.firstName,
                                                  partySize: ask.partySize, requestedFor: ask.startsAt, note: ask.note)
        do {
            let sent = try await requests.send(.request, on: nil, draft: draft, by: .guest, at: clock())
            await refreshAsks()
            changes += 1
            return .success(sent)
        } catch {
            return .failure(error as? ReservationRequestProblem ?? .notFound)
        }
    }

    /// The asker's own step on a request: "That works", "No thanks", taking it back, or asking for
    /// something else. Only the person who asked can take one.
    func answer(_ action: ReservationRequestAction, on request: ReservationRequest) async -> Result<ReservationRequest, ReservationRequestProblem> {
        guard flags.requests, let me = me(), let requests else { return .failure(.notFound) }
        guard ReservationRequestRules.side(of: action) == .guest, ReservationStoreRules.same(request.requestedBy, me) else {
            return .failure(.notYourStep)
        }
        do {
            let kept = try await requests.send(action, on: request.id, draft: nil, by: .guest, at: clock())
            await settle(kept)
            await refreshAsks()
            changes += 1
            return .success(kept)
        } catch {
            return .failure(error as? ReservationRequestProblem ?? .notFound)
        }
    }

    /// What a plan's page shows where its table would be, when there is no table yet: where a request
    /// stands, for everyone on the plan, or (for the plan's owner, when a stop is a partner bar) the
    /// way to ask. Nil when there is neither, and always while the flag is off.
    func planAsk(on plan: PlanInvite, calendar shown: Calendar? = nil) async -> ReservationPlanAsk? {
        guard flags.requests, let me = me(), let requests else { return nil }
        let bars = await requests.partners()
        if let found = try? await requests.request(onPlan: plan.id) {
            let request = await lapsed(found)
            await settle(request)
            if let partner = bars.first(where: { $0.id == request.partnerId }) {
                let sight = ReservationRequestSight(request: request, partner: partner, viewer: me, calendar: shown ?? calendar)
                if sight.card != nil { return .standing(sight) }
            }
        }
        guard plan.isMine, !plan.isOver(now: clock()), let at = ReservationRequestRules.partner(for: plan.stops, in: bars) else { return nil }
        return .open(partner: at.partner,
                     startsAt: at.stop.at ?? plan.startsAt
                        ?? ReservationRequestRules.suggested(now: clock(), at: at.partner, calendar: shown ?? calendar))
    }

    /// What a bar's page shows of your own asks there: the one still out, else the last one with
    /// something to say about an evening still ahead. Nil when there is none.
    func venueAsk(venueId: String, calendar shown: Calendar? = nil) async -> ReservationRequestSight? {
        guard flags.requests, let me = me(), let requests else { return nil }
        await refreshAsks()
        guard let request = ReservationRequestRules.latest(of: asks, at: venueId, now: clock()),
              let partner = await requests.partners().first(where: { $0.id == venueId }) else { return nil }
        return ReservationRequestSight(request: request, partner: partner, viewer: me, calendar: shown ?? calendar)
    }

    /// A request as it stands now, for a page that is showing it.
    func sight(of request: ReservationRequest, partner: ReservablePartner, calendar shown: Calendar? = nil) async -> ReservationRequestSight? {
        guard flags.requests, let me = me(), let requests else { return nil }
        let mine = (try? await requests.requests(for: me)) ?? []
        var current = mine.first { $0.id == request.id }
        if current == nil, let planId = request.planId, let onPlan = try? await requests.request(onPlan: planId), onPlan.id == request.id {
            current = onPlan
        }
        guard let current else { return nil }
        return ReservationRequestSight(request: await lapsed(current), partner: partner, viewer: me, calendar: shown ?? calendar)
    }

    /// The clock's step, taken by whoever reads a request whose time to answer has run out. On a server
    /// this is the database's job; here the stores are on the phone, and so is the clock.
    private func lapsed(_ request: ReservationRequest) async -> ReservationRequest {
        guard let requests, ReservationRequestRules.isDue(request, at: clock()),
              let kept = try? await requests.send(.expire, on: request.id, draft: nil, by: .clock, at: clock()) else { return request }
        return kept
    }

    /// Keeps the table a request holds in step with the request, on the asker's phone: a confirmation
    /// makes the reservation (provider `.lore`, on the request's plan), a confirmed change moves it, and
    /// a request that ends takes its table with it, cancelled. The draft schema does this on the server
    /// when a bar confirms. Nothing happens for a request that isn't yours, or holds no table and never did.
    func settle(_ request: ReservationRequest) async {
        guard flags.requests, let me = me(), let requests, ReservationStoreRules.same(request.requestedBy, me) else { return }
        let existing = await table(of: request, me: me)
        if let table = ReservationRequestRules.standingTable(request) {
            if let existing {
                guard existing.status.isBooked, existing.startsAt != table.startsAt || existing.partySize != table.partySize,
                      (try? await store.change(existing.id, startsAt: table.startsAt, partySize: table.partySize, by: me, at: clock())) != nil
                else { return }
            } else {
                guard let partner = await requests.partners().first(where: { $0.id == request.partnerId }),
                      let new = ReservationRequestRules.reservation(from: request, partner: partner,
                                                                    bookerName: myName() ?? request.firstName),
                      (try? await store.save(new)) != nil else { return }
            }
        } else {
            guard request.status.isClosed, let existing, existing.status.isBooked,
                  (try? await store.cancel(existing.id, by: me, at: clock())) != nil else { return }
        }
        await refresh()
        await reconcileReminders()
    }

    /// The reservation a request's table is kept as: by its own id, else the Lore table you booked on
    /// the request's plan.
    private func table(of request: ReservationRequest, me: String) async -> Reservation? {
        let id = ReservationRequestRules.reservationId(for: request)
        if let kept = (try? await store.reservations(for: me))?.first(where: { $0.id == id }) { return kept }
        guard let planId = request.planId, let onPlan = try? await store.reservation(onPlan: planId, viewer: me),
              onPlan.provider == .lore, onPlan.status.isBooked, ReservationStoreRules.isBooker(me, of: onPlan) else { return nil }
        return onPlan
    }

    /// The request a Lore table came from, when it is yours.
    private func request(behind reservation: Reservation, me: String) async -> ReservationRequest? {
        guard reservation.provider == .lore, let requests else { return nil }
        let mine = (try? await requests.requests(for: me)) ?? []
        if let own = mine.first(where: { ReservationRequestRules.reservationId(for: $0) == reservation.id }) { return own }
        guard let planId = reservation.planId, let onPlan = try? await requests.request(onPlan: planId),
              ReservationStoreRules.same(onPlan.requestedBy, me) else { return nil }
        return onPlan
    }

    /// Before a Lore table is cancelled or taken off: the bar is told, by withdrawing the request behind
    /// it. True when there was nobody to tell (not a Lore table, no request store, a request that has
    /// ended already) and when the bar was told. False only when it should have been told and wasn't.
    private func tellVenue(isOff reservation: Reservation, me: String) async -> Bool {
        guard reservation.provider == .lore, reservation.status.isBooked, flags.requests, let requests,
              var request = await request(behind: reservation, me: me), !request.status.isClosed else { return true }
        // With another time on offer the step is to turn it down. That ends a plain ask, and leaves a
        // confirmed table standing, which is then withdrawn.
        if request.status == .alternateOffered {
            guard let next = try? await requests.send(.turnDownOffer, on: request.id, draft: nil, by: .guest, at: clock()) else { return false }
            request = next
        }
        if request.status.isClosed { return true }
        return (try? await requests.send(.withdraw, on: request.id, draft: nil, by: .guest, at: clock())) != nil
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
        asks = []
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

// MARK: - A request as one person sees it (Part 5)

/// A request to a partner bar as the person looking may see it. Everyone on its plan reads where it
/// stands. Only the person who asked gets the buttons, the bar's deadline and their own note back.
struct ReservationRequestSight: Equatable, Identifiable {
    var request: ReservationRequest
    var partner: ReservablePartner
    /// The person looking is the one who asked.
    var isAsker: Bool
    /// Where it stands, in words: `requestStanding` for the asker, `requestLine` for everyone else.
    var line: String?
    /// The card a plan's page draws while there is no table yet. Nil when there is nothing to say to
    /// this person.
    var card: ReservationCard?

    var id: String { request.id }

    init(request: ReservationRequest, partner: ReservablePartner, viewer: String, calendar: Calendar) {
        self.request = request
        self.partner = partner
        self.isAsker = ReservationStoreRules.same(viewer, request.requestedBy)
        self.line = isAsker ? ReservationCopy.requestStanding(request, venue: partner.name, calendar: calendar)
            : ReservationCopy.requestLine(request, venue: partner.name, calendar: calendar)
        self.card = ReservationRequestRules.card(for: request, venue: partner.name, viewer: viewer, calendar: calendar)
    }
}

/// What a plan's page shows where its table would be, before there is one.
enum ReservationPlanAsk: Equatable {
    /// A request is out, or has been answered: where it stands.
    case standing(ReservationRequestSight)
    /// The plan stops at a partner bar and nothing has been asked: "Request a table", for its owner.
    case open(partner: ReservablePartner, startsAt: Date)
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
