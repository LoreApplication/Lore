import XCTest
@testable import LoreCore

/// The store's RSVP door: it applies the engine and keeps what the engine decided.
/// docs/universe/bar-crawls.md, section 5.4 and Part 3.
final class CrawlRSVPStoreTests: XCTestCase {

    private typealias S = CrawlSeed

    private let now = CrawlSeed.Moment.weekBefore.date
    /// Someone who's on none of the seed's crawls. (Everyone in the seed is on Juniper Room's.)
    private let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")

    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var worlds: [CrawlWorld] = []
        func add(_ world: CrawlWorld) { lock.lock(); worlds.append(world); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return worlds.count }
        var last: CrawlWorld? { lock.lock(); defer { lock.unlock() }; return worlds.last }
    }

    private func makeStore(_ world: CrawlWorld? = nil, at time: Date? = nil, changes: Changes? = nil) -> LocalCrawlStore {
        let time = time ?? now
        var onChange: (@Sendable (CrawlWorld) -> Void)?
        if let changes { onChange = { changes.add($0) } }
        return LocalCrawlStore(world: world ?? S.world(now: time), now: { time }, makeId: CrawlSerialIds().maker, onChange: onChange)
    }

    private func ask(_ person: CrawlPerson, yes: Bool = true) -> CrawlRSVPAction { .ask(person, confirmed21: yes, via: .app) }

    // MARK: It applies the engine, and keeps the result

    func testTheStoreAppliesTheEngineAndKeepsTheResult() async throws {
        let changes = Changes()
        let store = makeStore(changes: changes)
        let before = await store.world
        let expected = CrawlRSVPEngine.apply(ask(S.ben), to: before.roster(of: S.westVillageId), plan: S.westVillage, now: now)

        let outcome = try await store.rsvp(ask(S.ben), crawlId: S.westVillageId)
        XCTAssertEqual(outcome, .going)
        XCTAssertEqual(outcome, expected.outcome)
        let world = await store.world
        XCTAssertEqual(world.roster(of: S.westVillageId), expected.roster, "exactly what the engine decided")
        XCTAssertEqual(world.roster(of: S.westVillageId).rsvp(for: S.ben.id),
                       CrawlRSVP(person: S.ben, status: .going, order: 7, confirmed21At: now))
        XCTAssertEqual(world.plans, before.plans, "the crawl itself is as it was")
        XCTAssertEqual(world.roster(of: S.juniperId), before.roster(of: S.juniperId), "and so is every other crawl")
        XCTAssertEqual(changes.count, 1, "told once, so the phone's file is written once")
        XCTAssertEqual(changes.last, world)

        // What each kind of viewer reads next is the new list.
        let bens = try await store.crawl(id: S.westVillageId, for: .person(S.ben.id))
        XCTAssertEqual(bens?.mine?.status, .going)
        XCTAssertEqual(bens?.people.count, 7, "going now, so Ben sees who else is")
        let listed = try await store.crawls(for: .person(S.ben.id))
        XCTAssertEqual(listed.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl"], "on Ben's own list")
    }

    func testARefusalIsAnAnswerAndKeepsNothing() async throws {
        let changes = Changes()
        let store = makeStore(changes: changes)
        let before = await store.world
        let none = try await store.rsvp(ask(S.ben, yes: false), crawlId: S.westVillageId)
        XCTAssertEqual(none, .needs21)
        let twice = try await store.rsvp(ask(S.sam), crawlId: S.westVillageId)
        XCTAssertEqual(twice, .unchanged)
        let notHost = try await store.rsvp(.takeOff(personId: S.ava.id, by: S.sam.id), crawlId: S.westVillageId)
        XCTAssertEqual(notHost, .notOpen)
        let world = await store.world
        XCTAssertEqual(world, before)
        XCTAssertEqual(changes.count, 0, "nothing changed, so nothing is written")
    }

    func testACrawlThatIsntThereThrows() async {
        let store = makeStore()
        do {
            _ = try await store.rsvp(ask(S.ben), crawlId: "0de00000-0000-4000-8000-c0a3000000ff")
            XCTFail("expected notFound")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .notFound)
        }
    }

    func testFailingCrawlStoreThrowsOnTheRSVPDoorToo() async {
        let store: any CrawlRSVPStoring = FailingCrawlStore()
        do {
            _ = try await store.rsvp(ask(S.ben), crawlId: S.westVillageId)
            XCTFail("expected unavailable")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
    }

    // MARK: The seed's three crawls

    func testAFullCrawlPutsPeopleOnTheWaitlistAndMovesThemUp() async throws {
        let store = makeStore()
        let asked = try await store.rsvp(ask(kit), crawlId: S.juniperId)
        XCTAssertEqual(asked, .waitlisted(isNext: false), "Morgan and Ben are ahead")
        // Sam can't make it: Morgan, who has waited longest, is in.
        let left = try await store.rsvpResult(.leave(personId: S.sam.id), crawlId: S.juniperId)
        XCTAssertEqual(left.outcome, .done)
        XCTAssertEqual(left.events, [.movedUp(personId: S.morgan.id)])
        var world = await store.world
        XCTAssertEqual(world.roster(of: S.juniperId).going.count, 12)
        XCTAssertEqual(world.roster(of: S.juniperId).waitlist.map(\.person), [S.ben, kit])
        let morgans = try await store.crawl(id: S.juniperId, for: .person(S.morgan.id))
        XCTAssertEqual(morgans?.mine?.status, .going)
        let bens = try await store.crawl(id: S.juniperId, for: .person(S.ben.id))
        XCTAssertEqual(bens?.isNext, true, "and Ben is next")

        // More room: the cap goes on the crawl, and both move up.
        let roomier = try await store.rsvpResult(.setCap(14, by: S.noah.id), crawlId: S.juniperId)
        XCTAssertEqual(roomier.outcome, .done)
        XCTAssertEqual(roomier.events, [.movedUp(personId: S.ben.id), .movedUp(personId: kit.id)])
        world = await store.world
        XCTAssertEqual(world.plan(id: S.juniperId)?.spotCap, 14)
        XCTAssertEqual(world.roster(of: S.juniperId).going.count, 14)
        XCTAssertEqual(world.roster(of: S.juniperId).waitlist, [])
        // It can't go under who's going, and only whoever set it up can change it.
        let under = try await store.rsvp(.setCap(13, by: S.noah.id), crawlId: S.juniperId)
        XCTAssertEqual(under, .unchanged)
        let notTheirs = try await store.rsvp(.setCap(20, by: S.sam.id), crawlId: S.juniperId)
        XCTAssertEqual(notTheirs, .notOpen)
        world = await store.world
        XCTAssertEqual(world.plan(id: S.juniperId)?.spotCap, 14)
        // What the bar is told follows.
        let bar = try await store.crawl(id: S.juniperId, for: .venue(S.juniperRoom.id))
        XCTAssertEqual(bar?.headcount, 14)
        XCTAssertEqual(bar?.people, [])
    }

    func testAnAskToJoinCrawlGoesThroughTheHost() async throws {
        let store = makeStore()
        let asked = try await store.rsvp(ask(S.sam), crawlId: S.birthdayId)
        XCTAssertEqual(asked, .asked)
        let jos = try await store.crawl(id: S.birthdayId, for: .person(S.jo.id))
        XCTAssertEqual(jos?.asked.map(\.person.firstName), ["Theo", "Dev", "Sam"])
        let yes = try await store.rsvp(.approve(personId: S.theo.id, by: S.jo.id), crawlId: S.birthdayId)
        XCTAssertEqual(yes, .going)
        let no = try await store.rsvp(.turnDown(personId: S.dev.id, by: S.jo.id), crawlId: S.birthdayId)
        XCTAssertEqual(no, .done)
        // Dev reads exactly what Dev read before: a no is silent.
        let devs = try await store.crawl(id: S.birthdayId, for: .person(S.dev.id))
        XCTAssertEqual(devs?.mine?.status, .asked)
        let again = try await store.rsvp(ask(S.dev), crawlId: S.birthdayId)
        XCTAssertEqual(again, .unchanged)
        let after = try await store.crawl(id: S.birthdayId, for: .person(S.jo.id))
        XCTAssertEqual(after?.asked.map(\.person.firstName), ["Sam"])
        XCTAssertEqual(after?.people.map(\.firstName), ["Jo", "Noah", "Ava", "Leo", "Maya", "Theo"])
    }

    func testSomeoneNewToThisPhonesWorldIsKeptOnceTheyAreOnAList() async throws {
        let store = makeStore()
        let kit = CrawlPerson(id: "web-7", name: "Kit")
        let refused = try await store.rsvp(.ask(kit, confirmed21: false, via: .web), crawlId: S.westVillageId)
        XCTAssertEqual(refused, .needs21)
        var world = await store.world
        XCTAssertNil(world.person(id: "web-7"), "nothing is kept about someone who was only asked if they're 21")
        let outcome = try await store.rsvp(.ask(kit, confirmed21: true, via: .web), crawlId: S.westVillageId)
        XCTAssertEqual(outcome, .going)
        world = await store.world
        XCTAssertEqual(world.person(id: "web-7"), kit)
        XCTAssertEqual(world.roster(of: S.westVillageId).rsvp(for: "web-7")?.via, .web)
        XCTAssertEqual(world.people.count, S.people.count + 1)
    }

    func testTheStoresOwnClockDecidesWhenTheListCloses() async throws {
        let night = S.Moment.atStopTwo.date
        let store = makeStore(at: night)
        let late = try await store.rsvp(ask(S.ben), crawlId: S.westVillageId)
        XCTAssertEqual(late, .closed, "the first crawl is at stop 2 of 4")
        let leaving = try await store.rsvp(.leave(personId: S.maya.id), crawlId: S.westVillageId)
        XCTAssertEqual(leaving, .done, "leaving stays possible")
        let ahead = try await store.rsvp(ask(S.ben), crawlId: S.birthdayId)
        XCTAssertEqual(ahead, .asked, "a crawl that hasn't started is still open")
    }

    func testTheWorldSurvivesAChangeAndARoundTripThroughJSON() async throws {
        let store = makeStore()
        _ = try await store.rsvp(ask(kit), crawlId: S.juniperId)
        _ = try await store.rsvp(.setCap(nil, by: S.noah.id), crawlId: S.juniperId)
        let world = await store.world
        XCTAssertEqual(try CrawlWorld.decoded(from: world.encoded()), world)
        XCTAssertNil(world.plan(id: S.juniperId)?.spotCap)
        XCTAssertEqual(world.roster(of: S.juniperId).going.count, 15)
    }

    // MARK: Who hosts stays who hosts

    /// On a bar's crawl whoever set it up sees what the bar sees (`CrawlVisibility.organizerOfABarsCrawlSees`).
    /// Handing the crawl to "You" would show them every name and the line, so once anyone else is
    /// on it, who hosts can't change. The other way round too: they said yes to a person's crawl.
    func testWhoHostsCantChangeOnceSomeoneElseIsOnIt() async throws {
        let store = makeStore()
        let seed = await store.world

        // Juniper Room's crawl, with twelve going: it stays the bar's.
        var handBack = CrawlDraft(changing: S.juniper)
        handBack.host = .person(S.noah)
        do {
            _ = try await store.save(handBack, id: S.juniperId, by: S.noah)
            XCTFail("the host changed under twelve people")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .problems([.hostIsSet]))
        }
        // And Noah's own, with Sam on it, doesn't become a bar's.
        var handOver = CrawlDraft(changing: S.eightStop)
        handOver.host = .bar(S.juniperRoom)
        do {
            _ = try await store.save(handOver, id: S.eightStopId, by: S.noah)
            XCTFail("the host changed under Sam")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .problems([.hostIsSet]))
        }
        var world = await store.world
        XCTAssertEqual(world, seed, "nothing was kept")
        let noahs = try await store.crawl(id: S.juniperId, for: .person(S.noah.id))
        XCTAssertEqual(noahs?.waitlist, [], "so whoever set it up still sees no more than the bar does")
        XCTAssertEqual(noahs?.people.count, 6)

        // Everything else about it can still change.
        var renamed = CrawlDraft(changing: S.juniper)
        renamed.name = "Juniper Room, Thursday"
        let saved = try await store.save(renamed, id: S.juniperId, by: S.noah)
        XCTAssertEqual(saved.name, "Juniper Room, Thursday")
        XCTAssertEqual(saved.host, .bar(S.juniperRoom))

        // A crawl only its maker is on can be handed either way.
        let fresh = try await store.save(CrawlDraft(changing: S.juniper), id: nil, by: S.noah)
        var mine = CrawlDraft(changing: fresh)
        mine.host = .person(S.noah)
        let asMine = try await store.save(mine, id: fresh.id, by: S.noah)
        XCTAssertEqual(asMine.host, .person(S.noah))
        // Kit joins Noah's crawl. Now it can't become the bar's.
        let joined = try await store.rsvp(ask(kit), crawlId: fresh.id)
        XCTAssertEqual(joined, .going)
        var back = CrawlDraft(changing: asMine)
        back.host = .bar(S.juniperRoom)
        do {
            _ = try await store.save(back, id: fresh.id, by: S.noah)
            XCTFail("the host changed under Kit")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .problems([.hostIsSet]))
        }
        // Kit can't make it after all: nobody else is on it, so it can.
        _ = try await store.rsvp(.leave(personId: kit.id), crawlId: fresh.id)
        let asBars = try await store.save(back, id: fresh.id, by: S.noah)
        XCTAssertEqual(asBars.host, .bar(S.juniperRoom))
        world = await store.world
        XCTAssertEqual(world.plan(id: fresh.id)?.host, .bar(S.juniperRoom))

        XCTAssertTrue(CrawlHostRules.sameHost(.person(S.noah), .person(S.jo)), "a person hosts: whoever set it up")
        XCTAssertTrue(CrawlHostRules.sameHost(.bar(S.juniperRoom), .bar(S.juniperRoom)))
        XCTAssertFalse(CrawlHostRules.sameHost(.bar(S.juniperRoom), .bar(S.theLantern)))
        XCTAssertFalse(CrawlHostRules.sameHost(.bar(S.juniperRoom), .person(S.noah)))
    }

    // MARK: Two at once

    func testTwoAsksAtOnceForTheLastSpotOneGoesAndOneWaits() async throws {
        for round in 0..<25 {
            // Room for 7 on the first crawl, with 6 going: one spot.
            var world = S.world(now: now)
            world.plans[0].spotCap = 7
            let store = makeStore(world)
            async let first = store.rsvp(ask(S.ben), crawlId: S.westVillageId)
            async let second = store.rsvp(ask(S.theo), crawlId: S.westVillageId)
            let outcomes = try await [first, second]
            XCTAssertEqual(outcomes.filter { $0 == .going }.count, 1, "round \(round): \(outcomes)")
            XCTAssertEqual(outcomes.filter { $0 == .waitlisted(isNext: true) }.count, 1, "round \(round): \(outcomes)")
            let roster = await store.world.roster(of: S.westVillageId)
            XCTAssertEqual(roster.going.count, 7)
            XCTAssertEqual(roster.waitlist.count, 1)
            XCTAssertEqual(Set(roster.rsvps.map(\.order)).count, roster.rsvps.count, "no two share a place in line")
        }
    }

    func testManyAsksAtOnceNeverGoOverTheCap() async throws {
        var world = S.world(now: now)
        world.plans[0].spotCap = 9
        let store = makeStore(world)
        let askers = [S.jordan, S.nia, S.theo, S.dev, S.jess, S.dana, S.morgan, S.ben]
        let outcomes = try await withThrowingTaskGroup(of: CrawlRSVPOutcome.self) { group -> [CrawlRSVPOutcome] in
            for person in askers {
                group.addTask { try await store.rsvp(.ask(person, confirmed21: true, via: .app), crawlId: CrawlSeed.westVillageId) }
            }
            var out: [CrawlRSVPOutcome] = []
            for try await outcome in group { out.append(outcome) }
            return out
        }
        XCTAssertEqual(outcomes.filter { $0 == .going }.count, 3, "six were going, and there's room for nine")
        XCTAssertEqual(outcomes.filter { $0 == .waitlisted(isNext: true) }.count, 1)
        XCTAssertEqual(outcomes.filter { $0 == .waitlisted(isNext: false) }.count, 4)
        let roster = await store.world.roster(of: S.westVillageId)
        XCTAssertEqual(roster.going.count, 9)
        XCTAssertEqual(roster.waitlist.count, 5)
    }

    // MARK: Saving the crawl with more room

    func testSavingMoreRoomMovesUpWhoeverHasWaitedLongest() async throws {
        let store = makeStore()
        var draft = CrawlDraft(changing: S.juniper)
        draft.spotCap = 13
        _ = try await store.save(draft, id: S.juniperId, by: S.noah)
        var world = await store.world
        XCTAssertEqual(world.roster(of: S.juniperId).going.last?.person, S.morgan)
        XCTAssertEqual(world.roster(of: S.juniperId).waitlist.map(\.person), [S.ben])
        // Saving something else changes nobody's place.
        draft.name = "Juniper Room's Thursday"
        _ = try await store.save(draft, id: S.juniperId, by: S.noah)
        world = await store.world
        XCTAssertEqual(world.roster(of: S.juniperId).waitlist.map(\.person), [S.ben])
        XCTAssertEqual(world.roster(of: S.juniperId).going.count, 13)
    }
}
