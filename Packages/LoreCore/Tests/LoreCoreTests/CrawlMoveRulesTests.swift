import XCTest
@testable import LoreCore

/// "Time to move": when the host's button lights, that the clock sends nothing by itself, and
/// who a move is carried to. docs/universe/bar-crawls.md, sections 3 (G3) and 5.7.
final class CrawlMoveRulesTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Engine = CrawlLiveEngine

    private let plan = CrawlSeed.westVillage
    private let host = CrawlSeed.noah.id
    private var roster: CrawlRoster { S.world(at: .weekBefore).roster(of: S.westVillageId) }

    private func at(_ index: Int, since: Date) -> CrawlLiveState { CrawlLiveState(phase: .at(stopIndex: index), since: since) }

    // MARK: When the button lights

    func testSuggestsMoveTurnsOnFiveMinutesBeforeTheWalkHasToBegin() {
        XCTAssertEqual(plan.legs.map(\.walkMinutes), [6, 6, 8])
        XCTAssertEqual(CrawlMoveRules.headStart, 5)
        // At Bar Pisellino: Dante is at 9:15, six minutes away. 9:15 less 6 less 5 is 9:04.
        let first = at(0, since: S.at(16, 20))
        XCTAssertEqual(CrawlMoveRules.lightsAt(Engine.moment(first, plan: plan, now: S.at(16, 20, 30)), plan: plan), S.at(16, 21, 4))
        XCTAssertFalse(Engine.suggestsMove(first, plan: plan, now: S.at(16, 21, 3)))
        XCTAssertTrue(Engine.suggestsMove(first, plan: plan, now: S.at(16, 21, 4)))
        XCTAssertTrue(Engine.suggestsMove(first, plan: plan, now: S.at(16, 21, 40)), "and stays on while they haven't said it")
        // At Dante: Employees Only at 10:30, six minutes away.
        let second = at(1, since: S.at(16, 21, 13))
        XCTAssertFalse(Engine.suggestsMove(second, plan: plan, now: S.at(16, 22, 18)))
        XCTAssertTrue(Engine.suggestsMove(second, plan: plan, now: S.at(16, 22, 19)))
        // At Employees Only: Smalls at 11:45, eight minutes away.
        let third = at(2, since: S.at(16, 22, 28))
        XCTAssertFalse(Engine.suggestsMove(third, plan: plan, now: S.at(16, 23, 31)))
        XCTAssertTrue(Engine.suggestsMove(third, plan: plan, now: S.at(16, 23, 32)))
        // With no taps from the host at all, it lights by the plan's own times too.
        XCTAssertTrue(Engine.suggestsMove(Engine.untouched(plan), plan: plan, now: S.at(16, 21, 4)))
    }

    func testItNeverLightsWhereThereIsNoWalkToSay() {
        let fresh = Engine.untouched(plan)
        XCTAssertFalse(Engine.suggestsMove(fresh, plan: plan, now: S.at(16, 19, 59)), "before it starts")
        XCTAssertFalse(Engine.suggestsMove(at(3, since: S.at(16, 23, 44)), plan: plan, now: S.at(17, 1)), "at the last stop")
        XCTAssertNil(CrawlMoveRules.lightsAt(Engine.moment(at(3, since: S.at(16, 23, 44)), plan: plan, now: S.at(17, 1)), plan: plan))
        XCTAssertFalse(Engine.suggestsMove(CrawlLiveState(phase: .over, since: S.at(17, 1, 10)), plan: plan, now: S.at(17, 1, 11)))
        XCTAssertFalse(Engine.suggestsMove(fresh, plan: plan, now: S.at(17, 3)), "after the night")
        // Spent once it's been said for that walk.
        let said = Engine.apply(.move(by: host), to: at(1, since: S.at(16, 21, 13)), plan: plan, roster: roster, now: S.at(16, 22, 20)).state
        XCTAssertFalse(Engine.suggestsMove(said, plan: plan, now: S.at(16, 22, 25)), "walking: it's been said")
        // A walk nobody measured counts as no walk: five minutes before the stop's time.
        var bare = plan
        bare.legs = []
        XCTAssertFalse(Engine.suggestsMove(at(0, since: S.at(16, 20)), plan: bare, now: S.at(16, 21, 9)))
        XCTAssertTrue(Engine.suggestsMove(at(0, since: S.at(16, 20)), plan: bare, now: S.at(16, 21, 10)))
    }

    // MARK: It sends nothing itself

    func testTheClockSendsNothing() async throws {
        // A whole night with no taps from the host: asked every minute whether it's time, the
        // prompt comes on for each walk, and nothing is recorded, changed or handed to anyone.
        let recorder = RecordingCrawlMoves()
        let store = LocalCrawlStore(world: S.world(now: S.at(16, 19)), now: { S.at(16, 19) })
        let before = await store.world
        let fresh = Engine.untouched(plan)
        var lit = 0
        for minute in 0..<(7 * 60) {
            if Engine.suggestsMove(fresh, plan: plan, now: S.at(16, 20).addingTimeInterval(Double(minute) * 60)) { lit += 1 }
        }
        XCTAssertGreaterThan(lit, 10, "the prompt did come on, for each walk")
        XCTAssertEqual(recorder.notes, [])
        let after = await store.world
        XCTAssertEqual(after, before)
        XCTAssertEqual(fresh, Engine.untouched(plan), "asking changes nothing")
        // And no action but the host's own tap makes a note.
        let state = at(1, since: S.at(16, 21, 13))
        let others: [CrawlLiveAction] = [.start(by: host), .arrive(stopIndex: 2, by: host), .finish(by: host),
                                         .checkIn(personId: S.sam.id, stopId: "s2"), .runningLate(personId: S.sam.id, meetsAtStopId: nil),
                                         .move(by: S.sam.id)]
        for action in others {
            let events = Engine.apply(action, to: state, plan: plan, roster: roster, now: S.at(16, 22, 25)).events
            XCTAssertEqual(CrawlMoveRules.notes(for: events, plan: plan, roster: roster), [], "\(action)")
        }
    }

    // MARK: One move per walk, to the people going

    func testTheRecorderGetsOneMovePerLegAddressedOnlyToPeopleGoing() async throws {
        let clock = Clock(S.at(16, 19, 50))
        var world = S.world(now: clock.now)
        // Ben waits, Theo asked, Dev was taken off, Jess was told not this time: none of them is going.
        world.rosters[S.westVillageId]?.rsvps += [
            CrawlRSVP(person: S.ben, status: .waitlisted, order: 7), CrawlRSVP(person: S.theo, status: .asked, order: 8),
            CrawlRSVP(person: S.dev, status: .takenOff, order: 9), CrawlRSVP(person: S.jess, status: .turnedDown, order: 10),
        ]
        world.live = [:]
        let store = LocalCrawlStore(world: world, now: { clock.now })
        let recorder = RecordingCrawlMoves()
        /// The store sends nothing: whoever asked it carries the notes on.
        func tap(_ action: CrawlLiveAction, at time: Date) async throws {
            clock.now = time
            for note in try await store.liveResult(action, crawlId: S.westVillageId).notes { await recorder.deliver(note) }
        }

        try await tap(.start(by: host), at: S.at(16, 19, 50))
        XCTAssertEqual(recorder.notes, [], "starting isn't a move")
        try await tap(.move(by: host), at: S.at(16, 21, 5))
        try await tap(.move(by: host), at: S.at(16, 21, 6))            // a second tap: dropped
        try await tap(.move(by: S.sam.id), at: S.at(16, 21, 7))        // not the host: dropped
        XCTAssertEqual(recorder.notes.count, 1)
        let going = [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya].map(\.id)
        XCTAssertEqual(recorder.notes[0], CrawlMoveNote(crawlId: S.westVillageId,
                                                        move: CrawlMove(toStopId: "s2", sentBy: host, at: S.at(16, 21, 5)),
                                                        stopName: "Dante", walk: plan.legs[0], to: going))

        // Sam can't make the rest of it. The next move isn't for him.
        try await tap(.arrive(stopIndex: 1, by: host), at: S.at(16, 21, 13))
        clock.now = S.at(16, 21, 40)
        _ = try await store.rsvp(.leave(personId: S.sam.id), crawlId: S.westVillageId)
        try await tap(.move(by: host), at: S.at(16, 22, 20))
        try await tap(.arrive(stopIndex: 2, by: host), at: S.at(16, 22, 28))
        try await tap(.move(by: host), at: S.at(16, 23, 35))
        try await tap(.arrive(stopIndex: 3, by: host), at: S.at(16, 23, 44))
        try await tap(.move(by: host), at: S.at(16, 23, 50))           // nowhere after the last stop: dropped
        try await tap(.finish(by: host), at: S.at(17, 1, 10))

        XCTAssertEqual(recorder.notes.map(\.move.toStopId), ["s2", "s3", "s4"], "one per leg, three legs")
        XCTAssertEqual(recorder.notes.map(\.stopName), ["Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(recorder.notes.map { $0.walk?.walkMinutes }, [6, 6, 8])
        XCTAssertEqual(Set(recorder.notes.map(\.id)).count, 3)
        for note in recorder.notes.dropFirst() {
            XCTAssertEqual(note.to, [S.noah, S.ava, S.jo, S.leo, S.maya].map(\.id), "everyone going, and never someone who left")
            XCTAssertFalse(note.isFor(S.sam.id))
        }
        for note in recorder.notes {
            for gone in [S.ben, S.theo, S.dev, S.jess, S.jordan] { XCTAssertFalse(note.isFor(gone.id), gone.name) }
            XCTAssertTrue(note.isFor(S.maya.id.uppercased()), "ids as the server compares them")
            XCTAssertEqual(note.crawlId, S.westVillageId)
        }
        // A bar is never a person on the list, so a move can't be for one.
        XCTAssertFalse(recorder.notes.contains { note in S.venues.contains { note.isFor($0.id) } })
    }

    func testWhoAMoveIsFor() {
        XCTAssertEqual(CrawlMoveRules.recipients(in: roster), [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya])
        XCTAssertEqual(CrawlMoveRules.recipients(in: S.world(at: .weekBefore).roster(of: S.juniperId)).count, 12, "not the two waiting")
        XCTAssertEqual(CrawlMoveRules.recipients(in: S.world(at: .weekBefore).roster(of: S.birthdayId)).map(\.firstName),
                       ["Jo", "Noah", "Ava", "Leo", "Maya"], "not the two who asked")
        XCTAssertEqual(CrawlMoveRules.recipients(in: CrawlRoster()), [])
    }

    // MARK: The note

    func testANoteIsUpForTwoMinutes() throws {
        let sent = S.at(16, 21, 5)
        let note = try XCTUnwrap(CrawlMoveRules.note(for: CrawlMove(toStopId: "s2", sentBy: host, at: sent), plan: plan, going: [S.sam]))
        XCTAssertEqual(CrawlMoveRules.bannerFor, 120)
        XCTAssertFalse(note.isUp(now: sent.addingTimeInterval(-1)))
        XCTAssertTrue(note.isUp(now: sent))
        XCTAssertTrue(note.isUp(now: sent.addingTimeInterval(119)))
        XCTAssertFalse(note.isUp(now: sent.addingTimeInterval(120)))
        XCTAssertEqual(note.id, S.westVillageId + ">s2")
        XCTAssertNil(CrawlMoveRules.note(for: CrawlMove(toStopId: "nowhere", sentBy: host, at: sent), plan: plan, going: [S.sam]))
        // A move to the first stop has no walk before it, and a skipped bar's walk isn't the one on the plan.
        XCTAssertNil(CrawlMoveRules.note(for: CrawlMove(toStopId: "s1", sentBy: host, at: sent), plan: plan, going: [])?.walk)
    }

    func testAPhoneThatReadsTheCrawlFindsAMoveWhileItIsUp() {
        let sent = S.at(16, 21, 5)
        let state = CrawlLiveState(phase: .walking(toStopIndex: 1), since: sent, moves: [CrawlMove(toStopId: "s2", sentBy: host, at: sent)])
        let found = CrawlMoveRules.current(state, plan: plan, going: [S.maya, S.noah], now: S.at(16, 21, 6))
        XCTAssertEqual(found?.stopName, "Dante")
        XCTAssertEqual(found?.to, [S.maya.id, S.noah.id])
        XCTAssertNil(CrawlMoveRules.current(state, plan: plan, going: [S.maya], now: S.at(16, 21, 8)), "two minutes on, it's gone")
        XCTAssertNil(CrawlMoveRules.current(nil, plan: plan, going: [S.maya], now: sent))
        XCTAssertNil(CrawlMoveRules.current(CrawlLiveState(since: sent), plan: plan, going: [S.maya], now: sent))
        // The latest one, when there are two.
        var two = state
        two.moves.append(CrawlMove(toStopId: "s3", sentBy: host, at: S.at(16, 22, 20)))
        XCTAssertEqual(CrawlMoveRules.current(two, plan: plan, going: [S.maya], now: S.at(16, 22, 21))?.stopName, "Employees Only")
    }

    func testTheRecorderKeepsWhatItIsHanded() async {
        let recorder = RecordingCrawlMoves()
        XCTAssertEqual(recorder.notes, [])
        let note = CrawlMoveNote(crawlId: "c", move: CrawlMove(toStopId: "s2", sentBy: host, at: S.at(16, 21, 5)), stopName: "Dante", to: [])
        await recorder.deliver(note)
        await recorder.deliver(note)
        XCTAssertEqual(recorder.notes, [note, note], "it keeps everything: saying a move once is the engine's rule")
    }

    /// A clock a test can move.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time: Date
        init(_ time: Date) { self.time = time }
        var now: Date {
            get { lock.lock(); defer { lock.unlock() }; return time }
            set { lock.lock(); time = newValue; lock.unlock() }
        }
    }
}
