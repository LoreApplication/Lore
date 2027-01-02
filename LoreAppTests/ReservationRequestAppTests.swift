import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Reservations, Part 5 (docs/universe/reservations.md, section 12), in the app: asking a partner bar
/// for a table, the bar's answer reaching the asker and everyone on the plan, the table that a
/// confirmation puts on the plan, and the flag. Offline: made-up bars and requests (`ReservationSeed`)
/// in the in-memory stores, with the guest and the bar acting on the same one. Nothing is sent
/// anywhere, and no real venue is ever a partner.
@MainActor
final class ReservationRequestAppTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    private let juniper = ReservationSeed.juniperRoom
    private let suite = "ReservationRequestAppTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: Helpers

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }
    private var asked: Date { at(14, 22, 30) }

    /// A clock a test can move.
    private final class Clock: @unchecked Sendable {
        var now = ReservationSeed.now
    }

    /// The plans' tables, as an empty store that knows who is on each seed plan.
    private func tables(_ reservations: [Reservation] = []) -> InMemoryReservationStore {
        InMemoryReservationStore(reservations: reservations, members: ReservationSeed.members(), now: { ReservationSeed.now })
    }

    private func model(_ store: any ReservationStore, _ requests: (any ReservationRequestStore)?, as viewer: String? = ReservationSeed.you,
                       name: String? = ReservationSeed.yourName, flags: ReservationFlags = .allOn, clock: Clock = Clock()) -> Reservations {
        Reservations(store: store, requests: requests, slots: SeedSlotSource(), reminders: FakeReservationReminderScheduler(),
                     wishes: ReservationReminderWishes(defaults: defaults), flags: flags, me: { viewer }, myName: { name },
                     now: { clock.now }, calendar: calendar)
    }

    private func height<V: View>(_ view: V) -> CGFloat {
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 393, height: 852)).height
    }

    /// `XCTUnwrap` takes an autoclosure, which can't await. This takes the value once it has been read.
    private func found<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }

    /// Waits for something another task does (the store's steps reaching a listening model).
    private func wait(for what: String, file: StaticString = #filePath, line: UInt = #line, _ done: () async -> Bool) async {
        for _ in 0..<300 {
            if await done() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("never happened: " + what, file: file, line: line)
    }

    /// Yours: the night that stops at Juniper Room.
    private var myPlan: PlanInvite { ReservationRequestShots.juniperPlan }
    /// The same night as Jo, who is in, has it.
    private var theirPlan: PlanInvite {
        PlanInvite(id: myPlan.id, title: myPlan.title, startsAt: myPlan.startsAt, stops: myPlan.stops, look: .midnight,
                   ownerName: ReservationSeed.yourName, isIn: true, stars: 3)
    }

    private func theAsk(party: Int = 6, time: Date? = nil, note: String? = "A birthday, nothing fancy.",
                        plan: String? = ReservationSeed.planJuniper, slot: ReservableSlot? = nil) -> Reservations.Ask {
        Reservations.Ask(partner: juniper, startsAt: time ?? asked, partySize: party, firstName: "Ben", note: note, slot: slot,
                         planId: plan)
    }

    private func sent(_ model: Reservations, _ ask: Reservations.Ask? = nil, file: StaticString = #filePath,
                      line: UInt = #line) async throws -> ReservationRequest {
        let result = await model.ask(ask ?? theAsk())
        guard case .success(let request) = result else {
            XCTFail("the ask didn't go out: \(result)", file: file, line: line)
            throw ReservationRequestProblem.notFound
        }
        return request
    }

    /// The bar's own step, on the store the guest asked on.
    @discardableResult
    private func bar(_ store: InMemoryReservationRequestStore, _ action: ReservationRequestAction, on id: String,
                     at now: Date? = nil) async throws -> ReservationRequest {
        try await store.send(action, on: id, draft: nil, by: .venue, at: now ?? at(12, 12, 30))
    }

    /// What a plan's page shows a person where the table would be, as a line. Nil when it shows nothing.
    private func standing(_ model: Reservations, _ plan: PlanInvite) async -> ReservationRequestSight? {
        guard case .standing(let sight) = await model.planAsk(on: plan) else { return nil }
        return sight
    }

    // MARK: The flag

    func testRequestsAreOffInEveryBuild() {
        XCTAssertFalse(LaunchFlags.reservationRequests)
        XCTAssertFalse(ReservationFlags.launch.requests)
        // The row reads its flags from the environment, and what it is given by default is the launch flags.
        XCTAssertEqual(EnvironmentValues().reservationRequestSetting.flags, .launch)
        XCTAssertNil(EnvironmentValues().reservationRequestSetting.model)
        XCTAssertNil(EnvironmentValues().reservationRequestSetting.partner)
    }

    /// With the flag off the row and the plan's strip draw nothing, and the model reads nothing, asks
    /// nothing and sends nothing, even with a store full of bars behind it.
    func testWithTheFlagOffNothingIsDrawnReadOrSent() async {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.requested)])
        let everythingElseOn = ReservationFlags(importing: true, onPlans: true, reminders: true, requests: false)
        let off = model(tables(), requests, flags: everythingElseOn)

        // As it is in every build: no setting given, so the launch flags.
        XCTAssertLessThanOrEqual(height(ReservationRequestRow(venueId: juniper.id, name: juniper.name)), 1)
        let row = ReservationRequestRow(venueId: juniper.id, name: juniper.name)
            .environment(\.reservationRequestSetting,
                         ReservationRequestSetting(flags: everythingElseOn, model: off, partner: juniper,
                                                   sight: ReservationRequestShots.sight(ReservationSeed.request(.requested))))
        XCTAssertLessThanOrEqual(height(row), 1, "even handed a bar and a request, it draws nothing")
        let strip = ReservationPlanStrip(plan: myPlan, now: { ReservationSeed.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOff, model: off, plans: ReservationPlanShots.offlinePlans(),
                                                knownAsk: .open(partner: juniper, startsAt: asked)))
        XCTAssertLessThanOrEqual(height(strip), 1)

        off.listen()
        let partner = await off.partner(venueId: juniper.id)
        XCTAssertNil(partner)
        let slots = await off.slots(at: juniper, on: at(16, 12))
        XCTAssertEqual(slots, [])
        let onPlan = await off.planAsk(on: myPlan)
        XCTAssertNil(onPlan)
        let atBar = await off.venueAsk(venueId: juniper.id)
        XCTAssertNil(atBar)
        let sight = await off.sight(of: ReservationSeed.request(.requested), partner: juniper)
        XCTAssertNil(sight)
        await off.refreshAsks()
        XCTAssertEqual(off.asks, [])
        let asked = await off.ask(theAsk(plan: nil))
        XCTAssertEqual(asked, .failure(.notFound))
        let answered = await off.answer(.withdraw, on: ReservationSeed.request(.requested))
        XCTAssertEqual(answered, .failure(.notFound))
        await off.settle(ReservationSeed.request(.confirmed))
        XCTAssertEqual(off.mine, [])
        XCTAssertEqual(off.changes, 0)
        let kept = await requests.everything()
        XCTAssertEqual(kept, [ReservationSeed.request(.requested)], "the store is exactly as it was")
    }

    /// With no request store at all (the shared model in every build), nothing can be asked of anyone.
    func testWithNoStoreOrNoBarsNothingCanBeAsked() async {
        let none = model(tables(), nil)
        let first = await none.ask(theAsk())
        XCTAssertEqual(first, .failure(.notFound))
        let partner = await none.partner(venueId: juniper.id)
        XCTAssertNil(partner)
        // The shared model's store when the flag turns on: no bars in it.
        let empty = model(tables(), InMemoryReservationRequestStore())
        let second = await empty.ask(theAsk())
        XCTAssertEqual(second, .failure(.notFound))
        let stillNone = await empty.partner(venueId: juniper.id)
        XCTAssertNil(stillNone)
        let onPlan = await empty.planAsk(on: myPlan)
        XCTAssertNil(onPlan, "a plan that stops at Juniper Room gets no row when nobody is a partner")
    }

    // MARK: The row on a bar's page

    func testTheRowDrawsOnlyForABarThatTakesRequests() async {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        func row(_ partner: ReservablePartner, known: Bool) -> CGFloat {
            height(ReservationRequestRow(venueId: partner.id, name: partner.name)
                .environment(\.reservationRequestSetting,
                             ReservationRequestSetting(flags: .allOn, model: mine, partner: known ? partner : nil)))
        }
        XCTAssertGreaterThan(row(juniper, known: true), 30, "Request a table")
        XCTAssertLessThanOrEqual(row(juniper, known: false), 1, "nothing before the bar is known to take requests")
        XCTAssertLessThanOrEqual(row(ReservationSeed.paperLantern, known: false), 1)

        // What the row reads: only a bar that takes requests is a partner.
        let takes = await mine.partner(venueId: juniper.id)
        XCTAssertEqual(takes, juniper)
        let doesnt = await mine.partner(venueId: ReservationSeed.paperLantern.id)
        XCTAssertNil(doesnt, "Paper Lantern has a page and takes no requests")
        let stranger = await mine.partner(venueId: "some-other-venue")
        XCTAssertNil(stranger)
        let signedOut = await model(tables(), requests, as: nil).partner(venueId: juniper.id)
        XCTAssertNil(signedOut)
        XCTAssertEqual(ReservationCopy.requestTable, "Request a table")
    }

    func testTheRowSaysWhereYourAskStands() async throws {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        let before = await mine.venueAsk(venueId: juniper.id)
        XCTAssertNil(before)
        let request = try await sent(mine, theAsk(plan: nil))
        let out = await mine.venueAsk(venueId: juniper.id)
        XCTAssertEqual(out?.line, "Asked Juniper Room for 10:30 PM")
        XCTAssertEqual(out?.isAsker, true)
        try await bar(requests, .confirm, on: request.id)
        let confirmed = await mine.venueAsk(venueId: juniper.id)
        XCTAssertEqual(confirmed?.line, "Confirmed for 10:30 PM")
        // Another bar's page says nothing of it, and neither does anyone else's.
        let elsewhere = await mine.venueAsk(venueId: ReservationSeed.lowTide.id)
        XCTAssertNil(elsewhere)
        let theirs = await model(tables(), requests, as: ReservationSeed.jo).venueAsk(venueId: juniper.id)
        XCTAssertNil(theirs)
        // Taken back, it has nothing to say.
        _ = await mine.answer(.withdraw, on: request)
        let gone = await mine.venueAsk(venueId: juniper.id)
        XCTAssertNil(gone)
    }

    // MARK: Send, and the bar confirms

    func testAnAskIsSentAndTheBarGetsOnlyItsRow() async throws {
        let requests = ReservationSeed.requestStore()
        let me = "user-9f3c2a71"
        let mine = model(tables(), requests, as: me, name: "Ben Example")
        XCTAssertEqual(mine.myFirstName, "Ben")

        let request = try await sent(mine, Reservations.Ask(partner: juniper, startsAt: asked, partySize: 6, firstName: "Ben Example",
                                                            note: "  A birthday, nothing fancy.  ", planId: "plan-77aa01"))
        XCTAssertEqual(request.status, .requested)
        XCTAssertEqual(request.requestedBy, me)
        XCTAssertEqual(request.firstName, "Ben", "a whole name typed by habit isn't handed to the bar")
        XCTAssertEqual(request.note, "A birthday, nothing fancy.")
        XCTAssertEqual(request.expiresAt, ReservationSeed.now.addingTimeInterval(24 * 3600))
        XCTAssertEqual(mine.asks, [request])
        XCTAssertEqual(mine.changes, 1)

        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk, [PartnerDeskRow(id: request.id, firstName: "Ben", partySize: 6, time: asked,
                                             note: "A birthday, nothing fancy.", slotLabel: nil, status: .requested)])
        let told = String(decoding: try JSONEncoder().encode(desk), as: UTF8.self)
        XCTAssertFalse(told.contains(me), "never who asked")
        XCTAssertFalse(told.contains("plan-77aa01"), "never the plan")
        XCTAssertFalse(told.contains("Example"), "never the rest of the name")
        let other = await requests.desk(partnerId: ReservationSeed.lowTide.id)
        XCTAssertEqual(other, [], "another bar hears nothing")
    }

    func testWhatCantBeAskedSaysWhyAndIsNotKept() async throws {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        let tooMany = await mine.ask(theAsk(party: 11))
        XCTAssertEqual(tooMany, .failure(.partyTooLarge(largest: 10)))
        let closed = await mine.ask(theAsk(time: at(14, 15)))
        XCTAssertEqual(closed, .failure(.outsideHours))
        let tooSoon = await mine.ask(theAsk(time: at(12, 13, 30)))
        XCTAssertEqual(tooSoon, .failure(.tooSoon))
        var nameless = theAsk()
        nameless.firstName = "   "
        let noName = await mine.ask(nameless)
        XCTAssertEqual(noName, .failure(.noName))
        var lantern = theAsk()
        lantern.partner = ReservationSeed.paperLantern
        let notTaking = await mine.ask(lantern)
        XCTAssertEqual(notTaking, .failure(.notTaking))
        let kept = await requests.everything()
        XCTAssertEqual(kept, [])
        XCTAssertEqual(mine.asks, [])
        XCTAssertEqual(mine.changes, 0)
        // Each is a plain fact about the bar.
        XCTAssertEqual(ReservationCopy.line(for: .partyTooLarge(largest: 10), partner: juniper), "Juniper Room takes tables of up to 10.")
        // A plan has one ask out at a time.
        _ = try await sent(mine)
        let again = await mine.ask(theAsk(time: at(14, 23)))
        XCTAssertEqual(again, .failure(.notNow))
    }

    func testASetTimeIsAskedAsItsOwn() async throws {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        let slot = ReservationSeed.crawlSlot
        let found = await mine.slots(at: juniper, on: at(16, 0))
        XCTAssertEqual(found, [slot])
        let otherDay = await mine.slots(at: juniper, on: at(14, 0))
        XCTAssertEqual(otherDay, [])
        let request = try await sent(mine, theAsk(party: 8, time: slot.startsAt, note: nil, plan: nil, slot: slot))
        XCTAssertEqual(request.slotId, slot.id)
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.first?.slotLabel, "West Village crawl, stop 2")
        let tooMany = await mine.ask(theAsk(party: 9, time: slot.startsAt, plan: nil, slot: slot))
        XCTAssertEqual(tooMany, .failure(.partyTooLarge(largest: 8)))
    }

    /// The whole of it: you ask, the plan says so to everyone on it, the bar confirms, and the table is
    /// a reservation on the plan that your friend sees too.
    func testTheBarConfirmsAndTheTableIsOnThePlanForEveryone() async throws {
        let requests = ReservationSeed.requestStore()
        let store = tables()
        let mine = model(store, requests), friend = model(store, requests, as: ReservationSeed.jo, name: ReservationSeed.jo)
        mine.listen()
        friend.listen()

        let request = try await sent(mine)
        // Before the bar answers: no table, and the plan's page says the ask is out, to both.
        let noTable = await mine.sight(onPlan: myPlan.id)
        XCTAssertNil(noTable)
        let myCard = await standing(mine, myPlan)
        XCTAssertEqual(myCard?.card?.statusLine, "Asked Juniper Room for 10:30 PM")
        XCTAssertEqual(myCard?.card?.bookedLine, "You asked through Lore")
        XCTAssertEqual(myCard?.isAsker, true)
        let theirCard = await standing(friend, theirPlan)
        XCTAssertEqual(theirCard?.card?.statusLine, "Asked Juniper Room for 10:30 PM")
        XCTAssertEqual(theirCard?.card?.bookedLine, "Ben asked through Lore")
        XCTAssertEqual(theirCard?.isAsker, false)

        // The bar says yes, on the same store. Nobody on the guest's side does anything.
        let before = friend.changes
        try await bar(requests, .confirm, on: request.id)
        await wait(for: "the asker's phone putting the table on the plan") { await mine.sight(onPlan: self.myPlan.id) != nil }
        await wait(for: "the friend's page hearing of it") { friend.changes > before }

        let table = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(table.reservation.id, "lore-" + request.id)
        XCTAssertEqual(table.reservation.provider, .lore)
        XCTAssertEqual(table.reservation.venue.name, "Juniper Room")
        XCTAssertEqual(table.reservation.startsAt, asked)
        XCTAssertEqual(table.reservation.partySize, 6)
        XCTAssertEqual(table.reservation.bookedBy, you)
        XCTAssertNil(table.reservation.notes, "the note was written for the bar, not for the plan")
        XCTAssertFalse(table.reservation.confirmation.hasPrivateDetails)
        XCTAssertEqual(table.request?.status, .confirmed)
        XCTAssertEqual(table.card.statusLine, "Confirmed for 10:30 PM")
        XCTAssertEqual(mine.mine.map(\.id), ["lore-" + request.id])

        let theirs = try found(await friend.sight(onPlan: myPlan.id))
        XCTAssertEqual(theirs.reservation.startsAt, asked)
        XCTAssertEqual(theirs.card.title, "Table for 6 at Juniper Room")
        XCTAssertEqual(theirs.card.statusLine, "Confirmed for 10:30 PM")
        XCTAssertFalse(theirs.card.canChange, "only the person who asked changes it")
        XCTAssertFalse(theirs.reservation.confirmation.hasPrivateDetails)
        // One table, however many times the pages read it.
        try await mine.settle(found(await requests.everything().first))
        _ = await mine.planAsk(on: myPlan)
        let all = try await store.reservations(for: you)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.revision, 1)
    }

    // MARK: Offer and accept

    func testTheBarOffersAnotherTimeAndThatWorks() async throws {
        let requests = ReservationSeed.requestStore()
        let store = tables()
        let mine = model(store, requests), friend = model(store, requests, as: ReservationSeed.jo)
        let request = try await sent(mine)
        try await bar(requests, .offer(time: at(14, 22, 45), note: "The back booth is free then."), on: request.id)

        let offer = try found(await standing(mine, myPlan))
        XCTAssertEqual(offer.request.status, .alternateOffered)
        XCTAssertEqual(offer.line, "Juniper Room can do 10:45 PM instead")
        XCTAssertEqual(offer.request.venueNote, "The back booth is free then.")
        let theirs = await standing(friend, theirPlan)
        XCTAssertEqual(theirs?.card?.statusLine, "Juniper Room can do 10:45 PM instead", "everyone on the plan reads it")
        let none = await mine.sight(onPlan: myPlan.id)
        XCTAssertNil(none, "an offer is not a table")

        // Only the person who asked can say yes, and only to their own side's steps.
        let notTheirs = await friend.answer(.acceptOffer, on: offer.request)
        XCTAssertEqual(notTheirs, .failure(.notYourStep))
        let notAGuests = await mine.answer(.confirm, on: offer.request)
        XCTAssertEqual(notAGuests, .failure(.notYourStep))

        let taken = await mine.answer(.acceptOffer, on: offer.request)
        guard case .success(let confirmed) = taken else { return XCTFail("\(taken)") }
        XCTAssertEqual(confirmed.status, .confirmed)
        XCTAssertEqual(confirmed.requestedFor, at(14, 22, 45))
        let table = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(table.reservation.startsAt, at(14, 22, 45), "confirmed at the offered time")
        XCTAssertEqual(table.card.statusLine, "Confirmed for 10:45 PM")
        let friends = try found(await friend.sight(onPlan: myPlan.id))
        XCTAssertEqual(friends.reservation.startsAt, at(14, 22, 45))
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.status), [.confirmed], "and the bar's desk says so")
    }

    func testNoThanksEndsTheAsk() async throws {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        let request = try await sent(mine)
        let offer = try await bar(requests, .offer(time: at(14, 22, 45), note: nil), on: request.id)
        let result = await mine.answer(.turnDownOffer, on: offer)
        guard case .success(let ended) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(ended.status, .withdrawn)
        let card = await standing(mine, myPlan)
        XCTAssertNil(card, "an ask taken back has nothing to show")
        // The plan can ask again.
        guard case .open(let partner, let startsAt) = await mine.planAsk(on: myPlan) else { return XCTFail("no way to ask again") }
        XCTAssertEqual(partner, juniper)
        XCTAssertEqual(startsAt, asked, "it starts from when the plan is at the bar")
        let table = await mine.sight(onPlan: myPlan.id)
        XCTAssertNil(table)
    }

    // MARK: Can't do it

    func testTheBarCantAndEveryoneReadsThat() async throws {
        let requests = ReservationSeed.requestStore()
        let store = tables()
        let mine = model(store, requests), friend = model(store, requests, as: ReservationSeed.jo)
        friend.listen()
        let request = try await sent(mine)
        let before = friend.changes
        try await bar(requests, .cantDo(note: "A full house on Thursday."), on: request.id)
        await wait(for: "the friend's page hearing the bar's answer") { friend.changes > before }

        let card = try found(await standing(mine, myPlan))
        XCTAssertEqual(card.line, "Juniper Room can't do 10:30 PM")
        XCTAssertEqual(card.request.venueNote, "A full house on Thursday.")
        let theirs = await standing(friend, theirPlan)
        XCTAssertEqual(theirs?.card?.statusLine, "Juniper Room can't do 10:30 PM")
        let table = await mine.sight(onPlan: myPlan.id)
        XCTAssertNil(table)
        XCTAssertEqual(mine.mine, [])
        // Nothing more happens to it, and a new ask is a new request.
        let late = await mine.answer(.withdraw, on: card.request)
        XCTAssertEqual(late, .failure(.closed))
        let again = try await sent(mine, theAsk(time: at(14, 21)))
        XCTAssertNotEqual(again.id, request.id)
        let now = await standing(mine, myPlan)
        XCTAssertEqual(now?.line, "Asked Juniper Room for 9 PM", "the plan shows the ask that is out")
    }

    // MARK: Expiry

    func testAnAskNobodyAnsweredLapses() async throws {
        let requests = ReservationSeed.requestStore()
        let store = tables()
        let clock = Clock()
        let mine = model(store, requests, clock: clock), friend = model(store, requests, as: ReservationSeed.jo, clock: clock)
        let request = try await sent(mine)
        XCTAssertEqual(ReservationCopy.requestAnswerBy(request, venue: juniper.name, calendar: calendar),
                       "Juniper Room has until Wed, Jan 13 \u{00B7} 12 PM to answer.")

        clock.now = request.expiresAt.addingTimeInterval(-60)
        let still = await standing(mine, myPlan)
        XCTAssertEqual(still?.request.status, .requested)

        // The clock's step is taken by whoever reads it next. Here that is the friend.
        clock.now = request.expiresAt
        let theirs = await standing(friend, theirPlan)
        XCTAssertNil(theirs, "a friend is told nothing about an ask nobody answered")
        let kept = await requests.everything()
        XCTAssertEqual(kept.first?.status, .expired)
        XCTAssertEqual(kept.first?.history.last?.side, .clock)

        let card = try found(await standing(mine, myPlan))
        XCTAssertEqual(card.line, "No answer from Juniper Room about 10:30 PM")
        let table = await mine.sight(onPlan: myPlan.id)
        XCTAssertNil(table)
        // The bar's yes, after the time to answer, is not taken.
        do {
            try await bar(requests, .confirm, on: request.id, at: clock.now)
            XCTFail("a lapsed request was confirmed")
        } catch {
            XCTAssertEqual(error as? ReservationRequestProblem, .closed)
        }
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.status), [.expired])
    }

    // MARK: A second viewer on the plan

    /// Jo is in, and didn't ask. What the plan's page gives Jo for each place a request can stand.
    func testASecondViewerOnThePlanSeesEachStatus() async {
        let expected: [ReservationRequestStatus: String?] = [
            .requested: "Asked Juniper Room for 10:30 PM",
            .confirmed: "Confirmed for 10:30 PM",
            .alternateOffered: "Juniper Room can do 10:45 PM instead",
            .cantDo: "Juniper Room can't do 10:30 PM",
            .cancelledByVenue: "Juniper Room had to cancel",
            .withdrawn: nil,
            .expired: nil,
        ]
        XCTAssertEqual(expected.count, ReservationRequestStatus.allCases.count)
        for status in ReservationRequestStatus.allCases {
            let requests = ReservationSeed.requestStore([ReservationSeed.request(status)])
            let friend = model(tables(), requests, as: ReservationSeed.jo)
            let sight = await standing(friend, theirPlan)
            XCTAssertEqual(sight?.card?.statusLine, expected[status] ?? nil, "\(status)")
            XCTAssertEqual(sight?.isAsker ?? false, false)
            if let card = sight?.card {
                XCTAssertEqual(card.bookedLine, "Ben asked through Lore", "\(status)")
                XCTAssertFalse(card.canChange, "\(status)")
            }
            // Jo is never offered the way to ask: the plan is not Jo's.
            if case .open = await friend.planAsk(on: theirPlan) { XCTFail("\(status): a friend was offered the ask") }
            // Someone who isn't you can't take a step on it.
            let step = await friend.answer(.withdraw, on: ReservationSeed.request(status))
            XCTAssertEqual(step, .failure(.notYourStep), "\(status)")
            // And you, who asked, always read where it stands, unless you took it back.
            let mine = await standing(model(tables(), requests), myPlan)
            XCTAssertEqual(mine != nil, status != .withdrawn, "\(status)")
        }
    }

    // MARK: The plan's page

    func testThePlanOffersTheAskToItsOwnerAtAPartnerBar() async {
        let requests = ReservationSeed.requestStore()
        let clock = Clock()
        let mine = model(tables(), requests, clock: clock)
        guard case .open(let partner, let startsAt) = await mine.planAsk(on: myPlan) else { return XCTFail("no row") }
        XCTAssertEqual(partner, juniper)
        XCTAssertEqual(startsAt, asked, "when the plan is at Juniper Room")
        // Not to a friend on the plan, and not on a plan with no partner bar on it.
        let friends = await model(tables(), requests, as: ReservationSeed.jo).planAsk(on: theirPlan)
        XCTAssertNil(friends)
        let carbone = await mine.planAsk(on: ReservationPlanShots.invite(ReservationSeed.planCarbone))
        XCTAssertNil(carbone)
        // Nor once the night has been.
        clock.now = at(16, 12)
        let over = await mine.planAsk(on: myPlan)
        XCTAssertNil(over)
    }

    func testTheStripDrawsTheAskWhereTheTableWouldBe() {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        func strip(_ flags: ReservationFlags, knownAsk: ReservationPlanAsk?) -> CGFloat {
            height(ReservationPlanStrip(plan: myPlan, now: { ReservationSeed.now }, calendar: calendar)
                .environment(\.reservationPlanSetting,
                             ReservationPlanSetting(flags: flags, model: mine, plans: ReservationPlanShots.offlinePlans(), knownAsk: knownAsk)))
        }
        let open = ReservationPlanAsk.open(partner: juniper, startsAt: asked)
        let out = ReservationPlanAsk.standing(ReservationRequestShots.sight(ReservationSeed.request(.requested)))
        XCTAssertGreaterThan(strip(.allOn, knownAsk: open), 40, "Request a table")
        XCTAssertGreaterThan(strip(.allOn, knownAsk: out), 40, "where the ask stands")
        // Requests on their own flag: on without reservations on plans, it still draws.
        let onlyRequests = ReservationFlags(importing: false, onPlans: false, reminders: false, requests: true)
        XCTAssertGreaterThan(strip(onlyRequests, knownAsk: open), 40)
        // And off with everything else on, it doesn't.
        let noRequests = ReservationFlags(importing: true, onPlans: true, reminders: true, requests: false)
        XCTAssertLessThanOrEqual(strip(noRequests, knownAsk: open), 1)
        XCTAssertLessThanOrEqual(strip(.allOn, knownAsk: nil), 1, "nothing before the first read")
        // An ask taken back has no card.
        let gone = ReservationPlanAsk.standing(ReservationRequestShots.sight(ReservationSeed.request(.withdrawn)))
        XCTAssertLessThanOrEqual(strip(.allOn, knownAsk: gone), 1)
    }

    // MARK: A confirmed table, changed and cancelled

    /// Asking to change a confirmed table never costs anyone the table they had.
    func testTheTableStandsWhileAChangeIsAskedFor() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let store = ReservationSeed.store()
        let mine = model(store, requests), friend = model(store, requests, as: ReservationSeed.jo)
        mine.listen()
        let id = "seed-request-juniper"

        let table = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(table.reservation.id, "seed-lore")
        let went = await mine.askToChange(table.reservation, startsAt: at(14, 23), partySize: nil)
        XCTAssertTrue(went)
        let during = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(during.reservation.startsAt, asked, "the table is as it was")
        XCTAssertEqual(during.reservation.revision, 1)
        XCTAssertEqual(during.request?.status, .requested)
        XCTAssertEqual(during.card.statusLine, "Asked Juniper Room for 11 PM")
        XCTAssertEqual(ReservationCopy.requestKeeps(try XCTUnwrap(during.request), venue: juniper.name, calendar: calendar),
                       "Your table for 10:30 PM stays until they answer.")
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.first?.time, at(14, 23), "the bar is asked about the new time")

        // The bar can't: the table is still the table, for you and for Jo.
        var before = mine.changes
        try await bar(requests, .cantDo(note: nil), on: id)
        await wait(for: "the bar's answer reaching the asker") { mine.changes > before }
        let after = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(after.reservation.startsAt, asked)
        XCTAssertEqual(after.reservation.status, .booked)
        XCTAssertEqual(after.reservation.revision, 1, "nothing about the table changed, so nobody is told anything")
        XCTAssertEqual(after.request?.status, .confirmed)
        XCTAssertEqual(ReservationCopy.requestKeeps(try XCTUnwrap(after.request), venue: juniper.name, calendar: calendar),
                       "Juniper Room can't do 11 PM. Your table is still 10:30 PM.")
        let theirs = try found(await friend.sight(onPlan: myPlan.id))
        XCTAssertEqual(theirs.reservation.startsAt, asked)
        XCTAssertEqual(theirs.reservation.revision, 1)
        XCTAssertEqual(theirs.card.statusLine, "Confirmed for 10:30 PM", "Jo reads a confirmed table, and nothing about the ask")

        // Asked again, and this time the bar says yes: now the table moves, once.
        let again = await mine.askToChange(after.reservation, startsAt: at(14, 23), partySize: 8)
        XCTAssertTrue(again)
        before = mine.changes
        try await bar(requests, .confirm, on: id)
        await wait(for: "the table moving") {
            (try? await store.reservation(onPlan: self.myPlan.id, viewer: self.you))?.startsAt == self.at(14, 23)
        }
        let moved = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(moved.reservation.id, "seed-lore", "the same reservation")
        XCTAssertEqual(moved.reservation.partySize, 8)
        XCTAssertEqual(moved.reservation.revision, 2)
        XCTAssertEqual(moved.card.statusLine, "Confirmed for 11 PM")
        let told = try found(await friend.sight(onPlan: myPlan.id))
        XCTAssertEqual(told.reservation.startsAt, at(14, 23))
        XCTAssertTrue(told.card.isNewToViewer)
        XCTAssertEqual(told.card.statusLine, "Moved to 11 PM", "and Jo is told it moved, once")
    }

    func testThatWorksOnAnOfferForAConfirmedTable() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let store = ReservationSeed.store()
        let mine = model(store, requests)
        let table = try found(await mine.sight(onPlan: myPlan.id))
        _ = await mine.askToChange(table.reservation, startsAt: at(14, 23), partySize: nil)
        let offer = try await bar(requests, .offer(time: at(14, 23, 15), note: nil), on: "seed-request-juniper")
        let during = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(during.card.statusLine, "Juniper Room can do 11:15 PM instead")
        XCTAssertEqual(during.reservation.startsAt, asked)

        let result = await mine.answer(.acceptOffer, on: offer)
        guard case .success = result else { return XCTFail("\(result)") }
        let moved = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertEqual(moved.reservation.startsAt, at(14, 23, 15))
        XCTAssertEqual(moved.reservation.id, "seed-lore")
        XCTAssertEqual(moved.request?.status, .confirmed)
    }

    func testCancellingALoreTableTellsTheBar() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let store = ReservationSeed.store()
        let mine = model(store, requests)
        let table = try found(await mine.sight(onPlan: myPlan.id))
        let cancelled = await mine.cancel(table.reservation)
        XCTAssertEqual(cancelled?.status.isCancelled, true)
        let kept = await requests.everything()
        XCTAssertEqual(kept.first?.status, .withdrawn, "Juniper Room is told")
        XCTAssertEqual(kept.first?.history.last?.side, .guest)
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.status), [.withdrawn])
        XCTAssertEqual(ReservationCopy.deskStatus(.withdrawn), "Taken back by the guest")
        let after = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertTrue(after.reservation.status.isCancelled, "it stays on the plan, cancelled")
        // A friend can't cancel it, and the bar hears nothing from them.
        let second = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let friend = model(ReservationSeed.store(), second, as: ReservationSeed.jo)
        let theirs = try found(await friend.sight(onPlan: myPlan.id))
        let refused = await friend.cancel(theirs.reservation)
        XCTAssertNil(refused)
        let untouched = await second.everything()
        XCTAssertEqual(untouched.first?.status, .confirmed)
    }

    func testCancellingWithAnOfferOutTurnsItDownThenTakesTheTableBack() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let mine = model(ReservationSeed.store(), requests)
        let table = try found(await mine.sight(onPlan: myPlan.id))
        _ = await mine.askToChange(table.reservation, startsAt: at(14, 23), partySize: nil)
        try await bar(requests, .offer(time: at(14, 23, 15), note: nil), on: "seed-request-juniper")
        let cancelled = await mine.cancel(table.reservation)
        XCTAssertEqual(cancelled?.status.isCancelled, true)
        let kept = await requests.everything()
        XCTAssertEqual(kept.first?.status, .withdrawn)
        XCTAssertEqual(kept.first?.history.suffix(2).map(\.status), [.withdrawn, .withdrawn])
        XCTAssertNil(kept.first.flatMap(ReservationRequestRules.standingTable))
    }

    func testTheBarCancelsAndThePlanSaysSo() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let store = ReservationSeed.store()
        let mine = model(store, requests), friend = model(store, requests, as: ReservationSeed.jo)
        mine.listen()
        try await bar(requests, .cancel(note: "A private event came in. Sorry."), on: "seed-request-juniper")
        await wait(for: "the table being cancelled on the plan") {
            (try? await store.reservation(onPlan: self.myPlan.id, viewer: self.you))?.status.isCancelled == true
        }
        let after = try found(await mine.sight(onPlan: myPlan.id))
        XCTAssertTrue(after.reservation.status.isCancelled)
        XCTAssertEqual(after.request?.status, .cancelledByVenue)
        XCTAssertEqual(after.request?.venueNote, "A private event came in. Sorry.")
        let theirs = try found(await friend.sight(onPlan: myPlan.id))
        XCTAssertTrue(theirs.reservation.status.isCancelled, "Jo's page says it is cancelled too")
        XCTAssertEqual(ReservationCopy.requestLine(ReservationSeed.request(.cancelledByVenue), venue: juniper.name, calendar: calendar),
                       "Juniper Room had to cancel")
    }

    /// The table is kept in step on the asker's phone only: a friend's phone never makes a reservation
    /// out of somebody else's request.
    func testOnlyTheAskersPhoneKeepsTheTable() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let store = tables()
        let friend = model(store, requests, as: ReservationSeed.jo)
        await friend.settle(ReservationSeed.request(.confirmed))
        _ = await friend.planAsk(on: theirPlan)
        let none = try await store.reservations(for: ReservationSeed.jo)
        XCTAssertEqual(none, [])
        let mine = model(store, requests)
        await mine.settle(ReservationSeed.request(.confirmed))
        let made = try await store.reservations(for: you)
        XCTAssertEqual(made.map(\.id), ["lore-seed-request-juniper"])
        // A request that never had a table makes none.
        let other = tables()
        await model(other, requests).settle(ReservationSeed.request(.requested))
        await model(other, requests).settle(ReservationSeed.request(.cantDo))
        let still = try await other.reservations(for: you)
        XCTAssertEqual(still, [])
    }

    // MARK: Log out

    func testLogOutForgetsWhatWasAsked() async throws {
        let requests = ReservationSeed.requestStore()
        let mine = model(tables(), requests)
        _ = try await sent(mine)
        XCTAssertEqual(mine.asks.count, 1)
        await mine.clear().value
        XCTAssertEqual(mine.asks, [])
    }

    // MARK: Screens

    func testEveryPartFiveScreenIsListedAndDraws() {
        XCTAssertEqual(ReservationShotNames.problems(in: ReservationRequestShots.names), [])
        XCTAssertTrue(ReservationRequestShots.names.allSatisfy(ReservationShot.screens.contains))
        XCTAssertEqual(Set(ReservationShot.screens).count, ReservationShot.screens.count, "no name twice")
        // Section 18's ten, and the plan's page before and after asking.
        for name in ["reservation-request", "reservation-request-slot", "reservation-request-sent", "reservation-request-confirmed",
                     "reservation-request-offer", "reservation-request-cant", "reservation-request-expired", "reservation-desk",
                     "reservation-live", "reservation-place-row", "reservation-plan-ask", "reservation-plan-asked"] {
            XCTAssertTrue(ReservationRequestShots.names.contains(name), name)
            XCTAssertTrue(ReservationRequestShots.names.contains(name + "-dark"), name)
        }
        XCTAssertEqual(ReservationRequestShots.names.count, 24)
        for name in ReservationRequestShots.names {
            XCTAssertGreaterThan(height(ReservationShot(name: name)), 100, name)
        }
    }

    /// What the screenshots stand on is what the store and the rules really say.
    func testTheScreenshotDataIsWhatThePagesWouldRead() async throws {
        // The desk's first drawing is the store's own answer.
        let desk = await ReservationSeed.requestStore(ReservationRequestShots.deskRequests).desk(partnerId: juniper.id)
        XCTAssertEqual(ReservationRequestShots.deskRows, desk)
        XCTAssertEqual(Set(desk.map(\.status)), [.requested, .alternateOffered, .confirmed])
        XCTAssertEqual(desk.compactMap(\.slotLabel), ["West Village crawl, stop 2"])
        // The plan's page before asking, and after.
        let before = await ReservationRequestShots.model().planAsk(on: myPlan)
        XCTAssertEqual(before, .open(partner: juniper, startsAt: asked))
        let requested = ReservationSeed.request(.requested)
        let after = await ReservationRequestShots.model(requests: ReservationSeed.requestStore([requested])).planAsk(on: myPlan)
        XCTAssertEqual(after, .standing(ReservationRequestShots.sight(requested)))
        // The place page's bar is the place screens' own invented venue, and takes requests.
        let place = await ReservationRequestShots.placeModel().partner(venueId: PlaceShots.juniper.id)
        XCTAssertEqual(place, ReservationRequestShots.placePartner)
        XCTAssertEqual(place?.name, "Juniper Room")
        // Each status page says what the rules say.
        XCTAssertEqual(ReservationRequestShots.sight(ReservationSeed.request(.expired)).line, "No answer from Juniper Room about 10:30 PM")
        XCTAssertEqual(ReservationRequestShots.sight(ReservationSeed.request(.cantDo)).line, "Juniper Room can't do 10:30 PM")
        // The request page opens on a time that can be asked.
        XCTAssertNil(ReservationRequestRules.asking(time: asked, partySize: 6, now: ReservationSeed.now, partner: juniper, calendar: calendar))
        XCTAssertNil(ReservationRequestRules.asking(time: ReservationSeed.crawlSlot.startsAt, partySize: 8, now: ReservationSeed.now,
                                                    partner: juniper, slot: ReservationSeed.crawlSlot, calendar: calendar))
    }

    /// The Debug demo: the guest's page and the bar's desk on one store.
    func testTheLiveDemoIsOneStoreForBothSides() async throws {
        let requests = ReservationSeed.requestStore([ReservationSeed.request(.requested)])
        let mine = model(tables(), requests)
        mine.listen()
        let before = mine.changes
        // A tap on the desk...
        try await bar(requests, .offer(time: at(14, 22, 45), note: nil), on: "seed-request-juniper")
        await wait(for: "the guest's side hearing the desk") { mine.changes > before }
        // ...is on the guest's page, and "That works" there is on the desk.
        let sight = try found(await mine.sight(of: ReservationSeed.request(.requested), partner: juniper))
        XCTAssertEqual(sight.request.status, .alternateOffered)
        _ = await mine.answer(.acceptOffer, on: sight.request)
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.status), [.confirmed])
        XCTAssertEqual(desk.first?.time, at(14, 22, 45))
    }
}
