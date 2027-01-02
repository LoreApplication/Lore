import XCTest
@testable import LoreCore

final class CrawlStoreTests: XCTestCase {

    private typealias S = CrawlSeed

    private let now = CrawlSeed.Moment.weekBefore.date

    /// Records each world the store says it changed to.
    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var worlds: [CrawlWorld] = []
        func add(_ world: CrawlWorld) { lock.lock(); worlds.append(world); lock.unlock() }
        var all: [CrawlWorld] { lock.lock(); defer { lock.unlock() }; return worlds }
    }

    private func makeStore(_ world: CrawlWorld = .empty, at time: Date? = nil, changes: Changes? = nil) -> LocalCrawlStore {
        let time = time ?? now
        var onChange: (@Sendable (CrawlWorld) -> Void)?
        if let changes { onChange = { changes.add($0) } }
        return LocalCrawlStore(world: world, now: { time }, makeId: CrawlSerialIds().maker, onChange: onChange)
    }

    private var draft: CrawlDraft {
        var d = CrawlDraft(startsAt: S.at(23, 20), host: .person(S.sam), timeZoneId: S.timeZoneId)
        for place in [S.barPisellino, S.dante, S.smalls] { d.add(place) }
        return d
    }

    private func assertThrows<T>(_ expected: CrawlStoreError, _ body: () async throws -> T,
                                 file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, expected, file: file, line: line)
        }
    }

    // MARK: Save and read

    func testSavingMakesACrawlWithIdsAndACodeFromTheMakerPassedIn() async throws {
        let store = makeStore()
        let plan = try await store.save(draft, id: nil, by: S.sam)
        XCTAssertEqual(plan.id, "0de00000-0000-4000-8000-000000000001", "the first id the maker made")
        XCTAssertEqual(plan.token, "0de00000000040008000000000000002", "the second, as a link's code")
        XCTAssertEqual(plan.link?.token, plan.token)
        XCTAssertEqual(plan.name, "Saturday's crawl", "until it's named")
        XCTAssertEqual(plan.startsAt, S.at(23, 20))
        XCTAssertEqual(plan.timeZoneId, "America/New_York")
        XCTAssertEqual(plan.organizerId, S.sam.id)
        XCTAssertEqual(plan.host, .person(S.sam))
        XCTAssertEqual(plan.stops.map(\.id), ["s1", "s2", "s3"])
        XCTAssertEqual(plan.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertEqual(plan.legs, try GridWalkEstimator.legs(between: plan.stops), "no walks on the draft: the grid rule's")
        XCTAssertEqual(plan.createdAt, now, "the clock passed in")
        XCTAssertNil(plan.cancelledAt)
        XCTAssertEqual(plan.access, .link)
        XCTAssertTrue(plan.asks21)

        let world = await store.world
        XCTAssertEqual(world.plans, [plan])
        XCTAssertEqual(world.people, [S.sam])
        // The host has a place, first in line.
        XCTAssertEqual(world.roster(of: plan.id).rsvps,
                       [CrawlRSVP(person: S.sam, status: .going, order: 1, confirmed21At: now)])
    }

    func testTheDraftsOwnWalksAreKept() async throws {
        var d = draft
        let walks = try await FixedRouteEstimator(minutes: [11, 12]).legs(between: d.crawlStops)
        d.retime(legs: walks)
        let plan = try await makeStore().save(d, id: nil, by: S.sam)
        XCTAssertEqual(plan.legs, walks)
        XCTAssertEqual(plan.legs.map(\.source), [.maps, .maps])
        XCTAssertEqual(plan.stops.map(\.arrivesAt), CrawlSchedule.times(start: S.at(23, 20), legs: walks))
    }

    func testReadingByIdAndByToken() async throws {
        let store = makeStore()
        let plan = try await store.save(draft, id: nil, by: S.sam)
        let mine = try await store.crawl(id: plan.id, for: .person(S.sam.id))
        XCTAssertEqual(mine?.plan, plan)
        XCTAssertEqual(mine?.isHost, true)
        XCTAssertEqual(mine?.people, [S.sam])
        let byCode = try await store.crawl(token: plan.token.uppercased(), for: .signedOut)
        XCTAssertEqual(byCode?.plan.id, plan.id)
        XCTAssertEqual(byCode?.plan.token, "", "whoever opens it doesn't get the code back")
        XCTAssertEqual(byCode?.people, [])
        let same = try await store.crawl(id: plan.id.uppercased(), for: .signedOut)
        XCTAssertEqual(same, byCode)
        let none = try await store.crawl(id: "nothing", for: .person(S.sam.id))
        XCTAssertNil(none)
        let wrong = try await store.crawl(token: String(repeating: "f", count: 32), for: .signedOut)
        XCTAssertNil(wrong)
        let notACode = try await store.crawl(token: "", for: .signedOut)
        XCTAssertNil(notACode)
    }

    func testTheSeedReadsThroughTheStore() async throws {
        let store = makeStore(S.world(now: now))
        let noah = try await store.crawls(for: .person(S.noah.id))
        XCTAssertEqual(noah.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl",
                                               "East Village, All Eight"], "soonest first")
        XCTAssertEqual(noah.map(\.isHost), [true, true, false, true])
        let morgan = try await store.crawls(for: .person(S.morgan.id))
        XCTAssertEqual(morgan.map(\.mine?.status), [.waitlisted])
        let signedOut = try await store.crawls(for: .signedOut)
        XCTAssertEqual(signedOut, [])
        let bar = try await store.crawls(for: .venue(S.theLantern.id))
        XCTAssertEqual(bar.map(\.headcount), [12])
        let byCode = try await store.crawl(token: S.westVillageToken, for: .person(S.sam.id))
        XCTAssertEqual(byCode?.people.count, 6)
        let closed = try await store.crawl(token: S.juniperToken, for: .venue(S.velvetAnchor.id))
        XCTAssertNil(closed, "a bar with nothing to do with it")
    }

    func testTheStoresClockDecidesWhatIsOn() async throws {
        let tonight = S.Moment.atStopTwo.date
        let during = try await makeStore(S.world(now: tonight), at: tonight).crawl(id: S.westVillageId, for: .person(S.sam.id))
        XCTAssertEqual(during?.live?.phase, .at(stopIndex: 1))
        let gone = try await makeStore(S.world(now: tonight), at: S.at(18, 20)).crawls(for: .person(S.sam.id))
        XCTAssertFalse(gone.contains { $0.id == S.westVillageId })
    }

    // MARK: Change

    func testChangingKeepsWhatIsNotTheDraftsToChange() async throws {
        let changes = Changes()
        let store = makeStore(S.world(now: now), changes: changes)
        var d = CrawlDraft(changing: S.westVillage)
        d.name = "West Village, Take Two"
        d.spotCap = 10
        d.add(S.viaCarota)
        d.setPartner(S.theLantern, at: "s2")
        let saved = try await store.save(d, id: S.westVillageId, by: S.noah)
        XCTAssertEqual(saved.id, S.westVillageId)
        XCTAssertEqual(saved.token, S.westVillageToken, "the link people already have still opens it")
        XCTAssertEqual(saved.createdAt, S.westVillage.createdAt)
        XCTAssertEqual(saved.organizerId, S.noah.id)
        XCTAssertEqual(saved.name, "West Village, Take Two")
        XCTAssertEqual(saved.spotCap, 10)
        XCTAssertEqual(saved.stops.map(\.id), ["s1", "s2", "s3", "s4", "s5"])
        XCTAssertEqual(saved.legs.count, 4, "the route changed, so its walks were worked out again")
        XCTAssertEqual(saved.stops[1].partner, CrawlPartnerSlot(venue: S.theLantern, token: "0de00000000040008000000000000001",
                                                                status: .asked), "a new partner gets its own code")
        let world = await store.world
        XCTAssertEqual(world.plans.count, 4)
        XCTAssertEqual(world.plan(id: S.westVillageId), saved)
        XCTAssertEqual(world.roster(of: S.westVillageId), S.world(now: now).roster(of: S.westVillageId), "nobody was moved")
        XCTAssertEqual(changes.all.count, 1)
        XCTAssertEqual(changes.all.last, world)
        // Saved again, the partner keeps the code it has.
        let again = try await store.save(CrawlDraft(changing: saved), id: saved.id, by: S.noah)
        XCTAssertEqual(again, saved)
        XCTAssertEqual(changes.all.count, 1, "nothing changed, nothing written")
    }

    func testSomeoneElseCantChangeOrCancel() async {
        let store = makeStore(S.world(now: now))
        await assertThrows(.notYours) { try await store.save(CrawlDraft(changing: S.westVillage), id: S.westVillageId, by: S.sam) }
        await assertThrows(.notYours) { try await store.cancel(id: S.westVillageId, by: S.sam.id) }
        await assertThrows(.notYours) { try await store.cancel(id: S.birthdayId, by: S.noah.id) }
        await assertThrows(.notFound) { try await store.save(self.draft, id: "nothing", by: S.sam) }
        await assertThrows(.notFound) { try await store.cancel(id: "nothing", by: S.sam.id) }
        let world = await store.world
        XCTAssertEqual(world, S.world(now: now))
    }

    func testOnlySomeoneWhoSpeaksForABarCanNameItAsHost() async throws {
        let store = makeStore(S.world(now: now))
        var d = draft
        d.host = .bar(S.juniperRoom)
        d.add(S.juniperRoom.place)
        await assertThrows(.notYours) { try await store.save(d, id: nil, by: S.sam) }
        let plan = try await store.save(d, id: nil, by: S.noah)
        XCTAssertEqual(plan.host, .bar(S.juniperRoom))
        XCTAssertEqual(plan.organizerId, S.noah.id)
    }

    func testADraftWithProblemsIsNotSaved() async {
        let changes = Changes()
        let store = makeStore(changes: changes)
        await assertThrows(.problems([.tooFewStops])) { try await store.save(S.twoStopDraft, id: nil, by: S.noah) }
        var unplaced = draft
        unplaced.add(CrawlPlace(name: "Somewhere"))
        await assertThrows(.problems([.noSpot(stopId: "s4")])) { try await store.save(unplaced, id: nil, by: S.sam) }
        let world = await store.world
        XCTAssertEqual(world, .empty)
        XCTAssertEqual(changes.all.count, 0)
    }

    func testTheCapCantGoUnderWhoIsGoing() async throws {
        let store = makeStore(S.world(now: now))
        var d = CrawlDraft(changing: S.juniper)
        d.spotCap = 11
        await assertThrows(.problems([.capBelowGoing(cap: 11, going: 12)])) { try await store.save(d, id: S.juniperId, by: S.noah) }
        d.spotCap = 14
        let saved = try await store.save(d, id: S.juniperId, by: S.noah)
        XCTAssertEqual(saved.spotCap, 14)
        // Part 1 pinned "nobody is moved by saving" until Part 3's engine was in. It is: more room
        // moves up whoever has waited longest (`CrawlRSVPEngine.settle`, `CrawlRSVPStoreTests`).
        let world = await store.world
        XCTAssertEqual(world.roster(of: S.juniperId).waitlist.count, 0)
        XCTAssertEqual(world.roster(of: S.juniperId).going.count, 14)
    }

    // MARK: Cancel

    func testCancelling() async throws {
        let changes = Changes()
        let store = makeStore(S.world(now: now), changes: changes)
        try await store.cancel(id: S.westVillageId, by: S.noah.id.uppercased())
        let world = await store.world
        XCTAssertEqual(world.plan(id: S.westVillageId)?.cancelledAt, now)
        XCTAssertEqual(changes.all.count, 1)
        // It's off everyone's list, and whoever opens the link can see it's off.
        let noah = try await store.crawls(for: .person(S.noah.id))
        XCTAssertFalse(noah.contains { $0.id == S.westVillageId })
        let sam = try await store.crawls(for: .person(S.sam.id))
        XCTAssertFalse(sam.contains { $0.id == S.westVillageId })
        let byCode = try await store.crawl(token: S.westVillageToken, for: .person(S.sam.id))
        XCTAssertEqual(byCode?.plan.cancelledAt, now)
        XCTAssertEqual(byCode?.people, [])
        // Twice is once.
        try await store.cancel(id: S.westVillageId, by: S.noah.id)
        XCTAssertEqual(changes.all.count, 1)
        // And it can't be changed any more.
        await assertThrows(.closed) { try await store.save(CrawlDraft(changing: S.westVillage), id: S.westVillageId, by: S.noah) }
    }

    func testACrawlThatIsOverCantBeChanged() async {
        let morning = S.Moment.morningAfter.date
        let store = makeStore(S.world(now: morning), at: morning)
        await assertThrows(.closed) { try await store.save(CrawlDraft(changing: S.westVillage), id: S.westVillageId, by: S.noah) }
    }

    // MARK: The world

    func testTheWorldSurvivesARoundTripThroughJSON() async throws {
        let changes = Changes()
        let first = makeStore(S.world(now: now), changes: changes)
        let made = try await first.save(draft, id: nil, by: S.sam)
        try await first.cancel(id: S.eightStopId, by: S.noah.id)
        let written = try XCTUnwrap(changes.all.last).encoded()

        // Another launch: the file is all there is.
        let second = makeStore(try CrawlWorld.decoded(from: written))
        let before = await first.world
        let after = await second.world
        XCTAssertEqual(after, before)
        let read = try await second.crawl(id: made.id, for: .person(S.sam.id))
        XCTAssertEqual(read?.plan, made)
        let noah = try await second.crawls(for: .person(S.noah.id))
        XCTAssertEqual(noah.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl"])
    }

    func testStartingOverFromAnotherWorld() async {
        let changes = Changes()
        let store = makeStore(S.world(now: now), changes: changes)
        await store.replace(with: .empty)
        let world = await store.world
        XCTAssertEqual(world, .empty)
        XCTAssertEqual(changes.all, [.empty])
        await store.replace(with: .empty)
        XCTAssertEqual(changes.all.count, 1, "the same world again is no change")
    }

    func testAChangeThatThrowsChangesNothing() async {
        struct Refused: Error {}
        let changes = Changes()
        let store = makeStore(S.world(now: now), changes: changes)
        do {
            try await store.change { world in
                world.plans.removeAll()
                throw Refused()
            }
            XCTFail("it threw")
        } catch {}
        let world = await store.world
        XCTAssertEqual(world, S.world(now: now))
        XCTAssertEqual(changes.all.count, 0)
        let count = await store.change { world -> Int in
            world.plans.removeLast()
            return world.plans.count
        }
        XCTAssertEqual(count, 3)
        XCTAssertEqual(changes.all.count, 1)
    }

    func testTwoSavesAtOnceBothLand() async throws {
        let store = makeStore()
        let d = draft
        async let a = store.save(d, id: nil, by: S.sam)
        async let b = store.save(d, id: nil, by: S.ava)
        let plans = try await [a, b]
        XCTAssertEqual(Set(plans.map(\.id)).count, 2)
        XCTAssertEqual(Set(plans.map(\.token)).count, 2)
        let world = await store.world
        XCTAssertEqual(world.plans.count, 2)
        XCTAssertEqual(Set(world.people), [S.sam, S.ava])
    }

    func testSerialIdsCountUpInTheDemoRange() {
        let ids = CrawlSerialIds()
        XCTAssertEqual(ids.next(), "0de00000-0000-4000-8000-000000000001")
        XCTAssertEqual(ids.next(), "0de00000-0000-4000-8000-000000000002")
        for _ in 0..<13 { _ = ids.next() }
        XCTAssertEqual(ids.maker(), "0de00000-0000-4000-8000-000000000010", "sixteen, in hex")
        XCTAssertNotNil(CrawlLink.token(fromId: ids.next()))
    }

    // MARK: The store that says no

    func testTheFailingStoreThrowsOnEveryCall() async {
        let store = FailingCrawlStore()
        await assertThrows(.unavailable) { try await store.crawls(for: .person(S.noah.id)) }
        await assertThrows(.unavailable) { try await store.crawl(id: S.westVillageId, for: .signedOut) }
        await assertThrows(.unavailable) { try await store.crawl(token: S.westVillageToken, for: .signedOut) }
        await assertThrows(.unavailable) { try await store.save(self.draft, id: nil, by: S.sam) }
        await assertThrows(.unavailable) { try await store.cancel(id: S.westVillageId, by: S.noah.id) }
        await assertThrows(.notYours) { try await FailingCrawlStore(error: .notYours).cancel(id: "x", by: "y") }
    }

    func testBothStoresAreTheSameDoor() async throws {
        let stores: [any CrawlPlanStoring] = [makeStore(S.world(now: now)), FailingCrawlStore()]
        let first = try await stores[0].crawls(for: .person(S.noah.id))
        XCTAssertEqual(first.count, 4)
        await assertThrows(.unavailable) { try await stores[1].crawls(for: .person(S.noah.id)) }
    }
}
