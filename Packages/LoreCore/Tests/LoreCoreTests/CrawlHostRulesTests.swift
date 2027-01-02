import XCTest
@testable import LoreCore

/// Who may pick a bar as host, and which stops carry a mark (docs/universe/bar-crawls.md, Part 2,
/// and G5 and G9). In the made-up world, Noah speaks for Juniper Room and nobody speaks for any other bar.
final class CrawlHostRulesTests: XCTestCase {

    private typealias S = CrawlSeed

    private let world = CrawlSeed.world(at: .weekBefore)

    private func made(host: CrawlHost, _ places: [CrawlPlace]) -> CrawlDraft {
        var draft = CrawlDraft(startsAt: S.at(23, 20), host: host, timeZoneId: S.timeZoneId)
        for place in places { draft.add(place) }
        return draft
    }

    // MARK: Who may pick which bar

    func testOnlySomeoneWhoSpeaksForABarMayPickIt() {
        XCTAssertTrue(CrawlHostRules.canHost(personId: S.noah.id, venue: S.juniperRoom, in: world))
        XCTAssertTrue(CrawlHostRules.canHost(personId: S.noah.id.uppercased(), venue: S.juniperRoom, in: world), "ids compare without case")
        XCTAssertFalse(CrawlHostRules.canHost(personId: S.sam.id, venue: S.juniperRoom, in: world))
        XCTAssertFalse(CrawlHostRules.canHost(personId: S.noah.id, venue: S.theLantern, in: world), "Noah speaks for one bar, not every bar")
        XCTAssertFalse(CrawlHostRules.canHost(personId: "", venue: S.juniperRoom, in: world))
        XCTAssertFalse(CrawlHostRules.canHost(personId: S.noah.id, venue: S.juniperRoom, in: .empty))

        // A bar Lore doesn't know can't host, whatever a list says.
        let madeUp = CrawlVenue(id: "not-a-venue", name: "The Back Room", latitude: 40.73, longitude: -74)
        var claimed = world
        claimed.managers[madeUp.id] = [S.sam.id]
        XCTAssertFalse(CrawlHostRules.canHost(personId: S.sam.id, venue: madeUp, in: claimed))
    }

    func testTheBarsAPersonMayPick() {
        XCTAssertEqual(CrawlHostRules.bars(for: S.noah.id, in: world), [S.juniperRoom])
        XCTAssertEqual(CrawlHostRules.bars(for: S.sam.id, in: world), [])
        XCTAssertEqual(CrawlHostRules.bars(for: S.noah.id, in: .empty), [])
        var two = world
        two.managers[S.nightHeron.id] = [S.noah.id, S.jo.id]
        XCTAssertEqual(CrawlHostRules.bars(for: S.noah.id, in: two), [S.juniperRoom, S.nightHeron], "in the world's own order")
        XCTAssertEqual(CrawlHostRules.bars(for: S.jo.id, in: two), [S.nightHeron])
    }

    func testThePickerListsYouThenYourBarsAndIsNotShownWithNone() {
        XCTAssertEqual(CrawlHostRules.choices(for: S.noah, bars: [S.juniperRoom]), [.person(S.noah), .bar(S.juniperRoom)])
        XCTAssertEqual(CrawlHostRules.choices(for: S.sam, bars: []), [.person(S.sam)])
        XCTAssertTrue(CrawlHostRules.showsPicker(bars: [S.juniperRoom]))
        XCTAssertFalse(CrawlHostRules.showsPicker(bars: []), "with no bar to pick the host is you")
    }

    func testTheStoreRefusesABarHostFromSomeoneWhoDoesNotSpeakForIt() async throws {
        let now = S.Moment.weekBefore.date
        let store = LocalCrawlStore(world: world, now: { now }, makeId: CrawlSerialIds().maker)
        let route = [S.juniperRoom.place, S.theLantern.place, S.nightHeron.place]
        do {
            _ = try await store.save(made(host: .bar(S.juniperRoom), route), id: nil, by: S.sam)
            XCTFail("Sam doesn't speak for Juniper Room")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .notYours)
        }
        let saved = try await store.save(made(host: .bar(S.juniperRoom), route), id: nil, by: S.noah)
        XCTAssertEqual(saved.host, .bar(S.juniperRoom))
        XCTAssertEqual(saved.access, .link)
        XCTAssertEqual(saved.hostStop?.id, "s1")
    }

    // MARK: A bar host is on the route

    func testABarHostOffTheRouteIsAProblem() {
        var off = made(host: .bar(S.juniperRoom), [S.barPisellino, S.dante, S.smalls])
        XCTAssertFalse(CrawlHostRules.isOnRoute(off.host, stops: off.stops.map(\.place)))
        XCTAssertEqual(off.problems(legs: [], going: 1), [.hostNotOnRoute])
        XCTAssertEqual(CrawlCopy.line(for: .hostNotOnRoute, in: off), "Juniper Room hosts this crawl, so it has to be one of the stops.")

        off.add(S.juniperRoom.place)
        XCTAssertTrue(CrawlHostRules.isOnRoute(off.host, stops: off.stops.map(\.place)))
        XCTAssertEqual(off.problems(legs: [], going: 1), [])

        // The same name somewhere else isn't the bar.
        let elsewhere = CrawlPlace(name: "Juniper Room", latitude: 40.76, longitude: -73.98)
        let other = made(host: .bar(S.juniperRoom), [S.barPisellino, S.dante, elsewhere])
        XCTAssertFalse(CrawlHostRules.isOnRoute(other.host, stops: other.stops.map(\.place)))

        // A person is never off their own route.
        XCTAssertTrue(CrawlHostRules.isOnRoute(.person(S.noah), stops: []))
    }

    // MARK: A bar host forces a link crawl

    func testPickingABarMakesItALinkCrawl() {
        var draft = made(host: .person(S.noah), [S.juniperRoom.place, S.theLantern.place, S.nightHeron.place])
        draft.access = .approval
        XCTAssertEqual(draft.problems(legs: [], going: 1), [], "a person can ask people to ask")

        CrawlHostRules.pick(.bar(S.juniperRoom), for: &draft)
        XCTAssertEqual(draft.host, .bar(S.juniperRoom))
        XCTAssertEqual(draft.access, .link, "a bar never sees who asks, so it can't say yes to anyone")
        XCTAssertEqual(draft.problems(legs: [], going: 1), [])

        // Setting it back by hand is the problem the draft already knows.
        draft.access = .approval
        XCTAssertEqual(draft.problems(legs: [], going: 1), [.barHostNeedsLink])
        XCTAssertEqual(CrawlCopy.line(for: .barHostNeedsLink, in: draft), "A bar's crawl is joined from the link.")

        // Back to a person: how people join is left as it is.
        CrawlHostRules.pick(.person(S.noah), for: &draft)
        XCTAssertEqual(draft.host, .person(S.noah))
        XCTAssertEqual(draft.access, .approval)
        XCTAssertEqual(draft.problems(legs: [], going: 1), [])
    }

    func testTheHostBarIsNeverItsOwnPartner() {
        var draft = made(host: .person(S.noah), [S.juniperRoom.place, S.theLantern.place, S.nightHeron.place])
        draft.setPartner(S.juniperRoom, at: "s1")
        draft.setPartner(S.theLantern, at: "s2")
        CrawlHostRules.pick(.bar(S.juniperRoom), for: &draft)
        XCTAssertNil(draft.stops[0].partner, "the bar that hosts isn't also asked to partner")
        XCTAssertEqual(draft.stops[1].partner?.venue, S.theLantern, "the other partner is left alone")
    }

    // MARK: Partner bars

    func testOnlyABarLoreKnowsCanBeNamedAPartner() {
        let noah = CrawlHost.person(S.noah)
        XCTAssertEqual(CrawlHostRules.partnerVenue(at: S.theLantern.place, host: noah, venues: world.venues), S.theLantern)
        XCTAssertEqual(CrawlHostRules.partnerVenue(at: S.juniperRoom.place, host: noah, venues: world.venues), S.juniperRoom)
        XCTAssertNil(CrawlHostRules.partnerVenue(at: S.barPisellino, host: noah, venues: world.venues),
                     "a real bar with no page of its own: naming it a partner would claim a deal that doesn't exist")
        XCTAssertNil(CrawlHostRules.partnerVenue(at: S.juniperRoom.place, host: .bar(S.juniperRoom), venues: world.venues),
                     "the host bar isn't its own partner")
        XCTAssertEqual(CrawlHostRules.partnerVenue(at: S.theLantern.place, host: .bar(S.juniperRoom), venues: world.venues), S.theLantern)
        XCTAssertNil(CrawlHostRules.partnerVenue(at: S.theLantern.place, host: noah, venues: []))
        // The name alone isn't enough when the stop has a spot somewhere else.
        let elsewhere = CrawlPlace(name: "The Lantern", latitude: 40.76, longitude: -73.98)
        XCTAssertNil(CrawlHostRules.partnerVenue(at: elsewhere, host: noah, venues: world.venues))
    }

    // MARK: The marks

    func testThePartnerMarkOnlyOnceConfirmed() {
        let plan = S.juniper
        XCTAssertEqual(plan.stops.map { CrawlHostRules.mark(for: $0, in: plan) }, [.host, .partner, nil, nil, nil],
                       "The Lantern has confirmed. Half Moon Social has only been asked")
        XCTAssertEqual(plan.stops.map { CrawlCopy.mark(CrawlHostRules.mark(for: $0, in: plan)) }, ["Host", "Partner", nil, nil, nil])

        var confirmed = plan
        confirmed.stops[2].partner?.status = .confirmed
        XCTAssertEqual(CrawlHostRules.mark(for: confirmed.stops[2], in: confirmed), .partner)

        // A person's crawl has no host mark on any stop, and a plain stop has no mark at all.
        XCTAssertEqual(S.westVillage.stops.map { CrawlHostRules.mark(for: $0, in: S.westVillage) }, [nil, nil, nil, nil])

        // The host bar's stop says Host, even if a slot was left on it.
        var both = plan
        both.stops[0].partner = CrawlPartnerSlot(venue: S.juniperRoom, status: .confirmed)
        XCTAssertEqual(CrawlHostRules.mark(for: both.stops[0], in: both), .host)
    }

    func testNoMarkEverNamesADeal() {
        for text in [CrawlCopy.hostMark, CrawlCopy.partnerMark, CrawlCopy.partnerAskedMark, CrawlCopy.partnerBar, CrawlCopy.partnerLine,
                     CrawlCopy.partnerAsked, CrawlCopy.partnerConfirmed, CrawlCopy.hostBarLine] {
            let lowered = text.lowercased()
            for word in ["deal", "price", "ticket", "pay", "free", "$", "%", "offer", "special"] {
                XCTAssertFalse(lowered.contains(word), "\(text): \(word)")
            }
        }
        XCTAssertTrue(CrawlCopy.partnerLine.contains("never who"), "the bar is told a number, never a name (G5)")
    }
}
