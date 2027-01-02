import XCTest
@testable import LoreCore

/// `InMemoryReservationStore` against `ReservationStoreRules` (docs/universe/reservations.md, section 10):
/// only the booker changes, cancels or removes; a cancelled or past reservation can't be changed; every
/// change bumps the revision and records what changed; anyone but the booker never gets the private
/// details. Several viewers, one store, no network.
final class ReservationStoreTests: XCTestCase {
    private let booker = "ben", member = "sam", stranger = "zed"
    private let plan = "plan-1"
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }
    private var now: Date { ReservationSeed.now }

    private func table(_ id: String = "r1", startsAt: Date? = nil, party: Int = 4, planId: String? = nil,
                       bookedBy: String? = nil) -> Reservation {
        Reservation(id: id, provider: .resy, venue: ReservationSeed.carbone, startsAt: startsAt ?? at(14, 20), partySize: party,
                    confirmation: ReservationConfirmation(number: "RESY-7H2K9Q",
                                                          manageURL: URL(string: "https://resy.com/manage?made-up=1"),
                                                          nameOnBooking: "Ben", experience: "Dining Room", isPrepaid: true),
                    notes: "By the window.", bookedBy: bookedBy ?? booker, bookedByName: "Ben", planId: planId,
                    updatedAt: at(2, 15))
    }

    private func store(_ rows: [Reservation] = [], seen: [String: [String: Int]] = [:],
                       clock: Date? = nil) -> InMemoryReservationStore {
        let time = clock ?? now
        return InMemoryReservationStore(reservations: rows, members: [plan: [booker, member]], seen: seen, now: { time })
    }

    private func assertThrows<T>(_ expected: ReservationStoreError, _ work: @autoclosure () async throws -> T,
                                 file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await work()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ReservationStoreError, expected, file: file, line: line)
        }
    }

    private func first(_ count: Int, of stream: AsyncStream<ReservationEvent>) async -> [ReservationEvent] {
        var out: [ReservationEvent] = []
        for await event in stream {
            out.append(event)
            if out.count == count { break }
        }
        return out
    }

    // MARK: Saving and reading

    func testSavingKeepsItAndTheBookerGetsEverything() async throws {
        let store = store()
        let kept = try await store.save(table())
        XCTAssertEqual(kept, table())
        let mine = try await store.reservations(for: booker)
        XCTAssertEqual(mine, [table()])
        XCTAssertEqual(mine.first?.confirmation.number, "RESY-7H2K9Q")
        XCTAssertNotNil(mine.first?.confirmation.manageURL)
        // Not on a plan: nobody else has it.
        let theirs = try await store.reservations(for: member)
        XCTAssertEqual(theirs, [])
    }

    func testSavingRefusesWhatTheRulesRefuse() async throws {
        let store = store()
        await assertThrows(.invalid, try await store.save(table(party: 0)))
        await assertThrows(.invalid, try await store.save(table(party: 51)))
        await assertThrows(.invalid, try await store.save(table(startsAt: now.addingTimeInterval(-2 * 86_400))))
        await assertThrows(.invalid, try await store.save(table(startsAt: now.addingTimeInterval(400 * 86_400))))
        var long = table()
        long.notes = String(repeating: "n", count: 281)
        await assertThrows(.invalid, try await store.save(long))
        var elsewhere = table()
        elsewhere.confirmation.manageURL = URL(string: "https://evil.example/cancel")
        await assertThrows(.invalid, try await store.save(elsewhere))
        let everything = await store.everything()
        XCTAssertEqual(everything, [], "nothing refused was kept")
    }

    func testSavingTidiesTheNotes() async throws {
        let store = store()
        var r = table()
        r.notes = "  by the window \n"
        let kept = try await store.save(r)
        XCTAssertEqual(kept.notes, "by the window")
        r.notes = "   "
        let blank = try await store.save(r)
        XCTAssertNil(blank.notes)
    }

    func testOnlyTheBookerSavesOverTheirOwn() async throws {
        let store = store([table()])
        await assertThrows(.notYours, try await store.save(table(bookedBy: stranger)))
        var mine = table()
        mine.notes = "Two high chairs."
        let kept = try await store.save(mine)
        XCTAssertEqual(kept.notes, "Two high chairs.")
        // A save never loses a revision the store already has.
        let changed = try await store.change("r1", startsAt: at(14, 20, 30), partySize: nil, by: booker, at: now)
        XCTAssertEqual(changed.revision, 2)
        var stale = table()
        stale.startsAt = changed.startsAt
        let again = try await store.save(stale)
        XCTAssertEqual(again.revision, 2)
    }

    func testAnOldReservationCanStillBeSavedOverWithItsOwnTime() async throws {
        // Kept a month ago, for a table three weeks ago: loading it again is not a new booking.
        let old = table(startsAt: now.addingTimeInterval(-21 * 86_400))
        let store = store([old])
        var logged = old
        logged.status = .logged(nightId: "night-1")
        let kept = try await store.save(logged)
        XCTAssertEqual(kept.status, .logged(nightId: "night-1"))
    }

    func testTheListIsSoonestFirst() async throws {
        let store = store([table("late", startsAt: at(20, 20)), table("soon", startsAt: at(13, 19)), table("mid", startsAt: at(14, 20))])
        let ids = try await store.reservations(for: booker).map(\.id)
        XCTAssertEqual(ids, ["soon", "mid", "late"])
    }

    // MARK: Who sees what

    func testAMemberOfThePlanSeesItWithoutThePrivateDetails() async throws {
        let store = store([table(planId: plan)])
        let theirs = try await store.reservation(onPlan: plan, viewer: member)
        let seen = try XCTUnwrap(theirs)
        XCTAssertEqual(seen.id, "r1")
        XCTAssertEqual(seen.venue, ReservationSeed.carbone)
        XCTAssertEqual(seen.startsAt, at(14, 20))
        XCTAssertEqual(seen.partySize, 4)
        XCTAssertEqual(seen.bookedByName, "Ben")
        // Decision D3: never the number, the manage link or the name on the booking.
        XCTAssertNil(seen.confirmation.number)
        XCTAssertNil(seen.confirmation.manageURL)
        XCTAssertNil(seen.confirmation.nameOnBooking)
        XCTAssertFalse(seen.confirmation.hasPrivateDetails)
        // The seating and "Prepaid" are about the table, and the group sees them.
        XCTAssertEqual(seen.confirmation.experience, "Dining Room")
        XCTAssertTrue(seen.confirmation.isPrepaid)
        // The same through the list.
        let listed = try await store.reservations(for: member)
        XCTAssertEqual(listed, [seen])
        // And nowhere in what a member is handed, however it is written down.
        let json = String(decoding: try JSONEncoder().encode(listed), as: UTF8.self)
        XCTAssertFalse(json.contains("7H2K9Q"))
        XCTAssertFalse(json.contains("resy.com"))
    }

    func testTheBookerSeesEverythingOnThePlan() async throws {
        let store = store([table(planId: plan)])
        let mine = try await store.reservation(onPlan: plan, viewer: booker)
        XCTAssertEqual(mine, table(planId: plan))
        // An id's case doesn't change who someone is.
        let shouted = try await store.reservation(onPlan: plan, viewer: "BEN")
        XCTAssertEqual(shouted?.confirmation.number, "RESY-7H2K9Q")
    }

    func testSomeoneNotOnThePlanSeesNothing() async throws {
        let store = store([table(planId: plan)])
        let nothing = try await store.reservation(onPlan: plan, viewer: stranger)
        XCTAssertNil(nothing)
        let none = try await store.reservations(for: stranger)
        XCTAssertEqual(none, [])
        let noPlan = try await store.reservation(onPlan: "another-plan", viewer: booker)
        XCTAssertNil(noPlan)
        // Once they are on the plan, they see it. Taken off, they don't.
        await store.setMembers([booker, member, stranger], onPlan: plan)
        let added = try await store.reservation(onPlan: plan, viewer: stranger)
        XCTAssertEqual(added?.id, "r1")
        XCTAssertNil(added?.confirmation.number)
        await store.setMembers([booker], onPlan: plan)
        let gone = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertNil(gone)
    }

    func testABookedTableIsShownBeforeACancelledOneOnTheSamePlan() async throws {
        var cancelled = table("old", startsAt: at(14, 19), planId: plan)
        cancelled.status = .cancelled(at: at(10, 9))
        let store = store([cancelled, table("new", startsAt: at(14, 21), planId: plan)])
        let shown = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(shown?.id, "new")
        try await store.remove("new", by: booker)
        let left = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(left?.id, "old", "a cancelled table still shows, so the page can say so")
    }

    // MARK: Attach

    func testTheBookerPutsItOnAPlan() async throws {
        let store = store([table()])
        let before = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertNil(before)
        let attached = try await store.attach("r1", toPlan: plan, by: booker)
        XCTAssertEqual(attached.planId, plan)
        XCTAssertEqual(attached.revision, 1, "going on a plan is not a change to the table")
        XCTAssertNil(attached.lastChange)
        let after = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(after?.id, "r1")
    }

    func testOnlyTheBookerAttachesAndOnlyWhileItIsAhead() async throws {
        var cancelled = table("c")
        cancelled.status = .cancelled(at: at(10, 9))
        let store = store([table(), cancelled, table("past", startsAt: now.addingTimeInterval(-13 * 3600))])
        await assertThrows(.notYours, try await store.attach("r1", toPlan: plan, by: member))
        await assertThrows(.notFound, try await store.attach("nope", toPlan: plan, by: booker))
        await assertThrows(.invalid, try await store.attach("r1", toPlan: " ", by: booker))
        await assertThrows(.over, try await store.attach("c", toPlan: plan, by: booker))
        await assertThrows(.over, try await store.attach("past", toPlan: plan, by: booker))
    }

    // MARK: Change

    func testAChangeOfTimeBumpsTheRevisionAndSaysWhatMoved() async throws {
        let store = store([table(planId: plan)])
        let moved = try await store.change("r1", startsAt: at(14, 20, 30), partySize: nil, by: booker, at: now)
        XCTAssertEqual(moved.startsAt, at(14, 20, 30))
        XCTAssertEqual(moved.partySize, 4)
        XCTAssertEqual(moved.revision, 2)
        XCTAssertEqual(moved.updatedAt, now)
        XCTAssertEqual(moved.lastChange, ReservationChange(kind: .time, from: at(14, 20), to: at(14, 20, 30), at: now, revision: 2))
        XCTAssertEqual(ReservationCopy.changeLine(moved.lastChange, calendar: ReservationSeed.calendar), "Moved to 8:30 PM")
        // The member reads the same change.
        let theirs = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(theirs?.lastChange, moved.lastChange)
        XCTAssertEqual(theirs?.revision, 2)
    }

    func testAChangeOfPartySizeAndOfBoth() async throws {
        let store = store([table()])
        let later = now.addingTimeInterval(60)
        let bigger = try await store.change("r1", startsAt: nil, partySize: 6, by: booker, at: now)
        XCTAssertEqual(bigger.lastChange, ReservationChange(kind: .partySize, fromParty: 4, toParty: 6, at: now, revision: 2))
        let both = try await store.change("r1", startsAt: at(14, 21), partySize: 5, by: booker, at: later)
        XCTAssertEqual(both.revision, 3)
        XCTAssertEqual(both.lastChange, ReservationChange(kind: .time, from: at(14, 20), to: at(14, 21), fromParty: 6, toParty: 5,
                                                          at: later, revision: 3))
    }

    func testNothingNewIsNoChange() async throws {
        let store = store([table()])
        let events = store.events()
        let same = try await store.change("r1", startsAt: at(14, 20), partySize: 4, by: booker, at: now)
        XCTAssertEqual(same, table())
        let none = try await store.change("r1", startsAt: nil, partySize: nil, by: booker, at: now)
        XCTAssertEqual(none.revision, 1)
        // The next real change is the first thing a listener hears.
        _ = try await store.change("r1", startsAt: nil, partySize: 2, by: booker, at: now)
        let heard = await first(1, of: events)
        XCTAssertEqual(heard.count, 1)
        guard case .changed(let r)? = heard.first else { return XCTFail("\(heard)") }
        XCTAssertEqual(r.partySize, 2)
    }

    func testOnlyTheBookerChanges() async throws {
        let store = store([table(planId: plan)])
        await assertThrows(.notYours, try await store.change("r1", startsAt: at(14, 21), partySize: nil, by: member, at: now))
        await assertThrows(.notYours, try await store.change("r1", startsAt: nil, partySize: 8, by: stranger, at: now))
        await assertThrows(.notFound, try await store.change("nope", startsAt: nil, partySize: 8, by: booker, at: now))
        let untouched = try await store.reservation(onPlan: plan, viewer: booker)
        XCTAssertEqual(untouched, table(planId: plan))
    }

    func testAChangeHasToBeValid() async throws {
        let store = store([table()])
        await assertThrows(.invalid, try await store.change("r1", startsAt: nil, partySize: 0, by: booker, at: now))
        await assertThrows(.invalid, try await store.change("r1", startsAt: nil, partySize: 51, by: booker, at: now))
        await assertThrows(.invalid, try await store.change("r1", startsAt: now.addingTimeInterval(-3 * 86_400), partySize: nil,
                                                            by: booker, at: now))
        await assertThrows(.invalid, try await store.change("r1", startsAt: now.addingTimeInterval(366 * 86_400), partySize: nil,
                                                            by: booker, at: now))
        let kept = try await store.reservations(for: booker)
        XCTAssertEqual(kept, [table()])
    }

    func testACancelledOrPastReservationCannotBeChanged() async throws {
        let store = store([table(), table("past", startsAt: now.addingTimeInterval(-13 * 3600))])
        _ = try await store.cancel("r1", by: booker, at: now)
        await assertThrows(.over, try await store.change("r1", startsAt: at(14, 21), partySize: nil, by: booker, at: now))
        await assertThrows(.over, try await store.cancel("r1", by: booker, at: now))
        await assertThrows(.over, try await store.change("past", startsAt: nil, partySize: 2, by: booker, at: now))
        await assertThrows(.over, try await store.cancel("past", by: booker, at: now))
        // Still ahead at 11 hours in, over at 12.
        let late = InMemoryReservationStore(reservations: [table()])
        let elevenIn = at(14, 20).addingTimeInterval(11 * 3600), twelveIn = at(14, 20).addingTimeInterval(12 * 3600)
        let changed = try await late.change("r1", startsAt: nil, partySize: 5, by: booker, at: elevenIn)
        XCTAssertEqual(changed.partySize, 5)
        await assertThrows(.over, try await late.change("r1", startsAt: nil, partySize: 6, by: booker, at: twelveIn))
    }

    // MARK: Cancel

    func testCancellingMarksItAndDropsThePrivateDetails() async throws {
        let store = store([table(planId: plan)])
        let cancelled = try await store.cancel("r1", by: booker, at: now)
        XCTAssertEqual(cancelled.status, .cancelled(at: now))
        XCTAssertEqual(cancelled.revision, 2)
        XCTAssertEqual(cancelled.lastChange, ReservationChange(kind: .cancelled, from: at(14, 20), at: now, revision: 2))
        XCTAssertFalse(cancelled.confirmation.hasPrivateDetails, "the number goes when the table does")
        XCTAssertEqual(cancelled.planId, plan, "the plan keeps it, to say it was cancelled")
        XCTAssertEqual(cancelled.startsAt, at(14, 20))
        let theirs = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(theirs?.status, .cancelled(at: now))
    }

    func testOnlyTheBookerCancels() async throws {
        let store = store([table(planId: plan)])
        await assertThrows(.notYours, try await store.cancel("r1", by: member, at: now))
        await assertThrows(.notFound, try await store.cancel("nope", by: booker, at: now))
        let still = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertEqual(still?.status, .booked)
    }

    // MARK: Logged and removed

    func testMarkingItLoggedKeepsTheNightAndDropsThePrivateDetails() async throws {
        let store = store([table()])
        try await store.markLogged("r1", nightId: "night-9")
        let mine = try await store.reservations(for: booker)
        XCTAssertEqual(mine.first?.status, .logged(nightId: "night-9"))
        XCTAssertEqual(mine.first?.confirmation, ReservationConfirmation(experience: "Dining Room", isPrepaid: true))
        XCTAssertEqual(mine.first?.revision, 1)
        // A night that was logged is done with.
        await assertThrows(.over, try await store.change("r1", startsAt: nil, partySize: 2, by: booker, at: now))
        await assertThrows(.notFound, try await store.markLogged("nope", nightId: "night-9"))
        await assertThrows(.invalid, try await store.markLogged("r1", nightId: " "))
    }

    func testACancelledReservationIsNeverANight() async throws {
        let store = store([table()])
        _ = try await store.cancel("r1", by: booker, at: now)
        await assertThrows(.over, try await store.markLogged("r1", nightId: "night-9"))
    }

    func testOnlyTheBookerRemoves() async throws {
        let store = store([table(planId: plan)])
        await assertThrows(.notYours, try await store.remove("r1", by: member))
        await assertThrows(.notFound, try await store.remove("nope", by: booker))
        try await store.remove("r1", by: booker)
        let mine = try await store.reservations(for: booker)
        XCTAssertEqual(mine, [])
        let theirs = try await store.reservation(onPlan: plan, viewer: member)
        XCTAssertNil(theirs)
        await assertThrows(.notFound, try await store.remove("r1", by: booker))
    }

    // MARK: Seen

    func testAChangeIsNewToAMemberUntilTheySeeIt() async throws {
        let store = store([table(planId: plan)], seen: [("r1"): [member: 1]])
        var seen = await store.seenRevision("r1", userId: member)
        XCTAssertEqual(seen, 1)
        let moved = try await store.change("r1", startsAt: at(14, 20, 30), partySize: nil, by: booker, at: now)
        seen = await store.seenRevision("r1", userId: member)
        XCTAssertLessThan(seen, moved.revision, "\"Moved to 8:30 PM\" is new to Sam")
        await store.markSeen("r1", revision: moved.revision, userId: member)
        seen = await store.seenRevision("r1", userId: member)
        XCTAssertEqual(seen, 2, "and shows once")
        // The booker made the change, so it was never new to them.
        let own = await store.seenRevision("r1", userId: booker)
        XCTAssertEqual(own, 2)
    }

    func testSeenOnlyGoesForwardAndIsEachPersonsOwn() async throws {
        let store = store([table(planId: plan)])
        let fresh = await store.seenRevision("r1", userId: member)
        XCTAssertEqual(fresh, 0)
        await store.markSeen("r1", revision: 3, userId: member)
        await store.markSeen("r1", revision: 2, userId: member)
        let kept = await store.seenRevision("r1", userId: member)
        XCTAssertEqual(kept, 3)
        let other = await store.seenRevision("r1", userId: stranger)
        XCTAssertEqual(other, 0)
        let shouted = await store.seenRevision("r1", userId: "SAM")
        XCTAssertEqual(shouted, 3, "an id's case doesn't change who someone is")
        // Nothing is kept for a reservation that isn't there, and removing one forgets who saw it.
        await store.markSeen("nope", revision: 5, userId: member)
        let nothing = await store.seenRevision("nope", userId: member)
        XCTAssertEqual(nothing, 0)
        try await store.remove("r1", by: booker)
        let gone = await store.seenRevision("r1", userId: member)
        XCTAssertEqual(gone, 0)
    }

    func testSavingANewOneIsSeenByItsBooker() async throws {
        let store = store()
        _ = try await store.save(table())
        let own = await store.seenRevision("r1", userId: booker)
        XCTAssertEqual(own, 1)
    }

    // MARK: Events

    func testEventsArriveInOrder() async throws {
        let store = store()
        let events = store.events()
        let saved = try await store.save(table())
        let attached = try await store.attach("r1", toPlan: plan, by: booker)
        let moved = try await store.change("r1", startsAt: at(14, 20, 30), partySize: nil, by: booker, at: now)
        try await store.markLogged("r1", nightId: "night-9")
        _ = try await store.save(table("r2"))
        let cancelled = try await store.cancel("r2", by: booker, at: now)
        try await store.remove("r2", by: booker)

        let heard = await first(7, of: events)
        XCTAssertEqual(heard.count, 7)
        XCTAssertEqual(heard[0], .saved(saved))
        XCTAssertEqual(heard[1], .changed(attached))
        XCTAssertEqual(heard[2], .changed(moved))
        guard case .changed(let logged) = heard[3] else { return XCTFail("\(heard[3])") }
        XCTAssertEqual(logged.status, .logged(nightId: "night-9"))
        XCTAssertEqual(heard[4], .saved(table("r2")))
        XCTAssertEqual(heard[5], .cancelled(cancelled))
        XCTAssertEqual(heard[6], .removed(id: "r2"))
    }

    func testEveryListenerHearsEverythingAndARefusalIsSilent() async throws {
        let store = store([table(planId: plan)])
        let one = store.events(), two = store.events()
        await assertThrows(.notYours, try await store.cancel("r1", by: member, at: now))
        await assertThrows(.invalid, try await store.change("r1", startsAt: nil, partySize: 0, by: booker, at: now))
        let moved = try await store.change("r1", startsAt: at(14, 21), partySize: nil, by: booker, at: now)
        let heardByOne = await first(1, of: one), heardByTwo = await first(1, of: two)
        XCTAssertEqual(heardByOne, [.changed(moved)])
        XCTAssertEqual(heardByTwo, [.changed(moved)])
    }

    func testAListenerThatStopsIsForgotten() async {
        let broadcast = ReservationBroadcast<Int>()
        let stopped = broadcast.stream()
        let kept = broadcast.stream()
        XCTAssertEqual(broadcast.listenerCount, 2)
        // A page that goes away cancels the task it was listening in.
        let listening = Task { for await _ in stopped {} }
        listening.cancel()
        await listening.value
        XCTAssertEqual(broadcast.listenerCount, 1)
        broadcast.send(1)
        broadcast.send(2)
        broadcast.finish()
        var heard: [Int] = []
        for await n in kept { heard.append(n) }
        XCTAssertEqual(heard, [1, 2], "everything sent before the end, in order, then the end")
        XCTAssertEqual(broadcast.listenerCount, 0)
    }

    // MARK: The rules, on their own

    /// The same answers with no store at all: what a second implementation is held to.
    func testTheRulesArePure() throws {
        let r = table(planId: plan)
        XCTAssertTrue(ReservationStoreRules.isBooker("BEN", of: r))
        XCTAssertFalse(ReservationStoreRules.isBooker(member, of: r))
        XCTAssertEqual(ReservationStoreRules.asSeen(r, by: booker), r)
        XCTAssertFalse(ReservationStoreRules.asSeen(r, by: member).confirmation.hasPrivateDetails)
        let members = [plan: [booker, member]]
        XCTAssertTrue(ReservationStoreRules.canSee(r, viewer: booker, members: members))
        XCTAssertTrue(ReservationStoreRules.canSee(r, viewer: member, members: members))
        XCTAssertFalse(ReservationStoreRules.canSee(r, viewer: stranger, members: members))
        XCTAssertFalse(ReservationStoreRules.canSee(table(), viewer: member, members: members), "not on a plan")
        XCTAssertTrue(ReservationStoreRules.canSee(table(), viewer: booker, members: [:]))

        XCTAssertThrowsError(try ReservationStoreRules.changing(r, startsAt: nil, partySize: 2, by: member, at: now)) {
            XCTAssertEqual($0 as? ReservationStoreError, .notYours)
        }
        XCTAssertThrowsError(try ReservationStoreRules.cancelling(r, by: stranger, at: now)) {
            XCTAssertEqual($0 as? ReservationStoreError, .notYours)
        }
        XCTAssertThrowsError(try ReservationStoreRules.checkRemoving(r, by: member)) {
            XCTAssertEqual($0 as? ReservationStoreError, .notYours)
        }
        XCTAssertNoThrow(try ReservationStoreRules.checkRemoving(r, by: booker))
        let cancelled = try ReservationStoreRules.cancelling(r, by: booker, at: now)
        XCTAssertThrowsError(try ReservationStoreRules.changing(cancelled, startsAt: nil, partySize: 2, by: booker, at: now)) {
            XCTAssertEqual($0 as? ReservationStoreError, .over)
        }
        XCTAssertEqual(try ReservationStoreRules.changing(r, startsAt: nil, partySize: 4, by: booker, at: now), r)
        XCTAssertEqual(try ReservationStoreRules.changing(r, startsAt: nil, partySize: 5, by: booker, at: now).revision, 2)
        XCTAssertEqual(try ReservationStoreRules.attaching(table(), toPlan: plan, by: booker, now: now).planId, plan)
        XCTAssertEqual(try ReservationStoreRules.logging(r, nightId: "n").status, .logged(nightId: "n"))
    }
}
