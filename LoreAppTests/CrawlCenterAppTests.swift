import XCTest
import LoreCore
@testable import LoreApp

/// `CrawlCenter`, the crawl twin of `WeekPlans`: your crawls, read from the store, with a change that
/// shows at once and is put back if the store said no. Offline: a `LocalCrawlStore` in memory over
/// the made-up world, and `FailingCrawlStore` for the store that can't be reached.
@MainActor
final class CrawlCenterAppTests: XCTestCase {

    private typealias S = CrawlSeed

    private let now = CrawlSeed.Moment.weekBefore.date
    private let all = ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl", "East Village, All Eight"]

    /// The store a center reads, swappable mid-test.
    private final class Door: @unchecked Sendable {
        var store: any CrawlPlanStoring
        var viewer: CrawlViewer
        init(_ store: any CrawlPlanStoring, viewer: CrawlViewer) {
            self.store = store
            self.viewer = viewer
        }
    }

    /// Runs a closure before every call to the store behind it, so a test can look mid-flight.
    private struct Watched: CrawlPlanStoring {
        let inner: any CrawlPlanStoring
        let before: @Sendable () async -> Void

        func crawls(for viewer: CrawlViewer) async throws -> [CrawlSnapshot] {
            await before()
            return try await inner.crawls(for: viewer)
        }
        func crawl(id: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot? {
            await before()
            return try await inner.crawl(id: id, for: viewer)
        }
        func crawl(token: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot? {
            await before()
            return try await inner.crawl(token: token, for: viewer)
        }
        func save(_ draft: CrawlDraft, id: String?, by organizer: CrawlPerson) async throws -> CrawlPlan {
            await before()
            return try await inner.save(draft, id: id, by: organizer)
        }
        func cancel(id: String, by personId: String) async throws {
            await before()
            try await inner.cancel(id: id, by: personId)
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

    private actor Seen {
        private(set) var names: [String]?
        func set(_ names: [String]) { self.names = names }
    }

    private func local() -> LocalCrawlStore {
        let now = self.now
        return LocalCrawlStore(world: S.world(now: now), now: { now }, makeId: CrawlSerialIds().maker)
    }

    private func center(_ door: Door) -> CrawlCenter {
        CrawlCenter(plans: { door.store }, viewer: { door.viewer })
    }

    private func names(_ center: CrawlCenter) -> [String] { center.crawls.map(\.plan.name) }

    private func arrived(at gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if await gate.arrivals > 0 { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("the store was never asked", file: file, line: line)
    }

    // MARK: Reading

    func testRefreshListsTheViewersCrawls() async {
        let door = Door(local(), viewer: .person(S.noah.id))
        let center = self.center(door)
        XCTAssertEqual(center.crawls, [])
        XCTAssertFalse(center.hasRead)
        await center.refresh()
        XCTAssertEqual(names(center), all, "soonest first")
        XCTAssertTrue(center.hasRead)
        XCTAssertEqual(center.crawls.map(\.isHost), [true, true, false, true])
        XCTAssertEqual(center.crawls[1].headcount, 12, "Noah speaks for the bar, and sees what the bar sees")

        // Someone else's phone: only their own, as far as they may see.
        door.viewer = .person(S.morgan.id)
        await center.refresh()
        XCTAssertEqual(names(center), ["Juniper Room's Thursday Crawl"])
        XCTAssertEqual(center.crawls[0].mine?.status, .waitlisted)
        XCTAssertEqual(center.crawls[0].people, [], "waiting, so nobody's name")

        // Nobody's: a crawl is never listed. The link is the only way in.
        door.viewer = .signedOut
        await center.refresh()
        XCTAssertEqual(center.crawls, [])
        XCTAssertTrue(center.hasRead, "empty means none, not unread")
    }

    func testOverAFailingStoreItKeepsWhatItHad() async {
        let door = Door(local(), viewer: .person(S.noah.id))
        let center = self.center(door)
        await center.refresh()
        let had = center.crawls
        XCTAssertEqual(had.count, 4)
        door.store = FailingCrawlStore()
        await center.refresh()
        XCTAssertEqual(center.crawls, had, "a list that can't be read stays as it was")
        XCTAssertTrue(center.hasRead)

        // Never read at all: still empty, and it knows it hasn't read.
        let cold = self.center(Door(FailingCrawlStore(), viewer: .person(S.noah.id)))
        await cold.refresh()
        XCTAssertEqual(cold.crawls, [])
        XCTAssertFalse(cold.hasRead)
    }

    func testOpeningOneOfYourCrawls() async {
        let center = self.center(Door(local(), viewer: .person(S.sam.id)))
        XCTAssertNil(center.open(S.westVillageId), "not read yet")
        await center.refresh()
        XCTAssertEqual(center.open(S.westVillageId.uppercased())?.plan.name, "West Village Winter Crawl")
        XCTAssertEqual(center.open(S.westVillageId)?.people.count, 6)
        XCTAssertNil(center.open(S.birthdayId), "Sam isn't on Jo's")
        XCTAssertNil(center.open("nothing"))
    }

    func testOpeningACrawlFromItsLink() async throws {
        let door = Door(local(), viewer: .person(S.sam.id))
        let center = self.center(door)
        // One Sam isn't on: the link is the way in, and it shows the route and nobody.
        let birthday = try XCTUnwrap(CrawlLink(token: S.birthdayToken))
        let opened = await center.open(birthday)
        XCTAssertEqual(opened?.plan.name, "Jo's Birthday Crawl")
        XCTAssertEqual(opened?.people, [])
        XCTAssertNil(opened?.mine)
        XCTAssertEqual(center.crawls, [], "opening a link doesn't put it on your list")
        // A code that opens nothing.
        let nothing = await center.open(try XCTUnwrap(CrawlLink(token: String(repeating: "f", count: 32))))
        XCTAssertNil(nothing)
        // The store can't be asked.
        door.store = FailingCrawlStore()
        let failed = await center.open(birthday)
        XCTAssertNil(failed)
    }

    func testRereadingOneCrawlUpdatesItInTheList() async throws {
        let store = local()
        let center = self.center(Door(store, viewer: .person(S.noah.id)))
        await center.refresh()
        var draft = CrawlDraft(changing: S.westVillage)
        draft.name = "West Village, Take Two"
        _ = try await store.save(draft, id: S.westVillageId, by: S.noah)
        XCTAssertEqual(center.open(S.westVillageId)?.plan.name, "West Village Winter Crawl", "not until it's read")
        let fresh = await center.reread(S.westVillageId)
        XCTAssertEqual(fresh?.plan.name, "West Village, Take Two")
        XCTAssertEqual(center.open(S.westVillageId)?.plan.name, "West Village, Take Two")
        XCTAssertEqual(center.crawls.count, 4)
        let none = await center.reread("nothing")
        XCTAssertNil(none)
    }

    func testAReadUnderWayWhenSomethingChangedIsNotBelieved() async {
        let gate = Gate()
        let center = self.center(Door(Watched(inner: local(), before: { await gate.wait() }), viewer: .person(S.noah.id)))
        let reading = Task { await center.refresh() }
        await arrived(at: gate)
        // Signed out while the list was on its way: what comes back is the last account's.
        center.clear()
        await gate.open()
        await reading.value
        XCTAssertEqual(center.crawls, [])
        XCTAssertFalse(center.hasRead)
        // The next read is fine.
        await center.refresh()
        XCTAssertEqual(center.crawls.count, 4)
    }

    func testClearing() async {
        let center = self.center(Door(local(), viewer: .person(S.noah.id)))
        await center.refresh()
        center.clear()
        XCTAssertEqual(center.crawls, [])
        XCTAssertFalse(center.hasRead)
    }

    // MARK: Changing

    func testCancellingShowsAtOnceAndHolds() async throws {
        let store = local()
        let seen = Seen()
        let door = Door(store, viewer: .person(S.noah.id))
        let center = self.center(door)
        await center.refresh()
        door.store = Watched(inner: store, before: {
            let names = await MainActor.run { center.crawls.map(\.plan.name) }
            if await seen.names == nil { await seen.set(names) }
        })
        try await center.cancel(S.westVillageId, by: S.noah.id)
        let midFlight = await seen.names
        XCTAssertEqual(midFlight, Array(all.dropFirst()), "gone from the list before the store had answered")
        XCTAssertEqual(names(center), Array(all.dropFirst()))
        let world = await store.world
        XCTAssertEqual(world.plan(id: S.westVillageId)?.cancelledAt, now)
    }

    func testAChangeIsPutBackWhenTheStoreSaysNo() async {
        let seen = Seen()
        let door = Door(local(), viewer: .person(S.noah.id))
        let center = self.center(door)
        await center.refresh()
        let had = center.crawls
        door.store = Watched(inner: FailingCrawlStore(), before: {
            let names = await MainActor.run { center.crawls.map(\.plan.name) }
            await seen.set(names)
        })
        do {
            try await center.cancel(S.westVillageId, by: S.noah.id)
            XCTFail("the store said no")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable, "the error is the caller's to put into words")
        }
        let midFlight = await seen.names
        XCTAssertEqual(midFlight, Array(all.dropFirst()), "it showed at once")
        XCTAssertEqual(center.crawls, had, "and went back")
    }

    func testSomeoneElsesCrawlIsPutBackToo() async {
        let store = local()
        let center = self.center(Door(store, viewer: .person(S.sam.id)))
        await center.refresh()
        let had = center.crawls
        do {
            try await center.cancel(S.westVillageId, by: S.sam.id)
            XCTFail("it isn't Sam's to cancel")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .notYours)
        }
        XCTAssertEqual(center.crawls, had)
        let world = await store.world
        XCTAssertNil(world.plan(id: S.westVillageId)?.cancelledAt)
    }

    func testSavingACrawlPutsItOnTheList() async throws {
        let store = local()
        let center = self.center(Door(store, viewer: .person(S.sam.id)))
        await center.refresh()
        XCTAssertEqual(center.crawls.count, 3)
        var draft = CrawlDraft(startsAt: S.at(23, 20), host: .person(S.sam), timeZoneId: S.timeZoneId)
        for place in [S.barPisellino, S.dante, S.smalls] { draft.add(place) }
        draft.name = "Sam's Saturday"
        let plan = try await center.save(draft, by: S.sam)
        XCTAssertEqual(plan.organizerId, S.sam.id)
        XCTAssertEqual(names(center), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Sam's Saturday",
                                       "East Village, All Eight"], "in its place by when it starts")
        XCTAssertEqual(center.open(plan.id)?.isHost, true)
        XCTAssertEqual(center.open(plan.id)?.plan.link?.token, plan.token, "the host holds the link")

        // One that can't be sent changes nothing, and says why.
        do {
            _ = try await center.save(S.twoStopDraft, by: S.sam)
            XCTFail("two stops isn't a crawl")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .problems([.tooFewStops]))
        }
        XCTAssertEqual(center.crawls.count, 4)
    }

    // MARK: The shared one

    func testTheSharedCenterGoesThroughTheDoors() async {
        let plans = CrawlServices.plans
        let me = CrawlServices.me
        defer {
            CrawlServices.plans = plans
            CrawlServices.me = me
            CrawlCenter.shared.clear()
        }
        // As it ships: nobody's looking, and the store on this phone is empty.
        await CrawlCenter.shared.refresh()
        XCTAssertEqual(CrawlCenter.shared.crawls, [])

        // A test swaps the doors for the made-up world, and puts them back.
        CrawlServices.plans = local()
        CrawlServices.me = { S.leo }
        XCTAssertEqual(CrawlServices.viewer, .person(S.leo.id))
        await CrawlCenter.shared.refresh()
        XCTAssertEqual(names(CrawlCenter.shared), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl"])
    }
}
