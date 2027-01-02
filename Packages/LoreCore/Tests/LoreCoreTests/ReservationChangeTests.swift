import XCTest
@testable import LoreCore

/// What follows a change to a reservation (docs/universe/reservations.md, section 13,
/// `ReservationGroup.effects`): the revision, the line the others see once, what happens to a reminder,
/// and whether the plan's first stop moves with the table. Offline: the seed's made-up reservations.
final class ReservationChangeTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now
    private let you = ReservationSeed.you

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    /// "Thursday at Carbone": yours, with the table as its first stop and a drink after.
    private func plan(id: String = ReservationSeed.planCarbone, mine: Bool = true, stops: [InviteStop]? = nil,
                      startsAt: Date? = nil) -> PlanInvite {
        let stops = stops ?? [InviteStop(name: "Carbone", at: at(14, 20), category: .dinner),
                              InviteStop(name: "Dante", at: at(14, 22), category: .drinks)]
        return PlanInvite(id: id, token: String(repeating: "0a", count: 16), title: ReservationSeed.planCarboneTitle,
                          startsAt: startsAt ?? stops.first?.at ?? at(14, 20), stops: stops, isMine: mine)
    }

    private func moved(to start: Date, from reservation: Reservation? = nil) throws -> Reservation {
        try ReservationStoreRules.changing(reservation ?? ReservationSeed.resy(), startsAt: start, partySize: nil, by: you, at: now)
    }

    private func effects(_ reservation: Reservation, plan: PlanInvite?, viewer: String? = nil) -> ReservationEffects {
        ReservationGroup.effects(of: reservation, plan: plan, viewer: viewer ?? you, calendar: calendar)
    }

    // MARK: The three changes

    func testATimeChange() throws {
        let kept = try moved(to: at(14, 20, 30))
        let out = effects(kept, plan: plan())
        XCTAssertEqual(out.revision, 2)
        XCTAssertEqual(out.lineForOthers, "Moved to 8:30 PM")
        XCTAssertEqual(out.reminder, .setAgain, "the reminder moves with the table")
        XCTAssertEqual(out.planStopMovesTo, at(14, 20, 30), "the table is the plan's first stop, and the plan is yours")
    }

    func testAPartyChange() throws {
        let kept = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: nil, partySize: 6, by: you, at: now)
        let out = effects(kept, plan: plan())
        XCTAssertEqual(out.revision, 2)
        XCTAssertEqual(out.lineForOthers, "Now a table for 6")
        XCTAssertEqual(out.reminder, .setAgain, "its words say for how many")
        XCTAssertNil(out.planStopMovesTo, "the time is as it was")
    }

    func testACancellation() throws {
        let kept = try ReservationStoreRules.cancelling(ReservationSeed.resy(), by: you, at: now)
        let out = effects(kept, plan: plan())
        XCTAssertEqual(out.revision, 2)
        XCTAssertEqual(out.lineForOthers, "Cancelled")
        XCTAssertEqual(out.reminder, .goes)
        XCTAssertNil(out.planStopMovesTo, "a cancellation leaves the plan and its stop alone: the night can still happen")
    }

    func testATimeAndPartyChangeTogetherIsAMove() throws {
        let kept = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: at(14, 21), partySize: 5, by: you, at: now)
        let out = effects(kept, plan: plan())
        XCTAssertEqual(out.lineForOthers, "Moved to 9 PM")
        XCTAssertEqual(out.planStopMovesTo, at(14, 21))
        XCTAssertEqual(out.reminder, .setAgain)
    }

    func testNothingChangedSetsNothingOff() {
        let out = effects(ReservationSeed.resy(), plan: plan())
        XCTAssertEqual(out, ReservationEffects(revision: 1))
        XCTAssertEqual(out.reminder, .stays)
        XCTAssertNil(out.lineForOthers)
        XCTAssertNil(out.planStopMovesTo)
    }

    // MARK: The plan's stop follows only the first stop, and only for the plan's owner

    func testThePlansStopStaysWhenTheTableIsNotItsFirstStop() throws {
        let kept = try moved(to: at(14, 20, 30))
        let drinksFirst = plan(stops: [InviteStop(name: "Dante", at: at(14, 18, 30), category: .drinks),
                                       InviteStop(name: "Carbone", at: at(14, 20), category: .dinner)])
        XCTAssertNil(effects(kept, plan: drinksFirst).planStopMovesTo)
        XCTAssertEqual(effects(kept, plan: drinksFirst).lineForOthers, "Moved to 8:30 PM", "everything else still follows")
        XCTAssertNil(effects(kept, plan: plan(stops: [])).planStopMovesTo)
    }

    func testThePlansStopStaysForAnyoneButThePlansOwner() throws {
        let kept = try moved(to: at(14, 20, 30))
        // A member looks at the same plan: it isn't theirs to change.
        XCTAssertNil(effects(ReservationStoreRules.asSeen(kept, by: ReservationSeed.sam), plan: plan(mine: false),
                             viewer: ReservationSeed.sam).planStopMovesTo)
        // Even a page that says the plan is theirs moves nothing for someone who didn't book the table.
        XCTAssertNil(effects(kept, plan: plan(mine: true), viewer: ReservationSeed.sam).planStopMovesTo)
        // The booker on a plan that isn't theirs.
        XCTAssertNil(effects(kept, plan: plan(mine: false)).planStopMovesTo)
        // The member still reads the line once, and a reminder of theirs still moves.
        let sams = effects(ReservationStoreRules.asSeen(kept, by: ReservationSeed.sam), plan: plan(mine: false), viewer: ReservationSeed.sam)
        XCTAssertEqual(sams.lineForOthers, "Moved to 8:30 PM")
        XCTAssertEqual(sams.reminder, .setAgain)
    }

    func testThePlansStopStaysForAnotherPlanOrNoPlan() throws {
        let kept = try moved(to: at(14, 20, 30))
        XCTAssertNil(effects(kept, plan: plan(id: "some-other-plan")).planStopMovesTo)
        XCTAssertNil(effects(kept, plan: nil).planStopMovesTo)
        XCTAssertEqual(effects(kept, plan: nil).reminder, .setAgain)
    }

    func testThePlansStopStaysWhenItIsThereAlready() throws {
        let kept = try moved(to: at(14, 20, 30))
        let there = plan(stops: [InviteStop(name: "Carbone", at: at(14, 20, 30), category: .dinner)])
        XCTAssertNil(effects(kept, plan: there).planStopMovesTo)
    }

    /// A first stop with no time of its own starts when the night does.
    func testAFirstStopWithNoTimeIsReadAtThePlansStart() throws {
        let kept = try moved(to: at(14, 20, 30))
        let untimed = plan(stops: [InviteStop(name: "Carbone", category: .dinner)], startsAt: at(14, 20))
        XCTAssertEqual(effects(kept, plan: untimed).planStopMovesTo, at(14, 20, 30))
    }

    func testTheVenuesNameIsMatchedAsPlacesAre() throws {
        let kept = try moved(to: at(14, 20, 30))
        XCTAssertEqual(effects(kept, plan: plan(stops: [InviteStop(name: "carbone", at: at(14, 20))])).planStopMovesTo, at(14, 20, 30))
        XCTAssertNil(effects(kept, plan: plan(stops: [InviteStop(name: "Gramercy Tavern", at: at(14, 20))])).planStopMovesTo)
    }

    // MARK: The draft that is saved over the plan

    func testTheDraftMovesOnlyTheTablesStopOnTheSameEvening() throws {
        let kept = try moved(to: at(14, 20, 30))
        let draft = try XCTUnwrap(ReservationGroup.planDraft(following: kept, plan: plan(), now: now, calendar: calendar))
        XCTAssertEqual(draft.stops.map(\.place.name), ["Carbone", "Dante"])
        XCTAssertEqual(draft.stops.map(\.at), [at(14, 20, 30), at(14, 22)], "the drink after stays where it was")
        XCTAssertEqual(draft.startsAt, at(14, 20, 30), "the night starts at its first stop")
        XCTAssertEqual(draft.name, ReservationSeed.planCarboneTitle, "the plan keeps its name")
    }

    func testTheDraftMovesAnEarlierTableToo() throws {
        let kept = try moved(to: at(14, 19, 15))
        let draft = try XCTUnwrap(ReservationGroup.planDraft(following: kept, plan: plan(), now: now, calendar: calendar))
        XCTAssertEqual(draft.stops.map(\.at), [at(14, 19, 15), at(14, 22)])
        XCTAssertEqual(draft.startsAt, at(14, 19, 15))
    }

    func testATableMovedToAnotherEveningTakesTheWholeNightWithIt() throws {
        let kept = try moved(to: at(15, 20, 30))
        let draft = try XCTUnwrap(ReservationGroup.planDraft(following: kept, plan: plan(), now: now, calendar: calendar))
        XCTAssertEqual(draft.stops.map(\.place.name), ["Carbone", "Dante"])
        XCTAssertEqual(draft.stops.map(\.at), [at(15, 20, 30), at(15, 22, 30)], "a day and half an hour on, together")
        XCTAssertEqual(draft.startsAt, at(15, 20, 30))
    }

    func testThereIsNoDraftWhenTheTableIsNotTheFirstStopOrIsThereAlready() throws {
        let kept = try moved(to: at(14, 20, 30))
        let drinksFirst = plan(stops: [InviteStop(name: "Dante", at: at(14, 18, 30)), InviteStop(name: "Carbone", at: at(14, 20))])
        XCTAssertNil(ReservationGroup.planDraft(following: kept, plan: drinksFirst, now: now, calendar: calendar))
        let there = plan(stops: [InviteStop(name: "Carbone", at: at(14, 20, 30))])
        XCTAssertNil(ReservationGroup.planDraft(following: kept, plan: there, now: now, calendar: calendar))
        XCTAssertNil(ReservationGroup.planDraft(following: kept, plan: plan(stops: []), now: now, calendar: calendar))
    }

    // MARK: Through the store

    /// The store's revision is the one the effects report, change after change.
    func testTheRevisionFollowsTheStore() async throws {
        let store = ReservationSeed.store()
        let first = try await store.change("seed-resy", startsAt: at(14, 20, 30), partySize: nil, by: you, at: now)
        XCTAssertEqual(effects(first, plan: plan()).revision, 2)
        let second = try await store.change("seed-resy", startsAt: nil, partySize: 5, by: you, at: now)
        XCTAssertEqual(effects(second, plan: plan()).revision, 3)
        XCTAssertEqual(effects(second, plan: plan()).lineForOthers, "Now a table for 5")
        XCTAssertNil(effects(second, plan: plan()).planStopMovesTo, "the last change was the party size")
        let last = try await store.cancel("seed-resy", by: you, at: now)
        XCTAssertEqual(effects(last, plan: plan()), ReservationEffects(revision: 4, reminder: .goes, lineForOthers: "Cancelled"))
    }
}
