import XCTest
@testable import LoreCore

/// The store's door for the night itself: it applies the engine, keeps what the engine decided,
/// hands back only what whoever tapped may see, and drops a night with its plan.
/// docs/universe/bar-crawls.md, sections 5.4 and 5.7, Part 4.
final class CrawlLiveStoreTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Engine = CrawlLiveEngine

    private let tonight = CrawlSeed.Moment.atStopTwo.date
    private let host = CrawlSeed.noah.id

    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var worlds: [CrawlWorld] = []
        func add(_ world: CrawlWorld) { lock.lock(); worlds.append(world); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return worlds.count }
        var last: CrawlWorld? { lock.lock(); defer { lock.unlock() }; return worlds.last }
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

    private func makeStore(_ world: CrawlWorld? = nil, at time: Date? = nil, changes: Changes? = nil) -> LocalCrawlStore {
        let time = time ?? tonight
        var onChange: (@Sendable (CrawlWorld) -> Void)?
        if let changes { onChange = { changes.add($0) } }
        return LocalCrawlStore(world: world ?? S.world(now: time), now: { time }, makeId: CrawlSerialIds().maker, onChange: onChange)
    }

    // MARK: It applies the engine, and keeps the result

    func testTheStoreAppliesTheEngineAndKeepsTheResult() async throws {
        let changes = Changes()
        let store = makeStore(changes: changes)
        let before = await store.world
        let held = try XCTUnwrap(before.live[S.westVillageId])
        let action = CrawlLiveAction.checkIn(personId: S.maya.id, stopId: "s2")
        let expected = Engine.apply(action, to: held, plan: S.westVillage, roster: before.roster(of: S.westVillageId), now: tonight)
        XCTAssertEqual(expected.events, [.checkedIn(CrawlCheckIn(personId: S.maya.id, stopId: "s2", at: tonight))])

        let answer = try await store.live(action, crawlId: S.westVillageId)
        let world = await store.world
        XCTAssertEqual(world.live[S.westVillageId], expected.state, "exactly what the engine decided")
        XCTAssertEqual(answer, expected.state, "on a person's own crawl, someone going sees every tap")
        XCTAssertEqual(world.plans, before.plans, "the crawl itself is as it was")
        XCTAssertEqual(world.rosters, before.rosters, "and so is who's coming")
        XCTAssertEqual(changes.count, 1, "told once, so the phone's file is written once")
        XCTAssertEqual(changes.last, world)

        // What each viewer reads next is the night as it is now.
        let avas = try await store.crawl(id: S.westVillageId, for: .person(S.ava.id))
        XCTAssertEqual(avas?.live?.checkIns.last?.personId, S.maya.id)
        XCTAssertEqual(CrawlLiveContent(try XCTUnwrap(avas), now: tonight, live: true).card?.here, "You, Noah and others are here")
        let signedOut = try await store.crawl(token: S.westVillageToken, for: .signedOut)
        XCTAssertNil(signedOut?.live, "and nobody who isn't going reads any of it")
    }

    func testTheWholeNightThroughTheStoreIsTheSeedsNight() async throws {
        // The seed's night, tapped out again through the store: the same state at the end.
        let clock = Clock(S.at(16, 19, 50))
        var world = S.world(now: clock.now)
        world.live = [:]
        let store = LocalCrawlStore(world: world, now: { clock.now })
        func tap(_ action: CrawlLiveAction, _ time: Date) async throws {
            clock.now = time
            let result = try await store.liveResult(action, crawlId: S.westVillageId)
            XCTAssertFalse(result.events.isEmpty, "\(action) was dropped")
        }
        try await tap(.start(by: host), S.at(16, 20))
        for (person, minute) in [(S.noah, 1), (S.sam, 4), (S.ava, 6), (S.jo, 12), (S.leo, 20)] {
            try await tap(.checkIn(personId: person.id, stopId: "s1"), S.at(16, 20, minute))
        }
        try await tap(.move(by: host), S.at(16, 21, 5))
        try await tap(.arrive(stopIndex: 1, by: host), S.at(16, 21, 13))
        for (person, minute) in [(S.noah, 14), (S.ava, 16), (S.jo, 17), (S.leo, 25)] {
            try await tap(.checkIn(personId: person.id, stopId: "s2"), S.at(16, 21, minute))
        }
        try await tap(.runningLate(personId: S.sam.id, meetsAtStopId: "s3"), S.at(16, 21, 30))
        let kept = await store.world.live[S.westVillageId]
        XCTAssertEqual(kept, S.world(at: .atStopTwo).live[S.westVillageId], "stop 2 of 4, tap for tap")
    }

    func testATapThatIsNotAllowedIsAnAnswerAndKeepsNothing() async throws {
        let changes = Changes()
        let store = makeStore(changes: changes)
        let before = await store.world
        let dropped: [CrawlLiveAction] = [
            .move(by: S.sam.id),                                    // not the host
            .start(by: host),                                       // it has started
            .checkIn(personId: S.ava.id, stopId: "s2"),             // a second tap at the same bar
            .checkIn(personId: S.maya.id, stopId: "s4"),            // two bars ahead of the crawl
            .checkIn(personId: S.ben.id, stopId: "s2"),             // not going
            .runningLate(personId: S.ava.id, meetsAtStopId: nil),   // she's here
            .finish(by: host),                                      // not at the last stop
        ]
        for action in dropped {
            let result = try await store.liveResult(action, crawlId: S.westVillageId)
            XCTAssertEqual(result.events, [], "\(action)")
            XCTAssertEqual(result.notes, [], "\(action)")
        }
        let world = await store.world
        XCTAssertEqual(world, before)
        XCTAssertEqual(changes.count, 0, "nothing changed, so nothing was written")
    }

    func testACrawlThatIsNotThereThrows() async {
        let store = makeStore()
        do {
            _ = try await store.live(.start(by: host), crawlId: "0de00000-0000-4000-8000-c0a3000000ff")
            XCTFail("no such crawl")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .notFound)
        }
    }

    func testTheCrawlsIdIsReadAsTheServerComparesIt() async throws {
        let store = makeStore()
        _ = try await store.live(.checkIn(personId: S.maya.id.uppercased(), stopId: "s2"), crawlId: S.westVillageId.uppercased())
        let world = await store.world
        XCTAssertEqual(world.live.keys.sorted(), [S.westVillageId], "kept under the key it already had")
        XCTAssertEqual(world.live[S.westVillageId]?.checkIns.count, 10)
        // And a second tap in another case is still a second tap.
        let again = try await store.liveResult(.checkIn(personId: S.maya.id, stopId: "s2"), crawlId: S.westVillageId)
        XCTAssertEqual(again.events, [])
    }

    func testTwoTapsAtOnceAreOneCheckIn() async throws {
        let store = makeStore()
        let action = CrawlLiveAction.checkIn(personId: S.maya.id, stopId: "s2")
        async let first = store.liveResult(action, crawlId: S.westVillageId)
        async let second = store.liveResult(action, crawlId: S.westVillageId)
        let results = try await [first, second]
        XCTAssertEqual(results.filter { !$0.events.isEmpty }.count, 1, "one took, one was dropped")
        let mayas = await store.world.live[S.westVillageId]?.checkIns.filter { $0.personId == S.maya.id }
        XCTAssertEqual(mayas?.count, 1)
    }

    // MARK: "Time to move" is handed back, never sent

    func testAMoveComesBackAsANoteForThePeopleGoing() async throws {
        let time = S.at(16, 22, 20)
        let store = makeStore(at: time)
        let result = try await store.liveResult(.move(by: host), crawlId: S.westVillageId)
        let move = CrawlMove(toStopId: "s3", sentBy: host, at: time)
        XCTAssertEqual(result.events, [.moved(move)])
        XCTAssertEqual(result.notes, [CrawlMoveNote(crawlId: S.westVillageId, move: move, stopName: "Employees Only",
                                                    walk: S.westVillage.legs[1],
                                                    to: [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya].map(\.id))])
        XCTAssertEqual(result.state.phase, .walking(toStopIndex: 2))
        // A second tap for the same walk: nothing to carry.
        let again = try await store.liveResult(.move(by: host), crawlId: S.westVillageId)
        XCTAssertEqual(again.notes, [])
        XCTAssertEqual(again.state, result.state)
    }

    // MARK: What's handed back is what whoever tapped may see

    func testOnABarsCrawlTheAnswerHoldsOnlyTheTapsOfPeopleYouFollow() async throws {
        // Juniper Room's crawl, half an hour in. Nobody has tapped; the plan's own times have it at the first bar.
        let night = S.at(21, 19, 30)
        let store = makeStore(at: night)
        let jordans = try await store.live(.checkIn(personId: S.jordan.id, stopId: "s1"), crawlId: S.juniperId)
        XCTAssertEqual(jordans.checkIns.map(\.personId), [S.jordan.id])
        let sams = try await store.live(.checkIn(personId: S.sam.id, stopId: "s1"), crawlId: S.juniperId)
        XCTAssertEqual(sams.checkIns.map(\.personId), [S.sam.id], "Sam doesn't follow Jordan, so Jordan's tap isn't Sam's to hold")
        let avas = try await store.live(.runningLate(personId: S.ava.id, meetsAtStopId: "s2"), crawlId: S.juniperId)
        XCTAssertEqual(avas.checkIns.map(\.personId), [S.sam.id], "Ava follows Sam")
        XCTAssertEqual(avas.late.map(\.personId), [S.ava.id])
        // Whoever set it up runs the night, and sees what the bar's organizer may: their friends' taps.
        let noahs = try await store.live(.start(by: host), crawlId: S.juniperId)
        XCTAssertEqual(noahs.phase, .at(stopIndex: 0))
        XCTAssertEqual(noahs.checkIns.map(\.personId), [S.sam.id])
        XCTAssertEqual(noahs.late.map(\.personId), [S.ava.id])
        // The store itself holds all of it.
        let world = await store.world
        XCTAssertEqual(world.live[S.juniperId]?.checkIns.map(\.personId), [S.jordan.id, S.sam.id])
        // And the bar gets a number, as before: nothing about the night.
        let bars = try await store.crawl(id: S.juniperId, for: .venue(S.juniperRoom.id))
        XCTAssertNil(bars?.live)
        XCTAssertEqual(bars?.headcount, 12)
    }

    func testSomeoneWhoIsNotOnItIsHandedNothing() async throws {
        let store = makeStore()
        for person in [S.ben, S.jordan] {
            let answer = try await store.live(.checkIn(personId: person.id, stopId: "s2"), crawlId: S.westVillageId)
            XCTAssertEqual(answer, Engine.untouched(S.westVillage), "\(person.name): not where it is, and nobody's taps")
        }
    }

    func testOnceItIsOverWhoeverEndedItGetsWhereItStandsAndNobodysTaps() async throws {
        let time = S.at(17, 1, 10)
        var world = S.world(now: S.at(17, 1, 9))
        XCTAssertEqual(world.live[S.westVillageId]?.phase, .at(stopIndex: 3))
        world.live[S.westVillageId]?.since = S.at(16, 23, 44)
        let store = makeStore(world, at: time)
        let answer = try await store.live(.finish(by: host), crawlId: S.westVillageId)
        XCTAssertEqual(answer, CrawlLiveState(phase: .over, since: time), "it's over: the taps aren't handed out any more")
        let kept = await store.world.live[S.westVillageId]
        XCTAssertEqual(kept?.phase, .over)
        XCTAssertEqual(kept?.checkIns.count, 16, "the store keeps them for the morning after (Part 5)")
        let noahs = try await store.crawl(id: S.westVillageId, for: .person(host))
        XCTAssertNil(noahs?.live)
        // After the end, nothing changes.
        let late = try await store.liveResult(.checkIn(personId: S.maya.id, stopId: "s4"), crawlId: S.westVillageId)
        XCTAssertEqual(late.events, [])
    }

    // MARK: A night goes with its plan

    func testACheckInNeverOutlivesItsCrawl() async throws {
        // Monday the 18th, 7:59 PM: a minute short of two days after it started.
        let clock = Clock(S.at(18, 19, 59))
        let changes = Changes()
        let store = LocalCrawlStore(world: S.world(now: clock.now), now: { clock.now }, onChange: { changes.add($0) })
        await store.forgetGoneNights()
        var world = await store.world
        XCTAssertEqual(world.live[S.westVillageId]?.checkIns.count, 16, "still there for the morning after")
        XCTAssertEqual(changes.count, 0)

        clock.now = S.at(18, 20)
        XCTAssertTrue(S.westVillage.isGone(now: clock.now))
        await store.forgetGoneNights()
        world = await store.world
        XCTAssertEqual(world.live, [:], "where it was, who tapped, who was running late: gone with the plan")
        XCTAssertEqual(changes.count, 1)
    }

    func testAnyTapOnAnotherCrawlDropsANightThatIsGone() async throws {
        // Thursday the 21st: the first crawl is five days behind. A tap on Juniper Room's sweeps it out.
        let night = S.at(21, 19, 30)
        let store = makeStore(at: night)
        let before = await store.world
        XCTAssertNotNil(before.live[S.westVillageId])
        _ = try await store.live(.checkIn(personId: S.sam.id, stopId: "s1"), crawlId: S.juniperId)
        let world = await store.world
        XCTAssertEqual(world.live.keys.sorted(), [S.juniperId])
    }

    func testANightWhosePlanIsNotThereIsDropped() {
        var world = S.world(at: .atStopTwo)
        world.live["0de00000-0000-4000-8000-c0a3000000ff"] = CrawlLiveState(phase: .at(stopIndex: 0), since: tonight)
        world.forgetGoneNights(now: tonight)
        XCTAssertEqual(world.live.keys.sorted(), [S.westVillageId])
    }

    // MARK: The file, and the store that can't be reached

    func testTheNightSurvivesTheWorldsFile() async throws {
        let store = makeStore()
        _ = try await store.live(.runningLate(personId: S.maya.id, meetsAtStopId: nil), crawlId: S.westVillageId)
        let world = await store.world
        let read = try CrawlWorld.decoded(from: world.encoded())
        XCTAssertEqual(read.live, world.live)
        XCTAssertEqual(read.live[S.westVillageId]?.late.map(\.personId), [S.sam.id, S.maya.id])
        // Nothing in what's kept about a night is a place on a map.
        let text = String(decoding: try JSONEncoder().encode(world.live), as: UTF8.self).lowercased()
        for word in ["latitude", "longitude", "coordinate", "location", "accuracy"] {
            XCTAssertFalse(text.contains(word), word)
        }
    }

    func testAStoreThatCannotBeReachedThrows() async {
        let store: any CrawlLiveStoring = FailingCrawlStore()
        do {
            _ = try await store.live(.checkIn(personId: S.maya.id, stopId: "s2"), crawlId: S.westVillageId)
            XCTFail("it throws on every call")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
    }

    func testWhoeverIsActing() {
        XCTAssertEqual(CrawlLiveAction.start(by: "h").actorId, "h")
        XCTAssertEqual(CrawlLiveAction.arrive(stopIndex: 1, by: "h").actorId, "h")
        XCTAssertEqual(CrawlLiveAction.move(by: "h").actorId, "h")
        XCTAssertEqual(CrawlLiveAction.finish(by: "h").actorId, "h")
        XCTAssertEqual(CrawlLiveAction.checkIn(personId: "p", stopId: "s1").actorId, "p")
        XCTAssertEqual(CrawlLiveAction.runningLate(personId: "p", meetsAtStopId: nil).actorId, "p")
    }
}
