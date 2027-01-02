import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Reservations, Part 6 (docs/universe/reservations.md, section 19), in the app: whole journeys through
/// `Reservations`, for the person who booked and a friend on the plan side by side, and the journey
/// with every flag off. Each person has a model, a phone's notifications and a list of wishes of their
/// own; the one store they share stands in for the server both phones would read. Offline: made-up
/// mail, in-memory stores, a scheduler that only records (`FakeReservationReminderScheduler`), defaults
/// of the test's own, a temporary folder and an in-memory Keychain. Nothing is scheduled with iOS and
/// nothing is sent anywhere.
@MainActor
final class ReservationJourneyAppTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    private let sam = ReservationSeed.sam
    private let jo = ReservationSeed.jo
    private let juniper = ReservationSeed.juniperRoom
    private let suites = ["ReservationJourneyAppTests.booker", "ReservationJourneyAppTests.friend"]
    private var myDefaults: UserDefaults!
    private var theirDefaults: UserDefaults!
    private var folder: URL!
    private struct Offline: Error {}

    override func setUp() {
        super.setUp()
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        myDefaults = UserDefaults(suiteName: suites[0])
        theirDefaults = UserDefaults(suiteName: suites[1])
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReservationJourneyAppTests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: folder)
        ReservationImportRouter.shared.request = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    /// A clock a journey moves forward as it goes.
    private final class Clock: @unchecked Sendable {
        var now = ReservationSeed.now
    }

    private var myWishes: ReservationReminderWishes { ReservationReminderWishes(defaults: myDefaults) }
    private var theirWishes: ReservationReminderWishes { ReservationReminderWishes(defaults: theirDefaults) }

    /// One person's phone: a model on `store`, with notifications and wishes of its own.
    private func phone(_ store: any ReservationStore, requests: (any ReservationRequestStore)? = nil,
                       as viewer: String? = ReservationSeed.you, name: String? = ReservationSeed.yourName,
                       reminders: any ReservationReminderScheduling = FakeReservationReminderScheduler(), friend: Bool = false,
                       flags: ReservationFlags = .allOn, clock: Clock) -> Reservations {
        Reservations(store: store, requests: requests, slots: SeedSlotSource(), reminders: reminders,
                     wishes: friend ? theirWishes : myWishes, flags: flags, me: { viewer }, myName: { name },
                     now: { clock.now }, calendar: calendar)
    }

    private func height<V: View>(_ view: V) -> CGFloat {
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 393, height: 852)).height
    }

    /// `XCTUnwrap` takes an autoclosure, which can't await. This takes the value once it has been read.
    private func found<T>(_ value: T?, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, what, file: file, line: line)
    }

    /// Waits for something another task does (a store's events reaching a listening model).
    private func wait(for what: String, file: StaticString = #filePath, line: UInt = #line, _ done: () async -> Bool) async {
        for _ in 0..<300 {
            if await done() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("never happened: " + what, file: file, line: line)
    }

    /// Resy's "updated" mail for the paste page's own example (`ReservationImportShots.pasted`): the
    /// same made-up table, now at 8:30 PM for 6. The shape is the one the parser's fixtures have.
    private static let updatedMail = """
    Subject: Your reservation at Carbone has been updated
    From: Resy <no-reply@resy.com>

    Your reservation at Carbone has been updated. Here are the new details.

    Carbone
    Thu, Jan 14
    8:30 PM
    Party of 6
    Dining Room

    Previously: Thu, Jan 14 at 8:00 PM, party of 4

    Confirmation #: RESY-7H2K9Q
    Manage reservation: https://resy.com/account/reservations-and-notify?ref=7H2K9Q
    """

    /// And its cancellation.
    private static let cancelledMail = """
    Subject: Your reservation at Carbone has been canceled
    From: Resy <no-reply@resy.com>

    Your reservation has been canceled. We hope to see you another night.

    Carbone
    Thu, Jan 14
    8:00 PM
    Party of 4

    Confirmation #: RESY-7H2K9Q

    Book another table: https://resy.com/cities/ny
    """

    /// A mail shared to Lore from the share sheet, the whole way in: the link the share extension would
    /// open the app with (hook H4, with the flag on), read and held as hook H5 does, and handed over as
    /// the sheet takes it. As shipped, with the flag off, the extension does only what 1.1 does with it.
    private func shared(_ text: String, now: Date, file: StaticString = #filePath, line: UInt = #line) throws -> ParsedReservation {
        let asShipped = ReservationShareLink.handOff(sharedURLs: [], texts: [text], flag: LaunchFlags.reservationImport,
                                                     now: now, calendar: calendar)
        XCTAssertEqual(asShipped, MapsLink.saveLink(sharedURLs: [], texts: [text]), "as shipped, it is 1.1's answer", file: file, line: line)
        XCTAssertNotEqual(asShipped?.host, ReservationShareLink.host, "as shipped, it is never a reservation", file: file, line: line)
        let link = try XCTUnwrap(ReservationShareLink.handOff(sharedURLs: [], texts: [text], flag: true, now: now, calendar: calendar),
                                 "the share sheet read nothing", file: file, line: line)
        let read = try XCTUnwrap(ReservationShareLink.parse(link), "the app didn't read the link", file: file, line: line)
        let router = ReservationImportRouter()
        router.open(read)
        guard case .shared(.parsed(let parsed))? = router.take()?.start else {
            XCTFail("nothing was held for the sheet", file: file, line: line)
            throw ReservationStoreError.notFound
        }
        return parsed
    }

    /// The plan the plan maker would have saved from "Plan this night", as the list of plans you sent has it.
    private func sentPlan(_ id: String, for reservation: Reservation) -> SentPlan {
        let draft = ReservationPlan.draft(for: reservation)
        return SentPlan(id: id, ownerId: reservation.bookedBy, title: draft.title(calendar: calendar), startsAt: draft.startsAt,
                        expiresAt: draft.startsAt.addingTimeInterval(3 * 86_400), stops: draft.stops.map(\.place.name), joiners: [],
                        places: draft.stops.map(\.place))
    }

    /// That plan's own page: for its owner, or for a friend who is in.
    private func page(of plan: SentPlan, mine: Bool) -> PlanInvite {
        PlanInvite(id: plan.id, title: plan.title, startsAt: plan.startsAt, stops: plan.places, look: .dusk,
                   ownerName: mine ? nil : ReservationSeed.yourName, isMine: mine, isIn: !mine)
    }

    /// The one plan of a journey, as the server would keep it: read, and saved over.
    private final class PlanBook {
        var page: PlanInvite
        var saved: [PlanDraft] = []
        var asked: [String?] = []
        var fails = false
        init(_ page: PlanInvite) { self.page = page }
    }

    /// The booker's plans, which never ask a server anything: `book` answers.
    private func plans(_ book: PlanBook) -> WeekPlans {
        WeekPlans(source: WeekPlansSource(sent: { [] }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in },
                                          isLive: { true },
                                          save: { draft, planId in
                                              if book.fails { throw Offline() }
                                              book.saved.append(draft)
                                              book.page = PlanInvite(id: planId ?? book.page.id, title: book.page.title,
                                                                     startsAt: draft.startsAt, stops: draft.stops.map(\.place),
                                                                     look: book.page.look, isMine: true)
                                              return book.page
                                          },
                                          invite: { _, planId in
                                              book.asked.append(planId)
                                              if book.fails { throw Offline() }
                                              return planId == book.page.id ? book.page : nil
                                          }))
    }

    /// What a plan's page shows a person where the table would be, when a request stands there.
    private func standing(_ model: Reservations, _ plan: PlanInvite) async -> ReservationRequestSight? {
        guard case .standing(let sight) = await model.planAsk(on: plan) else { return nil }
        return sight
    }

    // MARK: 1. A confirmation, shared, becomes a planned night

    /// Journey 1, on two phones. The booker shares a Resy confirmation, keeps it and plans the night.
    /// Sam, who is in, sees the table and never the number. Each asks for their own reminder. Resy's
    /// "updated" mail is shared: the table, the plan's stop and both reminders move, and Sam's page says
    /// so once. The morning after, the booker's log opens on it, and saving the night ends it.
    func testASharedConfirmationIsKeptPlannedMovedAndLoggedWithAFriendBesideTheBooker() async throws {
        let clock = Clock()
        let tables = InMemoryReservationStore(now: { clock.now })
        let myPhone = FakeReservationReminderScheduler(), samsPhone = FakeReservationReminderScheduler()
        let mine = phone(tables, reminders: myPhone, clock: clock)
        let sams = phone(tables, as: sam, name: sam, reminders: samsPhone, friend: true, clock: clock)
        mine.listen()
        sams.listen()

        // Shared from Mail. Nothing like it is kept yet, so it is new, and "Keep" keeps it.
        let read = try shared(ReservationImportShots.pasted, now: clock.now)
        XCTAssertEqual(read.kind, .confirmed)
        XCTAssertEqual(mine.step(for: read), .new)
        let saved = await mine.keep(read, edits: ReservationEdits(read))
        var table = try found(saved, "nothing was kept")
        XCTAssertEqual(table.provider, .resy)
        XCTAssertEqual(table.venue.name, "Carbone")
        XCTAssertEqual(table.startsAt, at(14, 20))
        XCTAssertEqual(table.partySize, 4)
        XCTAssertEqual(table.confirmation.number, "RESY-7H2K9Q")
        XCTAssertEqual(table.bookedByName, "Ben")
        XCTAssertEqual(mine.waiting().map(\.id), [table.id], "it waits under Your plans as a row of its own")
        await sams.refresh()
        XCTAssertEqual(sams.mine, [], "on no plan, it is nobody else's to see")

        // "Plan this night" is saved by the plan maker, which reports nothing: the list of plans ties them.
        let plan = sentPlan("journey-plan", for: table)
        XCTAssertEqual(plan.places.map(\.name), ["Carbone"])
        XCTAssertEqual(plan.places.first?.at, at(14, 20))
        await mine.bind(toSentPlans: [plan])
        table = try found(mine.mine.first)
        XCTAssertEqual(table.planId, plan.id)
        XCTAssertEqual(table.revision, 1, "going on a plan is not a change to tell anyone about")
        XCTAssertEqual(mine.waiting(livePlanIds: [plan.id]), [], "it is the plan's now")
        let book = PlanBook(page(of: plan, mine: true))
        let myPlans = plans(book)
        // Sam opens the plan's link and is in.
        await tables.setMembers([you, sam], onPlan: plan.id)

        // The plan's page, for each of them. The number is the booker's alone.
        let bookers = try found(await mine.sight(onPlan: plan.id))
        XCTAssertTrue(bookers.card.showsConfirmation)
        XCTAssertTrue(bookers.card.canChange)
        XCTAssertEqual(bookers.card.bookedLine, "You booked it on Resy")
        XCTAssertEqual(bookers.reservation.confirmation.number, "RESY-7H2K9Q")
        let friends = try found(await sams.sight(onPlan: plan.id))
        XCTAssertEqual(friends.card.title, "Table for 4 at Carbone")
        XCTAssertEqual(friends.card.bookedLine, "Ben booked it on Resy")
        XCTAssertNil(friends.card.statusLine)
        XCTAssertFalse(friends.card.showsConfirmation)
        XCTAssertFalse(friends.card.canChange)
        XCTAssertNil(friends.reservation.confirmation.number)
        XCTAssertNil(friends.reservation.confirmation.manageURL)
        XCTAssertNil(friends.reservation.confirmation.nameOnBooking)
        XCTAssertFalse(friends.reservation.confirmation.hasPrivateDetails)
        let samsStrip = ReservationPlanStrip(plan: page(of: plan, mine: false), now: { clock.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOn, model: sams, plans: ReservationPlanShots.offlinePlans(), known: friends))
        XCTAssertGreaterThan(height(samsStrip), 40, "the card is on Sam's page")
        await sams.markSeen(friends.reservation)
        let strangers = await phone(tables, as: "nobody", name: nil, clock: clock).sight(onPlan: plan.id)
        XCTAssertNil(strangers, "someone who isn't on the plan is shown nothing")

        // Each asks for the one reminder, on their own phone.
        let before = await myPhone.calls
        XCTAssertEqual(before, [], "a reminder never comes unasked")
        let on = await mine.setReminder(true, for: table)
        XCTAssertEqual(on, .set(at(14, 18)))
        let samsOn = await sams.setReminder(true, for: friends.reservation)
        XCTAssertEqual(samsOn, .set(at(14, 18)))
        XCTAssertEqual(myWishes.all, [table.id])
        XCTAssertEqual(theirWishes.all, [table.id])

        // Three hours later Resy's "updated" mail is shared. It finds the table it is about.
        clock.now = at(12, 15)
        let change = try shared(Self.updatedMail, now: clock.now)
        XCTAssertEqual(change.kind, .changed)
        let step = mine.step(for: change)
        guard case .change(let target, let startsAt, let partySize) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(target.id, table.id)
        XCTAssertEqual(startsAt, at(14, 20, 30))
        XCTAssertEqual(partySize, 6)
        let applied = await mine.apply(step, plans: myPlans)
        XCTAssertTrue(applied)
        let moved = try found(mine.mine.first)
        XCTAssertEqual(moved.startsAt, at(14, 20, 30))
        XCTAssertEqual(moved.partySize, 6)
        XCTAssertEqual(moved.revision, 2)
        XCTAssertEqual(moved.confirmation.number, "RESY-7H2K9Q", "a change keeps the booker's number")
        XCTAssertEqual(mine.step(for: change), .already(moved), "shared twice, the second is nothing new")

        // The plan's stop followed the table, saved over the same plan.
        XCTAssertEqual(book.asked, [plan.id], "the plan is read first, so its other stops and its look are kept")
        XCTAssertEqual(book.saved.count, 1)
        XCTAssertEqual(book.saved.first?.stops.map(\.place.name), ["Carbone"])
        XCTAssertEqual(book.saved.first?.stops.map(\.at), [at(14, 20, 30)])
        XCTAssertEqual(book.page.startsAt, at(14, 20, 30))

        // Both reminders followed it: the booker's as it was applied, Sam's when Sam's phone heard.
        let myPending = await myPhone.pending()
        XCTAssertEqual(myPending.map(\.fireDate), [at(14, 18, 30)], "one reminder, not two")
        XCTAssertEqual(myPending.first?.title, "Table at 8:30 PM")
        XCTAssertEqual(myPending.first?.body, "Carbone, for 6.")
        await wait(for: "Sam's reminder following the table") { await samsPhone.pending().map(\.fireDate) == [self.at(14, 18, 30)] }

        // Sam's page says it once. The booker's own never does.
        let after = try found(await sams.sight(onPlan: plan.id))
        XCTAssertEqual(after.card.statusLine, "Moved to 8:30 PM")
        XCTAssertTrue(after.card.isNewToViewer)
        XCTAssertEqual(after.card.title, "Table for 6 at Carbone")
        XCTAssertFalse(after.reservation.confirmation.hasPrivateDetails, "still none of the booker's details")
        await sams.markSeen(after.reservation)
        let seen = try found(await sams.sight(onPlan: plan.id))
        XCTAssertNil(seen.card.statusLine, "said once")
        XCTAssertFalse(seen.card.isNewToViewer)
        let own = try found(await mine.sight(onPlan: plan.id))
        XCTAssertNil(own.card.statusLine, "what the booker did is nothing new to the booker")
        XCTAssertTrue(own.card.showsConfirmation)

        // That evening nothing opens the log. The morning after, the booker's opens on the table. Sam's never does.
        clock.now = at(14, 22)
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: mine), "the evening is still on")
        clock.now = at(15, 10)
        XCTAssertEqual(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: mine)?.id, table.id)
        await sams.refresh()
        XCTAssertEqual(sams.mine.map(\.id), [table.id], "Sam has it, as a table on a plan Sam is on")
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: sams), "never someone else's log")
        var flow = FlowState()
        flow.date = "2027-01-14"
        flow.fill(from: moved, calendar: calendar)
        XCTAssertEqual(flow.stops.map(\.name), ["Carbone"])
        XCTAssertEqual(flow.stops.first?.timeMinutes, 20 * 60 + 30)
        XCTAssertTrue(flow.tagged.isEmpty, "a table puts nobody on the night")

        // The night is saved with Carbone on it. The table is a night now, and everything set for it goes.
        let logged = AppDatabase(items: ["v1": Venue(id: "v1", name: "Carbone", category: .dinner, eveningId: "n1")],
                                 evenings: ["n1": Evening(id: "n1", title: "Thursday", person: "", date: "2027-01-14", stopIds: ["v1"])])
        await mine.markLogged(from: Reservations.nights(in: logged))
        XCTAssertEqual(mine.mine.first?.status, .logged(nightId: "n1"))
        XCTAssertEqual(mine.mine.first?.confirmation.hasPrivateDetails, false, "the number went with the evening")
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: logged, model: mine), "a night already")
        XCTAssertEqual(mine.waiting(), [])
        let mineLeft = await myPhone.pending()
        XCTAssertEqual(mineLeft, [])
        XCTAssertEqual(myWishes.all, [])
        await wait(for: "Sam's reminder going with the evening") { await samsPhone.pending().isEmpty }
        XCTAssertEqual(theirWishes.all, [])
    }

    /// Journey 1, ended early. The cancellation is shared: the table stays on its plan, said as
    /// cancelled on both pages, the plan is left alone, and both reminders go.
    func testASharedCancellationIsSaidOnBothPagesAndTakesBothReminders() async throws {
        let clock = Clock()
        let tables = InMemoryReservationStore(now: { clock.now })
        let myPhone = FakeReservationReminderScheduler(), samsPhone = FakeReservationReminderScheduler()
        let mine = phone(tables, reminders: myPhone, clock: clock)
        let sams = phone(tables, as: sam, name: sam, reminders: samsPhone, friend: true, clock: clock)
        mine.listen()
        sams.listen()
        let read = try shared(ReservationImportShots.pasted, now: clock.now)
        let saved = await mine.keep(read, edits: ReservationEdits(read))
        let kept = try found(saved)
        let plan = sentPlan("journey-plan", for: kept)
        await mine.bind(toSentPlans: [plan])
        await tables.setMembers([you, sam], onPlan: plan.id)
        let book = PlanBook(page(of: plan, mine: true))
        let table = try found(mine.mine.first)
        _ = await mine.setReminder(true, for: table)
        let samsTable = try found(await sams.sight(onPlan: plan.id))
        await sams.markSeen(samsTable.reservation)
        _ = await sams.setReminder(true, for: samsTable.reservation)
        let set = await samsPhone.pending()
        XCTAssertEqual(set.count, 1)

        clock.now = at(12, 15)
        let cancellation = try shared(Self.cancelledMail, now: clock.now)
        XCTAssertEqual(cancellation.kind, .cancelled)
        let step = mine.step(for: cancellation)
        guard case .cancel(let target) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(target.id, table.id)
        let applied = await mine.apply(step, plans: plans(book))
        XCTAssertTrue(applied)

        let mineNow = try found(await mine.sight(onPlan: plan.id))
        XCTAssertTrue(mineNow.reservation.status.isCancelled, "on a plan it stays, cancelled, for the page to say so")
        XCTAssertEqual(mineNow.card.statusLine, "Cancelled")
        XCTAssertFalse(mineNow.card.showsConfirmation)
        XCTAssertFalse(mineNow.reservation.confirmation.hasPrivateDetails, "the number went with the table")
        XCTAssertEqual(book.saved.count, 0, "the plan and its stop are left alone: the night can still happen")
        XCTAssertEqual(book.asked, [], "and it isn't even read")
        let mineLeft = await myPhone.pending()
        XCTAssertEqual(mineLeft, [])
        XCTAssertEqual(myWishes.all, [])
        XCTAssertEqual(mine.step(for: cancellation), .nothingToCancel, "the same mail again has nothing left to cancel")

        await wait(for: "Sam's reminder going with the table") { await samsPhone.pending().isEmpty }
        let samsNow = try found(await sams.sight(onPlan: plan.id))
        XCTAssertEqual(samsNow.card.statusLine, "Cancelled")
        await sams.markSeen(samsNow.reservation)
        let samsLater = try found(await sams.sight(onPlan: plan.id))
        XCTAssertEqual(samsLater.card.statusLine, "Cancelled", "cancelled stays said, seen or not")
        XCTAssertEqual(theirWishes.all, [])

        // The morning after there is no table to open the log on. (The plan still fills it: `PlanMorning`.)
        clock.now = at(15, 10)
        await mine.refresh()
        XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: mine))
    }

    /// A shared change is kept even when the plan can't follow it, and a friend's phone never moves
    /// anyone's plan.
    func testASharedChangeIsKeptWhenThePlanCantFollowAndOnlyTheOwnersPlanDoes() async throws {
        let clock = Clock()
        let tables = InMemoryReservationStore(now: { clock.now })
        let mine = phone(tables, clock: clock)
        let read = try shared(ReservationImportShots.pasted, now: clock.now)
        let saved = await mine.keep(read, edits: ReservationEdits(read))
        let kept = try found(saved)
        let plan = sentPlan("journey-plan", for: kept)
        await mine.bind(toSentPlans: [plan])
        let book = PlanBook(page(of: plan, mine: true))
        book.fails = true
        let change = try shared(Self.updatedMail, now: clock.now)

        // The plans can't be reached. The table moves all the same.
        let applied = await mine.apply(mine.step(for: change), plans: plans(book))
        XCTAssertTrue(applied)
        XCTAssertEqual(mine.mine.first?.startsAt, at(14, 20, 30))
        XCTAssertEqual(book.asked, [plan.id])
        XCTAssertEqual(book.saved.count, 0)

        // With no plans in hand (as every call before Part 6 was made) nothing is read or saved.
        let tables2 = InMemoryReservationStore(now: { clock.now })
        let again = phone(tables2, clock: clock)
        let savedAgain = await again.keep(read, edits: ReservationEdits(read))
        let keptAgain = try found(savedAgain)
        await again.bind(toSentPlans: [sentPlan("journey-plan", for: keptAgain)])
        let book2 = PlanBook(page(of: plan, mine: true))
        let plain = await again.apply(again.step(for: change))
        XCTAssertTrue(plain)
        XCTAssertEqual(again.mine.first?.startsAt, at(14, 20, 30))
        XCTAssertEqual(book2.asked, [])

        // The plan's stop following is part of reservations on plans: with that flag off, only the table moves.
        let tables3 = InMemoryReservationStore(now: { clock.now })
        let importOnly = phone(tables3, flags: ReservationFlags(importing: true, onPlans: false, reminders: false, requests: false),
                               clock: clock)
        let savedOnly = await importOnly.keep(read, edits: ReservationEdits(read))
        let keptOnly = try found(savedOnly)
        await importOnly.bind(toSentPlans: [sentPlan("journey-plan", for: keptOnly)])
        let book3 = PlanBook(page(of: plan, mine: true))
        let only = await importOnly.apply(importOnly.step(for: change), plans: plans(book3))
        XCTAssertTrue(only)
        XCTAssertEqual(importOnly.mine.first?.startsAt, at(14, 20, 30))
        XCTAssertEqual(book3.asked, [])
        XCTAssertEqual(book3.saved.count, 0)

        // A plan that is read back as somebody else's is never saved over.
        let tables4 = InMemoryReservationStore(now: { clock.now })
        let notOwner = phone(tables4, clock: clock)
        let savedFourth = await notOwner.keep(read, edits: ReservationEdits(read))
        let keptFourth = try found(savedFourth)
        await notOwner.bind(toSentPlans: [sentPlan("journey-plan", for: keptFourth)])
        let book4 = PlanBook(page(of: plan, mine: false))
        let fourth = await notOwner.apply(notOwner.step(for: change), plans: plans(book4))
        XCTAssertTrue(fourth)
        XCTAssertEqual(book4.asked, [plan.id])
        XCTAssertEqual(book4.saved.count, 0)
    }

    /// The same journey on the phone's own store, which is what the app would really use: the number
    /// is in the Keychain and never in the file, and it leaves the Keychain when the night is saved.
    func testTheJourneyOnThePhonesOwnStoreKeepsTheNumberOutOfTheFile() async throws {
        let clock = Clock()
        let keychain = FakeKeychain()
        let store = LocalReservationStore(directory: folder, secrets: keychain, now: { clock.now })
        let mine = phone(store, clock: clock)
        let read = try shared(ReservationImportShots.pasted, now: clock.now)
        let saved = await mine.keep(read, edits: ReservationEdits(read))
        let kept = try found(saved)
        XCTAssertEqual(kept.confirmation.number, "RESY-7H2K9Q")
        XCTAssertFalse(keychain.isEmpty)
        func onDisk() throws -> String {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().map { name in
                try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            }.joined(separator: "\n")
        }
        XCTAssertTrue(try onDisk().contains("Carbone"))
        XCTAssertFalse(try onDisk().contains("7H2K9Q"), "the number is not in the file")

        let change = try shared(Self.updatedMail, now: clock.now)
        let applied = await mine.apply(mine.step(for: change))
        XCTAssertTrue(applied)
        XCTAssertFalse(try onDisk().contains("7H2K9Q"))
        XCTAssertFalse(try onDisk().contains("resy.com"), "nor the manage link")

        // A new launch reads it all back, the number from the Keychain.
        let relaunched = phone(LocalReservationStore(directory: folder, secrets: keychain, now: { clock.now }), clock: clock)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.mine.map(\.startsAt), [at(14, 20, 30)])
        XCTAssertEqual(relaunched.mine.first?.confirmation.number, "RESY-7H2K9Q")

        clock.now = at(15, 10)
        let logged = AppDatabase(items: ["v1": Venue(id: "v1", name: "Carbone", category: .dinner, eveningId: "n1")],
                                 evenings: ["n1": Evening(id: "n1", title: "Thursday", person: "", date: "2027-01-14", stopIds: ["v1"])])
        await relaunched.markLogged(from: Reservations.nights(in: logged))
        XCTAssertEqual(relaunched.mine.first?.status, .logged(nightId: "n1"))
        XCTAssertTrue(keychain.isEmpty, "its number left the Keychain with the evening")

        // Signing out leaves nothing behind.
        await relaunched.clear().value
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
    }

    // MARK: 3. A table asked for through Lore

    /// Journey 3, on two phones and the bar's desk. The ask goes out from the plan, the bar offers
    /// another time, the asker takes it, the table is on the plan for Jo too, each asks for a reminder,
    /// the bar has to cancel, and both reminders go without anyone on the guest's side doing anything.
    func testARequestIsOfferedAcceptedRemindedAndCancelledByTheBarForTheAskerAndAFriend() async throws {
        let clock = Clock()
        let requests = ReservationSeed.requestStore()
        let tables = InMemoryReservationStore(members: ReservationSeed.members(), now: { clock.now })
        let myPhone = FakeReservationReminderScheduler(), josPhone = FakeReservationReminderScheduler()
        let mine = phone(tables, requests: requests, reminders: myPhone, clock: clock)
        let jos = phone(tables, requests: requests, as: jo, name: jo, reminders: josPhone, friend: true, clock: clock)
        mine.listen()
        jos.listen()
        let myPlan = ReservationRequestShots.juniperPlan
        let theirPlan = PlanInvite(id: myPlan.id, title: myPlan.title, startsAt: myPlan.startsAt, stops: myPlan.stops, look: .midnight,
                                   ownerName: ReservationSeed.yourName, isIn: true, stars: 3)

        // The plan stops at a partner bar: its owner is offered the ask. Jo, who is in, is offered nothing.
        let offered = await mine.planAsk(on: myPlan)
        XCTAssertEqual(offered, ReservationPlanAsk.open(partner: juniper, startsAt: at(14, 22, 30)))
        let notJos = await jos.planAsk(on: theirPlan)
        XCTAssertNil(notJos)

        let asked = await mine.ask(Reservations.Ask(partner: juniper, startsAt: at(14, 22, 30), partySize: 6, firstName: "Ben",
                                                    note: "A birthday, nothing fancy.", planId: myPlan.id))
        guard case .success(var request) = asked else { return XCTFail("\(asked)") }
        // All the bar gets. Nothing on it says who else is coming, or that there is a plan at all.
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk, [PartnerDeskRow(id: request.id, firstName: "Ben", partySize: 6, time: at(14, 22, 30),
                                             note: "A birthday, nothing fancy.", status: .requested)])

        // The bar offers 10:45. Both pages read that; only the asker can answer.
        clock.now = at(12, 12, 30)
        request = try await requests.send(.offer(time: at(14, 22, 45), note: "The back booth is free then."), on: request.id,
                                          draft: nil, by: .venue, at: clock.now)
        let mineNow = try found(await standing(mine, myPlan))
        XCTAssertEqual(mineNow.line, "Juniper Room can do 10:45 PM instead")
        XCTAssertTrue(mineNow.isAsker)
        let josNow = try found(await standing(jos, theirPlan))
        XCTAssertEqual(josNow.card?.statusLine, "Juniper Room can do 10:45 PM instead")
        XCTAssertEqual(josNow.card?.bookedLine, "Ben asked through Lore")
        XCTAssertFalse(josNow.isAsker)
        let notTheirs = await jos.answer(.acceptOffer, on: request)
        XCTAssertEqual(notTheirs, .failure(.notYourStep))
        let noTable = await jos.sight(onPlan: myPlan.id)
        XCTAssertNil(noTable, "an offer is not a table")

        // "That works": confirmed at the offered time, and the table is on the plan for both.
        clock.now = at(12, 13)
        let taken = await mine.answer(.acceptOffer, on: request)
        guard case .success(let confirmed) = taken else { return XCTFail("\(taken)") }
        XCTAssertEqual(confirmed.status, .confirmed)
        let table = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(table.reservation.id, "lore-" + request.id)
        XCTAssertEqual(table.reservation.provider, .lore)
        XCTAssertEqual(table.reservation.startsAt, at(14, 22, 45))
        XCTAssertEqual(table.reservation.partySize, 6)
        XCTAssertNil(table.reservation.notes, "the note was written for the bar, not for the plan")
        XCTAssertFalse(table.reservation.confirmation.hasPrivateDetails, "a table asked for through Lore has no number and no link")
        XCTAssertEqual(table.card.statusLine, "Confirmed for 10:45 PM")
        XCTAssertTrue(table.card.canChange)
        XCTAssertFalse(table.card.showsConfirmation)
        let josTable = try found(await jos.sight(onPlan: myPlan.id))
        XCTAssertEqual(josTable.card.title, "Table for 6 at Juniper Room")
        XCTAssertEqual(josTable.card.statusLine, "Confirmed for 10:45 PM")
        XCTAssertEqual(josTable.card.bookedLine, "Ben booked it", "no site to name")
        XCTAssertFalse(josTable.card.canChange, "only the person who asked changes it")
        let deskNow = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(deskNow.map(\.status), [.confirmed])
        XCTAssertEqual(deskNow.map(\.time), [at(14, 22, 45)])

        // The reminder, asked for on a Lore table by each of them: two hours before, naming nobody.
        let on = await mine.setReminder(true, for: table.reservation)
        XCTAssertEqual(on, .set(at(14, 20, 45)))
        let josOn = await jos.setReminder(true, for: josTable.reservation)
        XCTAssertEqual(josOn, .set(at(14, 20, 45)))
        let set = await myPhone.pending()
        XCTAssertEqual(set.map(\.title), ["Table at 10:45 PM"])
        XCTAssertEqual(set.map(\.body), ["Juniper Room, for 6."])
        XCTAssertEqual(set.first?.planId, myPlan.id, "a tap on it opens the plan")
        for name in [ReservationSeed.yourName, jo, ReservationSeed.leo] {
            XCTAssertFalse(set.contains { $0.title.contains(name) || $0.body.contains(name) }, "a reminder never names a person")
        }

        // The bar has to cancel. Nobody on the guest's side does anything: the table is cancelled on the
        // plan, and each phone takes its own reminder away.
        clock.now = at(13, 9)
        _ = try await requests.send(.cancel(note: "A private event came in. Sorry."), on: request.id, draft: nil, by: .venue,
                                    at: clock.now)
        await wait(for: "the asker's reminder going with the table") { await myPhone.pending().isEmpty }
        await wait(for: "Jo's reminder going with it") { await josPhone.pending().isEmpty }
        let gone = await myPhone.cancelled
        XCTAssertEqual(Set(gone), ["lore.reservation.lore-" + request.id], "the one reminder, and no other")
        XCTAssertEqual(myWishes.all, [])
        XCTAssertEqual(theirWishes.all, [])
        let after = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertTrue(after.reservation.status.isCancelled)
        XCTAssertEqual(after.request?.status, .cancelledByVenue)
        XCTAssertEqual(after.request?.venueNote, "A private event came in. Sorry.")
        XCTAssertEqual(after.card.statusLine, "Cancelled")
        let josAfter = try found(await jos.sight(onPlan: myPlan.id))
        XCTAssertTrue(josAfter.reservation.status.isCancelled, "Jo's page says so too")
        XCTAssertEqual(josAfter.card.statusLine, "Cancelled")
        let reminder = await mine.reminderStanding(for: after.reservation)
        XCTAssertNil(reminder, "a cancelled table has no switch")
        let late = await mine.answer(.withdraw, on: request)
        XCTAssertEqual(late, .failure(.closed), "nothing more can happen to it")
    }

    // MARK: 4. A crawl's set time

    /// Journey 4. A bar's page offers its crawl stop as a set time. It is asked for as its own, the
    /// bar reads the stop's label, the table is kept (on no plan) when the bar confirms, a change the
    /// bar can't do leaves it standing, and the morning after it is what the log opens on.
    func testACrawlsSetTimeIsAskedConfirmedKeptAndOpensTheLog() async throws {
        let clock = Clock()
        let requests = ReservationSeed.requestStore()
        let tables = InMemoryReservationStore(members: ReservationSeed.members(), now: { clock.now })
        let myPhone = FakeReservationReminderScheduler()
        let mine = phone(tables, requests: requests, reminders: myPhone, clock: clock)
        mine.listen()
        let slot = ReservationSeed.crawlSlot

        // What the bar's page reads: the bar takes requests, and that Saturday has one set time.
        let partner = await mine.partner(venueId: juniper.id)
        XCTAssertEqual(partner, juniper)
        let slots = await mine.slots(at: juniper, on: at(16, 12))
        XCTAssertEqual(slots, [slot])
        let otherDay = await mine.slots(at: juniper, on: at(15, 12))
        XCTAssertEqual(otherDay, [])

        // The set time takes 8, though the bar takes 10.
        let tooMany = await mine.ask(Reservations.Ask(partner: juniper, startsAt: slot.startsAt, partySize: 9, firstName: "Ben",
                                                      slot: slot))
        XCTAssertEqual(tooMany, .failure(.partyTooLarge(largest: 8)))
        let nothingKept = await requests.everything()
        XCTAssertEqual(nothingKept, [], "what can't be asked is not kept")
        let asked = await mine.ask(Reservations.Ask(partner: juniper, startsAt: slot.startsAt, partySize: 8, firstName: "Ben",
                                                    slot: slot))
        guard case .success(var request) = asked else { return XCTFail("\(asked)") }
        XCTAssertEqual(request.slotId, slot.id)
        XCTAssertNil(request.planId)
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.slotLabel), ["West Village crawl, stop 2"])
        let onPage = await mine.venueAsk(venueId: juniper.id)
        XCTAssertEqual(onPage?.request.id, request.id, "the bar's page says where your ask stands")

        // The bar confirms, and the asker's phone keeps the table by itself.
        clock.now = at(12, 12, 30)
        request = try await requests.send(.confirm, on: request.id, draft: nil, by: .venue, at: clock.now)
        let tableId = "lore-" + request.id
        await wait(for: "the table being kept") { mine.mine.contains { $0.id == tableId } }
        var table = try found(mine.mine.first)
        XCTAssertEqual(table.startsAt, at(16, 21, 30))
        XCTAssertEqual(table.partySize, 8)
        XCTAssertEqual(table.venue.name, "Juniper Room")
        XCTAssertNil(table.planId, "asked from the bar's page, it is on no plan")
        let on = await mine.setReminder(true, for: table)
        XCTAssertEqual(on, .set(at(16, 19, 30)))

        // A quarter of an hour later is asked for. The table stands while the bar answers, and after it can't.
        clock.now = at(12, 13)
        let asking = await mine.askToChange(table, startsAt: at(16, 21, 45), partySize: nil)
        XCTAssertTrue(asking)
        let waiting = try found(await requests.everything().first)
        XCTAssertEqual(waiting.status, .requested)
        XCTAssertEqual(ReservationRequestRules.standingTable(waiting)?.startsAt, at(16, 21, 30))
        clock.now = at(12, 14)
        request = try await requests.send(.cantDo(note: nil), on: request.id, draft: nil, by: .venue, at: clock.now)
        XCTAssertEqual(request.status, .confirmed, "the table that stood is the table again")
        await mine.settle(request)
        await mine.refresh()
        table = try found(mine.mine.first)
        XCTAssertEqual(table.startsAt, at(16, 21, 30))
        XCTAssertTrue(table.status.isBooked)
        XCTAssertEqual(table.revision, 1, "it never moved, so there is nothing to tell anyone")
        let pending = await myPhone.pending()
        XCTAssertEqual(pending.map(\.fireDate), [at(16, 19, 30)], "and neither did its reminder")
        XCTAssertEqual(ReservationCopy.requestKeeps(request, venue: juniper.name, calendar: calendar),
                       "Juniper Room can't do 9:45 PM. Your table is still 9:30 PM.")

        // The morning after, with no plan for it, the table is what the log opens on.
        clock.now = at(17, 10)
        XCTAssertEqual(Reservations.lastNights(for: "2027-01-16", in: AppDatabase(), model: mine)?.id, "lore-" + request.id)
        var flow = FlowState()
        flow.date = "2027-01-16"
        flow.fill(from: table, calendar: calendar)
        XCTAssertEqual(flow.stops.map(\.name), ["Juniper Room"])
        XCTAssertEqual(flow.stops.first?.timeMinutes, 21 * 60 + 30)
    }

    // MARK: Flags off

    /// The flags-off journey. Everything a person could do in journeys 1 to 4 is tried against a phone
    /// with every flag off, which is every build there is: every entry point draws nothing, and the
    /// stores, the phone's notifications and the wishes are never touched.
    func testWithEveryFlagOffEveryEntryPointDrawsNothingSchedulesNothingAndStoresNothing() async throws {
        XCTAssertEqual(ReservationFlags.launch, .allOff)
        let clock = Clock()
        let counts = Tally()
        let store = CountingReservationStore(ReservationSeed.store(), counts)
        let before = await store.inner.everything()
        let requests = CountingRequestStore(ReservationSeed.requestStore([ReservationSeed.request(.requested)]), counts)
        let myPhone = FakeReservationReminderScheduler()
        let off = Reservations(store: store, requests: requests, slots: CountingSlots(counts), reminders: myPhone, wishes: myWishes,
                               flags: .allOff, me: { ReservationSeed.you }, myName: { ReservationSeed.yourName },
                               now: { clock.now }, calendar: calendar, mine: [ReservationSeed.openTable()])
        // The model every entry point falls back on when it is handed none: as shipped, on the launch flags.
        let shipped = Reservations(store: store, requests: requests, slots: CountingSlots(counts), reminders: myPhone,
                                   wishes: myWishes, me: { ReservationSeed.you }, myName: { ReservationSeed.yourName },
                                   now: { clock.now }, calendar: calendar)
        let book = PlanBook(ReservationPlanShots.invite(ReservationSeed.planCarbone))
        let myPlans = plans(book)
        let carbone = ReservationPlanShots.invite(ReservationSeed.planCarbone)
        let juniperPlan = ReservationRequestShots.juniperPlan

        // 1. What draws. Each entry point, as the hooks place it (no setting: the launch flags), and again
        // handed everything it would need to draw if a flag were on.
        XCTAssertLessThanOrEqual(height(ReservationRows()), 1, "Explore, under Your plans (H7)")
        XCTAssertLessThanOrEqual(height(ReservationRows(flags: .allOff, model: ReservationImportShots.model(),
                                                        plans: ReservationPlanShots.offlinePlans())), 1)
        XCTAssertLessThanOrEqual(height(ReservationPlanStrip(plan: carbone)), 1, "a plan's page (H9)")
        let strip = ReservationPlanStrip(plan: carbone, now: { clock.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOff, model: ReservationPlanShots.model(), plans: myPlans,
                                                known: ReservationPlanShots.sight(ReservationSeed.resy()),
                                                knownAsk: .open(partner: juniper, startsAt: at(14, 22, 30))))
        XCTAssertLessThanOrEqual(height(strip), 1)
        XCTAssertLessThanOrEqual(height(ReservationRequestRow(venueId: juniper.id, name: juniper.name)), 1, "a bar's page (H12)")
        let row = ReservationRequestRow(venueId: juniper.id, name: juniper.name)
            .environment(\.reservationRequestSetting,
                         ReservationRequestSetting(flags: .allOff, model: ReservationRequestShots.model(), partner: juniper,
                                                   sight: ReservationRequestShots.sight(ReservationSeed.request(.requested))))
        XCTAssertLessThanOrEqual(height(row), 1)
        // In a page's own stack they take no room at all, spacing included: the page is as it was.
        let plainStack = VStack(spacing: 12) {
            Color.clear.frame(height: 40)
            Color.clear.frame(height: 40)
        }
        let hookedStack = VStack(spacing: 12) {
            Color.clear.frame(height: 40)
            ReservationRows()
            ReservationPlanStrip(plan: carbone)
            ReservationRequestRow(venueId: juniper.id, name: juniper.name)
            Color.clear.frame(height: 40)
        }
        XCTAssertEqual(height(hookedStack), height(plainStack), "three hooks, and not a point of height between them")
        // The sheet for a shared reservation (H6) hands its content back and takes nothing up.
        ReservationImportRouter.shared.open(.parsed(ReservationSeed.parsedResy))
        let content = Color.clear.frame(width: 80, height: 40)
        XCTAssertEqual(height(content.reservationImportSheet(isBusy: { false })), height(content))
        XCTAssertNotNil(ReservationImportRouter.shared.request, "nothing took it")
        ReservationImportRouter.shared.request = nil

        // 2. The way in (H4, H5): the share sheet makes no reservation link, so the app has nothing to read.
        for mail in [ReservationImportShots.pasted, Self.updatedMail, Self.cancelledMail] {
            let opened = ReservationShareLink.handOff(sharedURLs: [], texts: [mail], flag: LaunchFlags.reservationImport,
                                                      now: clock.now, calendar: calendar)
            XCTAssertEqual(opened, MapsLink.saveLink(sharedURLs: [], texts: [mail]), "1.1's answer, whatever it is")
            XCTAssertNotEqual(opened?.host, ReservationShareLink.host)
            XCTAssertNil(opened.flatMap(ReservationShareLink.parse), "nothing for the app to read as a reservation")
        }

        // 3. Journeys 1 and 2, step by step: nothing is read, kept, bound, changed or logged.
        for model in [off, shipped] {
            model.listen()
            await model.refresh()
            XCTAssertEqual(model.mine, [], "what was there goes, and nothing is read")
            let kept = await model.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
            XCTAssertNil(kept)
            XCTAssertEqual(model.waiting(), [])
            await model.bind(toSentPlans: [sentPlan("plan-1", for: ReservationSeed.resy())])
            let added = await model.add(ReservationSeed.openTable(), to: sentPlan("plan-1", for: ReservationSeed.openTable()),
                                        plans: myPlans)
            XCTAssertFalse(added)
            XCTAssertEqual(model.step(for: ReservationSeed.parsedResy), .new)
            let applied = await model.apply(.change(ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: 6), plans: myPlans)
            XCTAssertFalse(applied)
            let cancelledByMail = await model.apply(.cancel(ReservationSeed.resy()), plans: myPlans)
            XCTAssertFalse(cancelledByMail)
            let removed = await model.remove(ReservationSeed.openTable())
            XCTAssertFalse(removed)
            let onPlan = await model.onPlan(ReservationSeed.planCarbone)
            XCTAssertNil(onPlan)
            let sight = await model.sight(onPlan: ReservationSeed.planCarbone)
            XCTAssertNil(sight)
            await model.markSeen(ReservationSeed.sevenRoomsMoved)
            let changed = await model.change(ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil, plan: carbone,
                                             plans: myPlans)
            XCTAssertNil(changed)
            let cancelled = await model.cancel(ReservationSeed.resy())
            XCTAssertNil(cancelled)
            let taken = await model.takeOff(ReservationSeed.cancelled)
            XCTAssertFalse(taken)
            clock.now = at(15, 10)
            XCTAssertNil(Reservations.lastNights(for: "2027-01-14", in: AppDatabase(), model: model), "the log opens as it always did")
            await model.markLogged(from: [ReservationMorning.Night(id: "n1", date: "2027-01-14", stopNames: ["Carbone"])])
            clock.now = ReservationSeed.now

            // The reminder.
            let standing = await model.reminderStanding(for: ReservationSeed.resy())
            XCTAssertNil(standing, "no row for a switch")
            let set = await model.setReminder(true, for: ReservationSeed.resy())
            XCTAssertNil(set)
            await model.reconcileReminders(knowing: [ReservationSeed.resy()])

            // Journeys 3 and 4.
            let partner = await model.partner(venueId: juniper.id)
            XCTAssertNil(partner)
            let slots = await model.slots(at: juniper, on: at(16, 12))
            XCTAssertEqual(slots, [])
            let ask = await model.ask(Reservations.Ask(partner: juniper, startsAt: at(14, 22, 30), partySize: 6, firstName: "Ben",
                                                       planId: ReservationSeed.planJuniper))
            XCTAssertEqual(ask, .failure(.notFound))
            let answered = await model.answer(.acceptOffer, on: ReservationSeed.request(.alternateOffered))
            XCTAssertEqual(answered, .failure(.notFound))
            let planAsk = await model.planAsk(on: juniperPlan)
            XCTAssertNil(planAsk)
            let venueAsk = await model.venueAsk(venueId: juniper.id)
            XCTAssertNil(venueAsk)
            let requestSight = await model.sight(of: ReservationSeed.request(.requested), partner: juniper)
            XCTAssertNil(requestSight)
            await model.refreshAsks()
            XCTAssertEqual(model.asks, [])
            await model.settle(ReservationSeed.request(.confirmed))
            let askedToChange = await model.askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
            XCTAssertFalse(askedToChange)
            XCTAssertEqual(model.changes, 0, "nothing for any page to redraw")
        }

        // The bar says yes to the request that was already there. With the flag off nobody is listening,
        // so no phone makes a table of it.
        let yes = try await requests.inner.send(.confirm, on: "seed-request-juniper", draft: nil, by: .venue, at: at(12, 12, 30))
        XCTAssertEqual(yes.status, .confirmed)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(off.changes, 0)
        XCTAssertEqual(shipped.changes, 0)
        XCTAssertEqual(off.mine, [])

        // 4. Nothing was stored, nothing was scheduled, nothing was asked of anything.
        XCTAssertEqual(counts.calls, 0, "no store, request store or set-time source was ever asked anything")
        let after = await store.inner.everything()
        XCTAssertEqual(after, before, "what is kept is exactly what was kept")
        let phoneCalls = await myPhone.calls
        XCTAssertEqual(phoneCalls, [], "the phone's notifications were never asked anything, not even whether they are allowed")
        XCTAssertEqual(myWishes.all, [])
        XCTAssertEqual(book.saved.count, 0, "no plan was saved")
        XCTAssertEqual(book.asked, [], "or read")

        // Signing out with the flags off asks the phone nothing either.
        await off.clear().value
        let afterClear = await myPhone.calls
        XCTAssertEqual(afterClear, [])
    }

    /// The same check on the phone's own store: with the flags off no file is written and the Keychain
    /// is never used, so a 1.1 phone has nothing of this feature on it.
    func testWithEveryFlagOffThePhonesOwnStoreWritesNoFile() async throws {
        let clock = Clock()
        let keychain = FakeKeychain()
        let store = LocalReservationStore(directory: folder, secrets: keychain, now: { clock.now })
        let off = phone(store, flags: .allOff, clock: clock)
        await off.refresh()
        let kept = await off.keep(ReservationSeed.parsedResy, edits: ReservationEdits(ReservationSeed.parsedResy))
        XCTAssertNil(kept)
        await off.settle(ReservationSeed.request(.confirmed))
        let set = await off.setReminder(true, for: ReservationSeed.resy())
        XCTAssertNil(set)
        XCTAssertTrue(keychain.isEmpty)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [], "no file, and no folder either")
    }

    // MARK: The tour

    func testTheTourIsSixScreensInOrderAndEachDraws() {
        XCTAssertEqual(ReservationTourShots.plain, ["reservation-tour-1", "reservation-tour-2", "reservation-tour-3",
                                                    "reservation-tour-4", "reservation-tour-5", "reservation-tour-6"])
        XCTAssertEqual(ReservationTourShots.names.count, 12)
        XCTAssertEqual(ReservationShotNames.problems(in: ReservationTourShots.names), [])
        XCTAssertTrue(ReservationTourShots.names.allSatisfy(ReservationShot.screens.contains))
        XCTAssertEqual(Array(ReservationShot.screens.suffix(12)), ReservationTourShots.names, "listed last, after every part's own")
        XCTAssertEqual(ReservationShot.screens.count, 72)
        // One line a step, numbered in order, and none of them a count of people.
        XCTAssertEqual(ReservationTourShots.steps.count, 6)
        for (i, step) in ReservationTourShots.steps.enumerated() {
            XCTAssertTrue(step.hasPrefix("\(i + 1). "), step)
            XCTAssertNil(step.range(of: #"\d+ of \d+"#, options: .regularExpression), step)
        }
        for name in ReservationTourShots.names {
            XCTAssertGreaterThan(height(ReservationShot(name: name)), 100, name)
        }
    }

    /// What the tour stands on is what the feature would really produce: the moved table is what the
    /// store makes of Resy's "updated" mail, Sam's page is what Sam's phone would read, and the
    /// booker's reminder is where the rules put it.
    func testTheToursDataIsWhatThePagesWouldRead() async throws {
        // Step 4's table: the seed's Carbone table, moved by the booker on the seed's own store.
        let store = ReservationSeed.store(now: { ReservationSeed.at(11, 18) })
        let made = try await store.change(ReservationSeed.resy().id, startsAt: at(14, 20, 30), partySize: nil, by: you,
                                          at: at(11, 18))
        XCTAssertEqual(made, ReservationTourShots.moved)

        // Step 4's page: Sam's phone reads exactly what the picture is drawn from, so it doesn't change under it.
        let sams = ReservationTourShots.friendsModel()
        let read = try found(await sams.sight(onPlan: ReservationTourShots.friendsPlan.id, calendar: calendar))
        let drawn = ReservationTourShots.sight(viewer: sam, seen: 1)
        XCTAssertEqual(read, drawn)
        XCTAssertEqual(drawn.card.statusLine, "Moved to 8:30 PM")
        XCTAssertEqual(drawn.card.title, "Table for 4 at Carbone")
        XCTAssertEqual(drawn.card.bookedLine, "Ben booked it on Resy")
        XCTAssertFalse(drawn.card.showsConfirmation)
        XCTAssertFalse(drawn.reservation.confirmation.hasPrivateDetails, "Sam's page holds none of the booker's details")
        XCTAssertFalse(ReservationTourShots.friendsPlan.isMine)
        XCTAssertEqual(ReservationTourShots.friendsPlan.stops.first?.at, ReservationTourShots.moved.startsAt,
                       "the plan's stop has followed the table")

        // Step 5's detail: the booker has seen their own change, keeps the number, and the reminder is two hours before.
        let mine = ReservationTourShots.sight(viewer: you, seen: 2)
        XCTAssertNil(mine.card.statusLine)
        XCTAssertTrue(mine.card.showsConfirmation)
        XCTAssertEqual(ReservationReminderRules.fireDate(for: ReservationTourShots.moved, now: ReservationSeed.now), at(14, 18, 30))

        // Step 6: the bar's offer is out on the seed's request, for the asker to answer.
        let offer = ReservationRequestShots.sight(ReservationSeed.request(.alternateOffered))
        XCTAssertTrue(offer.isAsker)
        XCTAssertEqual(offer.line, "Juniper Room can do 10:45 PM instead")
    }
}

// MARK: - Stores that count

/// How often anything holding it was asked anything.
private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var calls: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

/// A reservation store that says how often it was asked anything, with the real one behind it.
private final class CountingReservationStore: ReservationStore, @unchecked Sendable {
    let inner: InMemoryReservationStore
    private let tally: Tally

    init(_ inner: InMemoryReservationStore, _ tally: Tally) {
        self.inner = inner
        self.tally = tally
    }

    func reservations(for userId: String) async throws -> [Reservation] {
        tally.add()
        return try await inner.reservations(for: userId)
    }

    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation? {
        tally.add()
        return try await inner.reservation(onPlan: planId, viewer: viewer)
    }

    func save(_ reservation: Reservation) async throws -> Reservation {
        tally.add()
        return try await inner.save(reservation)
    }

    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation {
        tally.add()
        return try await inner.attach(id, toPlan: planId, by: userId)
    }

    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation {
        tally.add()
        return try await inner.change(id, startsAt: startsAt, partySize: partySize, by: userId, at: at)
    }

    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation {
        tally.add()
        return try await inner.cancel(id, by: userId, at: at)
    }

    func markLogged(_ id: String, nightId: String) async throws {
        tally.add()
        try await inner.markLogged(id, nightId: nightId)
    }

    func remove(_ id: String, by userId: String) async throws {
        tally.add()
        try await inner.remove(id, by: userId)
    }

    func seenRevision(_ id: String, userId: String) async -> Int {
        tally.add()
        return await inner.seenRevision(id, userId: userId)
    }

    func markSeen(_ id: String, revision: Int, userId: String) async {
        tally.add()
        await inner.markSeen(id, revision: revision, userId: userId)
    }

    /// Following the store is asking it something too.
    func events() -> AsyncStream<ReservationEvent> {
        tally.add()
        return inner.events()
    }
}

/// The same for the request store.
private final class CountingRequestStore: ReservationRequestStore, @unchecked Sendable {
    let inner: InMemoryReservationRequestStore
    private let tally: Tally

    init(_ inner: InMemoryReservationRequestStore, _ tally: Tally) {
        self.inner = inner
        self.tally = tally
    }

    func partners() async -> [ReservablePartner] {
        tally.add()
        return await inner.partners()
    }

    func requests(for userId: String) async throws -> [ReservationRequest] {
        tally.add()
        return try await inner.requests(for: userId)
    }

    func request(onPlan planId: String) async throws -> ReservationRequest? {
        tally.add()
        return try await inner.request(onPlan: planId)
    }

    func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
              by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest {
        tally.add()
        return try await inner.send(action, on: requestId, draft: draft, by: side, at: now)
    }

    func desk(partnerId: String) async -> [PartnerDeskRow] {
        tally.add()
        return await inner.desk(partnerId: partnerId)
    }

    func changes() -> AsyncStream<ReservationRequest> {
        tally.add()
        return inner.changes()
    }
}

/// And for a bar's set times.
private struct CountingSlots: ReservableSlotSource {
    let tally: Tally

    init(_ tally: Tally) { self.tally = tally }

    func slots(partnerId: String, on day: Date) async -> [ReservableSlot] {
        tally.add()
        return [ReservationSeed.crawlSlot]
    }
}
