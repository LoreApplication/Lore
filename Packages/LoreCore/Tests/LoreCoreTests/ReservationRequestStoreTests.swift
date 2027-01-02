import XCTest
@testable import LoreCore

/// Part 5 of docs/universe/reservations.md, section 12: the one store the guest and the bar both act
/// on. `changes()` is what makes a status live, so it is checked in order and for more than one
/// listener, and two answers racing must leave one winner.
final class ReservationRequestStoreTests: XCTestCase {
    private typealias Rules = ReservationRequestRules
    private let juniper = ReservationSeed.juniperRoom
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }
    private var made: Date { ReservationSeed.requestedAt }
    private var soon: Date { at(12, 10, 40) }
    private var asked: Date { at(14, 22, 30) }

    private func draft(_ id: String = "r1", partner: ReservablePartner = ReservationSeed.juniperRoom, plan: String? = "plan-1",
                       by user: String = "you", name: String = "Ben", party: Int = 6, time: Date? = nil,
                       slot: ReservableSlot? = nil, note: String? = nil) -> ReservationRequest {
        Rules.draft(id: id, partner: partner, slot: slot, planId: plan, requestedBy: user, firstName: name, partySize: party,
                    requestedFor: time ?? asked, note: note)
    }

    @discardableResult
    private func ask(_ store: InMemoryReservationRequestStore, _ draft: ReservationRequest, at now: Date? = nil) async throws -> ReservationRequest {
        try await store.send(.request, on: nil, draft: draft, by: .guest, at: now ?? made)
    }

    private func problem(_ work: () async throws -> ReservationRequest) async -> ReservationRequestProblem? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? ReservationRequestProblem
        }
    }

    /// The next `count` things a listener is told.
    private func next(_ count: Int, of stream: AsyncStream<ReservationRequest>) async -> [ReservationRequest] {
        var out: [ReservationRequest] = []
        for await request in stream {
            out.append(request)
            if out.count == count { break }
        }
        return out
    }

    // MARK: Guest and bar, on one store

    func testTheGuestAsksAndTheBarAnswersOnTheSameStore() async throws {
        let store = ReservationSeed.requestStore()
        let sent = try await ask(store, draft(note: "A birthday, nothing fancy."))
        XCTAssertEqual(sent.status, .requested)

        // The bar's inbox has it, as a row.
        let inbox = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(inbox, [PartnerDeskRow(id: "r1", firstName: "Ben", partySize: 6, time: asked,
                                              note: "A birthday, nothing fancy.", slotLabel: nil, status: .requested)])

        // The bar answers with the row's id, and the guest reads the answer.
        let confirmed = try await store.send(.confirm, on: inbox[0].id, draft: nil, by: .venue, at: soon)
        XCTAssertEqual(confirmed.status, .confirmed)
        let mine = try await store.requests(for: "you")
        XCTAssertEqual(mine, [confirmed])
        let onPlan = try await store.request(onPlan: "plan-1")
        XCTAssertEqual(onPlan, confirmed)
        let desk = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.status), [.confirmed])
        // Nobody else's list has it.
        let theirs = try await store.requests(for: "someone-else")
        XCTAssertEqual(theirs, [])
        let elsewhere = try await store.request(onPlan: "plan-2")
        XCTAssertNil(elsewhere)
    }

    func testOfferAndAcceptGoThroughTheStore() async throws {
        let store = ReservationSeed.requestStore()
        try await ask(store, draft())
        let offer = try await store.send(.offer(time: at(14, 22, 45), note: "The back booth is free then."), on: "r1", draft: nil,
                                         by: .venue, at: soon)
        XCTAssertEqual(offer.status, .alternateOffered)
        let desk = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.first?.time, at(14, 22, 45), "the bar's row shows the time now on the table: its own offer")
        let taken = try await store.send(.acceptOffer, on: "r1", draft: nil, by: .guest, at: at(12, 11))
        XCTAssertEqual(taken.status, .confirmed)
        XCTAssertEqual(taken.requestedFor, at(14, 22, 45))
        let kept = await store.everything()
        XCTAssertEqual(kept, [taken])
    }

    func testTheStoreRefusesWhatTheRulesRefuse() async throws {
        let store = ReservationSeed.requestStore()
        try await ask(store, draft())
        let before = await store.everything()
        // The guest can't confirm their own table, and the bar can't take the ask back.
        let a = await problem { try await store.send(.confirm, on: "r1", draft: nil, by: .guest, at: self.soon) }
        XCTAssertEqual(a, .notYourStep)
        let b = await problem { try await store.send(.withdraw, on: "r1", draft: nil, by: .venue, at: self.soon) }
        XCTAssertEqual(b, .notYourStep)
        let c = await problem { try await store.send(.acceptOffer, on: "r1", draft: nil, by: .guest, at: self.soon) }
        XCTAssertEqual(c, .notNow)
        let d = await problem { try await store.send(.confirm, on: "no-such", draft: nil, by: .venue, at: self.soon) }
        XCTAssertEqual(d, .notFound)
        let e = await problem { try await store.send(.confirm, on: nil, draft: nil, by: .venue, at: self.soon) }
        XCTAssertEqual(e, .notFound)
        let after = await store.everything()
        XCTAssertEqual(after, before, "a refused step changes nothing")
    }

    func testWhatCantBeAsked() async throws {
        let store = ReservationSeed.requestStore()
        let tooMany = await problem { try await self.ask(store, self.draft(party: 11)) }
        XCTAssertEqual(tooMany, .partyTooLarge(largest: 10))
        let closed = await problem { try await self.ask(store, self.draft(time: self.at(14, 15))) }
        XCTAssertEqual(closed, .outsideHours)
        let notTaking = await problem { try await self.ask(store, self.draft(partner: ReservationSeed.paperLantern)) }
        XCTAssertEqual(notTaking, .notTaking)
        let stranger = ReservablePartner(id: "not-a-partner", name: "Dante", takesRequests: true, opensAt: 0, closesAt: 1_440, largestParty: 20)
        let unknown = await problem { try await self.ask(store, self.draft(partner: stranger)) }
        XCTAssertEqual(unknown, .notFound, "a bar the store doesn't know can't be asked, whatever the draft says")
        let noName = await problem { try await self.ask(store, self.draft(name: "  ")) }
        XCTAssertEqual(noName, .noName)
        let noOne = await problem { try await self.ask(store, self.draft(by: " ")) }
        XCTAssertEqual(noOne, .notFound)
        let byTheBar = await problem { try await store.send(.request, on: nil, draft: self.draft(), by: .venue, at: self.made) }
        XCTAssertEqual(byTheBar, .notYourStep)
        let named = await problem { try await store.send(.request, on: "r1", draft: self.draft(), by: .guest, at: self.made) }
        XCTAssertEqual(named, .notNow, "a new ask names no request")
        let nothing = await store.everything()
        XCTAssertEqual(nothing, [], "nothing refused was kept")
        let inbox = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(inbox, [])
    }

    /// The shared store in this phase has no bars at all, so nothing can be asked of anyone.
    func testAStoreWithNoBarsTakesNothing() async {
        let store = InMemoryReservationRequestStore()
        let partners = await store.partners()
        XCTAssertEqual(partners, [])
        let refused = await problem { try await self.ask(store, self.draft()) }
        XCTAssertEqual(refused, .notFound)
        let kept = await store.everything()
        XCTAssertEqual(kept, [])
    }

    func testAPlanHasOneAskOutAtATime() async throws {
        let store = ReservationSeed.requestStore()
        try await ask(store, draft("r1"))
        let second = await problem { try await self.ask(store, self.draft("r2")) }
        XCTAssertEqual(second, .notNow)
        let again = await problem { try await self.ask(store, self.draft("r1", plan: "plan-9")) }
        XCTAssertEqual(again, .alreadySent, "an id is used once")
        // Another plan, and an ask with no plan at all, are their own.
        try await ask(store, draft("r3", plan: "plan-2"))
        try await ask(store, draft("r4", plan: nil))
        try await ask(store, draft("r5", plan: nil))
        // Once the first is closed, the plan can ask again, and the plan's page shows the open one.
        _ = try await store.send(.cantDo(note: nil), on: "r1", draft: nil, by: .venue, at: soon)
        let closed = try await store.request(onPlan: "plan-1")
        XCTAssertEqual(closed?.status, .cantDo)
        try await ask(store, draft("r6", time: at(14, 23)), at: at(12, 11))
        let open = try await store.request(onPlan: "plan-1")
        XCTAssertEqual(open?.id, "r6")
    }

    // MARK: Set times

    func testASetTimeIsAskedForByItsId() async throws {
        let store = ReservationSeed.requestStore()
        let slot = ReservationSeed.crawlSlot
        let sent = try await ask(store, draft(party: 8, time: slot.startsAt, slot: slot))
        XCTAssertEqual(sent.slotId, slot.id)
        let inbox = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(inbox.first?.slotLabel, "West Village crawl, stop 2")
        let tooMany = await problem { try await self.ask(store, self.draft("r2", plan: nil, party: 9, time: slot.startsAt, slot: slot)) }
        XCTAssertEqual(tooMany, .partyTooLarge(largest: 8))
        let outside = await problem { try await self.ask(store, self.draft("r3", plan: nil, time: slot.endsAt, slot: slot)) }
        XCTAssertEqual(outside, .outsideSlot)
        // A set time the store doesn't have, or one that is another bar's.
        let madeUp = ReservableSlot(id: "made-up", partnerId: juniper.id, label: "Anything", startsAt: at(16, 12), endsAt: at(16, 13))
        let unknown = await problem { try await self.ask(store, self.draft("r4", plan: nil, time: self.at(16, 12, 30), slot: madeUp)) }
        XCTAssertEqual(unknown, .outsideSlot)
        let wrongBar = await problem {
            try await self.ask(store, self.draft("r5", partner: ReservationSeed.lowTide, plan: nil, time: slot.startsAt, slot: slot))
        }
        XCTAssertEqual(wrongBar, .outsideSlot)
        // A change to a set-time request stays inside the set time.
        let moved = await problem {
            try await store.send(.askToChange(time: slot.endsAt, partySize: nil), on: "r1", draft: nil, by: .guest, at: self.soon)
        }
        XCTAssertEqual(moved, .outsideSlot)
    }

    func testTheSeedsSetTimesByBarAndDay() async {
        let source = SeedSlotSource()
        let day = await source.slots(partnerId: juniper.id, on: at(16, 12))
        XCTAssertEqual(day, [ReservationSeed.crawlSlot])
        let otherDay = await source.slots(partnerId: juniper.id, on: at(15, 12))
        XCTAssertEqual(otherDay, [])
        let otherBar = await source.slots(partnerId: ReservationSeed.lowTide.id, on: at(16, 12))
        XCTAssertEqual(otherBar, [])
        let later = ReservableSlot(id: "b", partnerId: juniper.id, label: "Late set", startsAt: at(16, 23), endsAt: at(16, 23, 45))
        let two = await SeedSlotSource(slots: [later, ReservationSeed.crawlSlot]).slots(partnerId: juniper.id, on: at(16, 0))
        XCTAssertEqual(two.map(\.id), [ReservationSeed.crawlSlot.id, "b"], "soonest first")
    }

    // MARK: Live

    func testEveryListenerHearsEveryStepInOrder() async throws {
        let store = ReservationSeed.requestStore()
        let first = store.changes(), second = store.changes()
        try await ask(store, draft())
        _ = try await store.send(.offer(time: at(14, 22, 45), note: nil), on: "r1", draft: nil, by: .venue, at: soon)
        _ = try await store.send(.askToChange(time: at(14, 23), partySize: nil), on: "r1", draft: nil, by: .guest, at: at(12, 11))
        _ = try await store.send(.confirm, on: "r1", draft: nil, by: .venue, at: at(12, 11, 30))
        _ = try await store.send(.cancel(note: nil), on: "r1", draft: nil, by: .venue, at: at(12, 12))
        let expected: [ReservationRequestStatus] = [.requested, .alternateOffered, .requested, .confirmed, .cancelledByVenue]
        let a = await next(5, of: first), b = await next(5, of: second)
        XCTAssertEqual(a.map(\.status), expected)
        XCTAssertEqual(a.map(\.revision), [1, 2, 3, 4, 5])
        XCTAssertEqual(a, b, "two listeners hear the same things in the same order")
        let kept = await store.everything()
        XCTAssertEqual(a.last, kept.first)
    }

    func testARefusedStepTellsNobody() async throws {
        let store = ReservationSeed.requestStore()
        let heard = store.changes()
        try await ask(store, draft())
        _ = await problem { try await store.send(.confirm, on: "r1", draft: nil, by: .guest, at: self.soon) }
        _ = await problem { try await self.ask(store, self.draft("r2")) }
        _ = try await store.send(.confirm, on: "r1", draft: nil, by: .venue, at: soon)
        let two = await next(2, of: heard)
        XCTAssertEqual(two.map(\.status), [.requested, .confirmed], "the refused steps are not in between")
    }

    // MARK: Racing

    func testTwoAnswersRacingLeaveOneWinner() async throws {
        for round in 0..<20 {
            let store = ReservationSeed.requestStore()
            try await ask(store, draft())
            let soon = self.soon
            let answers: [ReservationRequestAction] = [.confirm, .cantDo(note: nil), .confirm, .cantDo(note: "Full."), .confirm, .confirm]
            let won = await withTaskGroup(of: ReservationRequestStatus?.self) { group -> [ReservationRequestStatus] in
                for answer in answers {
                    group.addTask { try? await store.send(answer, on: "r1", draft: nil, by: .venue, at: soon).status }
                }
                var out: [ReservationRequestStatus] = []
                for await status in group { if let status { out.append(status) } }
                return out
            }
            XCTAssertEqual(won.count, 1, "round \(round): one answer wins, the rest find it answered")
            let kept = await store.everything()
            XCTAssertEqual(kept.count, 1)
            XCTAssertEqual(kept.first?.status, won.first)
            XCTAssertEqual(kept.first?.revision, 2, "round \(round): one step was taken")
            XCTAssertEqual(kept.first?.history.count, 2)
        }
    }

    func testTheGuestTakingItBackRacesTheBarsAnswer() async throws {
        for round in 0..<20 {
            let store = ReservationSeed.requestStore()
            try await ask(store, draft())
            let soon = self.soon
            async let guest = try? store.send(.withdraw, on: "r1", draft: nil, by: .guest, at: soon)
            async let bar = try? store.send(.cantDo(note: nil), on: "r1", draft: nil, by: .venue, at: soon)
            let results = await [guest, bar].compactMap { $0 }
            XCTAssertEqual(results.count, 1, "round \(round)")
            let kept = await store.everything()
            XCTAssertEqual(kept.first?.status, results.first?.status)
            XCTAssertEqual(kept.first?.revision, 2)
        }
    }

    // MARK: The bar's side

    func testADeskListsOnlyItsOwnBar() async throws {
        let store = ReservationSeed.requestStore()
        try await ask(store, draft("j1", plan: "plan-1", by: "you", name: "Ben"))
        try await ask(store, draft("j2", plan: "plan-2", by: "sam", name: "Sam", party: 2, time: at(14, 21)))
        try await ask(store, draft("l1", partner: ReservationSeed.lowTide, plan: "plan-3", by: "ava", name: "Ava", party: 4, time: at(14, 20)))
        let juniperDesk = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(juniperDesk.map(\.id), ["j2", "j1"], "by time")
        XCTAssertEqual(juniperDesk.map(\.firstName), ["Sam", "Ben"])
        let lowTideDesk = await store.desk(partnerId: ReservationSeed.lowTide.id)
        XCTAssertEqual(lowTideDesk.map(\.id), ["l1"])
        let lantern = await store.desk(partnerId: ReservationSeed.paperLantern.id)
        XCTAssertEqual(lantern, [])
        let nobody = await store.desk(partnerId: "not-a-partner")
        XCTAssertEqual(nobody, [])
        // What is waiting on an answer comes first.
        _ = try await store.send(.cantDo(note: nil), on: "j2", draft: nil, by: .venue, at: soon)
        let after = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(after.map(\.id), ["j1", "j2"])
        XCTAssertEqual(after.map(\.status), [.requested, .cantDo])
    }

    // MARK: The clock

    func testTheClockLapsesWhatIsDue() async throws {
        let store = ReservationSeed.requestStore()
        let heard = store.changes()
        let sent = try await ask(store, draft())
        try await ask(store, draft("r2", plan: "plan-2", time: at(15, 21)), at: at(12, 20))
        let early = await store.lapse(at: sent.expiresAt.addingTimeInterval(-1))
        XCTAssertEqual(early, [])
        let due = await store.lapse(at: sent.expiresAt)
        XCTAssertEqual(due.map(\.id), ["r1"], "only the one that is due")
        XCTAssertEqual(due.first?.status, .expired)
        XCTAssertEqual(due.first?.history.last?.side, .clock)
        let again = await store.lapse(at: sent.expiresAt)
        XCTAssertEqual(again, [], "it lapses once")
        let told = await next(3, of: heard)
        XCTAssertEqual(told.map(\.status), [.requested, .requested, .expired])
        let kept = await store.everything()
        XCTAssertEqual(kept.map(\.status), [.expired, .requested])
    }

    /// An answer that comes after the time to answer finds the request lapsed: the clock's step is
    /// taken first, and everyone listening hears it.
    func testAnAnswerThatComesTooLateFindsItLapsed() async throws {
        let store = ReservationSeed.requestStore()
        let sent = try await ask(store, draft())
        let heard = store.changes()
        let late = await problem { try await store.send(.confirm, on: "r1", draft: nil, by: .venue, at: sent.expiresAt.addingTimeInterval(60)) }
        XCTAssertEqual(late, .closed)
        let kept = await store.everything()
        XCTAssertEqual(kept.first?.status, .expired)
        let told = await next(1, of: heard)
        XCTAssertEqual(told.first?.status, .expired)
        // The store's own expire step says the same thing when it is run by name.
        let second = ReservationSeed.requestStore()
        try await ask(second, draft())
        let notYet = await problem { try await second.send(.expire, on: "r1", draft: nil, by: .clock, at: self.soon) }
        XCTAssertEqual(notYet, .notDue)
        let lapsed = try await second.send(.expire, on: "r1", draft: nil, by: .clock, at: sent.expiresAt)
        XCTAssertEqual(lapsed.status, .expired)
    }

    func testAConfirmedTableStandsThroughAChangeTheBarCantDo() async throws {
        let store = ReservationSeed.requestStore([ReservationSeed.request(.confirmed)])
        let id = "seed-request-juniper"
        let ask = try await store.send(.askToChange(time: at(14, 23), partySize: nil), on: id, draft: nil, by: .guest, at: ReservationSeed.now)
        XCTAssertEqual(ask.status, .requested)
        XCTAssertEqual(Rules.standingTable(ask)?.startsAt, asked)
        let desk = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.first?.status, .requested)
        XCTAssertEqual(desk.first?.time, at(14, 23))
        let back = try await store.send(.cantDo(note: nil), on: id, draft: nil, by: .venue, at: at(12, 12, 30))
        XCTAssertEqual(back.status, .confirmed)
        XCTAssertEqual(back.requestedFor, asked)
        let after = await store.desk(partnerId: juniper.id)
        XCTAssertEqual(after.first?.status, .confirmed)
        XCTAssertEqual(after.first?.time, asked)
    }
}
