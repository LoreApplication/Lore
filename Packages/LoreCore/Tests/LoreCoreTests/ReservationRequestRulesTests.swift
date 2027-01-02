import XCTest
@testable import LoreCore

/// Part 5 of docs/universe/reservations.md, section 12: what may follow what on a request to a partner
/// bar. Every cell of the transition table is here for each side, along with the clock, the bar's
/// limits, the table that is kept while a change is asked for, and the reservation a confirmation makes.
final class ReservationRequestRulesTests: XCTestCase {
    private typealias Rules = ReservationRequestRules
    private let ny = ReservationSeed.calendar
    private let juniper = ReservationSeed.juniperRoom
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    /// 10 AM on Tuesday: when the ask is made.
    private var made: Date { ReservationSeed.requestedAt }
    /// A little later, well inside the time to answer.
    private var soon: Date { at(12, 10, 40) }
    /// Thursday at 10:30 PM, and the bar's other time.
    private var asked: Date { at(14, 22, 30) }
    private var other: Date { at(14, 22, 45) }

    private func draft(party: Int = 6, time: Date? = nil, name: String = "Ben", note: String? = "A birthday, nothing fancy.",
                       slot: ReservableSlot? = nil) -> ReservationRequest {
        Rules.draft(id: "r1", partner: juniper, slot: slot, planId: ReservationSeed.planJuniper, requestedBy: "you",
                    firstName: name, partySize: party, requestedFor: time ?? asked, note: note)
    }

    private func step(_ action: ReservationRequestAction, _ request: ReservationRequest, at now: Date? = nil,
                      by side: Rules.Side? = nil, slot: ReservableSlot? = nil) -> Result<ReservationRequest, ReservationRequestProblem> {
        Rules.apply(action, to: request, by: side ?? Rules.side(of: action), at: now ?? soon, partner: juniper, slot: slot,
                    calendar: ny)
    }

    private func done(_ action: ReservationRequestAction, _ request: ReservationRequest, at now: Date? = nil,
                      file: StaticString = #filePath, line: UInt = #line) -> ReservationRequest {
        switch step(action, request, at: now) {
        case .success(let out): return out
        case .failure(let problem):
            XCTFail("\(action) was refused: \(problem)", file: file, line: line)
            return request
        }
    }

    /// The request in each of its seven states, each reached through the rules themselves.
    private func standing(_ status: ReservationRequestStatus) -> ReservationRequest {
        let sent = done(.request, draft(), at: made)
        switch status {
        case .requested: return sent
        case .confirmed: return done(.confirm, sent)
        case .alternateOffered: return done(.offer(time: other, note: "The back booth is free then."), sent)
        case .cantDo: return done(.cantDo(note: "A full house on Thursday."), sent)
        case .withdrawn: return done(.withdraw, sent)
        case .cancelledByVenue: return done(.cancel(note: nil), done(.confirm, sent), at: at(12, 11))
        case .expired: return done(.expire, sent, at: sent.expiresAt)
        }
    }

    private let actions: [ReservationRequestAction] = [
        .request, .acceptOffer, .turnDownOffer, .withdraw,
        .askToChange(time: ReservationSeed.at(14, 23), partySize: nil),
        .confirm, .offer(time: ReservationSeed.at(14, 23, 15), note: nil), .cantDo(note: nil), .cancel(note: nil), .expire,
    ]

    private func name(_ action: ReservationRequestAction) -> String {
        switch action {
        case .request: return "request"
        case .acceptOffer: return "acceptOffer"
        case .turnDownOffer: return "turnDownOffer"
        case .withdraw: return "withdraw"
        case .askToChange: return "askToChange"
        case .confirm: return "confirm"
        case .offer: return "offer"
        case .cantDo: return "cantDo"
        case .cancel: return "cancel"
        case .expire: return "expire"
        }
    }

    // MARK: The transition table

    /// Section 12's table, cell by cell: what each step comes to from each open state, or why it is refused.
    private let table: [ReservationRequestStatus: [String: Result<ReservationRequestStatus, ReservationRequestProblem>]] = [
        .requested: [
            "request": .failure(.alreadySent), "acceptOffer": .failure(.notNow), "turnDownOffer": .failure(.notNow),
            "withdraw": .success(.withdrawn), "askToChange": .success(.requested),
            "confirm": .success(.confirmed), "offer": .success(.alternateOffered), "cantDo": .success(.cantDo),
            "cancel": .failure(.notNow), "expire": .success(.expired),
        ],
        .alternateOffered: [
            "request": .failure(.alreadySent), "acceptOffer": .success(.confirmed), "turnDownOffer": .success(.withdrawn),
            "withdraw": .failure(.notNow), "askToChange": .success(.requested),
            "confirm": .failure(.notNow), "offer": .success(.alternateOffered), "cantDo": .success(.cantDo),
            "cancel": .failure(.notNow), "expire": .success(.expired),
        ],
        .confirmed: [
            "request": .failure(.alreadySent), "acceptOffer": .failure(.notNow), "turnDownOffer": .failure(.notNow),
            "withdraw": .success(.withdrawn), "askToChange": .success(.requested),
            "confirm": .failure(.notNow), "offer": .failure(.notNow), "cantDo": .failure(.notNow),
            "cancel": .success(.cancelledByVenue), "expire": .failure(.notNow),
        ],
    ]

    func testEveryCellOfTheTableForTheSideWhoseStepItIs() {
        XCTAssertEqual(actions.count, 10)
        for status in ReservationRequestStatus.allCases {
            let from = standing(status)
            XCTAssertEqual(from.status, status)
            for action in actions {
                // The clock's step is taken when it is due; everyone else's, well before.
                let now = action == .expire ? from.expiresAt : soon
                let result = step(action, from, at: now)
                let cell = "\(status) then \(name(action))"
                if status.isClosed {
                    // Nothing more happens to a closed request: a new ask is a new request.
                    XCTAssertEqual(result, .failure(action == .request ? .alreadySent : .closed), cell)
                    continue
                }
                guard let expected = table[status]?[name(action)] else { XCTFail("no cell for \(cell)"); continue }
                switch (expected, result) {
                case (.success(let next), .success(let out)):
                    XCTAssertEqual(out.status, next, cell)
                    XCTAssertEqual(out.revision, from.revision + 1, "\(cell): one step, one revision")
                    XCTAssertEqual(out.history.count, from.history.count + 1, cell)
                    XCTAssertEqual(out.history.last?.status, next, cell)
                    XCTAssertEqual(out.history.last?.side, Rules.side(of: action), cell)
                    XCTAssertEqual(out.history.last?.at, now, cell)
                    XCTAssertEqual(out.history.last?.revision, out.revision, cell)
                    XCTAssertEqual(Array(out.history.dropLast()), from.history, "\(cell): what happened before stays as it was")
                    XCTAssertEqual(out.id, from.id)
                    XCTAssertEqual(out.requestedBy, from.requestedBy)
                    XCTAssertEqual(out.planId, from.planId)
                case (.failure(let why), .failure(let got)):
                    XCTAssertEqual(got, why, cell)
                default:
                    XCTFail("\(cell): expected \(expected), got \(result)")
                }
            }
        }
    }

    func testEveryStepIsRefusedForTheOtherTwoSides() {
        for status in ReservationRequestStatus.allCases {
            let from = standing(status)
            for action in actions {
                for side in [Rules.Side.guest, .venue, .clock] where side != Rules.side(of: action) {
                    XCTAssertEqual(step(action, from, at: action == .expire ? from.expiresAt : soon, by: side),
                                   .failure(.notYourStep), "\(status) then \(name(action)) by \(side)")
                }
            }
        }
    }

    func testEachStepBelongsToOneSide() {
        XCTAssertEqual(actions.filter { Rules.side(of: $0) == .guest }.map(name),
                       ["request", "acceptOffer", "turnDownOffer", "withdraw", "askToChange"])
        XCTAssertEqual(actions.filter { Rules.side(of: $0) == .venue }.map(name), ["confirm", "offer", "cantDo", "cancel"])
        XCTAssertEqual(actions.filter { Rules.side(of: $0) == .clock }.map(name), ["expire"])
    }

    /// A refused step hands nothing back but the reason, so the request a caller holds is exactly as it was.
    func testARefusedStepChangesNothing() {
        for status in ReservationRequestStatus.allCases {
            let from = standing(status), before = from
            for action in actions {
                for side in [Rules.Side.guest, .venue, .clock] {
                    if case .failure = step(action, from, at: soon, by: side) { XCTAssertEqual(from, before) }
                }
            }
        }
        // A draft has one step, being sent.
        for action in actions where action != .request {
            XCTAssertEqual(step(action, draft()), .failure(.notNow), name(action))
        }
    }

    // MARK: A new ask

    func testAnAskIsKeptAtRevisionOneWithItsFirstStepAndItsClock() {
        let sent = done(.request, draft(name: "  Ben  ", note: "  A birthday, nothing fancy.  "), at: made)
        XCTAssertEqual(sent.status, .requested)
        XCTAssertEqual(sent.revision, 1)
        XCTAssertEqual(sent.history, [ReservationRequestEvent(status: .requested, side: .guest, at: made, revision: 1,
                                                              time: asked, partySize: 6)])
        XCTAssertEqual(sent.firstName, "Ben")
        XCTAssertEqual(sent.note, "A birthday, nothing fancy.")
        XCTAssertNil(sent.offered)
        XCTAssertNil(sent.venueNote)
        XCTAssertNil(sent.confirmedFor)
        XCTAssertEqual(sent.expiresAt, made.addingTimeInterval(24 * 3600))
        // The rules make the seed's own request.
        XCTAssertEqual(sent.history, ReservationSeed.request(.requested).history)
        XCTAssertEqual(sent.expiresAt, ReservationSeed.request(.requested).expiresAt)
    }

    func testTheBarLearnsAFirstNameAndNoMore() {
        XCTAssertEqual(draft(name: "Sam Rivera").firstName, "Sam")
        XCTAssertEqual(draft(name: "  Ava ").firstName, "Ava")
        XCTAssertEqual(draft(name: "   ").firstName, "")
        XCTAssertEqual(step(.request, draft(name: "   "), at: made), .failure(.noName))
        var long = draft()
        long.firstName = String(repeating: "a", count: 80)
        XCTAssertEqual(done(.request, long, at: made).firstName.count, Rules.maxFirstName)
        XCTAssertNil(draft(note: "   ").note)
    }

    func testAPartyOverTheBarsLargestIsRefused() {
        XCTAssertEqual(juniper.largestParty, 10)
        XCTAssertEqual(step(.request, draft(party: 11), at: made), .failure(.partyTooLarge(largest: 10)))
        XCTAssertEqual(step(.request, draft(party: 0), at: made), .failure(.party))
        XCTAssertEqual(step(.request, draft(party: ReservationRules.maxParty + 1), at: made), .failure(.party))
        XCTAssertEqual(done(.request, draft(party: 10), at: made).partySize, 10)
        // And so is a change to one.
        XCTAssertEqual(step(.askToChange(time: nil, partySize: 11), standing(.requested)), .failure(.partyTooLarge(largest: 10)))
        XCTAssertEqual(step(.askToChange(time: nil, partySize: 11), standing(.confirmed)), .failure(.partyTooLarge(largest: 10)))
    }

    func testATimeOutsideTheBarsHoursIsRefused() {
        // Juniper Room: 5 PM to 2 AM.
        XCTAssertEqual(step(.request, draft(time: at(14, 15)), at: made), .failure(.outsideHours))
        XCTAssertEqual(step(.request, draft(time: at(14, 16, 59)), at: made), .failure(.outsideHours))
        XCTAssertEqual(done(.request, draft(time: at(14, 17)), at: made).requestedFor, at(14, 17))
        XCTAssertEqual(done(.request, draft(time: at(15, 1, 30)), at: made).requestedFor, at(15, 1, 30), "1:30 AM is Thursday's night")
        XCTAssertEqual(step(.request, draft(time: at(15, 2)), at: made), .failure(.outsideHours))
        XCTAssertEqual(step(.askToChange(time: at(14, 12), partySize: nil), standing(.confirmed)), .failure(.outsideHours))
    }

    func testABarsHoursRunPastMidnight() {
        func open(_ partner: ReservablePartner, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Bool {
            Rules.isOpen(partner, at: at(day, hour, minute), calendar: ny)
        }
        XCTAssertFalse(open(juniper, 14, 16, 59))
        XCTAssertTrue(open(juniper, 14, 17))
        XCTAssertTrue(open(juniper, 14, 23, 59))
        XCTAssertTrue(open(juniper, 15, 0))
        XCTAssertTrue(open(juniper, 15, 1, 59))
        XCTAssertFalse(open(juniper, 15, 2))
        // Low Tide closes at midnight.
        XCTAssertTrue(open(ReservationSeed.lowTide, 14, 23, 59))
        XCTAssertFalse(open(ReservationSeed.lowTide, 15, 0))
        XCTAssertFalse(open(ReservationSeed.lowTide, 14, 15, 59))
        var never = juniper
        never.closesAt = never.opensAt
        XCTAssertFalse(open(never, 14, 20))
    }

    func testWhatCanBeAsked() {
        func asking(_ time: Date, _ party: Int = 4, now: Date? = nil, partner: ReservablePartner? = ReservationSeed.juniperRoom,
                    slot: ReservableSlot? = nil) -> ReservationRequestProblem? {
            Rules.asking(time: time, partySize: party, now: now ?? made, partner: partner, slot: slot, calendar: ny)
        }
        XCTAssertNil(asking(asked))
        XCTAssertEqual(asking(asked, partner: ReservationSeed.paperLantern), .notTaking)
        // Two hours out is the least: anything nearer would lapse as it was made.
        XCTAssertEqual(asking(asked, now: asked.addingTimeInterval(-2 * 3600)), .tooSoon)
        XCTAssertEqual(asking(asked, now: asked.addingTimeInterval(60)), .tooSoon)
        XCTAssertNil(asking(asked, now: asked.addingTimeInterval(-2 * 3600 - 60)))
        // As far ahead as a plan can be made.
        let far = ny.date(byAdding: .day, value: PlanDraft.daysAhead + 3, to: asked) ?? asked
        XCTAssertEqual(asking(far), .tooFar)
        XCTAssertNil(asking(ny.date(byAdding: .day, value: PlanDraft.daysAhead - 3, to: asked) ?? asked))
        // With no bar known, only the limits every request has.
        XCTAssertNil(asking(at(14, 12), partner: nil))
        XCTAssertEqual(asking(at(14, 12), 0, partner: nil), .party)
    }

    func testASetTimeStandsInForTheBarsHours() {
        let slot = ReservationSeed.crawlSlot
        XCTAssertEqual(slot.largestParty, 8)
        func ask(_ time: Date, _ party: Int = 8, slot: ReservableSlot) -> Result<ReservationRequest, ReservationRequestProblem> {
            step(.request, draft(party: party, time: time, slot: slot), at: made, slot: slot)
        }
        XCTAssertEqual(try? ask(slot.startsAt, slot: slot).get().slotId, slot.id)
        XCTAssertEqual(ask(slot.startsAt, 9, slot: slot), .failure(.partyTooLarge(largest: 8)), "the set time's own size, under the bar's 10")
        XCTAssertEqual(ask(slot.endsAt, slot: slot), .failure(.outsideSlot))
        XCTAssertEqual(ask(slot.startsAt.addingTimeInterval(-60), slot: slot), .failure(.outsideSlot))
        var elsewhere = slot
        elsewhere.partnerId = ReservationSeed.lowTide.id
        XCTAssertEqual(ask(slot.startsAt, slot: elsewhere), .failure(.outsideSlot), "another bar's set time")
        // A set time outside the bar's usual hours can still be asked for: the set time is the hours.
        let early = ReservableSlot(id: "early", partnerId: juniper.id, label: "Afternoon tasting", startsAt: at(16, 15), endsAt: at(16, 16))
        XCTAssertEqual(try? ask(at(16, 15, 30), 4, slot: early).get().requestedFor, at(16, 15, 30))
    }

    func testAnAskForAnotherBarIsNotThisBars() {
        var wrong = draft()
        wrong.partnerId = ReservationSeed.lowTide.id
        XCTAssertEqual(step(.request, wrong, at: made), .failure(.notFound))
    }

    // MARK: The clock

    func testARequestLapsesADayOnOrTwoHoursBeforeWhicheverIsFirst() {
        XCTAssertEqual(Rules.expiry(requestedAt: made, requestedFor: asked), made.addingTimeInterval(24 * 3600))
        // Asked on the day itself: two hours before the table comes first.
        XCTAssertEqual(Rules.expiry(requestedAt: at(14, 12), requestedFor: asked), at(14, 20, 30))
        XCTAssertEqual(done(.request, draft(), at: at(14, 12)).expiresAt, at(14, 20, 30))
    }

    func testTheClocksStepWaitsUntilItIsDue() {
        let sent = standing(.requested)
        XCTAssertFalse(Rules.isDue(sent, at: sent.expiresAt.addingTimeInterval(-1)))
        XCTAssertTrue(Rules.isDue(sent, at: sent.expiresAt))
        XCTAssertEqual(step(.expire, sent, at: sent.expiresAt.addingTimeInterval(-1)), .failure(.notDue))
        let lapsed = done(.expire, sent, at: sent.expiresAt)
        XCTAssertEqual(lapsed.status, .expired)
        XCTAssertEqual(lapsed.history.last?.side, .clock)
        // An offer nobody answered lapses as well, and a confirmed table never does.
        XCTAssertTrue(Rules.isDue(standing(.alternateOffered), at: sent.expiresAt))
        XCTAssertFalse(Rules.isDue(standing(.confirmed), at: asked))
        XCTAssertFalse(Rules.isDue(draft(), at: asked), "a draft was never sent, so it has no clock")
        for status in ReservationRequestStatus.allCases where status.isClosed {
            XCTAssertFalse(Rules.isDue(standing(status), at: asked), "\(status)")
        }
    }

    /// Once it is due, the clock's step comes before anyone else's.
    func testNothingElseIsTakenOnceItHasLapsed() {
        for status in [ReservationRequestStatus.requested, .alternateOffered] {
            let from = standing(status)
            for action in actions where action != .expire && action != .request {
                XCTAssertEqual(step(action, from, at: from.expiresAt), .failure(.lapsed), "\(status) then \(name(action))")
            }
        }
    }

    func testAChangeStartsTheClockAgain() {
        let changed = done(.askToChange(time: at(14, 23), partySize: 4), standing(.requested), at: at(13, 9))
        XCTAssertEqual(changed.expiresAt, at(14, 9))
        XCTAssertEqual(changed.requestedFor, at(14, 23))
        XCTAssertEqual(changed.partySize, 4)
        XCTAssertEqual(changed.history.last?.time, at(14, 23))
        XCTAssertEqual(changed.history.last?.partySize, 4)
    }

    // MARK: The bar's answers

    func testAcceptingAnOfferConfirmsAtTheOfferedTime() {
        let offer = standing(.alternateOffered)
        XCTAssertEqual(offer.offered, other)
        XCTAssertEqual(offer.requestedFor, asked, "the time asked for stays until the offer is taken")
        XCTAssertEqual(offer.venueNote, "The back booth is free then.")
        XCTAssertEqual(offer.history.last?.time, other)
        let taken = done(.acceptOffer, offer, at: at(12, 11))
        XCTAssertEqual(taken.status, .confirmed)
        XCTAssertEqual(taken.requestedFor, other)
        XCTAssertNil(taken.offered)
        XCTAssertEqual(taken.confirmedFor, other)
        XCTAssertEqual(taken.confirmedParty, 6)
        XCTAssertEqual(taken.history.map(\.status), [.requested, .alternateOffered, .confirmed])
        XCTAssertEqual(taken.history.map(\.side), [.guest, .venue, .guest])
        XCTAssertEqual(taken.history.map(\.revision), [1, 2, 3])
        XCTAssertEqual(taken.revision, 3)
    }

    func testAnOfferIsAnotherTimeStillAhead() {
        let sent = standing(.requested)
        XCTAssertEqual(step(.offer(time: asked, note: nil), sent), .failure(.nothingNew), "the time asked for isn't another time")
        XCTAssertEqual(step(.offer(time: at(12, 9), note: nil), sent), .failure(.tooSoon))
        XCTAssertEqual(step(.offer(time: other, note: nil), standing(.alternateOffered)), .failure(.nothingNew))
        let again = done(.offer(time: at(14, 23), note: "  "), standing(.alternateOffered))
        XCTAssertEqual(again.offered, at(14, 23))
        XCTAssertNil(again.venueNote, "an empty note is no note")
    }

    func testTheBarsWordsComeWithItsAnswer() {
        XCTAssertEqual(standing(.cantDo).venueNote, "A full house on Thursday.")
        XCTAssertNil(standing(.confirmed).venueNote)
        let cancelled = done(.cancel(note: "A private event came in. Sorry."), standing(.confirmed))
        XCTAssertEqual(cancelled.venueNote, "A private event came in. Sorry.")
        XCTAssertEqual(cancelled.history.map(\.status), [.requested, .confirmed, .cancelledByVenue])
        XCTAssertNil(cancelled.confirmedFor)
    }

    func testAskingForWhatIsAlreadyAskedIsNothingNew() {
        XCTAssertEqual(step(.askToChange(time: nil, partySize: nil), standing(.requested)), .failure(.nothingNew))
        XCTAssertEqual(step(.askToChange(time: asked, partySize: 6), standing(.confirmed)), .failure(.nothingNew))
        // After an offer, asking again for the first time is a new ask to the bar.
        let again = done(.askToChange(time: at(14, 22), partySize: nil), standing(.alternateOffered))
        XCTAssertEqual(again.status, .requested)
        XCTAssertNil(again.offered)
        XCTAssertNil(again.venueNote)
    }

    // MARK: A confirmed table is kept while a change is asked for

    private var later: Date { at(14, 23) }
    private func changing() -> ReservationRequest {
        done(.askToChange(time: later, partySize: 8), standing(.confirmed), at: at(12, 11))
    }
    private func assertTableStands(_ request: ReservationRequest, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Rules.standingTable(request)?.startsAt, asked, file: file, line: line)
        XCTAssertEqual(Rules.standingTable(request)?.partySize, 6, file: file, line: line)
        let kept = Rules.reservation(from: request, partner: juniper, bookerName: "Ben")
        XCTAssertEqual(kept?.startsAt, asked, file: file, line: line)
        XCTAssertEqual(kept?.partySize, 6, file: file, line: line)
    }

    func testTheTableStandsWhileTheBarIsAsked() {
        let ask = changing()
        XCTAssertEqual(ask.status, .requested)
        XCTAssertEqual(ask.requestedFor, later)
        XCTAssertEqual(ask.partySize, 8)
        XCTAssertEqual(ask.confirmedFor, asked)
        XCTAssertEqual(ask.confirmedParty, 6)
        assertTableStands(ask)
        XCTAssertNil(Rules.unmetChange(ask))
        // The bar says yes: the new table is the table.
        let moved = done(.confirm, ask, at: at(12, 12))
        XCTAssertEqual(moved.status, .confirmed)
        XCTAssertEqual(Rules.standingTable(moved)?.startsAt, later)
        XCTAssertEqual(Rules.standingTable(moved)?.partySize, 8)
        XCTAssertEqual(moved.confirmedFor, later)
        XCTAssertEqual(moved.confirmedParty, 8)
        XCTAssertNil(Rules.unmetChange(moved))
    }

    func testTheBarCantAndTheTableIsStillTheTable() {
        let back = done(.cantDo(note: "Nothing that late."), changing(), at: at(12, 12))
        XCTAssertEqual(back.status, .confirmed, "asking for a change never costs the table")
        XCTAssertEqual(back.requestedFor, asked)
        XCTAssertEqual(back.partySize, 6)
        XCTAssertEqual(back.venueNote, "Nothing that late.")
        assertTableStands(back)
        // The one step whose status isn't the request's: it says how the ask for the change ended.
        XCTAssertEqual(back.history.last?.status, .cantDo)
        XCTAssertEqual(back.history.last?.time, later)
        XCTAssertEqual(back.history.last?.partySize, 8)
        XCTAssertEqual(Rules.unmetChange(back)?.status, .cantDo)
        // Four steps, one revision each: the ask, the confirmation, the ask to change, the bar's answer.
        XCTAssertEqual(back.revision, 4)
        XCTAssertEqual(back.history.map(\.revision), [1, 2, 3, 4])
        // And it can be cancelled or changed again like any confirmed table.
        XCTAssertEqual(done(.withdraw, back, at: at(12, 13)).status, .withdrawn)
        XCTAssertEqual(done(.cancel(note: nil), back, at: at(12, 13)).status, .cancelledByVenue)
        XCTAssertEqual(done(.askToChange(time: at(14, 21), partySize: nil), back, at: at(12, 13)).confirmedFor, asked)
    }

    func testAnOfferTurnedDownLeavesTheTable() {
        let offer = done(.offer(time: at(14, 23, 15), note: nil), changing(), at: at(12, 12))
        XCTAssertEqual(offer.status, .alternateOffered)
        assertTableStands(offer)
        let back = done(.turnDownOffer, offer, at: at(12, 13))
        XCTAssertEqual(back.status, .confirmed)
        XCTAssertEqual(back.history.last?.status, .withdrawn)
        XCTAssertEqual(back.history.last?.time, at(14, 23, 15))
        XCTAssertNil(back.offered)
        assertTableStands(back)
        // Taken instead, the offer is the table, for the party that was asked for.
        let taken = done(.acceptOffer, offer, at: at(12, 13))
        XCTAssertEqual(taken.status, .confirmed)
        XCTAssertEqual(Rules.standingTable(taken)?.startsAt, at(14, 23, 15))
        XCTAssertEqual(Rules.standingTable(taken)?.partySize, 8)
        XCTAssertNil(Rules.unmetChange(taken))
    }

    func testNoAnswerAboutAChangeLeavesTheTable() {
        let ask = changing()
        let back = done(.expire, ask, at: ask.expiresAt)
        XCTAssertEqual(back.status, .confirmed)
        XCTAssertEqual(back.history.last?.status, .expired)
        XCTAssertEqual(back.history.last?.side, .clock)
        XCTAssertEqual(Rules.unmetChange(back)?.time, later)
        assertTableStands(back)
        XCTAssertFalse(Rules.isDue(back, at: asked))
    }

    func testAskingForTheTableThatStandsTakesTheAskBack() {
        let back = done(.askToChange(time: asked, partySize: 6), changing(), at: at(12, 12))
        XCTAssertEqual(back.status, .confirmed)
        XCTAssertEqual(back.history.last?.status, .withdrawn)
        assertTableStands(back)
        // A second change before the bar answers: the first table is still the one kept.
        let again = done(.askToChange(time: at(14, 21), partySize: nil), changing(), at: at(12, 12))
        XCTAssertEqual(again.status, .requested)
        XCTAssertEqual(again.requestedFor, at(14, 21))
        XCTAssertEqual(again.confirmedFor, asked)
        XCTAssertEqual(again.confirmedParty, 6)
    }

    func testOnlyTakingItBackOrTheBarsCancelEndsAConfirmedTable() {
        let gone = done(.withdraw, changing(), at: at(12, 12))
        XCTAssertEqual(gone.status, .withdrawn)
        XCTAssertNil(gone.confirmedFor)
        XCTAssertNil(gone.confirmedParty)
        XCTAssertNil(Rules.standingTable(gone))
        XCTAssertNil(Rules.reservation(from: gone, partner: juniper, bookerName: nil))
        // While a change is being asked for, the bar answers the ask first.
        XCTAssertEqual(step(.cancel(note: nil), changing()), .failure(.notNow))
        for status in ReservationRequestStatus.allCases where status.isClosed {
            XCTAssertNil(Rules.standingTable(standing(status)), "\(status)")
            XCTAssertNil(standing(status).confirmedFor, "\(status)")
        }
        XCTAssertNil(Rules.standingTable(standing(.requested)))
        XCTAssertNil(Rules.standingTable(standing(.alternateOffered)))
        XCTAssertNil(Rules.standingTable(draft()))
    }

    // MARK: Confirmed: the reservation

    func testAConfirmedRequestMakesAValidLoreReservation() throws {
        let confirmed = standing(.confirmed)
        let table = try XCTUnwrap(Rules.reservation(from: confirmed, partner: juniper, bookerName: "Ben"))
        XCTAssertEqual(table.id, "lore-r1")
        XCTAssertEqual(table.id, Rules.reservationId(for: confirmed))
        XCTAssertEqual(table.provider, .lore)
        XCTAssertEqual(table.venue.name, "Juniper Room")
        XCTAssertEqual(table.venue.area, "West Village")
        XCTAssertEqual(table.venue.latitude, juniper.latitude)
        XCTAssertEqual(table.startsAt, asked)
        XCTAssertEqual(table.partySize, 6)
        XCTAssertEqual(table.bookedBy, "you")
        XCTAssertEqual(table.bookedByName, "Ben")
        XCTAssertEqual(table.planId, ReservationSeed.planJuniper)
        XCTAssertEqual(table.status, .booked)
        XCTAssertEqual(ReservationRules.problems(table), [])
        // The note was written for the bar. A reservation's notes are read by everyone on the plan.
        XCTAssertNil(table.notes)
        XCTAssertFalse(table.confirmation.hasPrivateDetails, "a Lore table has no number and no manage link")
        XCTAssertEqual(table.confirmation, ReservationConfirmation())
        // The seed's own confirmed request makes the seed's own table.
        let seed = try XCTUnwrap(Rules.reservation(from: ReservationSeed.request(.confirmed), partner: juniper, bookerName: "Ben"))
        XCTAssertEqual(seed.startsAt, ReservationSeed.lore().startsAt)
        XCTAssertEqual(seed.partySize, ReservationSeed.lore().partySize)
        XCTAssertEqual(seed.venue.name, ReservationSeed.lore().venue.name)
    }

    func testNoTableNoReservation() {
        for status in ReservationRequestStatus.allCases where status != .confirmed {
            XCTAssertNil(Rules.reservation(from: standing(status), partner: juniper, bookerName: "Ben"), "\(status)")
        }
        XCTAssertNil(Rules.reservation(from: standing(.confirmed), partner: ReservationSeed.lowTide, bookerName: "Ben"),
                     "another bar's request")
    }

    // MARK: A plan that stops at a partner bar

    func testAPlansStopIsAPartnerOnlyOnTheMapWhereTheBarIs() {
        let partners = ReservationSeed.partners
        let found = Rules.partner(for: [InviteStop(name: "Carbone", latitude: 40.7280, longitude: -74.0003), ReservationSeed.juniperStop],
                                  in: partners)
        XCTAssertEqual(found?.partner.id, juniper.id)
        XCTAssertEqual(found?.stop, ReservationSeed.juniperStop)
        // The same name somewhere else is another bar.
        XCTAssertNil(Rules.partner(for: [InviteStop(name: "Juniper Room", latitude: 40.80, longitude: -73.95)], in: partners))
        // A name typed with no place on the map is never enough.
        XCTAssertNil(Rules.partner(for: [InviteStop(name: "Juniper Room")], in: partners))
        XCTAssertNil(Rules.partner(for: [InviteStop(name: "Some Other Bar", latitude: juniper.latitude, longitude: juniper.longitude)],
                                   in: partners))
        // A private stop is somebody's home.
        XCTAssertNil(Rules.partner(for: [InviteStop(name: "Juniper Room", latitude: juniper.latitude, longitude: juniper.longitude,
                                                    isPrivate: true)], in: partners))
        // A partner that isn't taking requests is not offered.
        let lantern = ReservationSeed.paperLantern
        XCTAssertNil(Rules.partner(for: [InviteStop(name: lantern.name, latitude: lantern.latitude, longitude: lantern.longitude)],
                                   in: partners))
        XCTAssertNil(Rules.partner(for: [ReservationSeed.juniperStop], in: []))
        // Case and spacing don't make it another bar.
        XCTAssertEqual(Rules.partner(for: [InviteStop(name: " juniper room ", latitude: juniper.latitude, longitude: juniper.longitude)],
                                     in: partners)?.partner.id, juniper.id)
    }

    // MARK: A bar's own page

    func testTheBarsPageShowsTheAskStillOpenElseTheLastOne() {
        var old = standing(.cantDo)
        old = ReservationRequest(id: "old", partnerId: old.partnerId, requestedBy: old.requestedBy, firstName: old.firstName,
                                 partySize: old.partySize, requestedFor: old.requestedFor, status: old.status, history: old.history,
                                 revision: old.revision, expiresAt: old.expiresAt)
        let open = standing(.requested)
        XCTAssertEqual(Rules.latest(of: [old, open], at: juniper.id, now: soon)?.id, open.id)
        XCTAssertEqual(Rules.latest(of: [old], at: juniper.id, now: soon)?.id, "old")
        XCTAssertNil(Rules.latest(of: [old, open], at: ReservationSeed.lowTide.id, now: soon))
        XCTAssertNil(Rules.latest(of: [standing(.withdrawn)], at: juniper.id, now: soon), "taken back: nothing to show")
        XCTAssertNil(Rules.latest(of: [draft()], at: juniper.id, now: soon))
        // Once its evening is over it has nothing to say.
        XCTAssertNil(Rules.latest(of: [old], at: juniper.id, now: asked.addingTimeInterval(ReservationRules.overAfter)))
        XCTAssertNotNil(Rules.latest(of: [old], at: juniper.id, now: asked))
    }

    // MARK: An evening at a bar

    func testTheSmallHoursBelongToTheNightBefore() {
        XCTAssertEqual(Rules.evening(of: at(15, 1), at: juniper, calendar: ny), at(14, 0))
        XCTAssertEqual(Rules.evening(of: at(14, 22, 30), at: juniper, calendar: ny), at(14, 0))
        XCTAssertEqual(Rules.evening(of: at(15, 3), at: juniper, calendar: ny), at(15, 0), "3 AM is after it closes")
        XCTAssertEqual(Rules.evening(of: at(15, 1), at: ReservationSeed.lowTide, calendar: ny), at(15, 0), "Low Tide closes at midnight")
        XCTAssertEqual(Rules.time(onEvening: at(14, 0), hour: 1, minute: 0, at: juniper, calendar: ny), at(15, 1))
        XCTAssertEqual(Rules.time(onEvening: at(14, 0), hour: 22, minute: 30, at: juniper, calendar: ny), at(14, 22, 30))
        XCTAssertEqual(Rules.time(onEvening: at(14, 12), hour: 17, minute: 0, at: juniper, calendar: ny), at(14, 17))
        XCTAssertEqual(Rules.time(onEvening: at(14, 0), hour: 1, minute: 0, at: ReservationSeed.lowTide, calendar: ny), at(14, 1))
        // Round trip: every time in a night comes back to the same night.
        for (hour, minute) in [(17, 0), (20, 15), (23, 59), (0, 0), (1, 45)] {
            let time = Rules.time(onEvening: at(14, 0), hour: hour, minute: minute, at: juniper, calendar: ny)
            XCTAssertEqual(Rules.evening(of: time, at: juniper, calendar: ny), at(14, 0), "\(hour):\(minute)")
            XCTAssertTrue(Rules.isOpen(juniper, at: time, calendar: ny), "\(hour):\(minute)")
        }
    }

    func testTheRequestPageStartsAtEightOnTheFirstEveningThatCanBeAsked() {
        XCTAssertEqual(Rules.suggested(now: at(12, 12), at: juniper, calendar: ny), at(12, 20))
        XCTAssertEqual(Rules.suggested(now: at(12, 18, 30), at: juniper, calendar: ny), at(13, 20), "under two hours to 8: tomorrow")
        var late = juniper
        late.opensAt = 22 * 60
        XCTAssertEqual(Rules.suggested(now: at(12, 12), at: late, calendar: ny), at(12, 22), "a bar that opens at 10")
        for now in [at(12, 12), at(12, 18, 30), at(12, 23, 50), at(13, 1)] {
            for partner in ReservationSeed.partners where partner.takesRequests {
                let start = Rules.suggested(now: now, at: partner, calendar: ny)
                XCTAssertNil(Rules.asking(time: start, partySize: 2, now: now, partner: partner, calendar: ny),
                             "\(partner.name) at \(now): the page opens on a time that can be asked")
            }
        }
    }

    // MARK: On the plan's page, before there is a table

    func testEveryoneOnThePlanReadsWhereTheAskStands() throws {
        func card(_ status: ReservationRequestStatus, viewer: String) -> ReservationCard? {
            Rules.card(for: ReservationSeed.request(status), venue: "Juniper Room", viewer: viewer, calendar: ny)
        }
        let mine = try XCTUnwrap(card(.requested, viewer: ReservationSeed.you))
        XCTAssertEqual(mine.title, ReservationCopy.table(for: 6, at: "Juniper Room"))
        XCTAssertEqual(mine.bookedLine, "You asked through Lore")
        XCTAssertEqual(mine.statusLine, "Asked Juniper Room for 10:30 PM")
        let theirs = try XCTUnwrap(card(.requested, viewer: ReservationSeed.jo))
        XCTAssertEqual(theirs.bookedLine, "Ben asked through Lore")
        XCTAssertEqual(theirs.statusLine, "Asked Juniper Room for 10:30 PM")
        XCTAssertEqual(card(.alternateOffered, viewer: ReservationSeed.jo)?.statusLine, "Juniper Room can do 10:45 PM instead")
        XCTAssertEqual(card(.cantDo, viewer: ReservationSeed.jo)?.statusLine, "Juniper Room can't do 10:30 PM")
        XCTAssertEqual(card(.cancelledByVenue, viewer: ReservationSeed.jo)?.statusLine, "Juniper Room had to cancel")
        // Only the person who asked is told nobody answered.
        XCTAssertEqual(card(.expired, viewer: ReservationSeed.you)?.statusLine, "No answer from Juniper Room about 10:30 PM")
        XCTAssertNil(card(.expired, viewer: ReservationSeed.jo))
        // An ask taken back has nothing to show anyone.
        XCTAssertNil(card(.withdrawn, viewer: ReservationSeed.you))
        XCTAssertNil(card(.withdrawn, viewer: ReservationSeed.jo))
        XCTAssertNil(Rules.card(for: draft(), venue: "Juniper Room", viewer: "you", calendar: ny))
        // It never says who else is coming, and never carries the note to the bar.
        for status in ReservationRequestStatus.allCases {
            for viewer in [ReservationSeed.you, ReservationSeed.jo] {
                guard let card = card(status, viewer: viewer) else { continue }
                let text = [card.title, card.when, card.bookedLine, card.statusLine ?? ""].joined(separator: " ")
                XCTAssertFalse(text.contains("birthday"), "\(status) for \(viewer)")
                XCTAssertFalse(text.contains(ReservationSeed.leo), "\(status) for \(viewer)")
            }
        }
    }

    // MARK: The words

    func testTheAskersWords() {
        let request = ReservationSeed.request(.requested)
        XCTAssertEqual(ReservationCopy.venueSees("Juniper Room"), "Juniper Room sees your first name, the time and how many. Nothing else.")
        XCTAssertEqual(ReservationCopy.venueSees("Juniper Room", withNote: true),
                       "Juniper Room sees your first name, the time, how many and your note. Nothing else.")
        XCTAssertEqual(ReservationCopy.hours(juniper), "5 PM to 2 AM")
        XCTAssertEqual(ReservationCopy.takes(juniper), "Tables from 5 PM to 2 AM, for up to 10.")
        XCTAssertEqual(ReservationCopy.clock(minute: 17 * 60 + 30), "5:30 PM")
        XCTAssertEqual(ReservationCopy.clock(minute: 24 * 60), "12 AM")
        XCTAssertEqual(ReservationCopy.clock(minute: 12 * 60), "12 PM")
        XCTAssertEqual(ReservationCopy.span(ReservationSeed.crawlSlot, calendar: ny), "9:30 PM to 10:15 PM")
        XCTAssertEqual(ReservationCopy.requestAnswerBy(request, venue: "Juniper Room", calendar: ny),
                       "Juniper Room has until Wed, Jan 13 · 10 AM to answer.")
        XCTAssertNil(ReservationCopy.requestAnswerBy(ReservationSeed.request(.confirmed), venue: "Juniper Room", calendar: ny))
        XCTAssertEqual(ReservationCopy.requestStanding(ReservationSeed.request(.withdrawn), venue: "Juniper Room", calendar: ny),
                       "You took this one back")
        // The table that is kept, said plainly.
        XCTAssertEqual(ReservationCopy.requestKeeps(changing(), venue: "Juniper Room", calendar: ny),
                       "Your table for 10:30 PM stays until they answer.")
        let back = done(.cantDo(note: nil), changing(), at: at(12, 12))
        XCTAssertEqual(ReservationCopy.requestKeeps(back, venue: "Juniper Room", calendar: ny),
                       "Juniper Room can't do 11 PM. Your table is still 10:30 PM.")
        let ask = changing()
        XCTAssertEqual(ReservationCopy.requestKeeps(done(.expire, ask, at: ask.expiresAt), venue: "Juniper Room", calendar: ny),
                       "No answer about 11 PM. Your table is still 10:30 PM.")
        XCTAssertNil(ReservationCopy.requestKeeps(request, venue: "Juniper Room", calendar: ny))
        XCTAssertNil(ReservationCopy.requestKeeps(standing(.confirmed), venue: "Juniper Room", calendar: ny))
    }

    func testEveryReasonAnAskCantGoOutIsAFactAboutTheBar() {
        let sayable: [ReservationRequestProblem] = [.notTaking, .noName, .party, .partyTooLarge(largest: 10), .outsideHours,
                                                    .outsideSlot, .tooSoon, .tooFar, .nothingNew]
        for problem in sayable {
            let line = ReservationCopy.line(for: problem, partner: juniper)
            XCTAssertNotNil(line, "\(problem)")
            XCTAssertFalse((line ?? "").lowercased().contains("you "), "\(problem): never a fault of the person's")
        }
        XCTAssertEqual(ReservationCopy.line(for: .partyTooLarge(largest: 10), partner: juniper), "Juniper Room takes tables of up to 10.")
        XCTAssertEqual(ReservationCopy.line(for: .outsideHours, partner: juniper), "Juniper Room takes tables from 5 PM to 2 AM.")
        for problem in [ReservationRequestProblem.notYourStep, .notNow, .closed, .alreadySent, .lapsed, .notDue, .notFound] {
            XCTAssertNil(ReservationCopy.line(for: problem, partner: juniper), "\(problem): only a retry mends it")
        }
    }
}
