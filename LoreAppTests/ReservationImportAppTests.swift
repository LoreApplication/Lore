import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Reservations, Part 3 (docs/universe/reservations.md, section 11), in the app: what is kept on the
/// phone and where, the model the rows and the review page stand on, a shared reservation waiting to be
/// shown, and the morning after. Offline: made-up reservations (`ReservationSeed`), a temporary folder,
/// an in-memory Keychain and plans that never ask a server anything.
@MainActor
final class ReservationImportAppTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    private var folder: URL!
    private var keychain: FakeKeychain!
    private struct Offline: Error {}

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReservationImportAppTests-" + UUID().uuidString, isDirectory: true)
        keychain = FakeKeychain()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        ReservationImportRouter.shared.request = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func localStore() -> LocalReservationStore {
        LocalReservationStore(directory: folder, secrets: keychain, now: { ReservationSeed.now })
    }

    private func model(_ store: any ReservationStore, flags: ReservationFlags = .allOn, me: String? = ReservationSeed.you,
                       now: Date = ReservationSeed.now) -> Reservations {
        Reservations(store: store, flags: flags, me: { me }, myName: { ReservationSeed.yourName }, now: { now }, calendar: calendar)
    }

    /// Yours, at Carbone on Thursday January 14 at 8:00 PM for 4, with a number only you may see.
    private func table(id: String = "table-1", by owner: String? = nil, at start: Date = ReservationSeed.at(14, 20)) -> Reservation {
        Reservation(id: id, provider: .resy, venue: ReservationSeed.carbone, startsAt: start, partySize: 4,
                    confirmation: ReservationConfirmation(number: "RESY-7H2K9Q",
                                                          manageURL: URL(string: "https://resy.com/account/reservations-and-notify?ref=7H2K9Q"),
                                                          nameOnBooking: "Sam Rivera", experience: "Dining Room"),
                    notes: "A quiet table if there is one.", bookedBy: owner ?? you, updatedAt: ReservationSeed.at(2, 15))
    }

    private func sentPlan(_ id: String, for reservation: Reservation) -> SentPlan {
        let draft = ReservationPlan.draft(for: reservation)
        return SentPlan(id: id, ownerId: reservation.bookedBy, title: draft.title(calendar: calendar), startsAt: draft.startsAt,
                        expiresAt: draft.startsAt.addingTimeInterval(86_400), stops: draft.stops.map(\.place.name), joiners: [],
                        places: draft.stops.map(\.place))
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func height<V: View>(_ view: V) -> CGFloat {
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 393, height: 852)).height
    }

    private func offlinePlans(sent: [SentPlan] = [], live: Bool = true,
                              save: @escaping (PlanDraft, String?) async throws -> PlanInvite = { _, _ in throw Offline() },
                              invite: @escaping (String?, String?) async throws -> PlanInvite? = { _, _ in nil }) -> WeekPlans {
        WeekPlans(source: WeekPlansSource(sent: { sent }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in },
                                          isLive: { live }, save: save, invite: invite))
    }

    // MARK: Flags off

    func testEveryReservationFlagIsStillOff() {
        XCTAssertFalse(LaunchFlags.reservationImport)
        XCTAssertEqual(ReservationFlags.launch, .allOff)
    }

    /// With the flags off the model asks its store nothing, keeps nothing and answers a quiet no.
    func testWithTheFlagsOffTheModelReadsAndKeepsNothing() async {
        let store = CountingStore(ReservationSeed.store())
        let off = Reservations(store: store, flags: .allOff, me: { ReservationSeed.you }, now: { ReservationSeed.now },
                               calendar: calendar, mine: [ReservationSeed.openTable()])
        await off.refresh()
        XCTAssertEqual(off.mine, [], "what was there goes, and nothing is read")
        let kept = await off.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        XCTAssertNil(kept)
        XCTAssertEqual(off.waiting(), [])
        XCTAssertEqual(off.step(for: ReservationSeed.parsedResy), .new)
        let applied = await off.apply(.cancel(ReservationSeed.resy()))
        XCTAssertFalse(applied)
        let removed = await off.remove(ReservationSeed.openTable())
        XCTAssertFalse(removed)
        let onPlan = await off.onPlan(ReservationSeed.planCarbone)
        XCTAssertNil(onPlan)
        await off.bind(toSentPlans: [sentPlan("plan-1", for: ReservationSeed.openTable())])
        await off.markLogged(from: [ReservationMorning.Night(id: "n1", date: "2027-01-01", stopNames: ["Carbone"])])
        let added = await off.add(ReservationSeed.openTable(), to: sentPlan("plan-1", for: ReservationSeed.openTable()),
                                  plans: offlinePlans())
        XCTAssertFalse(added)
        XCTAssertNil(Reservations.lastNights(for: "2027-01-10", in: AppDatabase(), model: off))
        let calls = await store.calls
        XCTAssertEqual(calls, 0, "the store was never asked anything")

        // The launch flags are that "off".
        let launch = Reservations(store: store, me: { ReservationSeed.you }, now: { ReservationSeed.now }, calendar: calendar)
        await launch.refresh()
        let launchKept = await launch.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        XCTAssertNil(launchKept)
        let after = await store.calls
        XCTAssertEqual(after, 0)
    }

    func testWithTheFlagsOffTheRowsDrawNothing() {
        let seeded = ReservationImportShots.model()
        XCTAssertLessThanOrEqual(height(ReservationRows(flags: .allOff, model: seeded, plans: offlinePlans())), 1)
        XCTAssertLessThanOrEqual(height(ReservationRows()), 1, "as it is in every build")
        XCTAssertGreaterThan(height(ReservationRows(flags: .allOn, model: seeded, plans: offlinePlans())), 60)
    }

    /// With the flag off the modifier hands its content back and watches nothing: a reservation link
    /// that somehow arrived is never taken up. (With it on, it is shown once the screen is free.)
    func testWithTheFlagsOffTheSheetModifierTakesNothingUp() async throws {
        ReservationImportRouter.shared.open(.parsed(ReservationSeed.parsedResy))
        let plain = height(Color.clear.frame(width: 80, height: 40))
        XCTAssertEqual(height(Color.clear.frame(width: 80, height: 40).reservationImportSheet(isBusy: { false })), plain)
        XCTAssertEqual(height(Color.clear.frame(width: 80, height: 40).reservationImportSheet(isBusy: { false }, flags: .allOff)), plain)

        let host = UIHostingController(rootView: Color.clear.reservationImportSheet(isBusy: { false }, flags: .allOff))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertNotNil(ReservationImportRouter.shared.request, "nothing took it")
        XCTAssertNil(host.presentedViewController)
    }

    // MARK: The model

    func testKeepingAReservationShowsItAndBindsItToThePlanItBecame() async throws {
        let store = InMemoryReservationStore(now: { ReservationSeed.now })
        let mine = model(store)
        let saved = await mine.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        let kept = try XCTUnwrap(saved)
        XCTAssertEqual(kept.venue.name, "Carbone")
        XCTAssertEqual(kept.startsAt, ReservationSeed.at(14, 20))
        XCTAssertEqual(kept.partySize, 4)
        XCTAssertEqual(kept.bookedBy, you)
        XCTAssertEqual(kept.bookedByName, ReservationSeed.yourName)
        XCTAssertEqual(kept.confirmation.number, "RESY-7H2K9Q")
        XCTAssertNil(kept.planId)
        XCTAssertEqual(mine.mine, [kept])
        XCTAssertEqual(mine.waiting(), [kept], "it waits under Your plans as a row of its own")

        // A plan that only looks like it binds nothing.
        let other = table(id: "other", at: ReservationSeed.at(14, 21))
        await mine.bind(toSentPlans: [sentPlan("half-past", for: other)])
        XCTAssertNil(mine.mine.first?.planId)

        // "Plan this night" was saved: the plans list changed, and the plan is recognised.
        await mine.bind(toSentPlans: [sentPlan("half-past", for: other), sentPlan("plan-1", for: kept)])
        XCTAssertEqual(mine.mine.first?.planId, "plan-1")
        XCTAssertEqual(mine.waiting(livePlanIds: ["plan-1"]), [], "on a plan it is the plan's row, not its own")
        XCTAssertEqual(mine.waiting(), [], "until the plans have been read it stays put")
        XCTAssertEqual(mine.waiting(livePlanIds: []).map(\.id), [kept.id], "its plan is gone: it waits again")
        let onPlan = await mine.onPlan("plan-1")
        XCTAssertEqual(onPlan?.id, kept.id)

        // Bound already: another look changes nothing.
        let before = mine.mine
        await mine.bind(toSentPlans: [sentPlan("plan-1", for: kept)])
        XCTAssertEqual(mine.mine, before)
    }

    func testNothingIsKeptWhileSomethingIsMissingOrNobodyIsSignedIn() async throws {
        let store = InMemoryReservationStore(now: { ReservationSeed.now })
        let mine = model(store)
        let bare = await mine.keep(ReservationSeed.parsedBareLink, edits: ReservationEdits(ReservationSeed.parsedBareLink))
        XCTAssertNil(bare)
        var past = ReservationEdits(ReservationSeed.parsedResy)
        past.day = DateComponents(year: 2027, month: 1, day: 5)
        let old = await mine.keep(ReservationSeed.parsedResy, edits: past)
        XCTAssertNil(old)
        let nobody = model(store, me: nil)
        let unsigned = await nobody.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        XCTAssertNil(unsigned)
        XCTAssertEqual(nobody.waiting(), [])
        let all = try await store.reservations(for: you)
        XCTAssertEqual(all, [])

        // The answers, once given, are what is kept.
        var answered = ReservationEdits(ReservationSeed.parsedBareLink)
        answered.setDay(ReservationSeed.at(16, 12), calendar: calendar)
        answered.setTime(ReservationSeed.at(16, 19, 45), calendar: calendar)
        answered.partySize = 2
        let kept = await mine.keep(ReservationSeed.parsedBareLink, edits: answered)
        XCTAssertEqual(kept?.venue.name, "Bar Pisellino")
        XCTAssertEqual(kept?.startsAt, ReservationSeed.at(16, 19, 45))
        XCTAssertEqual(mine.mine.count, 1)
    }

    func testAnOverTableNoLongerWaits() async throws {
        let store = InMemoryReservationStore(reservations: [table()], now: { ReservationSeed.now })
        let evening = model(store, now: ReservationSeed.at(14, 23))
        await evening.refresh()
        XCTAssertEqual(evening.waiting().count, 1)
        let morning = model(store, now: ReservationSeed.at(15, 9))
        await morning.refresh()
        XCTAssertEqual(morning.mine.count, 1)
        XCTAssertEqual(morning.waiting(), [])
    }

    // MARK: Add to a plan of yours

    func testAddingToAPlanSavesThePlanWithTheTableAndBindsIt() async throws {
        let store = InMemoryReservationStore(reservations: [table()], now: { ReservationSeed.now })
        let mine = model(store)
        await mine.refresh()
        let kept = try XCTUnwrap(mine.mine.first)
        let downtown = SentPlan(id: "plan-downtown", ownerId: you, title: "Thursday, downtown", startsAt: ReservationSeed.at(14, 21, 30),
                                expiresAt: ReservationSeed.at(15, 21, 30), stops: ["Dante"], joiners: [],
                                places: [InviteStop(name: "Dante", at: ReservationSeed.at(14, 21, 30), category: .drinks)])
        let invite = PlanInvite(id: downtown.id, title: downtown.title, startsAt: downtown.startsAt, stops: downtown.places,
                                look: .ember, isMine: true)
        let saved = Saved()
        let plans = offlinePlans(sent: [downtown], save: { draft, planId in
            saved.draft = draft
            saved.planId = planId
            return invite
        }, invite: { token, planId in
            saved.asked = planId
            return invite
        })

        let added = await mine.add(kept, to: downtown, plans: plans)
        XCTAssertTrue(added)
        XCTAssertEqual(saved.asked, "plan-downtown", "the plan is read first, so its look and its stops are kept")
        XCTAssertEqual(saved.planId, "plan-downtown", "the plan is changed, not made again")
        XCTAssertEqual(saved.draft?.stops.map(\.place.name), ["Carbone", "Dante"])
        XCTAssertEqual(saved.draft?.stops.map(\.at), [ReservationSeed.at(14, 20), ReservationSeed.at(14, 21, 30)])
        XCTAssertEqual(saved.draft?.name, "Thursday, downtown")
        XCTAssertEqual(saved.draft?.look, .ember)
        XCTAssertEqual(mine.mine.first?.planId, "plan-downtown")
        XCTAssertEqual(mine.waiting(livePlanIds: ["plan-downtown"]), [])
    }

    func testAPlanThatCannotBeReadOrSavedLeavesTheReservationKept() async throws {
        let store = InMemoryReservationStore(reservations: [table()], now: { ReservationSeed.now })
        let mine = model(store)
        await mine.refresh()
        let kept = try XCTUnwrap(mine.mine.first)
        let downtown = sentPlan("plan-downtown", for: table(id: "x", at: ReservationSeed.at(14, 21, 30)))
        let invite = PlanInvite(id: downtown.id, title: downtown.title, startsAt: downtown.startsAt, stops: downtown.places, isMine: true)

        let unread = await mine.add(kept, to: downtown, plans: offlinePlans())
        XCTAssertFalse(unread, "the plan couldn't be read")
        let unsaved = await mine.add(kept, to: downtown, plans: offlinePlans(invite: { _, _ in invite }))
        XCTAssertFalse(unsaved, "the plan couldn't be saved")
        let gone = await mine.add(kept, to: downtown, plans: offlinePlans(invite: { _, _ in throw Offline() }))
        XCTAssertFalse(gone)
        XCTAssertEqual(mine.mine.map(\.id), [kept.id])
        XCTAssertNil(mine.mine.first?.planId)
        XCTAssertEqual(mine.waiting().map(\.id), [kept.id])
    }

    // MARK: A change or a cancellation shared later

    func testASharedChangeMovesWhatIsKept() async throws {
        let mine = model(ReservationSeed.store())
        await mine.refresh()
        let updated = ParsedReservation(provider: .resy, kind: .changed, venue: ReservationVenue(name: "Carbone"),
                                        day: DateComponents(year: 2027, month: 1, day: 14), time: DateComponents(hour: 20, minute: 30),
                                        partySize: 6, confirmation: ReservationConfirmation(number: "RESY-7H2K9Q"))
        let step = mine.step(for: updated)
        guard case .change(let target, let startsAt, let partySize) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(target.id, ReservationSeed.resy().id)
        XCTAssertEqual(startsAt, ReservationSeed.at(14, 20, 30))
        XCTAssertEqual(partySize, 6)
        let applied = await mine.apply(step)
        XCTAssertTrue(applied)
        let moved = try XCTUnwrap(mine.mine.first { $0.id == target.id })
        XCTAssertEqual(moved.startsAt, ReservationSeed.at(14, 20, 30))
        XCTAssertEqual(moved.partySize, 6)
        XCTAssertEqual(moved.planId, ReservationSeed.planCarbone)
        XCTAssertGreaterThan(moved.revision, target.revision)
        XCTAssertEqual(mine.step(for: updated), .already(moved), "the same mail again changes nothing")
    }

    func testASharedCancellationTakesItOffOrLeavesItCancelledOnItsPlan() async throws {
        let mine = model(ReservationSeed.store())
        await mine.refresh()
        let count = mine.mine.count

        // Not on a plan: it just goes.
        let gramercy = ParsedReservation(provider: .openTable, kind: .cancelled, venue: ReservationVenue(name: "Gramercy Tavern"),
                                         day: DateComponents(year: 2027, month: 1, day: 15), time: DateComponents(hour: 19, minute: 30),
                                         partySize: 2, confirmation: ReservationConfirmation(number: "2110045873"))
        XCTAssertEqual(mine.step(for: gramercy), .cancel(ReservationSeed.openTable()))
        let first = await mine.apply(mine.step(for: gramercy))
        XCTAssertTrue(first)
        XCTAssertEqual(mine.mine.count, count - 1)
        XCTAssertFalse(mine.mine.contains { $0.id == ReservationSeed.openTable().id })
        XCTAssertEqual(mine.step(for: gramercy), .nothingToCancel)

        // On a plan: it stays, cancelled, for the plan's page to say so.
        var carbone = ReservationSeed.parsedResy
        carbone.kind = .cancelled
        let second = await mine.apply(mine.step(for: carbone))
        XCTAssertTrue(second)
        let cancelled = try XCTUnwrap(mine.mine.first { $0.id == ReservationSeed.resy().id })
        XCTAssertTrue(cancelled.status.isCancelled)
        XCTAssertEqual(mine.mine.count, count - 1)
        XCTAssertFalse(mine.waiting(livePlanIds: []).contains { $0.id == cancelled.id })

        // Nothing to do is done.
        let nothing = await mine.apply(.nothingToCancel)
        XCTAssertTrue(nothing)
        let already = await mine.apply(.already(cancelled))
        XCTAssertTrue(already)
        // Somebody else's can't be cancelled from here.
        let theirs = await mine.apply(.cancel(ReservationSeed.sevenRooms))
        XCTAssertFalse(theirs)
    }

    func testTakingAReservationOffThePhone() async throws {
        let store = localStore()
        let mine = model(store)
        let saved = await mine.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        let kept = try XCTUnwrap(saved)
        XCTAssertFalse(keychain.isEmpty)
        let removed = await mine.remove(kept)
        XCTAssertTrue(removed)
        XCTAssertEqual(mine.mine, [])
        XCTAssertTrue(keychain.isEmpty, "its number left the Keychain with it")
        let again = await mine.remove(kept)
        XCTAssertFalse(again)
    }

    // MARK: The on-phone store

    func testTheLocalStoreRoundTripsAndIsPerAccount() async throws {
        let first = localStore()
        let saved = try await first.save(table())
        XCTAssertEqual(saved.confirmation.number, "RESY-7H2K9Q")
        _ = try await first.save(table(id: "table-2", by: "someone-else", at: ReservationSeed.at(16, 19)))

        // A new launch: the same folder, the same Keychain.
        let second = localStore()
        let mine = try await second.reservations(for: you)
        XCTAssertEqual(mine, [saved], "everything comes back, the private details from the Keychain")
        let upper = try await second.reservations(for: "YOU")
        XCTAssertEqual(upper.map(\.id), ["table-1"], "an account id is the same in either case")
        let theirs = try await second.reservations(for: "someone-else")
        XCTAssertEqual(theirs.map(\.id), ["table-2"])
        let nobody = try await second.reservations(for: "nobody")
        XCTAssertEqual(nobody, [])
        XCTAssertEqual(files(), ["reservations-someone-else.json", "reservations-you.json"])

        // One account can't touch the other's.
        do {
            _ = try await second.cancel("table-1", by: "someone-else", at: ReservationSeed.now)
            XCTFail("cancelled somebody else's")
        } catch {
            XCTAssertEqual(error as? ReservationStoreError, .notFound)
        }
        let still = try await second.reservations(for: you)
        XCTAssertEqual(still, [saved])
    }

    func testTheConfirmationNeverReachesTheFile() async throws {
        let store = localStore()
        _ = try await store.save(table())
        _ = try await store.attach("table-1", toPlan: "plan-1", by: you)
        _ = try await store.change("table-1", startsAt: ReservationSeed.at(14, 20, 30), partySize: nil, by: you, at: ReservationSeed.now)
        let json = try String(contentsOf: folder.appendingPathComponent("reservations-you.json"), encoding: .utf8)
        XCTAssertTrue(json.contains("Carbone"))
        XCTAssertTrue(json.contains("Dining Room"), "the seating is a fact about the table")
        for secret in ["RESY-7H2K9Q", "7H2K9Q", "reservations-and-notify", "Sam Rivera", "Rivera"] {
            XCTAssertFalse(json.contains(secret), "\(secret) is in the file")
        }
        XCTAssertFalse(keychain.isEmpty)

        // It is all still there for the booker, after the changes and after a new launch.
        let again = try await localStore().reservations(for: you)
        let row = try XCTUnwrap(again.first)
        XCTAssertEqual(row.confirmation.number, "RESY-7H2K9Q")
        XCTAssertEqual(row.confirmation.nameOnBooking, "Sam Rivera")
        XCTAssertEqual(row.confirmation.manageURL?.host, "resy.com")
        XCTAssertEqual(row.planId, "plan-1")
        XCTAssertEqual(row.startsAt, ReservationSeed.at(14, 20, 30))
        XCTAssertEqual(row.notes, "A quiet table if there is one.")
        let seen = await localStore().seenRevision("table-1", userId: you)
        XCTAssertEqual(seen, row.revision, "the booker has seen their own change")
    }

    func testAKeychainThatCannotBeUsedLosesNothing() async throws {
        let store = localStore()
        keychain.failing = true
        do {
            _ = try await store.save(table())
            XCTFail("kept a row whose number couldn't be kept safe")
        } catch {}
        let none = try await store.reservations(for: you)
        XCTAssertEqual(none, [])
        XCTAssertEqual(files(), [])

        keychain.failing = false
        let saved = try await store.save(table())
        // Before the phone's first unlock: the row without its private details, and nothing lost.
        keychain.failing = true
        let locked = try await localStore().reservations(for: you)
        XCTAssertEqual(locked.map(\.id), ["table-1"])
        XCTAssertNil(locked.first?.confirmation.number)
        XCTAssertEqual(locked.first?.confirmation.experience, "Dining Room")
        _ = try await store.attach("table-1", toPlan: "plan-1", by: you)
        keychain.failing = false
        let unlocked = try await localStore().reservations(for: you)
        XCTAssertEqual(unlocked.first?.confirmation, saved.confirmation)
        XCTAssertEqual(unlocked.first?.planId, "plan-1")
    }

    func testTheNumberLeavesTheKeychainWhenItIsNoLongerNeeded() async throws {
        let store = localStore()
        _ = try await store.save(table())
        XCTAssertFalse(keychain.isEmpty)
        let cancelled = try await store.cancel("table-1", by: you, at: ReservationSeed.now)
        XCTAssertTrue(cancelled.status.isCancelled)
        XCTAssertTrue(keychain.isEmpty, "cancelled")
        let kept = try await localStore().reservations(for: you)
        XCTAssertEqual(kept.first?.status.isCancelled, true)

        _ = try await store.save(table(id: "table-2"))
        XCTAssertFalse(keychain.isEmpty)
        try await store.markLogged("table-2", nightId: "night-1")
        XCTAssertTrue(keychain.isEmpty, "logged")
        let logged = try await store.reservations(for: you)
        XCTAssertEqual(logged.first { $0.id == "table-2" }?.status, .logged(nightId: "night-1"))
        XCTAssertNil(logged.first { $0.id == "table-2" }?.confirmation.number)

        _ = try await store.save(table(id: "table-3"))
        try await store.remove("table-3", by: you)
        XCTAssertTrue(keychain.isEmpty, "removed")
        let left = try await store.reservations(for: you)
        XCTAssertEqual(left.map(\.id).sorted(), ["table-1", "table-2"])
    }

    func testLogOutClearsEveryAccountsFilesAndNumbers() async throws {
        let store = localStore()
        _ = try await store.save(table())
        _ = try await store.save(table(id: "table-2", by: "someone-else"))
        XCTAssertEqual(files().count, 2)

        await store.clear(userId: "someone-else")
        XCTAssertEqual(files(), ["reservations-you.json"])
        let mine = try await store.reservations(for: you)
        XCTAssertEqual(mine.first?.confirmation.number, "RESY-7H2K9Q", "one account's log out leaves the other's")

        await store.clear(userId: nil)
        XCTAssertEqual(files(), [])
        XCTAssertTrue(keychain.isEmpty)
        let after = try await store.reservations(for: you)
        XCTAssertEqual(after, [])
        let fresh = try await localStore().reservations(for: you)
        XCTAssertEqual(fresh, [])
    }

    func testClearingTheModelEmptiesThePhoneAndForgetsWhatWasWaiting() async throws {
        let store = localStore()
        let mine = model(store)
        let saved = await mine.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        XCTAssertNotNil(saved)
        XCTAssertEqual(files().count, 1)
        XCTAssertFalse(keychain.isEmpty)
        ReservationImportRouter.shared.open(.parsed(ReservationSeed.parsedBareLink))

        await mine.clear().value
        XCTAssertEqual(mine.mine, [])
        XCTAssertNil(ReservationImportRouter.shared.request, "a shared reservation isn't the next account's")
        XCTAssertEqual(files(), [])
        XCTAssertTrue(keychain.isEmpty)
        await mine.refresh()
        XCTAssertEqual(mine.mine, [])
    }

    // MARK: A shared reservation, waiting to be shown

    func testTheRouterHoldsARequestUntilAsked() throws {
        let router = ReservationImportRouter()
        XCTAssertNil(router.request)
        XCTAssertNil(router.take())
        router.open(.parsed(ReservationSeed.parsedBareLink))
        router.open(.parsed(ReservationSeed.parsedResy))
        XCTAssertNotNil(router.request, "it waits until the screen is free")
        let taken = try XCTUnwrap(router.take())
        guard case .shared(.parsed(let parsed)) = taken.start else { return XCTFail("\(taken.start)") }
        XCTAssertEqual(parsed, ReservationSeed.parsedResy, "a second one replaces the first")
        XCTAssertNil(router.request)
        XCTAssertNil(router.take(), "handed over once")
    }

    /// The whole way in, as hook H5 does it: the link the share extension made is read and held.
    func testAReservationLinkIsReadAndHeld() throws {
        let link = try XCTUnwrap(ReservationShareLink.link(for: .parsed(ReservationSeed.parsedResy)))
        let shared = try XCTUnwrap(ReservationShareLink.parse(link))
        let router = ReservationImportRouter()
        router.open(shared)
        guard case .shared(let held)? = router.take()?.start else { return XCTFail("nothing held") }
        XCTAssertEqual(held, .parsed(ReservationSeed.parsedResy))
        // Other lore:// links are not reservations.
        XCTAssertNil(ReservationShareLink.parse(try XCTUnwrap(URL(string: "lore://save?url=https%3A%2F%2Fmaps.apple.com%2F%3Fq%3DCarbone"))))
        XCTAssertNil(ReservationShareLink.parse(try XCTUnwrap(URL(string: "lore://plan/0123456789abcdef0123456789abcdef"))))
    }

    // MARK: The morning after

    func testFillFromAReservationGivesOneStopAtTheTablesTime() {
        var flow = FlowState()
        flow.date = "2027-01-16"
        flow.fill(from: ReservationSeed.sevenRooms, calendar: calendar)
        XCTAssertEqual(flow.stops.count, 1)
        let stop = flow.stops[0]
        XCTAssertEqual(stop.name, "Dante")
        XCTAssertEqual(stop.timeMinutes, 21 * 60 + 15)
        XCTAssertEqual(stop.category, ReservationSeed.dante.category)
        XCTAssertEqual(stop.area, ReservationSeed.dante.area)
        XCTAssertEqual(stop.latitude, ReservationSeed.dante.latitude)
        XCTAssertFalse(stop.pending)
        XCTAssertEqual(stop.fill, LogStopFill(night: "2027-01-16"), "Lore filled it in, so it goes with the night's date")
        XCTAssertEqual(flow.title, "", "the night gets no name from a table")
        XCTAssertNil(flow.filled)
        XCTAssertTrue(flow.tagged.isEmpty, "nobody is on it")

        // Half past midnight is half past midnight.
        flow.fill(from: table(at: ReservationSeed.at(15, 0, 30)), calendar: calendar)
        XCTAssertEqual(flow.stops.map(\.name), ["Carbone"])
        XCTAssertEqual(flow.stops[0].timeMinutes, 30)
    }

    func testLastNightsTableOpensTheLogUntilItIsASavedNight() async throws {
        let store = localStore()
        _ = try await store.save(table())
        let morning = model(store, now: ReservationSeed.at(15, 10))
        await morning.refresh()

        XCTAssertEqual(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: morning)?.id, "table-1")
        XCTAssertNil(Reservations.lastNights(for: "2027-01-13", in: AppDatabase(), model: morning))
        let evening = model(store, now: ReservationSeed.at(14, 22))
        await evening.refresh()
        XCTAssertEqual(evening.mine.count, 1)
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: evening), "not while the evening is still on")
        let off = Reservations(store: store, flags: .allOff, me: { ReservationSeed.you }, now: { ReservationSeed.at(15, 10) },
                               calendar: calendar, mine: morning.mine)
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: off))

        // Another night saved that evening, somewhere else: the table is still last night's.
        let elsewhere = AppDatabase(items: ["v1": Venue(id: "v1", name: "Dante", category: .drinks, eveningId: "n1")],
                                    evenings: ["n1": Evening(id: "n1", title: "Drinks", person: "", date: "2027-01-14", stopIds: ["v1"])])
        XCTAssertEqual(Reservations.nights(in: elsewhere), [ReservationMorning.Night(id: "n1", date: "2027-01-14", stopNames: ["Dante"])])
        XCTAssertEqual(Reservations.lastNights(for: "2027-01-14", in: elsewhere, model: morning)?.id, "table-1")

        // Saved with Carbone on it: the log doesn't open on the table again, and it is marked logged.
        let logged = AppDatabase(items: ["v1": Venue(id: "v1", name: "Dante", category: .drinks, eveningId: "n1"),
                                         "v2": Venue(id: "v2", name: "Carbone", category: .dinner, eveningId: "n1")],
                                 evenings: ["n1": Evening(id: "n1", title: "Thursday", person: "", date: "2027-01-14", stopIds: ["v2", "v1"])])
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: logged, model: morning))
        await morning.markLogged(from: Reservations.nights(in: logged))
        XCTAssertEqual(morning.mine.first?.status, .logged(nightId: "n1"))
        XCTAssertEqual(morning.waiting(), [])
        XCTAssertTrue(keychain.isEmpty, "its number left the Keychain")
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: morning), "a night already")
    }

    // MARK: Screenshots

    func testEveryPartThreeScreenIsListedAndDraws() {
        XCTAssertEqual(ReservationImportShots.names.count, 14)
        XCTAssertEqual(ReservationShotNames.problems(in: ReservationImportShots.names), [])
        XCTAssertTrue(ReservationImportShots.names.allSatisfy(ReservationShot.screens.contains))
        for name in ["reservation-row", "reservation-paste", "reservation-review", "reservation-review-missing",
                     "reservation-review-add-to-plan", "reservation-review-change", "reservation-unread"] {
            XCTAssertTrue(ReservationImportShots.names.contains(name), name)
            XCTAssertTrue(ReservationImportShots.names.contains(name + "-dark"), name)
        }
        for name in ReservationImportShots.names {
            XCTAssertGreaterThan(height(ReservationShot(name: name)), 100, name)
        }
    }

    /// What the screenshots stand on is what the pages really do with it.
    func testTheScreenshotDataIsReadAsTheScreensSay() throws {
        let source = ReservationSource(text: ReservationImportShots.pasted, receivedAt: ReservationSeed.now)
        guard case .parsed(let read)? = ReservationShareLink.read(source, calendar: calendar) else {
            return XCTFail("the paste page's example isn't read")
        }
        XCTAssertEqual(read.venue?.name, "Carbone")
        XCTAssertEqual(read.missing, [])
        let unread = ReservationSource(text: ReservationImportShots.unreadText, receivedAt: ReservationSeed.now)
        guard case .unread(let provider, _)? = ReservationShareLink.read(unread, calendar: calendar) else {
            return XCTFail("the unread example was read, or is nobody's")
        }
        XCTAssertEqual(provider, .resy)
        XCTAssertEqual(ReservationPlan.offer(venue: "Carbone", startsAt: ReservationSeed.at(14, 20), ownerId: you,
                                             plans: [ReservationImportShots.eveningPlan], canMake: true, now: ReservationSeed.now,
                                             calendar: calendar),
                       .addTo(ReservationImportShots.eveningPlan))
    }
}

/// What a closure handed to `WeekPlansSource` was asked.
private final class Saved: @unchecked Sendable {
    var draft: PlanDraft?
    var planId: String?
    var asked: String?
}

/// A store that counts every call it gets, to show that nothing asks it anything with the flags off.
private actor CountingStore: ReservationStore {
    private let inner: InMemoryReservationStore
    private(set) var calls = 0

    init(_ inner: InMemoryReservationStore) { self.inner = inner }

    func reservations(for userId: String) async throws -> [Reservation] {
        calls += 1
        return try await inner.reservations(for: userId)
    }

    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation? {
        calls += 1
        return try await inner.reservation(onPlan: planId, viewer: viewer)
    }

    func save(_ reservation: Reservation) async throws -> Reservation {
        calls += 1
        return try await inner.save(reservation)
    }

    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation {
        calls += 1
        return try await inner.attach(id, toPlan: planId, by: userId)
    }

    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation {
        calls += 1
        return try await inner.change(id, startsAt: startsAt, partySize: partySize, by: userId, at: at)
    }

    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation {
        calls += 1
        return try await inner.cancel(id, by: userId, at: at)
    }

    func markLogged(_ id: String, nightId: String) async throws {
        calls += 1
        try await inner.markLogged(id, nightId: nightId)
    }

    func remove(_ id: String, by userId: String) async throws {
        calls += 1
        try await inner.remove(id, by: userId)
    }

    func seenRevision(_ id: String, userId: String) async -> Int {
        calls += 1
        return await inner.seenRevision(id, userId: userId)
    }

    func markSeen(_ id: String, revision: Int, userId: String) async {
        calls += 1
        await inner.markSeen(id, revision: revision, userId: userId)
    }

    nonisolated func events() -> AsyncStream<ReservationEvent> { inner.events() }
}
