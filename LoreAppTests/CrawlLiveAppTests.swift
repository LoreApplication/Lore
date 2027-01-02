import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 4 in the app: the night itself through `CrawlCenter`. With a fixed clock and the made-up
/// world at "stop 2 of 4": the card's lines; a check-in shows at once and goes back when the store
/// throws; the banner shows on a move and goes; and with the live switch off the mount and the pill
/// draw nothing. Offline: a `LocalCrawlStore` in memory, `FailingCrawlStore` for the store that
/// can't be reached, and no session.
@MainActor
final class CrawlLiveAppTests: XCTestCase {

    private typealias S = CrawlSeed

    /// Saturday Jan 16 2027, 9:40 PM in New York: the first crawl is at Dante, stop 2 of 4.
    private let tonight = CrawlSeed.Moment.atStopTwo.date
    private let id = CrawlSeed.westVillageId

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

    /// Holds whoever waits until it's opened, and counts who has arrived.
    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        private(set) var arrivals = 0

        func wait() async {
            arrivals += 1
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// The night's door, waiting at a gate before it asks the store behind it.
    private struct Held: CrawlLiveStoring {
        let gate: Gate
        let inner: any CrawlLiveStoring

        func live(_ action: CrawlLiveAction, crawlId: String) async throws -> CrawlLiveState {
            await gate.wait()
            return try await inner.live(action, crawlId: crawlId)
        }
    }

    private func arrived(at gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if await gate.arrivals > 0 { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("the store was never asked", file: file, line: line)
    }

    private func local(_ clock: Clock) -> LocalCrawlStore {
        LocalCrawlStore(world: S.world(now: clock.now), now: { clock.now }, makeId: CrawlSerialIds().maker)
    }

    private func center(_ store: any CrawlPlanStoring, as person: CrawlPerson?) -> CrawlCenter {
        CrawlCenter(plans: { store }, viewer: { person.map { .person($0.id) } ?? .signedOut })
    }

    private func seen(_ plan: CrawlPlan = CrawlSeed.westVillage, as person: CrawlPerson, at time: Date) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(now: time), for: .person(person.id), now: time))
    }

    private func size<V: View>(_ view: V) -> CGSize { XLLayoutProbe.fittingSize(view, width: 393, size: .large) }

    /// The height a view adds to a column that already has a line in it (`CrawlHooksAppTests.added`).
    private func added<V: View>(_ view: V) -> CGFloat {
        let line = Text("Plan a night").padding(20)
        return size(VStack(spacing: 0) { line; view }).height - size(VStack(spacing: 0) { line }).height
    }

    private func mount(_ snapshot: CrawlSnapshot, as person: CrawlPerson?, at time: Date, live: Bool) -> CrawlLiveMount {
        CrawlLiveMount(snapshot: snapshot, center: center(FailingCrawlStore(), as: nil), liveOn: live, now: { time },
                       me: { person }, store: { FailingCrawlStore() }, moves: RecordingCrawlMoves())
    }

    // MARK: The doors

    func testTheDoorsOpenOntoThePhonesOwnStoreAndTheBanner() {
        XCTAssertTrue((CrawlServices.live as? LocalCrawlStore) === CrawlServices.local)
        XCTAssertTrue((CrawlServices.moves as? InAppCrawlMoves) === InAppCrawlMoves.shared,
                      "a move reaches people as a banner on the crawl's page, and no other way")
        XCTAssertFalse(CrawlSwitch.isOn(.live))
    }

    // MARK: The card, at stop 2 of 4

    func testTheCardsLinesAtStopTwoOfFour() throws {
        let mayas = CrawlLiveMount.content(try seen(as: S.maya, at: tonight), now: tonight, live: true)
        let card = try XCTUnwrap(mayas.card)
        XCTAssertEqual(card.kicker, "Stop 2 of 4")
        XCTAssertEqual(card.title, "Dante")
        XCTAssertEqual(card.line, "next Employees Only, 10:30 PM \u{00B7} about 6 min walk")
        XCTAssertEqual(card.here, "Noah, Ava and others are here", "first names, and never how many")
        XCTAssertEqual(card.late, ["Sam will meet you at Employees Only."])
        XCTAssertEqual(mayas.checkIn, "I'm here")
        XCTAssertEqual(mayas.checkInStopId, "s2")
        XCTAssertEqual(mayas.late?.title, "Running late")
        XCTAssertEqual(mayas.late?.choices.map(\.title), ["Meet you at Employees Only", "On my way"])
        XCTAssertNil(mayas.host, "the host's controls are the host's")
        XCTAssertEqual(mayas.pill, "Stop 2 of 4 \u{00B7} Dante")

        // The host, at the same minute.
        let noahs = CrawlLiveMount.content(try seen(as: S.noah, at: tonight), now: tonight, live: true)
        XCTAssertEqual(noahs.card?.here, "You, Ava and others are here")
        XCTAssertEqual(noahs.host?.move, "Time to move")
        XCTAssertEqual(noahs.host?.moveIsLit, false, "it isn't time yet")
        XCTAssertEqual(noahs.host?.arrive, "We're at Employees Only")
        XCTAssertNil(noahs.checkIn, "he's tapped it here already")
    }

    func testTheClockMovesTheCardWithNoTapsFromAnyone() throws {
        // The same snapshot read later: the mount takes its clock, and redraws each minute.
        let snapshot = try seen(as: S.maya, at: tonight)
        XCTAssertEqual(CrawlLiveMount.content(snapshot, now: tonight, live: true).card?.kicker, "Stop 2 of 4")
        // Nobody tapped for over an hour: the plan's own times have it two bars on.
        XCTAssertEqual(CrawlLiveMount.content(snapshot, now: S.at(16, 23, 50), live: true).card?.kicker, "Stop 4 of 4")
        XCTAssertEqual(CrawlLiveMount.content(snapshot, now: S.at(16, 23, 50), live: true).card?.line, "The last stop.")
        XCTAssertTrue(CrawlLiveMount.content(snapshot, now: S.at(17, 2, 45), live: true).isEmpty, "three hours after the last stop's time")
    }

    // MARK: A check-in shows at once, and goes back on a failed store

    func testACheckInShowsAtOnceAndIsKept() async throws {
        let clock = Clock(tonight)
        let store = local(clock)
        let mayas = center(store, as: S.maya)
        await mayas.refresh()
        let before = try XCTUnwrap(mayas.open(id))
        XCTAssertEqual(before.live?.checkIns.filter { $0.personId == S.maya.id }, [])

        let gate = Gate()
        let tonight = self.tonight
        let asking = Task { @MainActor in
            try await mayas.live(.checkIn(personId: S.maya.id, stopId: "s2"), on: before, through: Held(gate: gate, inner: store),
                                 moves: RecordingCrawlMoves(), now: tonight)
        }
        await arrived(at: gate)
        // The store hasn't answered, and the page already says she's here.
        let shown = try XCTUnwrap(mayas.open(id))
        XCTAssertEqual(shown.live?.checkIns.last, CrawlCheckIn(personId: S.maya.id, stopId: "s2", at: tonight))
        let first = CrawlLiveMount.content(shown, now: tonight, live: true)
        XCTAssertEqual(first.card?.here, "You, Noah and others are here")
        XCTAssertNil(first.checkIn, "the button has turned into \"You're here\"")
        XCTAssertEqual(first.rows.map(\.mine), [nil, "You're here", nil, nil])
        let untouched = await store.world.live[id]?.checkIns.count
        XCTAssertEqual(untouched, 9, "and the store hasn't been told yet")

        await gate.open()
        let result = try await asking.value
        XCTAssertEqual(result.live?.checkIns.last, CrawlCheckIn(personId: S.maya.id, stopId: "s2", at: tonight))
        XCTAssertEqual(mayas.open(id), result, "the list is the store's reading now")
        let kept = await store.world.live[id]?.checkIns.count
        XCTAssertEqual(kept, 10)
        // Everyone else going reads it next time.
        let avas = try await store.crawl(id: id, for: .person(S.ava.id))
        XCTAssertEqual(CrawlLiveMount.content(try XCTUnwrap(avas), now: tonight, live: true).card?.here, "You, Noah and others are here")
        XCTAssertTrue(avas?.live?.checkIns.contains { $0.personId == S.maya.id } ?? false)
    }

    func testACheckInGoesBackWhenTheStoreFails() async throws {
        let clock = Clock(tonight)
        let store = local(clock)
        let mayas = center(store, as: S.maya)
        await mayas.refresh()
        let before = try XCTUnwrap(mayas.open(id))
        let listed = mayas.crawls

        let gate = Gate()
        let tonight = self.tonight
        let recorder = RecordingCrawlMoves()
        let asking = Task { @MainActor in
            try await mayas.live(.checkIn(personId: S.maya.id, stopId: "s2"), on: before,
                                 through: Held(gate: gate, inner: FailingCrawlStore()), moves: recorder, now: tonight)
        }
        await arrived(at: gate)
        XCTAssertNil(CrawlLiveMount.content(try XCTUnwrap(mayas.open(id)), now: tonight, live: true).checkIn, "shown at once")
        await gate.open()
        do {
            _ = try await asking.value
            XCTFail("the store couldn't be reached")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        XCTAssertEqual(mayas.crawls, listed, "back to how it was")
        XCTAssertEqual(CrawlLiveMount.content(try XCTUnwrap(mayas.open(id)), now: tonight, live: true).checkIn, "I'm here")
        let kept = await store.world
        XCTAssertEqual(kept, S.world(now: tonight), "and nothing was kept")
        XCTAssertEqual(recorder.notes, [])
        XCTAssertEqual(CrawlLiveCopy.failed, "Couldn't save that. Try again.", "the line the mount says")
    }

    func testATapThatIsNotAllowedChangesNothingAndIsNotAnError() async throws {
        let clock = Clock(tonight)
        let store = local(clock)
        let mayas = center(store, as: S.maya)
        await mayas.refresh()
        let before = try XCTUnwrap(mayas.open(id))
        // Maya isn't the host, and Smalls is two bars ahead.
        for action in [CrawlLiveAction.move(by: S.maya.id), .finish(by: S.maya.id), .checkIn(personId: S.maya.id, stopId: "s4")] {
            let result = try await mayas.live(action, on: before, through: store, moves: RecordingCrawlMoves(), now: tonight)
            XCTAssertEqual(result, before, "\(action)")
        }
        let kept = await store.world
        XCTAssertEqual(kept, S.world(now: tonight))
    }

    // MARK: Running late

    func testRunningLateIsOneTapAndClearsWithACheckIn() async throws {
        let clock = Clock(tonight)
        let store = local(clock)
        let mayas = center(store, as: S.maya)
        await mayas.refresh()
        let before = try XCTUnwrap(mayas.open(id))
        let said = try await mayas.live(.runningLate(personId: S.maya.id, meetsAtStopId: "s3"), on: before, through: store,
                                        moves: RecordingCrawlMoves(), now: tonight)
        let hers = CrawlLiveMount.content(said, now: tonight, live: true)
        XCTAssertEqual(hers.card?.late, ["You'll meet them at Employees Only.", "Sam will meet you at Employees Only."])
        XCTAssertEqual(hers.late?.choices.map(\.isPicked), [true, false])
        XCTAssertEqual(hers.checkInStopId, "s3", "her button is for the bar she said")
        // What the others read is what she chose, beside Sam's.
        let noahs = try await store.crawl(id: id, for: .person(S.noah.id))
        XCTAssertEqual(CrawlLiveMount.content(try XCTUnwrap(noahs), now: tonight, live: true).card?.late,
                       ["Sam and Maya will meet you at Employees Only."])

        // She gets there first and taps: it clears without a word.
        clock.now = S.at(16, 22, 10)
        let here = try await mayas.live(.checkIn(personId: S.maya.id, stopId: "s3"), on: said, through: store,
                                        moves: RecordingCrawlMoves(), now: clock.now)
        XCTAssertEqual(here.live?.late.map(\.personId), [S.sam.id])
        XCTAssertEqual(CrawlLiveMount.content(here, now: clock.now, live: true).card?.late, ["Sam will meet you at Employees Only."])
    }

    // MARK: "Time to move": the banner shows, and goes

    func testTheBannerShowsOnAMoveAndGoes() async throws {
        // 10:20 PM at Dante. Noah hosts.
        let clock = Clock(S.at(16, 22, 20))
        let store = local(clock)
        let noahs = center(store, as: S.noah)
        await noahs.refresh()
        let before = try XCTUnwrap(noahs.open(id))
        XCTAssertEqual(CrawlLiveMount.content(before, now: clock.now, live: true).host?.moveIsLit, true, "it's about time")
        let banners = InAppCrawlMoves(me: { S.noah }, now: { clock.now })
        XCTAssertNil(banners.banner(for: id, now: clock.now))

        let moved = try await noahs.live(.move(by: S.noah.id), on: before, through: store, moves: banners, now: clock.now)
        XCTAssertEqual(moved.live?.phase, .walking(toStopIndex: 2))
        let note = try XCTUnwrap(banners.banner(for: id, now: clock.now))
        XCTAssertEqual(CrawlLiveCopy.moveBanner(note), "Heading to Employees Only. About 6 min walk.")
        XCTAssertEqual(note.move, CrawlMove(toStopId: "s3", sentBy: S.noah.id, at: clock.now))
        XCTAssertTrue(note.isFor(S.maya.id), "it's for everyone going")
        XCTAssertEqual(banners.notes.count, 1)
        // The host's row says it's been said, and the button is spent for this walk.
        let after = CrawlLiveMount.content(moved, now: clock.now, live: true)
        XCTAssertNil(after.host?.move)
        XCTAssertEqual(after.host?.moveSent, "You said it's time to move.")
        XCTAssertEqual(after.card?.kicker, "Heading to stop 3 of 4")
        XCTAssertGreaterThan(added(CrawlMoveBannerHost(crawlId: id, liveOn: true, now: { clock.now }, moves: banners)), 40,
                             "across the top of the crawl's page")

        // A second tap for the same walk is dropped: there's still one banner, the same one.
        let again = try await noahs.live(.move(by: S.noah.id), on: moved, through: store, moves: banners, now: clock.now)
        XCTAssertEqual(again.live?.moves.count, 2, "Dante's, and this one")
        XCTAssertEqual(banners.banner(for: id, now: clock.now), note)

        // Two minutes on, it's gone by itself.
        clock.now = S.at(16, 22, 22)
        XCTAssertNil(banners.banner(for: id, now: clock.now))
        banners.sweep()
        XCTAssertEqual(banners.notes, [:])
        XCTAssertEqual(added(CrawlMoveBannerHost(crawlId: id, liveOn: true, now: { clock.now }, moves: banners)), 0)
    }

    func testABannerIsTappedAwayOnceAndIsOnlyForPeopleGoing() async throws {
        let sent = S.at(16, 21, 5)
        let clock = Clock(S.at(16, 21, 6))
        // A phone that reads the crawl rather than being told finds the move while it's up.
        let mayas = try seen(as: S.maya, at: clock.now)
        let note = try XCTUnwrap(CrawlMoveRules.current(mayas.live, plan: mayas.plan, going: mayas.people, now: clock.now))
        XCTAssertEqual(note.move.at, sent)
        let banners = InAppCrawlMoves(me: { S.maya }, now: { clock.now })
        await banners.deliver(note)
        await banners.deliver(note)
        XCTAssertEqual(banners.notes.count, 1, "the same move twice is one banner")
        XCTAssertEqual(banners.banner(for: id.uppercased(), now: clock.now).map(CrawlLiveCopy.moveBanner), "Heading to Dante. About 6 min walk.")

        // Tapped: hidden, and reading the crawl again doesn't bring it back.
        banners.hide(note)
        XCTAssertNil(banners.banner(for: id, now: clock.now))
        await banners.deliver(note)
        XCTAssertNil(banners.banner(for: id, now: clock.now))

        // Ben isn't going (nor is anyone signed out): a move is never shown to them.
        for nobody in [S.ben, nil] {
            let others = InAppCrawlMoves(me: { nobody }, now: { clock.now })
            await others.deliver(note)
            XCTAssertEqual(others.notes, [:])
        }
        // A move that's already had its two minutes isn't put up late.
        clock.now = S.at(16, 21, 40)
        let late = InAppCrawlMoves(me: { S.maya }, now: { clock.now })
        await late.deliver(note)
        XCTAssertEqual(late.notes, [:])
        // Signing out takes what's up with it.
        clock.now = S.at(16, 21, 6)
        await late.deliver(note)
        XCTAssertEqual(late.notes.count, 1)
        late.clear()
        XCTAssertEqual(late.notes, [:])
    }

    // MARK: The host runs the night

    func testTheHostsTapsRunTheNightToItsEnd() async throws {
        let clock = Clock(S.at(16, 19, 30))
        var world = S.world(now: clock.now)
        world.live = [:]
        let store = LocalCrawlStore(world: world, now: { clock.now })
        let noahs = center(store, as: S.noah)
        await noahs.refresh()
        var crawl = try XCTUnwrap(noahs.open(id))
        let banners = RecordingCrawlMoves()
        func tap(_ action: CrawlLiveAction, at time: Date) async throws {
            clock.now = time
            crawl = try await noahs.live(action, on: crawl, through: store, moves: banners, now: time)
        }
        func content() -> CrawlLiveContent { CrawlLiveMount.content(crawl, now: clock.now, live: true) }

        // Half an hour before: when it starts and where, and the host can start it.
        XCTAssertEqual(content().card?.kicker, "Starts at 8 PM")
        XCTAssertEqual(content().card?.line, "The first of 4 bars.")
        XCTAssertEqual(content().host, CrawlLiveContent.Host(start: "Start the crawl"))
        XCTAssertNil(content().pill, "no pill until it's under way")
        try await tap(.start(by: S.noah.id), at: S.at(16, 19, 50))
        XCTAssertEqual(content().card?.kicker, "Stop 1 of 4")
        XCTAssertEqual(content().pill, "Stop 1 of 4 \u{00B7} Bar Pisellino")
        try await tap(.move(by: S.noah.id), at: S.at(16, 21, 5))
        XCTAssertEqual(content().pill, "Walking to Dante")
        XCTAssertEqual(content().host?.arrive, "We're here")
        try await tap(.arrive(stopIndex: 1, by: S.noah.id), at: S.at(16, 21, 13))
        try await tap(.move(by: S.noah.id), at: S.at(16, 22, 20))
        try await tap(.arrive(stopIndex: 2, by: S.noah.id), at: S.at(16, 22, 28))
        try await tap(.move(by: S.noah.id), at: S.at(16, 23, 35))
        try await tap(.arrive(stopIndex: 3, by: S.noah.id), at: S.at(16, 23, 44))
        XCTAssertEqual(content().card?.kicker, "Stop 4 of 4")
        XCTAssertEqual(content().host, CrawlLiveContent.Host(finish: "That's the night"))
        XCTAssertEqual(banners.notes.map(\.stopName), ["Dante", "Employees Only", "Smalls"], "one move per walk, and no more")

        try await tap(.finish(by: S.noah.id), at: S.at(17, 1, 10))
        XCTAssertNil(crawl.live, "it's over: where it was isn't handed out any more")
        XCTAssertTrue(content().isEmpty)
        XCTAssertNil(CrawlLivePillHost.pick(from: noahs.crawls, now: clock.now, live: true))
        XCTAssertEqual(CrawlLiveCopy.nightOver, "That's the night.")
    }

    // MARK: With the live switch off, nothing

    func testWithLiveOffTheMountAndThePillDrawNothing() throws {
        let mayas = try seen(as: S.maya, at: tonight)
        XCTAssertTrue(CrawlLiveMount.content(mayas, now: tonight, live: false).isEmpty)
        XCTAssertNil(CrawlLiveMount.content(mayas, now: tonight, live: false).pill)
        XCTAssertEqual(added(mount(mayas, as: S.maya, at: tonight, live: false)), 0)
        XCTAssertNil(CrawlLivePillHost.pick(from: [mayas], now: tonight, live: false))
        let tonight = self.tonight
        XCTAssertEqual(added(CrawlLivePillHost(liveOn: false, now: { tonight }, center: center(FailingCrawlStore(), as: nil))), 0)
        XCTAssertEqual(added(CrawlMoveBannerHost(crawlId: id, liveOn: false, now: { tonight }, moves: InAppCrawlMoves(me: { S.maya }, now: { tonight }))), 0)

        // With the shipping flags that's what everyone gets: the switch is off and nobody's signed in.
        XCTAssertFalse(CrawlSwitch.isOn(.live))
        let nobody = center(FailingCrawlStore(), as: nil)
        XCTAssertEqual(added(CrawlLiveMount(snapshot: mayas, center: nobody)), 0)
        XCTAssertEqual(added(CrawlLiveMount.overTabBar()), 0)
        XCTAssertEqual(added(CrawlLiveMount.overPage(mayas)), 0)
    }

    func testWithLiveOnTheMountDrawsTheNightOnlyForPeopleGoingAndOnlyWhileItIsOn() throws {
        // Maya is going: the card, the list, the button.
        XCTAssertGreaterThan(added(mount(try seen(as: S.maya, at: tonight), as: S.maya, at: tonight, live: true)), 300)
        // Ben has the link and isn't on it: nothing about the night.
        let bens = try seen(as: S.ben, at: tonight)
        XCTAssertNil(bens.live)
        XCTAssertEqual(added(mount(bens, as: S.ben, at: tonight, live: true)), 0)
        // A week before, and the morning after: nothing, for someone going too.
        for moment in [S.Moment.weekBefore, .morningAfter] {
            XCTAssertEqual(added(mount(try seen(as: S.maya, at: moment.date), as: S.maya, at: moment.date, live: true)), 0, "\(moment)")
        }
        // From an hour before it starts: when, and where.
        let early = S.at(16, 19, 30)
        XCTAssertGreaterThan(added(mount(try seen(as: S.maya, at: early), as: S.maya, at: early, live: true)), 80)
        // Someone waiting on a bar's crawl that's under way gets none of it.
        let night = S.at(21, 19, 30)
        let morgans = try seen(S.juniper, as: S.morgan, at: night)
        XCTAssertEqual(added(mount(morgans, as: S.morgan, at: night, live: true)), 0)
        XCTAssertNil(CrawlLivePillHost.pick(from: [morgans], now: night, live: true))
    }

    // MARK: The pill

    func testThePillIsForACrawlYouAreOnThatIsUnderWay() async throws {
        let clock = Clock(tonight)
        let store = local(clock)
        let mayas = center(store, as: S.maya)
        await mayas.refresh()
        XCTAssertGreaterThan(mayas.crawls.count, 1, "she's on more than one crawl")
        let found = try XCTUnwrap(CrawlLivePillHost.pick(from: mayas.crawls, now: tonight, live: true))
        XCTAssertEqual(found.text, "Stop 2 of 4 \u{00B7} Dante")
        XCTAssertEqual(found.snapshot.id, id, "a tap opens that crawl")
        XCTAssertGreaterThan(CrawlLivePillHost.lift, TabBarClearance.bottom, "it sits over the tab bar")
        XCTAssertGreaterThan(CrawlLivePillHost.lift, CGFloat(OrbitNav.heightAboveSafeArea),
                             "and over its planets, which rise past what a list leaves under its last row")

        // A week before there's no pill; nor the morning after.
        for moment in [S.Moment.weekBefore, .morningAfter] {
            clock.now = moment.date
            await store.replace(with: S.world(now: moment.date))
            await mayas.refresh()
            XCTAssertNil(CrawlLivePillHost.pick(from: mayas.crawls, now: moment.date, live: true), "\(moment)")
        }
        // Nobody signed in: no crawls, so no pill.
        XCTAssertNil(CrawlLivePillHost.pick(from: [], now: tonight, live: true))
    }
}
