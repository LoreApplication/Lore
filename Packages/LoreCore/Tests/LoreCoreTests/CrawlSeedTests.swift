import XCTest
@testable import LoreCore

/// The made-up world is what every later part's tests and screens stand on, so it's pinned here:
/// the table in docs/universe/bar-crawls.md, section 5.5.
final class CrawlSeedTests: XCTestCase {

    private typealias S = CrawlSeed

    private let ny = CrawlSeed.calendar
    private let world = CrawlSeed.world(at: .weekBefore)

    private func when(_ date: Date) -> String { "\(PlanTime.day(date, ny)), \(PlanTime.label(date, ny))" }
    private func times(_ plan: CrawlPlan) -> [String] { plan.stops.map { PlanTime.label($0.arrivesAt, ny) } }

    // MARK: The same world for the same clock

    func testTheSameWorldForTheSameClock() {
        for moment in S.Moment.allCases {
            XCTAssertEqual(S.world(now: moment.date), S.world(now: moment.date), "\(moment)")
            XCTAssertEqual(S.world(at: moment), S.world(now: moment.date))
        }
        XCTAssertNotEqual(S.world(at: .weekBefore), S.world(at: .atStopTwo), "the clock moves the night on")
        XCTAssertNotEqual(S.world(at: .atStopTwo), S.world(at: .morningAfter))
        // Only the first crawl's night depends on the clock: the plans and who's coming don't.
        for moment in S.Moment.allCases {
            XCTAssertEqual(S.world(at: moment).plans, world.plans)
            XCTAssertEqual(S.world(at: moment).rosters, world.rosters)
        }
    }

    func testTheThreeClocks() {
        XCTAssertEqual(when(S.Moment.weekBefore.date), "Sat, Jan 9, 3 PM")
        XCTAssertEqual(when(S.Moment.atStopTwo.date), "Sat, Jan 16, 9:40 PM")
        XCTAssertEqual(when(S.Moment.morningAfter.date), "Sun, Jan 17, 10:30 AM")
        XCTAssertEqual(ny.component(.year, from: S.Moment.atStopTwo.date), 2027)
    }

    // MARK: The table

    func testTheWestVillageWinterCrawl() {
        let plan = S.westVillage
        XCTAssertEqual(plan.name, "West Village Winter Crawl")
        XCTAssertEqual(when(plan.startsAt), "Sat, Jan 16, 8 PM")
        XCTAssertEqual(plan.host, .person(S.noah))
        XCTAssertEqual(plan.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(times(plan), ["8 PM", "9:15 PM", "10:30 PM", "11:45 PM"])
        XCTAssertEqual(plan.access, .link)
        XCTAssertNil(plan.spotCap, "no cap")
        XCTAssertEqual(plan.legs.map(\.walkMinutes), [6, 6, 8])
        XCTAssertTrue(plan.stops.allSatisfy { $0.partner == nil })
        XCTAssertEqual(world.roster(of: plan.id).going.map(\.person.firstName), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertEqual(plan.link?.appURL.absoluteString, "lore://crawl?t=0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a", "the plan's hand test link")
    }

    func testJuniperRoomsThursdayCrawl() {
        let plan = S.juniper
        XCTAssertEqual(plan.name, "Juniper Room's Thursday Crawl")
        XCTAssertEqual(when(plan.startsAt), "Thu, Jan 21, 7 PM")
        XCTAssertEqual(plan.host, .bar(S.juniperRoom))
        XCTAssertEqual(plan.organizerId, S.noah.id)
        XCTAssertTrue(world.speaks(S.noah.id, for: S.juniperRoom.id), "Noah speaks for Juniper Room")
        XCTAssertEqual(plan.stops.map(\.place.name), ["Juniper Room", "The Lantern", "Half Moon Social", "Velvet Anchor", "Night Heron"])
        XCTAssertEqual(times(plan), ["7 PM", "8:10 PM", "9:20 PM", "10:30 PM", "11:40 PM"])
        XCTAssertEqual(plan.stops.map { $0.partner?.status }, [nil, .confirmed, .asked, nil, nil])
        XCTAssertEqual(plan.stops[1].partner?.venue, S.theLantern)
        XCTAssertNotNil(plan.stops[1].partner?.confirmedAt)
        XCTAssertNil(plan.stops[2].partner?.confirmedAt)
        XCTAssertEqual(plan.access, .link, "a bar's crawl is always a link crawl")
        XCTAssertEqual(plan.spotCap, 12)
        let roster = world.roster(of: plan.id)
        XCTAssertEqual(roster.going.count, 12, "room for 12: 12 going")
        XCTAssertEqual(roster.waitlist.map(\.person.firstName), ["Morgan", "Ben"], "2 waiting")
        XCTAssertEqual(roster.asked, [])
        XCTAssertEqual(plan.hostStop?.id, "s1")
    }

    func testJosBirthdayCrawl() {
        let plan = S.birthday
        XCTAssertEqual(plan.name, "Jo's Birthday Crawl")
        XCTAssertEqual(when(plan.startsAt), "Fri, Jan 29, 8:30 PM")
        XCTAssertEqual(plan.host, .person(S.jo))
        XCTAssertEqual(plan.stops.count, 3)
        XCTAssertEqual(plan.access, .approval, "ask to join")
        XCTAssertEqual(plan.spotCap, 8)
        let roster = world.roster(of: plan.id)
        XCTAssertEqual(roster.going.map(\.person.firstName), ["Jo", "Noah", "Ava", "Leo", "Maya"], "5 going, the host first")
        XCTAssertEqual(roster.asked.map(\.person.firstName), ["Theo", "Dev"], "2 asked")
        XCTAssertEqual(roster.waitlist, [])
    }

    func testTheLimits() {
        let plan = S.eightStop
        XCTAssertEqual(plan.stops.count, CrawlRules.maxStops)
        XCTAssertEqual(plan.host, .person(S.noah))
        XCTAssertEqual(when(plan.startsAt), "Sat, Feb 6, 6 PM")
        XCTAssertEqual(plan.stops.map(\.arrivesAt), CrawlSchedule.times(start: plan.startsAt, legs: plan.legs),
                       "each time a usual stay and the walk after the one before")
        XCTAssertEqual(S.twoStopDraft.stops.count, 2)
        XCTAssertEqual(S.twoStopDraft.problems(legs: [], going: 1), [.tooFewStops])
        XCTAssertEqual(world.plans, [S.westVillage, S.juniper, S.birthday, S.eightStop])
    }

    // MARK: Every crawl can be sent

    func testEverySeedCrawlHasNoProblems() {
        XCTAssertEqual(world.plans.count, 4)
        for plan in world.plans {
            let going = world.roster(of: plan.id).going.count
            XCTAssertEqual(CrawlDraft(changing: plan).problems(legs: plan.legs, going: going), [], plan.name)
            XCTAssertEqual(plan.legs.count, plan.stops.count - 1, plan.name)
            XCTAssertEqual(plan.legs, try GridWalkEstimator.legs(between: plan.stops), "\(plan.name): the grid rule's walks")
            XCTAssertEqual(plan.startsAt, plan.stops.first?.arrivesAt, plan.name)
            XCTAssertEqual(Set(plan.stops.map(\.id)).count, plan.stops.count, plan.name)
            XCTAssertEqual(plan.timeZoneId, "America/New_York")
            XCTAssertTrue(plan.asks21, "on unless turned off")
            XCTAssertNil(plan.cancelledAt)
            XCTAssertLessThan(plan.createdAt, plan.startsAt)
            XCTAssertGreaterThanOrEqual(going, 1)
            XCTAssertTrue(world.roster(of: plan.id).isGoing(plan.organizerId), "\(plan.name): the host has a place")
            if let cap = plan.spotCap { XCTAssertLessThanOrEqual(going, cap, plan.name) }
        }
    }

    func testTheWalksAreShort() {
        for plan in world.plans {
            for leg in plan.legs {
                XCTAssertTrue((1...9).contains(leg.walkMinutes), "\(plan.name): \(leg.fromStopId) to \(leg.toStopId) is \(leg.walkMinutes) min")
                XCTAssertEqual(leg.source, .estimate)
            }
        }
        // The three crawls with a story: every walk is 4 to 9 minutes.
        for plan in [S.westVillage, S.juniper, S.birthday] {
            XCTAssertTrue(plan.legs.allSatisfy { (4...9).contains($0.walkMinutes) }, "\(plan.name): \(plan.legs.map(\.walkMinutes))")
        }
    }

    // MARK: Ids

    func testEveryPersonAndVenueHasAnIdInTheDemoRange() {
        XCTAssertEqual(world.people, S.people)
        XCTAssertEqual(world.people.count, 14)
        XCTAssertEqual(world.venues, S.venues)
        let ids = world.people.map(\.id) + world.venues.map(\.id) + world.plans.map(\.id)
            + world.photos.values.flatMap { $0.map(\.id) }
        XCTAssertEqual(Set(ids).count, ids.count, "no two the same")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("0de00000-0000-4000-8000-"), id)
            XCTAssertEqual(id.count, 36, id)
            XCTAssertNotNil(UUID(uuidString: id), id)
        }
        for person in world.people {
            XCTAssertEqual(person.userId, person.id, "everyone in the seed has an account")
            XCTAssertFalse(person.name.isEmpty)
            XCTAssertNotNil(person.username)
        }
        XCTAssertEqual(S.me, S.noah)
    }

    func testEveryLinkCodeIsOneACrawlCanHave() {
        let codes = world.plans.map(\.token) + world.plans.flatMap { $0.stops.compactMap { $0.partner?.token } }
        XCTAssertEqual(codes.count, 6)
        XCTAssertEqual(Set(codes).count, codes.count)
        for code in codes { XCTAssertNotNil(CrawlLink(token: code), code) }
        for plan in world.plans { XCTAssertEqual(world.plan(token: plan.token), plan) }
    }

    func testEveryoneOnACrawlIsSomeoneInTheWorld() {
        let people = Set(world.people.map(\.id))
        for (crawlId, roster) in world.rosters {
            XCTAssertNotNil(world.plan(id: crawlId), crawlId)
            XCTAssertEqual(Set(roster.rsvps.map(\.person.id)).count, roster.rsvps.count, "nobody twice")
            XCTAssertEqual(roster.rsvps.map(\.order), Array(1...roster.rsvps.count), "in the order they asked")
            for rsvp in roster.rsvps {
                XCTAssertTrue(people.contains(rsvp.person.id), rsvp.person.name)
                XCTAssertEqual(world.person(id: rsvp.person.id), rsvp.person)
                XCTAssertNotNil(rsvp.confirmed21At, "every seed crawl asks, and everyone said so")
            }
        }
        for (person, followed) in world.follows {
            XCTAssertTrue(people.contains(person))
            XCTAssertTrue(followed.isSubset(of: people))
            XCTAssertFalse(followed.contains(person), "nobody follows themselves")
        }
        for (venue, speakers) in world.managers {
            XCTAssertNotNil(world.venue(id: venue))
            XCTAssertTrue(Set(speakers).isSubset(of: people))
        }
    }

    func testHostAndPartnerBarsAreInvented() {
        // A "Hosted by" or "Partner" mark on a real bar would claim a deal that doesn't exist.
        let invented = Set(S.venues.map(\.name))
        XCTAssertEqual(invented, ["Juniper Room", "The Lantern", "Half Moon Social", "Velvet Anchor", "Night Heron"])
        let real = ["Bar Pisellino", "Dante", "Employees Only", "Smalls", "Via Carota", "Joe's Pub", "Veselka", "Death & Co",
                    "Amor y Amargo", "Please Don't Tell", "Lucien", "Double Chicken Please", "Attaboy"]
        XCTAssertTrue(invented.isDisjoint(with: real))
        for plan in world.plans {
            if let host = plan.host.venue { XCTAssertTrue(invented.contains(host.name), plan.name) }
            for stop in plan.stops {
                if let partner = stop.partner {
                    XCTAssertTrue(invented.contains(partner.venue.name), "\(plan.name): \(partner.venue.name)")
                    XCTAssertTrue(partner.venue.isAt(stop.place), "\(plan.name): the partner is the bar at that stop")
                }
            }
        }
    }

    // MARK: The first crawl's night, by the clock

    func testAWeekBeforeThereIsNoNightYet() {
        let live = world.live[S.westVillageId]
        XCTAssertEqual(live, CrawlLiveState(phase: .notStarted, since: S.westVillage.createdAt))
        XCTAssertEqual(world.photos[S.westVillageId], [])
        XCTAssertEqual(world.takes[S.westVillageId], [])
        XCTAssertEqual(Array(world.live.keys), [S.westVillageId], "only the first crawl has a night")
    }

    func testTonightItIsAtStopTwoOfFour() throws {
        let live = try XCTUnwrap(S.world(at: .atStopTwo).live[S.westVillageId])
        XCTAssertEqual(live.phase, .at(stopIndex: 1))
        XCTAssertEqual(S.westVillage.stops[1].place.name, "Dante")
        XCTAssertEqual(live.since, S.at(16, 21, 13))
        XCTAssertEqual(live.checkIns.filter { $0.stopId == "s1" }.map(\.personId), [S.noah, S.sam, S.ava, S.jo, S.leo].map(\.id))
        XCTAssertEqual(live.checkIns.filter { $0.stopId == "s2" }.map(\.personId), [S.noah, S.ava, S.jo, S.leo].map(\.id))
        XCTAssertEqual(live.moves, [CrawlMove(toStopId: "s2", sentBy: S.noah.id, at: S.at(16, 21, 5))], "one Time to move")
        XCTAssertEqual(live.late, [CrawlLateNote(personId: S.sam.id, meetsAtStopId: "s3", at: S.at(16, 21, 30))],
                       "Sam will meet you at Employees Only")
        XCTAssertEqual(S.world(at: .atStopTwo).photos[S.westVillageId]?.count, 3, "the ones taken so far")
        XCTAssertEqual(S.world(at: .atStopTwo).takes[S.westVillageId], [])
        // Walking, in between: after the move, before anyone says they're there.
        XCTAssertEqual(S.world(now: S.at(16, 21, 8)).live[S.westVillageId]?.phase, .walking(toStopIndex: 1))
        XCTAssertEqual(S.world(now: S.at(16, 20, 0)).live[S.westVillageId]?.phase, .at(stopIndex: 0))
        XCTAssertEqual(S.world(now: S.at(16, 19, 59)).live[S.westVillageId]?.phase, .notStarted)
    }

    func testTheMorningAfterItIsOverWithItsPhotosAndTakes() throws {
        let after = S.world(at: .morningAfter)
        let live = try XCTUnwrap(after.live[S.westVillageId])
        XCTAssertEqual(live.phase, .over)
        XCTAssertEqual(live.since, S.at(17, 1, 10))
        XCTAssertEqual(live.late, [], "checking in cleared it, without comment")
        XCTAssertEqual(live.moves.count, 1)
        XCTAssertEqual(live.checkIns.count, 16)
        XCTAssertEqual(live.checkIns.map(\.at), live.checkIns.map(\.at).sorted(), "in the order they were tapped")
        XCTAssertTrue(S.westVillage.isOver(now: S.Moment.morningAfter.date))

        let photos = try XCTUnwrap(after.photos[S.westVillageId])
        XCTAssertEqual(photos.count, 6)
        XCTAssertEqual(Set(photos.map(\.ref)).count, 6)
        XCTAssertTrue(photos.allSatisfy { $0.ref.hasPrefix("crawl-seed-") }, "asset names, no files")
        XCTAssertEqual(photos.filter { $0.stopId == nil }.count, 1, "one on the way")

        let takes = try XCTUnwrap(after.takes[S.westVillageId])
        XCTAssertEqual(takes.map(\.personId), [S.noah, S.sam, S.ava, S.jo].map(\.id))
        XCTAssertEqual(takes.map(\.gut), [.loved, .loved, .fine, .meh])
        XCTAssertEqual(takes.map(\.favoriteStopId), ["s2", "s4", "s2", nil])
    }

    func testTheNightOnlyHasPeopleWhoWereGoingAtStopsThatExist() throws {
        let after = S.world(at: .morningAfter)
        let roster = after.roster(of: S.westVillageId)
        let stops = Set(S.westVillage.stops.map(\.id))
        let live = try XCTUnwrap(after.live[S.westVillageId])
        for checkIn in live.checkIns {
            XCTAssertTrue(roster.isGoing(checkIn.personId))
            XCTAssertTrue(stops.contains(checkIn.stopId))
            XCTAssertGreaterThanOrEqual(checkIn.at, S.westVillage.startsAt)
        }
        // Once per stop each.
        XCTAssertEqual(Set(live.checkIns.map { "\($0.personId) \($0.stopId)" }).count, live.checkIns.count)
        // Maya was going and never tapped: the morning after, her log opens on the plan's own times (Part 5).
        XCTAssertTrue(roster.isGoing(S.maya.id))
        XCTAssertFalse(live.checkIns.contains { $0.personId == S.maya.id })
        // Leo went home after Dante.
        XCTAssertEqual(live.checkIns.filter { $0.personId == S.leo.id }.map(\.stopId), ["s1", "s2"])
        for photo in try XCTUnwrap(after.photos[S.westVillageId]) {
            XCTAssertTrue(roster.isGoing(photo.personId))
            if let stop = photo.stopId { XCTAssertTrue(stops.contains(stop)) }
        }
        for take in try XCTUnwrap(after.takes[S.westVillageId]) {
            XCTAssertTrue(roster.isGoing(take.personId))
            if let stop = take.favoriteStopId { XCTAssertTrue(stops.contains(stop)) }
        }
        XCTAssertTrue(live.moves.allSatisfy { $0.sentBy == S.westVillage.organizerId }, "only the host says it's time to move")
    }

    func testThePlacesAreNeverSomeonesPlace() {
        for plan in world.plans {
            for stop in plan.stops {
                XCTAssertFalse(stop.place.inviteStop.isPrivate)
                XCTAssertNotNil(stop.place.coordinate, "\(plan.name): \(stop.place.name)")
                XCTAssertNotNil(stop.place.area)
            }
        }
    }
}
