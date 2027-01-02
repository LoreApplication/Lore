import XCTest
@testable import LoreCore

/// The store's door for the morning after: it applies the rules and keeps what they decided, hands
/// back only what whoever asks may see, keeps its file readable, and drops a recap with its plan.
/// docs/universe/bar-crawls.md, sections 5.4 and 5.8, Part 5.
final class CrawlRecapStoreTests: XCTestCase {

    private typealias S = CrawlSeed

    private let morning = CrawlSeed.Moment.morningAfter.date
    private let id = CrawlSeed.westVillageId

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
        let time = time ?? morning
        var onChange: (@Sendable (CrawlWorld) -> Void)?
        if let changes { onChange = { changes.add($0) } }
        return LocalCrawlStore(world: world ?? S.world(now: time), now: { time }, makeId: CrawlSerialIds().maker, onChange: onChange)
    }

    private func photo(_ n: Int, by person: CrawlPerson, at stopId: String? = "s1") -> CrawlPhoto {
        CrawlPhoto(id: "p\(n)", personId: person.id, stopId: stopId, takenAt: S.at(16, 20, 40), ref: "file-\(n)")
    }

    // MARK: It applies the rules, and keeps the result

    func testTheStoreAppliesTheRulesAndKeepsTheResult() async throws {
        let changes = Changes()
        let store = makeStore(changes: changes)
        let before = await store.world
        let action = CrawlRecapAction.give(CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4"))
        let expected = CrawlRecapRules.apply(action, to: before.recapBook(of: id), plan: S.westVillage, roster: before.roster(of: id),
                                             live: before.live[id], now: morning)
        XCTAssertEqual(expected.outcome, .done)

        let outcome = try await store.recap(action, crawlId: id)
        XCTAssertEqual(outcome, .done)
        let world = await store.world
        XCTAssertEqual(world.recapBook(of: id), expected.book, "exactly what the rules decided")
        XCTAssertEqual(world.takes[id]?.last, CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4"))
        XCTAssertEqual(world.plans, before.plans, "the crawl itself is as it was")
        XCTAssertEqual(world.rosters, before.rosters)
        XCTAssertEqual(world.live, before.live, "and so is its night")
        XCTAssertEqual(changes.count, 1, "told once, so the phone's file is written once")
        XCTAssertEqual(changes.last, world)

        // A refusal is an answer, and changes nothing.
        let refused = try await store.recap(.give(CrawlTake(personId: S.ben.id, gut: .loved)), crawlId: id)
        XCTAssertEqual(refused, .notOnIt)
        let same = try await store.recap(action, crawlId: id)
        XCTAssertEqual(same, .unchanged)
        XCTAssertEqual(changes.count, 1)
        do {
            _ = try await store.recap(action, crawlId: "no-such-crawl")
            XCTFail("there's no such crawl")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .notFound)
        }
    }

    func testThePlansOwnNamesForTheThreeCalls() async throws {
        let store = makeStore()
        let door: any CrawlRecapStoring = store
        let added = try await door.add(photo(1, by: S.maya, at: "s3"), crawlId: id)
        XCTAssertEqual(added, .done)
        let given = try await door.give(CrawlTake(personId: S.maya.id, gut: .fine), crawlId: id)
        XCTAssertEqual(given, .done)
        var world = await store.world
        XCTAssertEqual(world.photos[id]?.count, 7)
        XCTAssertEqual(world.takes[id]?.count, 5)
        let notHers = try await door.remove(photoId: "p1", crawlId: id, by: S.sam.id)
        XCTAssertEqual(notHers, .notYours)
        let back = try await door.remove(photoId: "p1", crawlId: id, by: S.maya.id)
        XCTAssertEqual(back, .done)
        world = await store.world
        XCTAssertEqual(world.photos[id]?.count, 6)
        // The crawl's id is matched as the server matches it: without case.
        let again = try await door.add(photo(2, by: S.maya), crawlId: id.uppercased())
        XCTAssertEqual(again, .done)
        world = await store.world
        XCTAssertEqual(world.photos.keys.sorted(), [id], "kept under the key it already had")
        XCTAssertEqual(world.photos[id]?.count, 7)
    }

    // MARK: Reading

    func testTheRecapIsWhatTheViewerMaySee() async throws {
        let store = makeStore()
        let world = await store.world
        for person in [S.noah, S.sam, S.ava, S.maya] {
            let read = try await store.recap(crawlId: id, for: .person(person.id))
            XCTAssertEqual(read, CrawlRecap.make(of: S.westVillage, in: world, for: .person(person.id), now: morning), person.name)
            XCTAssertNotNil(read)
        }
        for viewer in [CrawlViewer.signedOut, .person(S.ben.id), .venue(S.juniperRoom.id)] {
            let read = try await store.recap(crawlId: id, for: viewer)
            XCTAssertNil(read, "\(viewer)")
        }
        let nothing = try await store.recap(crawlId: "no-such-crawl", for: .person(S.noah.id))
        XCTAssertNil(nothing)
        // While it's on there's none, and nothing can be added to it.
        let tonight = makeStore(at: S.Moment.atStopTwo.date)
        let early = try await tonight.recap(crawlId: id, for: .person(S.noah.id))
        XCTAssertNil(early)
        let refused = try await tonight.add(photo(1, by: S.noah), crawlId: id)
        XCTAssertEqual(refused, .notOpen)
    }

    func testTheNightSeedsAreTheViewersOwn() async throws {
        let store = makeStore()
        let world = await store.world
        let noahs = try await store.nightSeeds(for: .person(S.noah.id))
        XCTAssertEqual(noahs, CrawlConversion.seeds(for: S.noah.id, in: world, now: morning))
        XCTAssertEqual(noahs.map(\.title), ["West Village Winter Crawl"])
        let mayas = try await store.nightSeeds(for: .person(S.maya.id))
        XCTAssertEqual(mayas.first?.stops.map(\.minutes), [1200, 1275, 1350, 1425], "hers open on the plan's own times")
        for viewer in [CrawlViewer.signedOut, .person(S.ben.id), .venue(S.juniperRoom.id)] {
            let none = try await store.nightSeeds(for: viewer)
            XCTAssertEqual(none, [], "\(viewer)")
        }
        let after = await store.world
        XCTAssertEqual(after, world, "reading a seed writes nothing: no night is made for anyone")
        XCTAssertEqual(after.nights, [:])
    }

    // MARK: Two at once

    func testTwoPhotosAtOnceForTheLastPlaceOnTheRoll() async throws {
        var world = S.world(at: .morningAfter)
        world.photos[id] = (1...29).map { photo($0, by: S.maya) }
        let store = makeStore(world)
        async let first = store.add(photo(100, by: S.maya), crawlId: id)
        async let second = store.add(photo(101, by: S.maya), crawlId: id)
        let outcomes = try await [first, second]
        XCTAssertEqual(outcomes.filter { $0 == .done }.count, 1, "one goes on")
        XCTAssertEqual(outcomes.filter { $0 == .rollFull }.count, 1, "and one is told the roll is full")
        let kept = await store.world.photos[id]?.count
        XCTAssertEqual(kept, CrawlRules.photosEach)
    }

    // MARK: The host hides one

    func testTheHostHidesOneAndItStaysItsOwners() async throws {
        let store = makeStore()
        let jos = try XCTUnwrap(S.world(at: .morningAfter).photos[id]?.first { $0.personId == S.jo.id })
        let byAGuest = try await store.recap(.hide(photoId: jos.id, by: S.sam.id), crawlId: id)
        XCTAssertEqual(byAGuest, .notYours)
        let byTheHost = try await store.recap(.hide(photoId: jos.id, by: S.noah.id), crawlId: id)
        XCTAssertEqual(byTheHost, .done)
        let noahs = try await store.recap(crawlId: id, for: .person(S.noah.id))
        XCTAssertFalse(noahs?.tiles.contains { $0.id == jos.id } ?? true)
        let hers = try await store.recap(crawlId: id, for: .person(S.jo.id))
        XCTAssertEqual(hers?.tiles.first { $0.id == jos.id }?.photo.hiddenAt, morning)
        let back = try await store.remove(photoId: jos.id, crawlId: id, by: S.jo.id)
        XCTAssertEqual(back, .done)
    }

    // MARK: The file

    func testTheWorldSurvivesItsFileWithSavedNightsAndAHiddenPhoto() async throws {
        let store = makeStore()
        _ = try await store.recap(.savedNight(personId: S.leo.id, nightId: "night-leo"), crawlId: id)
        let jos = try XCTUnwrap(S.world(at: .morningAfter).photos[id]?.first { $0.personId == S.jo.id })
        _ = try await store.recap(.hide(photoId: jos.id, by: S.noah.id), crawlId: id)
        let world = await store.world
        XCTAssertEqual(world.nights[id], [CrawlSavedNight(personId: S.leo.id, nightId: "night-leo", savedAt: morning)])
        let data = try world.encoded()
        XCTAssertEqual(try CrawlWorld.decoded(from: data), world)
        XCTAssertEqual(try world.encoded(), data, "the same world is the same bytes")
    }

    func testAFileFromBeforePartFiveStillReads() throws {
        // A world written before there were saved nights or hidden photos: no "nights" key, no "hiddenAt".
        let world = S.world(at: .morningAfter)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: world.encoded()) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "nights"))
        let older = try JSONSerialization.data(withJSONObject: json)
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("hiddenAt"))
        XCTAssertEqual(try CrawlWorld.decoded(from: older), world)
    }

    // MARK: A recap goes with its plan

    func testARecapNeverOutlivesItsCrawl() async throws {
        // Monday the 18th, 7:59 PM: a minute short of two days after it started.
        let clock = Clock(S.at(18, 19, 59))
        let store = LocalCrawlStore(world: S.world(now: clock.now), now: { clock.now }, makeId: CrawlSerialIds().maker)
        let added = try await store.add(photo(1, by: S.maya), crawlId: id)
        XCTAssertEqual(added, .done)
        var kept = await store.forgetGoneRecaps()
        XCTAssertEqual(kept, [id])
        var world = await store.world
        XCTAssertEqual(world.photos[id]?.count, 7)

        clock.now = S.at(18, 20, 0)
        let late = try await store.add(photo(2, by: S.maya), crawlId: id)
        XCTAssertEqual(late, .notOpen, "it's gone")
        world = await store.world
        XCTAssertNil(world.photos[id], "and any tap on it sweeps what was kept")
        XCTAssertNil(world.takes[id])
        kept = await store.forgetGoneRecaps()
        XCTAssertEqual(kept, [], "so the app can clear every photo file of that crawl")
        let read = try await store.recap(crawlId: id, for: .person(S.noah.id))
        XCTAssertNil(read)
        let seeds = try await store.nightSeeds(for: .person(S.noah.id))
        XCTAssertEqual(seeds, [])
    }

    // MARK: The store that can't be reached

    func testTheFailingStoreThrowsOnEveryCall() async {
        let store: any CrawlRecapStoring = FailingCrawlStore()
        do { _ = try await store.give(CrawlTake(personId: S.noah.id, gut: .loved), crawlId: id); XCTFail("it takes nothing") } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        do { _ = try await store.add(photo(1, by: S.noah), crawlId: id); XCTFail("it takes nothing") } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        do { _ = try await store.remove(photoId: "p1", crawlId: id, by: S.noah.id); XCTFail("it takes nothing") } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        do { _ = try await store.recap(crawlId: id, for: .person(S.noah.id)); XCTFail("it answers nothing") } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        do { _ = try await store.nightSeeds(for: .person(S.noah.id)); XCTFail("it answers nothing") } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
    }
}
