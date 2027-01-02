import XCTest
@testable import LoreCore

/// The made-up reservations every test, screenshot and demo starts from (docs/universe/reservations.md,
/// section 10): each row is valid, and the seed store answers each of its people correctly.
final class ReservationSeedTests: XCTestCase {
    private let ny = ReservationSeed.calendar
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }
    private func ids(_ rows: [Reservation]) -> [String] { rows.map(\.id).sorted() }

    // MARK: The rows

    func testTheSeedIsTheSevenRowsOfThePlan() {
        let rows = ReservationSeed.reservations()
        XCTAssertEqual(rows.map(\.id), ["seed-resy", "seed-opentable", "seed-sevenrooms", "seed-sevenrooms-moved", "seed-tock",
                                        "seed-cancelled", "seed-lore"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 7)
        XCTAssertEqual(rows.map(\.provider), [.resy, .openTable, .sevenRooms, .sevenRooms, .tock, .resy, .lore])
        XCTAssertEqual(rows.map(\.venue.name), ["Carbone", "Gramercy Tavern", "Dante", "Dante", "Atomix", "Bar Pisellino", "Juniper Room"])
        XCTAssertEqual(rows.map(\.partySize), [4, 2, 6, 6, 2, 3, 6])
        XCTAssertEqual(rows.map(\.bookedBy), ["you", "you", "Noah", "Noah", "you", "Sam", "you"])
        XCTAssertEqual(rows.map(\.startsAt), [at(14, 20), at(15, 19, 30), at(16, 21, 15), at(16, 21, 45), at(23, 18), at(13, 18, 30),
                                              at(14, 22, 30)])
    }

    /// The days are the ones the plan names: Thursday the 14th, Friday the 15th, and so on.
    func testTheSeedsDaysAreTheRightWeekdays() {
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.resy().startsAt, calendar: ny), "Thu, Jan 14 \u{00B7} 8 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.openTable().startsAt, calendar: ny), "Fri, Jan 15 \u{00B7} 7:30 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.sevenRooms.startsAt, calendar: ny), "Sat, Jan 16 \u{00B7} 9:15 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.sevenRoomsMoved.startsAt, calendar: ny), "Sat, Jan 16 \u{00B7} 9:45 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.tock().startsAt, calendar: ny), "Sat, Jan 23 \u{00B7} 6 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.cancelled.startsAt, calendar: ny), "Wed, Jan 13 \u{00B7} 6:30 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.lore().startsAt, calendar: ny), "Thu, Jan 14 \u{00B7} 10:30 PM")
        XCTAssertEqual(ReservationCopy.when(ReservationSeed.now, calendar: ny), "Tue, Jan 12 \u{00B7} 12 PM")
    }

    func testEverySeedRowIsValid() {
        for r in ReservationSeed.reservations() {
            XCTAssertEqual(ReservationRules.problems(r), [], r.id)
            XCTAssertTrue(ReservationRules.isValid(r, now: ReservationSeed.now), r.id)
            XCTAssertFalse(r.isOver(now: ReservationSeed.now), "\(r.id) is still ahead at the seed's now")
            XCTAssertLessThanOrEqual(r.updatedAt, ReservationSeed.now, r.id)
            if let link = r.confirmation.manageURL {
                XCTAssertEqual(ReservationRules.manageURL(link, for: r.provider), link, r.id)
                XCTAssertTrue(link.absoluteString.contains("made-up"), "\(r.id): a seed link is plainly made up")
            }
            XCTAssertEqual(r.lastChange?.revision ?? 1, r.revision, r.id)
        }
    }

    func testEachRowIsInTheStateThePlanGivesIt() {
        XCTAssertEqual(ReservationSeed.resy().planId, ReservationSeed.planCarbone)
        XCTAssertEqual(ReservationSeed.resy().confirmation.experience, "Dining Room")
        XCTAssertNil(ReservationSeed.openTable().planId, "not on a plan yet")
        XCTAssertEqual(ReservationSeed.sevenRooms.planId, ReservationSeed.planDante)
        XCTAssertNil(ReservationSeed.sevenRooms.lastChange)

        let moved = ReservationSeed.sevenRoomsMoved
        XCTAssertEqual(moved.lastChange?.kind, .time)
        XCTAssertEqual(moved.lastChange?.from, ReservationSeed.sevenRooms.startsAt)
        XCTAssertEqual(moved.lastChange?.to, moved.startsAt)
        XCTAssertEqual(moved.revision, 2)
        XCTAssertEqual(ReservationCopy.changeLine(moved.lastChange, calendar: ny), "Moved to 9:45 PM")

        XCTAssertTrue(ReservationSeed.tock().confirmation.isPrepaid)
        XCTAssertEqual(ReservationSeed.tock().confirmation.experience, "Chef's Counter")
        XCTAssertNil(ReservationSeed.tock().planId)

        XCTAssertTrue(ReservationSeed.cancelled.status.isCancelled)
        XCTAssertEqual(ReservationSeed.cancelled.lastChange?.kind, .cancelled)
        XCTAssertFalse(ReservationSeed.cancelled.confirmation.hasPrivateDetails, "a cancelled table keeps no number")

        XCTAssertEqual(ReservationSeed.lore().provider, .lore)
        XCTAssertNil(ReservationSeed.lore().confirmation.manageURL)
        for r in ReservationSeed.reservations() where r.id != "seed-cancelled" { XCTAssertEqual(r.status, .booked, r.id) }
    }

    func testThePlanTitleIsWhatThePlanMakerWouldCallIt() {
        XCTAssertEqual(ReservationSeed.planCarboneTitle, "Thursday at Carbone")
        let plans = ReservationSeed.members()
        XCTAssertEqual(plans[ReservationSeed.planCarbone], ["you", "Sam", "Ava"], "Sam and Ava are in")
        XCTAssertEqual(Set(plans.keys), [ReservationSeed.planCarbone, ReservationSeed.planDante, ReservationSeed.planDanteMoved,
                                         ReservationSeed.planPisellino, ReservationSeed.planJuniper])
        // Every row that is on a plan is on a plan the seed knows, with its booker on it.
        for r in ReservationSeed.reservations() {
            guard let plan = r.planId else { continue }
            XCTAssertTrue(plans[plan]?.contains(r.bookedBy) ?? false, r.id)
        }
    }

    // MARK: The store, for each person

    func testYouSeeYourOwnInFullAndOthersWithoutTheirPrivateDetails() async throws {
        let store = ReservationSeed.store()
        let mine = try await store.reservations(for: ReservationSeed.you)
        XCTAssertEqual(mine.map(\.id), ["seed-cancelled", "seed-resy", "seed-lore", "seed-opentable", "seed-sevenrooms",
                                        "seed-sevenrooms-moved", "seed-tock"], "soonest first")
        for r in mine where r.bookedBy == ReservationSeed.you && r.provider != .lore {
            XCTAssertNotNil(r.confirmation.number, r.id)
            XCTAssertNotNil(r.confirmation.manageURL, r.id)
        }
        for r in mine where r.bookedBy != ReservationSeed.you {
            XCTAssertFalse(r.confirmation.hasPrivateDetails, "\(r.id): Noah's and Sam's numbers stay theirs")
        }
    }

    func testEachFriendSeesOnlyThePlansTheyAreOn() async throws {
        let store = ReservationSeed.store()
        let noah = try await store.reservations(for: ReservationSeed.noah)
        XCTAssertEqual(ids(noah), ["seed-sevenrooms", "seed-sevenrooms-moved"])
        XCTAssertEqual(noah.first?.confirmation.number, "SR-48213", "the booker has his own number")

        let sam = try await store.reservations(for: ReservationSeed.sam)
        XCTAssertEqual(ids(sam), ["seed-cancelled", "seed-resy"])
        XCTAssertNil(sam.first { $0.id == "seed-resy" }?.confirmation.number)

        let ava = try await store.reservations(for: ReservationSeed.ava)
        XCTAssertEqual(ids(ava), ["seed-resy"])
        let jo = try await store.reservations(for: ReservationSeed.jo)
        XCTAssertEqual(ids(jo), ["seed-lore", "seed-sevenrooms", "seed-sevenrooms-moved"])
        let leo = try await store.reservations(for: ReservationSeed.leo)
        XCTAssertEqual(ids(leo), ["seed-cancelled", "seed-lore"])
        let stranger = try await store.reservations(for: "nobody")
        XCTAssertEqual(stranger, [])
    }

    func testThePlansAnswerTheBookerAMemberAndAStranger() async throws {
        let store = ReservationSeed.store()
        let booker = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.you)
        XCTAssertEqual(booker, ReservationSeed.resy())
        let member = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.sam)
        XCTAssertEqual(member?.id, "seed-resy")
        XCTAssertEqual(member?.confirmation, ReservationConfirmation(experience: "Dining Room"))
        let stranger = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.leo)
        XCTAssertNil(stranger, "Leo isn't on Thursday at Carbone")

        // The member's view: you, on Noah's plan.
        let yours = try await store.reservation(onPlan: ReservationSeed.planDante, viewer: ReservationSeed.you)
        XCTAssertEqual(yours?.bookedByName, "Noah")
        XCTAssertNil(yours?.confirmation.number)
        let cancelled = try await store.reservation(onPlan: ReservationSeed.planPisellino, viewer: ReservationSeed.you)
        XCTAssertEqual(cancelled?.status.isCancelled, true)
        let none = try await store.reservation(onPlan: "seed-plan-nothing", viewer: ReservationSeed.you)
        XCTAssertNil(none)
    }

    /// Noah's move is the one thing you haven't seen.
    func testOnlyTheMoveIsNewToYou() async throws {
        let store = ReservationSeed.store()
        for r in try await store.reservations(for: ReservationSeed.you) {
            let seen = await store.seenRevision(r.id, userId: ReservationSeed.you)
            if r.id == "seed-sevenrooms-moved" {
                XCTAssertLessThan(seen, r.revision, "a time change you haven't seen")
            } else if r.bookedBy != ReservationSeed.you {
                XCTAssertEqual(seen, r.revision, r.id)
            }
        }
        await store.markSeen("seed-sevenrooms-moved", revision: 2, userId: ReservationSeed.you)
        let after = await store.seenRevision("seed-sevenrooms-moved", userId: ReservationSeed.you)
        XCTAssertEqual(after, 2)
    }

    /// The seed store keeps the seed's clock, so its tables are ahead whenever a test runs.
    func testTheSeedStoreCanBeChangedLikeAnyOther() async throws {
        let store = ReservationSeed.store()
        let attached = try await store.attach("seed-opentable", toPlan: ReservationSeed.planCarbone, by: ReservationSeed.you)
        XCTAssertEqual(attached.planId, ReservationSeed.planCarbone)
        let moved = try await store.change("seed-resy", startsAt: at(14, 20, 30), partySize: nil, by: ReservationSeed.you,
                                           at: ReservationSeed.now)
        XCTAssertEqual(ReservationCopy.changeLine(moved.lastChange, calendar: ny), "Moved to 8:30 PM")
        do {
            _ = try await store.change("seed-sevenrooms", startsAt: nil, partySize: 8, by: ReservationSeed.you, at: ReservationSeed.now)
            XCTFail("Noah's table is Noah's to change")
        } catch {
            XCTAssertEqual(error as? ReservationStoreError, .notYours)
        }
    }

    func testAnyoneCanPlayYou() async throws {
        let account = "0de00000-0000-4000-8000-0000000000a1"
        let store = ReservationSeed.store(viewer: account)
        let mine = try await store.reservations(for: account)
        XCTAssertEqual(mine.count, 7)
        XCTAssertEqual(mine.filter { $0.bookedBy == account }.map(\.id).sorted(),
                       ["seed-lore", "seed-opentable", "seed-resy", "seed-tock"])
        let plan = try await store.reservation(onPlan: ReservationSeed.planDante, viewer: account)
        XCTAssertEqual(plan?.id, "seed-sevenrooms")
        let seen = await store.seenRevision("seed-sevenrooms-moved", userId: account)
        XCTAssertEqual(seen, 1)
        XCTAssertEqual(ReservationSeed.request(.requested, viewer: account).requestedBy, account)
    }

    // MARK: What a connector might read

    func testTheParsedExamples() {
        XCTAssertEqual(ReservationSeed.parsedResy.missing, [])
        XCTAssertEqual(ReservationSeed.parsedResy.startsAt(calendar: ny), ReservationSeed.resy().startsAt)
        XCTAssertEqual(ReservationSeed.parsedResy.partySize, ReservationSeed.resy().partySize)
        XCTAssertEqual(ReservationSeed.parsedBareLink.missing, [.day, .time, .partySize])
        XCTAssertEqual(ReservationSeed.parsedBareLink.confidence, .guess)
        XCTAssertEqual(ReservationSeed.parsedBareLink.venue?.name, ReservationText.deslug("bar-pisellino"))
    }

    // MARK: Partner bars and the request

    /// No real venue is ever shown as a partner.
    func testEveryPartnerIsInvented() {
        XCTAssertEqual(ReservationSeed.partners.map(\.name), ["Juniper Room", "Low Tide", "Paper Lantern"])
        XCTAssertEqual(Set(ReservationSeed.partners.map(\.id)).count, 3)
        let booked = Set(["Carbone", "Gramercy Tavern", "Dante", "Atomix", "Bar Pisellino"])
        for partner in ReservationSeed.partners {
            XCTAssertFalse(booked.contains(partner.name), partner.name)
            XCTAssertLessThan(partner.opensAt, partner.closesAt, partner.name)
            XCTAssertTrue((1...ReservationRules.maxParty).contains(partner.largestParty), partner.name)
        }
        XCTAssertTrue(ReservationSeed.juniperRoom.takesRequests)
        XCTAssertFalse(ReservationSeed.paperLantern.takesRequests, "one partner whose page has only its links")
        XCTAssertEqual(ReservationSeed.lore().venue.name, ReservationSeed.juniperRoom.name)
    }

    func testTheCrawlSlot() {
        let slot = ReservationSeed.crawlSlot
        XCTAssertEqual(slot.label, "West Village crawl, stop 2")
        XCTAssertEqual(slot.partnerId, ReservationSeed.juniperRoom.id)
        XCTAssertEqual(PlanTime.label(slot.startsAt, ny), "9:30 PM")
        XCTAssertEqual(PlanTime.label(slot.endsAt, ny), "10:15 PM")
        // Inside the bar's hours.
        let minutes = ny.component(.hour, from: slot.startsAt) * 60 + ny.component(.minute, from: slot.startsAt)
        XCTAssertTrue((ReservationSeed.juniperRoom.opensAt...ReservationSeed.juniperRoom.closesAt).contains(minutes))
        XCTAssertEqual(ReservationSeed.slotRequest().slotId, slot.id)
        XCTAssertEqual(ReservationSeed.slotRequest().requestedFor, slot.startsAt)
        XCTAssertLessThanOrEqual(ReservationSeed.slotRequest().partySize, slot.largestParty ?? 0)
    }

    func testTheRequestInEachOfItsStates() {
        XCTAssertEqual(ReservationRequestStatus.allCases.count, 7)
        for status in ReservationRequestStatus.allCases {
            let request = ReservationSeed.request(status)
            XCTAssertEqual(request.status, status)
            XCTAssertEqual(request.history.last?.status, status, "\(status): the last step is where it stands")
            XCTAssertEqual(request.history.first?.status, .requested)
            XCTAssertEqual(request.history.first?.side, .guest)
            XCTAssertEqual(request.revision, request.history.count, "\(status)")
            XCTAssertEqual(request.history.map(\.revision), Array(1...request.history.count))
            XCTAssertEqual(request.history.map(\.at), request.history.map(\.at).sorted(), "\(status): in order")
            XCTAssertEqual(request.partnerId, ReservationSeed.juniperRoom.id)
            XCTAssertEqual(request.planId, ReservationSeed.planJuniper)
            XCTAssertEqual(request.requestedFor, ReservationSeed.lore().startsAt)
            XCTAssertEqual(request.partySize, ReservationSeed.lore().partySize)
            XCTAssertLessThanOrEqual(request.partySize, ReservationSeed.juniperRoom.largestParty)
            XCTAssertEqual(request.firstName, "Ben", "a first name is all the bar learns about who")
            XCTAssertEqual(request.offered != nil, status == .alternateOffered, "\(status)")
            // 24 hours after it was made, or 2 hours before the table, whichever is first.
            XCTAssertEqual(request.expiresAt, min(ReservationSeed.requestedAt.addingTimeInterval(24 * 3600),
                                                  request.requestedFor.addingTimeInterval(-2 * 3600)))
        }
        XCTAssertEqual(ReservationSeed.request(.expired).history.last?.side, .clock)
        XCTAssertEqual(ReservationSeed.request(.expired).history.last?.at, ReservationSeed.request(.expired).expiresAt)
        XCTAssertEqual(ReservationSeed.request(.cancelledByVenue).history.map(\.status), [.requested, .confirmed, .cancelledByVenue])
        XCTAssertEqual(ReservationSeed.request(.withdrawn).history.last?.side, .guest)
        XCTAssertEqual(PlanTime.label(ReservationSeed.request(.alternateOffered).offered ?? .distantPast, ny), "10:45 PM")
    }

    func testWhichStatusesAreClosed() {
        XCTAssertEqual(ReservationRequestStatus.allCases.filter(\.isClosed), [.cantDo, .withdrawn, .cancelledByVenue, .expired])
        XCTAssertEqual(ReservationRequestStatus.allCases.filter { !$0.isClosed }, [.requested, .confirmed, .alternateOffered])
    }

    /// The bar's row has what a bar may see and an id to answer with. Nothing about who else, or which plan.
    func testADeskRowHoldsOnlyWhatABarMaySee() throws {
        let row = PartnerDeskRow(id: "seed-request-juniper", firstName: "Ben", partySize: 6, time: at(14, 22, 30),
                                 note: "A birthday, nothing fancy.", slotLabel: nil, status: .requested)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "firstName", "partySize", "time", "note", "status"])
        let withSlot = PartnerDeskRow(id: "s", firstName: "Ben", partySize: 8, time: at(16, 21, 30),
                                      slotLabel: ReservationSeed.crawlSlot.label, status: .confirmed)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(withSlot)) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["id", "firstName", "partySize", "time", "slotLabel", "status"])
    }

    // MARK: Screen names

    func testTheRuleForScreenNames() {
        XCTAssertEqual(ReservationShotNames.problems(in: []), [])
        XCTAssertEqual(ReservationShotNames.problems(in: ["reservation-row", "reservation-row-dark"]), [])
        XCTAssertEqual(ReservationShotNames.problems(in: ["reservation-review-missing-dark", "reservation-review-missing",
                                                          "reservation-tour-1", "reservation-tour-1-dark"]), [])
        XCTAssertEqual(ReservationShotNames.problems(in: ["reservation-row"]), ["reservation-row: no reservation-row-dark"])
        XCTAssertEqual(ReservationShotNames.problems(in: ["reservation-row-dark"]),
                       ["reservation-row-dark: no light screen called reservation-row"])
        XCTAssertEqual(ReservationShotNames.problems(in: ["reservation-row", "reservation-row", "reservation-row-dark"]),
                       ["reservation-row: listed 2 times"])
        XCTAssertEqual(ReservationShotNames.problems(in: ["plan-row", "plan-row-dark"]).count, 2, "not a reservation screen")
        XCTAssertFalse(ReservationShotNames.problems(in: ["reservation-", "reservation--dark"]).isEmpty)
        XCTAssertFalse(ReservationShotNames.problems(in: ["reservation-Row", "reservation-Row-dark"]).isEmpty)
        XCTAssertFalse(ReservationShotNames.problems(in: ["reservation-row 2", "reservation-row 2-dark"]).isEmpty)
    }
}
