import Foundation
import XCTest
@testable import LoreCore

/// A reservation as a planned night (docs/universe/reservations.md, section 11): the review page's
/// answers, the plan maker's draft, what the page offers, adding to a plan of yours, and recognising the
/// plan a reservation became. Made-up data: New York, January 2027.
final class ReservationPlanTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now
    private let you = ReservationSeed.you

    /// Yours, at Carbone on Thursday January 14 at 8:00 PM, for 4. Not on a plan.
    private var table: Reservation {
        var table = ReservationSeed.resy()
        table.planId = nil
        return table
    }

    private func plan(_ id: String = "plan-1", owner: String? = nil, starts: Date? = ReservationSeed.at(14, 21, 30),
                      places: [InviteStop] = [InviteStop(name: "Dante", at: ReservationSeed.at(14, 21, 30), category: .drinks)],
                      joiners: [String] = [], expires: Date? = nil) -> SentPlan {
        SentPlan(id: id, ownerId: owner ?? you, title: "Thursday, downtown", startsAt: starts,
                 expiresAt: expires ?? (starts ?? now).addingTimeInterval(86_400), stops: places.map(\.name),
                 joiners: joiners.map { PlanJoiner(userId: $0, friend: nil) }, places: places)
    }

    private func offer(_ startsAt: Date, venue: String = "Carbone", plans: [SentPlan] = [], canMake: Bool = true,
                       owner: String? = ReservationSeed.you) -> ReservationPlan.Offer {
        ReservationPlan.offer(venue: venue, startsAt: startsAt, ownerId: owner, plans: plans, canMake: canMake, now: now,
                              calendar: calendar)
    }

    // MARK: The review page's answers

    func testWhatWasReadIsWhatThePageStartsWith() {
        let edits = ReservationEdits(ReservationSeed.parsedResy)
        XCTAssertEqual(edits.venueName, "Carbone")
        XCTAssertEqual(edits.partySize, 4)
        XCTAssertEqual(edits.missing, [])
        XCTAssertNil(edits.problem(now: now, calendar: calendar))
        XCTAssertEqual(edits.startsAt(calendar: calendar), ReservationSeed.at(14, 20))

        let bare = ReservationEdits(ReservationSeed.parsedBareLink)
        XCTAssertEqual(bare.venueName, "Bar Pisellino")
        XCTAssertEqual(bare.missing, [.day, .time, .partySize])
        XCTAssertEqual(bare.problem(now: now, calendar: calendar), .missing([.day, .time, .partySize]))
        XCTAssertNil(bare.startsAt(calendar: calendar))
        XCTAssertNil(bare.reservation(from: ReservationSeed.parsedBareLink, id: "r1", bookedBy: you, now: now, calendar: calendar))
    }

    func testAnsweringEveryQuestionMakesItKeepable() throws {
        var edits = ReservationEdits(ReservationSeed.parsedBareLink)
        edits.setDay(ReservationSeed.at(16, 3), calendar: calendar)
        XCTAssertEqual(edits.missing, [.time, .partySize])
        edits.setTime(ReservationSeed.at(12, 19, 45), calendar: calendar)
        edits.partySize = 2
        XCTAssertNil(edits.problem(now: now, calendar: calendar))
        XCTAssertEqual(edits.dayDate(calendar: calendar), ReservationSeed.at(16, 12))
        XCTAssertEqual(edits.timeDate(now: now, calendar: calendar), ReservationSeed.at(16, 19, 45))

        let kept = try XCTUnwrap(edits.reservation(from: ReservationSeed.parsedBareLink, id: "r1", bookedBy: you,
                                                   bookedByName: "Ben", now: now, calendar: calendar))
        XCTAssertEqual(kept.id, "r1")
        XCTAssertEqual(kept.provider, .resy)
        XCTAssertEqual(kept.venue.name, "Bar Pisellino")
        XCTAssertEqual(kept.venue.providerSlug, "bar-pisellino", "what the link said stays")
        XCTAssertEqual(kept.startsAt, ReservationSeed.at(16, 19, 45))
        XCTAssertEqual(kept.partySize, 2)
        XCTAssertEqual(kept.status, .booked)
        XCTAssertEqual(kept.bookedBy, you)
        XCTAssertEqual(kept.bookedByName, "Ben")
        XCTAssertNil(kept.planId)
        XCTAssertEqual(kept.updatedAt, now)
    }

    func testChangedAnswersReplaceWhatWasRead() throws {
        var edits = ReservationEdits(ReservationSeed.parsedResy)
        edits.venueName = "  Carbone New York  "
        edits.partySize = 6
        edits.notes = "  Booth if there is one.  "
        let kept = try XCTUnwrap(edits.reservation(from: ReservationSeed.parsedResy, id: "r1", bookedBy: you, now: now,
                                                   calendar: calendar))
        XCTAssertEqual(kept.venue.name, "Carbone New York")
        XCTAssertEqual(kept.venue.address, ReservationSeed.carbone.address)
        XCTAssertEqual(kept.partySize, 6)
        XCTAssertEqual(kept.notes, "Booth if there is one.")
        XCTAssertEqual(kept.confirmation.number, "RESY-7H2K9Q")
        XCTAssertEqual(kept.confirmation.experience, "Dining Room")

        edits.venueName = "   "
        XCTAssertEqual(edits.problem(now: now, calendar: calendar), .missing([.venue]))
        edits.venueName = String(repeating: "Carbone ", count: 40)
        XCTAssertEqual(edits.applied(to: ReservationSeed.parsedResy).venue?.name.count, ReservationRules.maxVenueName)
        edits.partySize = 0
        XCTAssertTrue(edits.missing.contains(.partySize))
        edits.partySize = 51
        XCTAssertTrue(edits.missing.contains(.partySize))
    }

    func testATableThatHasPassedOrIsTooFarOffIsNotKept() {
        var edits = ReservationEdits(ReservationSeed.parsedResy)
        edits.day = DateComponents(year: 2027, month: 1, day: 10)
        XCTAssertEqual(edits.problem(now: now, calendar: calendar), .past)
        XCTAssertNil(edits.reservation(from: ReservationSeed.parsedResy, id: "r1", bookedBy: you, now: now, calendar: calendar))
        // Last night's is still fine: the morning after is what it is for.
        edits.day = DateComponents(year: 2027, month: 1, day: 11)
        XCTAssertNil(edits.problem(now: now, calendar: calendar))
        edits.day = DateComponents(year: 2028, month: 2, day: 1)
        XCTAssertEqual(edits.problem(now: now, calendar: calendar), .tooFar)
        // A day that doesn't exist is a day to ask for again.
        edits.day = DateComponents(year: 2027, month: 2, day: 30)
        XCTAssertEqual(edits.problem(now: now, calendar: calendar), .missing([.day]))
    }

    /// A confirmation's day is a Gregorian one, whatever calendar the phone is set to.
    func testAPhoneOnAnotherCalendarReadsTheSameDay() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        var edits = ReservationEdits(ReservationSeed.parsedResy)
        XCTAssertEqual(edits.startsAt(calendar: buddhist), ReservationSeed.at(14, 20))
        XCTAssertNil(edits.problem(now: now, calendar: buddhist))
        edits.setDay(ReservationSeed.at(15, 12), calendar: buddhist)
        XCTAssertEqual(edits.day, DateComponents(year: 2027, month: 1, day: 15))
        XCTAssertEqual(edits.startsAt(calendar: buddhist), ReservationSeed.at(15, 20))
    }

    // MARK: The plan maker's draft

    func testAReservationIsOneStopAtItsTimeNamedForTheVenue() {
        let draft = ReservationPlan.draft(for: table)
        XCTAssertEqual(draft.stops.count, 1)
        XCTAssertEqual(draft.stops.first?.place.name, "Carbone")
        XCTAssertEqual(draft.stops.first?.at, ReservationSeed.at(14, 20))
        XCTAssertEqual(draft.startsAt, ReservationSeed.at(14, 20))
        XCTAssertEqual(draft.name, "", "the person names it, or it reads by its usual name")
        XCTAssertEqual(draft.usualName(calendar: calendar), "Thursday at Carbone")
        XCTAssertEqual(draft.title(calendar: calendar), ReservationSeed.planCarboneTitle)

        let stop = ReservationPlan.stop(for: table)
        XCTAssertEqual(stop.at, table.startsAt)
        XCTAssertEqual(stop.area, table.venue.area)
        XCTAssertEqual(stop.latitude, table.venue.latitude)
        XCTAssertEqual(stop.longitude, table.venue.longitude)
        XCTAssertEqual(stop.category, table.venue.category)
    }

    // MARK: What the page offers

    func testAnEveningWithNoPlanIsOfferedAsOne() {
        XCTAssertEqual(offer(ReservationSeed.at(14, 20)), .plan)
        // Another evening's plan, somebody else's plan, and one that has run out are not that evening's.
        let others = [plan("friday", starts: ReservationSeed.at(15, 21)),
                      plan("theirs", owner: ReservationSeed.noah),
                      plan("ended", expires: ReservationSeed.at(12, 11))]
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: others), .plan)
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [plan()], owner: nil), .plan)
    }

    func testWherePlansCannotBeMadeItIsOnlyKept() {
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [plan()], canMake: false), .keepOnly)
        XCTAssertEqual(offer(ReservationSeed.at(12, 11)), .keepOnly, "a table that has started")
        XCTAssertEqual(offer(now), .keepOnly)
    }

    func testAPlanOfYoursThatEveningIsOfferedInstead() {
        let downtown = plan()
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [plan("friday", starts: ReservationSeed.at(15, 21)), downtown]),
                       .addTo(downtown))
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [downtown], owner: "YOU"), .addTo(downtown))
        // The evening changes at 5 AM: a 1 AM table belongs to the night before.
        XCTAssertEqual(offer(ReservationSeed.at(15, 1), plans: [downtown]), .addTo(downtown))
        XCTAssertEqual(offer(ReservationSeed.at(15, 6), plans: [downtown]), .plan)
        // Two that evening: the one people said yes to.
        let busy = plan("busy", joiners: [ReservationSeed.sam, ReservationSeed.ava])
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [downtown, busy]), .addTo(busy))
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [busy, downtown]), .addTo(busy))
    }

    func testAFullPlanIsNotOffered() {
        let six = (0..<PlanDraft.maxStops).map { InviteStop(name: "Bar \($0)", at: ReservationSeed.at(14, 18, $0 * 5)) }
        let full = plan("full", starts: ReservationSeed.at(14, 18), places: six)
        XCTAssertNil(ReservationPlan.eveningPlan(for: table, in: [full], now: now, calendar: calendar))
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [full]), .plan)

        // Full, but the venue is one of its stops already: the table goes on that stop.
        var withVenue = six
        withVenue[2] = InviteStop(name: "Carbone", at: ReservationSeed.at(14, 19))
        let there = plan("there", starts: ReservationSeed.at(14, 18), places: withVenue)
        XCTAssertEqual(offer(ReservationSeed.at(14, 20), plans: [there]), .addTo(there))
    }

    func testPastDaysAheadItIsOnlyKeptForNow() {
        let edge = now.addingTimeInterval(Double(PlanDraft.daysAhead) * 86_400)
        XCTAssertTrue(ReservationPlan.canPlan(startsAt: edge, now: now))
        XCTAssertEqual(offer(edge), .plan)
        XCTAssertFalse(ReservationPlan.canPlan(startsAt: edge.addingTimeInterval(60), now: now))
        XCTAssertFalse(ReservationPlan.canPlan(startsAt: now, now: now))

        // Saturday, April 10 at 8:00 PM: 88 days out.
        let far = calendar.date(from: DateComponents(year: 2027, month: 4, day: 10, hour: 20))!
        guard case .later(let from) = offer(far, plans: [plan()]) else { return XCTFail("\(offer(far))") }
        XCTAssertEqual(from, calendar.date(from: DateComponents(year: 2027, month: 2, day: 11)))
        XCTAssertTrue(ReservationPlan.canPlan(startsAt: far, now: from), "from that morning it can be a plan")
        XCTAssertFalse(ReservationPlan.canPlan(startsAt: far, now: from.addingTimeInterval(-86_400)))
        XCTAssertEqual(from, calendar.startOfDay(for: from))
    }

    // MARK: Adding to a plan of yours

    private func invite(_ stops: [InviteStop], starts: Date = ReservationSeed.at(14, 21, 30)) -> PlanInvite {
        PlanInvite(id: "plan-1", title: "Thursday, downtown", startsAt: starts, stops: stops, look: .ember, isMine: true)
    }

    func testAddingKeepsTheOtherStopsInTheOrderOfTheirTimes() throws {
        let downtown = invite([InviteStop(name: "Dante", at: ReservationSeed.at(14, 21, 30), category: .drinks),
                               InviteStop(name: "Marie's Crisis", at: ReservationSeed.at(14, 23))])
        let draft = try XCTUnwrap(ReservationPlan.adding(table, to: downtown, now: now, calendar: calendar))
        XCTAssertEqual(draft.stops.map(\.place.name), ["Carbone", "Dante", "Marie's Crisis"])
        XCTAssertEqual(draft.stops.map(\.at), [ReservationSeed.at(14, 20), ReservationSeed.at(14, 21, 30), ReservationSeed.at(14, 23)])
        XCTAssertEqual(draft.startsAt, ReservationSeed.at(14, 20), "the night starts at the table now")
        XCTAssertEqual(draft.name, "Thursday, downtown")
        XCTAssertEqual(draft.look, .ember)
        XCTAssertEqual(draft.stops.first?.place.category, .dinner)

        // A table between two stops goes between them, and one after midnight goes last.
        var late = table
        late.startsAt = ReservationSeed.at(14, 22, 15)
        XCTAssertEqual(ReservationPlan.adding(late, to: downtown, now: now, calendar: calendar)?.stops.map(\.place.name),
                       ["Dante", "Carbone", "Marie's Crisis"])
        late.startsAt = ReservationSeed.at(15, 0, 30)
        let after = try XCTUnwrap(ReservationPlan.adding(late, to: downtown, now: now, calendar: calendar))
        XCTAssertEqual(after.stops.map(\.place.name), ["Dante", "Marie's Crisis", "Carbone"])
        XCTAssertEqual(after.stops.last?.at, ReservationSeed.at(15, 0, 30))
        XCTAssertEqual(after.startsAt, ReservationSeed.at(14, 21, 30))
    }

    func testAVenueThatIsAStopAlreadyTakesTheTablesTime() throws {
        let downtown = invite([InviteStop(name: "Dante", at: ReservationSeed.at(14, 18, 30)),
                               InviteStop(name: "carbone", at: ReservationSeed.at(14, 19, 30), area: "Greenwich Village")],
                              starts: ReservationSeed.at(14, 18, 30))
        let draft = try XCTUnwrap(ReservationPlan.adding(table, to: downtown, now: now, calendar: calendar))
        XCTAssertEqual(draft.stops.map(\.place.name), ["Dante", "carbone"])
        XCTAssertEqual(draft.stops.map(\.at), [ReservationSeed.at(14, 18, 30), ReservationSeed.at(14, 20)])
    }

    func testAFullPlanTakesNoMore() {
        let six = (0..<PlanDraft.maxStops).map { InviteStop(name: "Bar \($0)", at: ReservationSeed.at(14, 18, $0 * 5)) }
        XCTAssertNil(ReservationPlan.adding(table, to: invite(six, starts: ReservationSeed.at(14, 18)), now: now, calendar: calendar))
    }

    // MARK: The plan a reservation became

    func testThePlanIsFoundByItsStartAndFirstStop() {
        let made = plan("made", starts: ReservationSeed.at(14, 20),
                        places: [InviteStop(name: "Carbone", at: ReservationSeed.at(14, 20)),
                                 InviteStop(name: "Dante", at: ReservationSeed.at(14, 22))])
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [plan(), made]), "made")
        // A plan from before stops had times of their own: its start is its first stop's.
        let old = plan("old", starts: ReservationSeed.at(14, 20), places: [InviteStop(name: "Carbone NYC")])
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [old]), "old")
        // Your id is the same in either case.
        var shouting = table
        shouting.bookedBy = "YOU"
        XCTAssertEqual(ReservationPlan.planId(for: shouting, in: [made]), "made")
    }

    func testLookAlikesAreNotThePlan() {
        let alikes = [
            plan("half-past", starts: ReservationSeed.at(14, 20, 30), places: [InviteStop(name: "Carbone", at: ReservationSeed.at(14, 20, 30))]),
            plan("next-week", starts: ReservationSeed.at(21, 20), places: [InviteStop(name: "Carbone", at: ReservationSeed.at(21, 20))]),
            plan("theirs", owner: ReservationSeed.noah, starts: ReservationSeed.at(14, 20),
                 places: [InviteStop(name: "Carbone", at: ReservationSeed.at(14, 20))]),
            plan("elsewhere", starts: ReservationSeed.at(14, 20), places: [InviteStop(name: "Dante", at: ReservationSeed.at(14, 20))]),
            plan("no-start", starts: nil, places: [InviteStop(name: "Carbone")]),
            plan("no-stops", starts: ReservationSeed.at(14, 20), places: [])
        ]
        XCTAssertNil(ReservationPlan.planId(for: table, in: alikes))
        XCTAssertNil(ReservationPlan.planId(for: table, in: []))
    }

    /// "Add to …" can put the table later in a night. That plan is found too, after one that starts there.
    func testAPlanWithTheTableLaterInTheNightIsFoundAfterOneThatStartsThere() {
        let later = plan("later", starts: ReservationSeed.at(14, 18, 30),
                         places: [InviteStop(name: "Dante", at: ReservationSeed.at(14, 18, 30)),
                                  InviteStop(name: "Carbone", at: ReservationSeed.at(14, 20))])
        let starts = plan("starts", starts: ReservationSeed.at(14, 20), places: [InviteStop(name: "Carbone", at: ReservationSeed.at(14, 20))])
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [later]), "later")
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [later, starts]), "starts")
    }

    /// The whole way round: what "Add to …" saves is recognised as the reservation's plan.
    func testAPlanTheTableWasAddedToIsRecognised() throws {
        let downtown = invite([InviteStop(name: "Dante", at: ReservationSeed.at(14, 18, 30), category: .drinks)],
                              starts: ReservationSeed.at(14, 18, 30))
        let draft = try XCTUnwrap(ReservationPlan.adding(table, to: downtown, now: now, calendar: calendar))
        let saved = plan("plan-1", starts: draft.startsAt, places: draft.stops.map(\.place))
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [saved]), "plan-1")
        // And what "Plan this night" saves.
        let made = ReservationPlan.draft(for: table)
        let sent = plan("plan-2", starts: made.startsAt, places: made.stops.map(\.place))
        XCTAssertEqual(ReservationPlan.planId(for: table, in: [sent]), "plan-2")
    }
}
