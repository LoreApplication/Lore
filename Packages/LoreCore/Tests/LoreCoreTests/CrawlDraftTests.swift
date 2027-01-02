import XCTest
@testable import LoreCore

final class CrawlDraftTests: XCTestCase {

    private let ny = CrawlSeed.calendar
    private let start = CrawlSeed.at(16, 20)
    private let host = CrawlHost.person(CrawlSeed.noah)

    private func minutes(_ n: Int) -> TimeInterval { Double(n) * 60 }

    private func draft(_ places: [CrawlPlace] = []) -> CrawlDraft {
        var d = CrawlDraft(startsAt: start, host: host, timeZoneId: CrawlSeed.timeZoneId)
        for place in places { d.add(place) }
        return d
    }

    private var four: CrawlDraft { draft([CrawlSeed.barPisellino, CrawlSeed.dante, CrawlSeed.employeesOnly, CrawlSeed.smalls]) }

    private func legs(_ d: CrawlDraft) throws -> [CrawlLeg] { try GridWalkEstimator.legs(between: d.crawlStops) }

    private func clock(_ hour: Int, _ minute: Int = 0) -> Date { CrawlSeed.at(3, hour, minute) }   // any day: only the time counts

    // MARK: Adding and the limits

    func testEachBarGoesAfterTheLastAUsualStayLater() {
        let d = four
        XCTAssertEqual(d.stops.map(\.id), ["s1", "s2", "s3", "s4"])
        XCTAssertEqual(d.stops.map(\.arrivesAt), [0, 45, 90, 135].map { start.addingTimeInterval(minutes($0)) })
        XCTAssertEqual(d.stops.map(\.timeIsSet), [false, false, false, false])
        XCTAssertEqual(d.startsAt, start)
        XCTAssertEqual(d.crawlStops.map(\.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
    }

    func testThreeToEightAndANinthIsRefused() throws {
        var d = draft()
        let places = [CrawlSeed.barPisellino, CrawlSeed.dante, CrawlSeed.employeesOnly, CrawlSeed.smalls, CrawlSeed.viaCarota,
                      CrawlSeed.juniperRoom.place, CrawlSeed.theLantern.place, CrawlSeed.nightHeron.place]
        for (i, place) in places.enumerated() {
            XCTAssertEqual(d.problems(legs: [], going: 1).contains(.tooFewStops), i < 3, "\(i) stops")
            XCTAssertFalse(d.isFull)
            XCTAssertNotNil(d.add(place))
        }
        XCTAssertEqual(d.stops.count, 8)
        XCTAssertTrue(d.isFull)
        XCTAssertFalse(d.problems(legs: [], going: 1).contains(.tooManyStops), "eight is allowed")
        XCTAssertNil(d.add(CrawlSeed.velvetAnchor.place), "a ninth is refused")
        XCTAssertEqual(d.stops.count, 8)
        var blank = draft()
        XCTAssertNil(blank.add(CrawlPlace(name: "  ")), "a place needs a name")
        XCTAssertEqual(blank.stops.count, 0)
    }

    func testAPrivatePlaceCantBeAdded() {
        // The stop search hands back an `InviteStop`; someone's place never becomes a crawl's place.
        XCTAssertNil(CrawlPlace(InviteStop(name: "Sam's place", isPrivate: true)))
        var d = draft()
        if let place = CrawlPlace(InviteStop(name: "Sam's place", isPrivate: true)) { d.add(place) }
        XCTAssertTrue(d.stops.isEmpty)
    }

    // MARK: Times

    func testRetimeFillsEveryTimeNotSetByHandFromTheLegs() throws {
        var d = four
        d.setArrival("s3", to: clock(22, 30), calendar: ny)
        let walks = try legs(d)
        XCTAssertEqual(walks.map(\.walkMinutes), [6, 6, 8], "the seed's rough spots")
        d.retime(legs: walks)
        XCTAssertEqual(d.stops.map(\.arrivesAt), [
            start,
            start.addingTimeInterval(minutes(45 + 6)),       // a usual stay, then the walk
            CrawlSeed.at(16, 22, 30),                        // set by hand: left alone
            CrawlSeed.at(16, 22, 30).addingTimeInterval(minutes(45 + 8)),   // follows the one before it
        ])
        XCTAssertEqual(d.stops.map(\.timeIsSet), [false, false, true, false])
        XCTAssertEqual(d.legs, walks)
        XCTAssertTrue(d.hasAllLegs)
        XCTAssertEqual(d.problems(legs: walks, going: 1), [])
    }

    func testRetimeAgreesWithTheSchedule() throws {
        var d = four
        let walks = try legs(d)
        d.retime(legs: walks)
        XCTAssertEqual(d.stops.map(\.arrivesAt), CrawlSchedule.times(start: start, legs: walks))
    }

    func testMovingAStopKeepsHandSetTimesWithTheirStops() throws {
        var d = four
        d.setArrival("s2", to: clock(21, 15), calendar: ny)
        d.setArrival("s4", to: clock(23, 45), calendar: ny)
        // Smalls goes before Employees Only.
        d.move("s4", to: 2)
        XCTAssertEqual(d.stops.map(\.id), ["s1", "s2", "s4", "s3"])
        XCTAssertEqual(d.stops[1].arrivesAt, CrawlSeed.at(16, 21, 15), "Dante's time stays with Dante")
        XCTAssertEqual(d.stops[2].arrivesAt, CrawlSeed.at(16, 23, 45), "Smalls's time stays with Smalls")
        XCTAssertEqual(d.stops[3].arrivesAt, CrawlSeed.at(16, 23, 45).addingTimeInterval(minutes(45)),
                       "the one with no time of its own follows on")
        XCTAssertEqual(d.stops.map(\.timeIsSet), [false, true, true, false])
        // Past either end is the end.
        d.move("s3", to: -4)
        XCTAssertEqual(d.stops.map(\.id), ["s3", "s1", "s2", "s4"])
        d.move("s3", to: 99)
        XCTAssertEqual(d.stops.map(\.id), ["s1", "s2", "s4", "s3"])
        d.move("nobody", to: 0)
        XCTAssertEqual(d.stops.map(\.id), ["s1", "s2", "s4", "s3"])
    }

    func testTheFirstStopIsAlwaysTheStart() {
        var d = four
        d.setArrival("s3", to: clock(22, 30), calendar: ny)
        d.move("s3", to: 0)
        XCTAssertEqual(d.stops.map(\.id), ["s3", "s1", "s2", "s4"])
        XCTAssertEqual(d.startsAt, start, "dragging a bar to the front doesn't move the night")
        XCTAssertEqual(d.stops.map(\.arrivesAt), [0, 45, 90, 135].map { start.addingTimeInterval(minutes($0)) })
        XCTAssertEqual(d.stops.map(\.timeIsSet), [false, false, false, false])
    }

    func testMovingAStopForgetsTheWalksThatNoLongerApply() throws {
        var d = four
        d.retime(legs: try legs(d))
        XCTAssertTrue(d.hasAllLegs)
        d.move("s4", to: 1)   // s1, s4, s2, s3: only s2 -> s3 is still a pair
        XCTAssertEqual(d.legs.map(\.fromStopId), ["s2"])
        XCTAssertFalse(d.hasAllLegs)
        XCTAssertNotNil(d.leg(from: "s2", to: "s3"))
        XCTAssertNil(d.leg(from: "s1", to: "s2"))
        d.retime(legs: try legs(d))
        XCTAssertTrue(d.hasAllLegs)
    }

    func testTheWholeNightMovesWithItsStart() {
        var d = four
        d.setArrival("s2", to: clock(21, 15), calendar: ny)
        let before = d.stops.map(\.arrivesAt)
        d.start(at: CrawlSeed.at(23, 19, 30))   // a week on, half an hour earlier
        XCTAssertEqual(d.startsAt, CrawlSeed.at(23, 19, 30))
        let by = CrawlSeed.at(23, 19, 30).timeIntervalSince(start)
        XCTAssertEqual(d.stops.map(\.arrivesAt), before.map { $0.addingTimeInterval(by) })
        XCTAssertEqual(d.stops[1].arrivesAt, CrawlSeed.at(23, 20, 45))
        XCTAssertTrue(d.stops[1].timeIsSet)
    }

    func testSettingTheFirstStopsTimeMovesTheStart() {
        var d = four
        d.setArrival("s1", to: clock(19), calendar: ny)
        XCTAssertEqual(d.startsAt, CrawlSeed.at(16, 19))
        XCTAssertEqual(d.stops.map(\.arrivesAt), [0, 45, 90, 135].map { CrawlSeed.at(16, 19).addingTimeInterval(minutes($0)) })
        XCTAssertFalse(d.stops[0].timeIsSet)
    }

    func testAStopsTimeFallsOnTheNightItBelongsTo() {
        var d = four
        d.setArrival("s4", to: clock(0, 30), calendar: ny)
        XCTAssertEqual(d.stops[3].arrivesAt, CrawlSeed.at(17, 0, 30), "past midnight is still the same night")
        d.setArrival("s3", to: clock(19), calendar: ny)
        XCTAssertEqual(d.stops[2].arrivesAt, CrawlSeed.at(16, 19), "an hour before the start is before it, not 23 hours after")
        XCTAssertTrue(d.problems(legs: [], going: 1).contains(.outOfOrder(stopId: "s3")))
        d.setArrival("nobody", to: clock(19), calendar: ny)
    }

    func testRemovingAStop() throws {
        var d = four
        d.setArrival("s3", to: clock(22, 30), calendar: ny)
        d.retime(legs: try legs(d))
        d.remove("s2")
        XCTAssertEqual(d.stops.map(\.id), ["s1", "s3", "s4"])
        XCTAssertEqual(d.stops[1].arrivesAt, CrawlSeed.at(16, 22, 30))
        XCTAssertEqual(d.legs.map(\.fromStopId), ["s3"], "the walk either side of it went with it")
        // Without the first stop, the rest keep the night's start.
        d.remove("s1")
        XCTAssertEqual(d.startsAt, start)
        XCTAssertEqual(d.stops.map(\.id), ["s3", "s4"])
        XCTAssertEqual(d.stops[0].arrivesAt, start)
        XCTAssertEqual(d.stops[1].arrivesAt.timeIntervalSince(d.stops[0].arrivesAt), minutes(45 + 8))
        // A new one never reuses an id.
        XCTAssertEqual(d.add(CrawlSeed.dante), "s5")
        d.remove("nobody")
        XCTAssertEqual(d.stops.count, 3)
    }

    // MARK: Partners

    func testNamingAPartnerBar() {
        var d = four
        d.setPartner(CrawlSeed.theLantern, at: "s2")
        XCTAssertEqual(d.stops[1].partner, CrawlPartnerSlot(venue: CrawlSeed.theLantern, token: "", status: .asked))
        // The same bar again keeps its answer.
        var confirmed = CrawlPartnerSlot(venue: CrawlSeed.theLantern, token: CrawlSeed.lanternSlotToken, status: .confirmed,
                                         confirmedAt: start)
        var plan = CrawlSeed.juniper
        plan.stops[1].partner = confirmed
        var changing = CrawlDraft(changing: plan)
        changing.setPartner(CrawlSeed.theLantern, at: "s2")
        XCTAssertEqual(changing.stops[1].partner, confirmed)
        // Another bar starts as asked, with no code yet.
        changing.setPartner(CrawlSeed.nightHeron, at: "s2")
        confirmed = CrawlPartnerSlot(venue: CrawlSeed.nightHeron)
        XCTAssertEqual(changing.stops[1].partner, confirmed)
        changing.setPartner(nil, at: "s2")
        XCTAssertNil(changing.stops[1].partner)
    }

    // MARK: Each problem

    func testTooFewAndTooMany() {
        XCTAssertEqual(CrawlSeed.twoStopDraft.problems(legs: [], going: 1), [.tooFewStops])
        XCTAssertEqual(draft().problems(legs: [], going: 1), [.tooFewStops])
        // Nine can't be added by hand, but a crawl that somehow has nine says so.
        var nine = CrawlSeed.eightStop
        nine.stops.append(CrawlStop(id: "s9", place: CrawlSeed.viaCarota, arrivesAt: nine.stops[7].arrivesAt.addingTimeInterval(3600)))
        XCTAssertEqual(CrawlDraft(changing: nine).problems(legs: [], going: 1), [.tooManyStops])
    }

    func testATimeBeforeTheOneBeforeIt() throws {
        var d = four
        d.setArrival("s2", to: clock(22), calendar: ny)
        d.setArrival("s3", to: clock(21), calendar: ny)
        XCTAssertEqual(d.problems(legs: try legs(d), going: 1), [.outOfOrder(stopId: "s3")])
    }

    func testNotEnoughTimeToWalkThere() throws {
        var d = four
        // Employees Only to Smalls is an 8 minute walk.
        d.setArrival("s3", to: clock(22), calendar: ny)
        d.setArrival("s4", to: clock(22, 7), calendar: ny)
        XCTAssertEqual(d.problems(legs: try legs(d), going: 1), [.notEnoughTimeToWalk(stopId: "s4", walkMinutes: 8)])
        d.setArrival("s4", to: clock(22, 8), calendar: ny)
        XCTAssertEqual(d.problems(legs: try legs(d), going: 1), [], "exactly the walk is enough")
        // With no walk known for that pair, there's nothing to measure against.
        d.setArrival("s4", to: clock(22, 1), calendar: ny)
        XCTAssertEqual(d.problems(legs: [], going: 1), [])
    }

    func testNoSpotOnTheMap() {
        var d = draft([CrawlSeed.barPisellino, CrawlPlace(name: "That place Sam likes"), CrawlSeed.dante])
        XCTAssertEqual(d.problems(legs: [], going: 1), [.noSpot(stopId: "s2")])
        d.remove("s2")
        d.add(CrawlSeed.smalls)
        XCTAssertEqual(d.problems(legs: [], going: 1), [])
    }

    func testACapBelowWhoIsGoing() {
        var d = four
        d.spotCap = 6
        XCTAssertEqual(d.problems(legs: [], going: 6), [], "full is fine")
        XCTAssertEqual(d.problems(legs: [], going: 7), [.capBelowGoing(cap: 6, going: 7)])
        d.spotCap = 1
        XCTAssertEqual(d.problems(legs: [], going: 1), [.capOutOfRange(cap: 1)])
        d.spotCap = 61
        XCTAssertEqual(d.problems(legs: [], going: 1), [.capOutOfRange(cap: 61)])
        d.spotCap = 2
        XCTAssertEqual(d.problems(legs: [], going: 1), [])
        d.spotCap = 60
        XCTAssertEqual(d.problems(legs: [], going: 1), [])
        d.spotCap = nil
        XCTAssertEqual(d.problems(legs: [], going: 500), [], "no cap, no limit")
    }

    func testAHostBarThatIsNotOnTheRoute() {
        var d = four
        d.host = .bar(CrawlSeed.juniperRoom)
        XCTAssertEqual(d.problems(legs: [], going: 1), [.hostNotOnRoute])
        d.add(CrawlSeed.juniperRoom.place)
        XCTAssertEqual(d.problems(legs: [], going: 1), [])
        d.remove("s5")
        XCTAssertEqual(d.problems(legs: [], going: 1), [.hostNotOnRoute])
    }

    func testABarsCrawlIsAlwaysALinkCrawl() {
        var d = CrawlDraft(changing: CrawlSeed.juniper)
        XCTAssertEqual(d.problems(legs: d.legs, going: 12), [])
        d.access = .approval
        XCTAssertEqual(d.problems(legs: d.legs, going: 12), [.barHostNeedsLink])
        // A person's crawl can be ask-to-join.
        XCTAssertEqual(CrawlDraft(changing: CrawlSeed.birthday).problems(legs: CrawlSeed.birthday.legs, going: 5), [])
    }

    func testProblemsReadDownThePage() {
        var d = draft([CrawlSeed.barPisellino, CrawlPlace(name: "Somewhere")])
        d.spotCap = 3
        d.host = .bar(CrawlSeed.juniperRoom)
        d.access = .approval
        XCTAssertEqual(d.problems(legs: [], going: 4),
                       [.tooFewStops, .noSpot(stopId: "s2"), .capBelowGoing(cap: 3, going: 4), .hostNotOnRoute, .barHostNeedsLink])
    }

    // MARK: Changing a saved one

    func testChangingASavedCrawlStartsFromAllOfIt() {
        for plan in CrawlSeed.world(at: .weekBefore).plans {
            let d = CrawlDraft(changing: plan)
            XCTAssertEqual(d.name, plan.name)
            XCTAssertEqual(d.look, plan.look)
            XCTAssertEqual(d.host, plan.host)
            XCTAssertEqual(d.access, plan.access)
            XCTAssertEqual(d.spotCap, plan.spotCap)
            XCTAssertEqual(d.asks21, plan.asks21)
            XCTAssertEqual(d.timeZoneId, plan.timeZoneId)
            XCTAssertEqual(d.startsAt, plan.startsAt)
            XCTAssertEqual(d.crawlStops, plan.stops, plan.name)
            XCTAssertEqual(d.legs, plan.legs)
            XCTAssertEqual(d.stops.map(\.timeIsSet), plan.stops.indices.map { $0 > 0 }, "every agreed time stays put")
        }
    }

    func testChangingASavedCrawlAndSavingGivesTheSamePlan() async throws {
        let now = CrawlSeed.Moment.weekBefore.date
        let world = CrawlSeed.world(now: now)
        let store = LocalCrawlStore(world: world, now: { now }, makeId: CrawlSerialIds().maker)
        for plan in world.plans {
            let organizer = try XCTUnwrap(world.person(id: plan.organizerId))
            let saved = try await store.save(CrawlDraft(changing: plan), id: plan.id, by: organizer)
            XCTAssertEqual(saved, plan, plan.name)
        }
        let after = await store.world
        XCTAssertEqual(after, world, "nothing moved")
    }

    func testAChangedDraftKeepsItsStopsIdsApart() {
        var d = CrawlDraft(changing: CrawlSeed.westVillage)
        XCTAssertEqual(d.add(CrawlSeed.viaCarota), "s5")
        d.remove("s2")
        XCTAssertEqual(d.add(CrawlSeed.dante), "s6")
        XCTAssertEqual(Set(d.stops.map(\.id)).count, d.stops.count)
    }

    // MARK: Its name

    func testItIsSaturdaysCrawlUntilItIsNamed() {
        var d = four
        XCTAssertEqual(d.title(calendar: ny), "Saturday's crawl")
        d.name = "  "
        XCTAssertEqual(d.title(calendar: ny), "Saturday's crawl")
        d.name = " West Village Winter Crawl\n"
        XCTAssertEqual(d.title(calendar: ny), "West Village Winter Crawl")
        d.name = String(repeating: "a", count: 90)
        XCTAssertEqual(d.title(calendar: ny).count, 80, "as long as a plan's title may be")
        // One that starts after midnight still belongs to the night before.
        var late = CrawlDraft(startsAt: CrawlSeed.at(17, 0, 30), host: host)
        late.name = ""
        XCTAssertEqual(late.title(calendar: ny), "Saturday's crawl")
    }

    func testANewCrawlOpensOnTheUsualStart() {
        XCTAssertEqual(CrawlDraft.usualStart(now: CrawlSeed.at(16, 15), calendar: ny), CrawlSeed.at(16, 21), "Saturday: 9 PM")
        XCTAssertEqual(CrawlDraft.usualStart(now: CrawlSeed.at(16, 22), calendar: ny), CrawlSeed.at(17, 20), "then tomorrow's")
        XCTAssertEqual(CrawlDraft.daysAhead, PlanDraft.daysAhead)
    }

    func testTwoDraftsWithTheSameNightAreEqual() {
        var a = four, b = four
        XCTAssertEqual(a, b)
        // How many were ever added doesn't count, only what's there.
        a.add(CrawlSeed.viaCarota)
        a.remove("s5")
        XCTAssertEqual(a, b)
        b.asks21 = false
        XCTAssertNotEqual(a, b)
    }
}
