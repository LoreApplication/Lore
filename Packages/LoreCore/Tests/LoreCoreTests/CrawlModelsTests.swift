import XCTest
@testable import LoreCore

final class CrawlModelsTests: XCTestCase {

    private let plan = CrawlSeed.westVillage
    private let ny = CrawlSeed.calendar

    // MARK: The constants

    func testTheRulesAreThePlansNumbers() {
        XCTAssertEqual(CrawlRules.minStops, 3)
        XCTAssertEqual(CrawlRules.maxStops, 8)
        XCTAssertEqual(CrawlRules.usualStay, 45)
        XCTAssertEqual(CrawlRules.minCap, 2)
        XCTAssertEqual(CrawlRules.maxCap, 60)
        XCTAssertEqual(CrawlRules.openFor, 12)
        XCTAssertEqual(CrawlRules.partnerHeadcountStep, 1)
        XCTAssertEqual(CrawlRules.photosEach, 30)
        XCTAssertEqual(CrawlRules.keptFor, 48 * 3600)
    }

    func testABarIsToldTheExactNumberUnlessTheStepSaysOtherwise() {
        XCTAssertEqual(CrawlRules.headcount(12), 12)
        XCTAssertEqual(CrawlRules.headcount(0), 0)
        XCTAssertEqual(CrawlRules.headcount(-3), 0)
        // One constant away: to the nearest five.
        XCTAssertEqual(CrawlRules.headcount(12, step: 5), 10)
        XCTAssertEqual(CrawlRules.headcount(13, step: 5), 15)
        XCTAssertEqual(CrawlRules.headcount(2, step: 5), 0)
    }

    // MARK: People and places

    func testAPersonFromAFriendAndBack() {
        let friend = SBFriend(id: "U1", username: "samokafor", displayName: "Sam Okafor", avatarUrl: "a.jpg")
        let person = CrawlPerson(friend)
        XCTAssertEqual(person, CrawlPerson(id: "U1", userId: "U1", name: "Sam Okafor", username: "samokafor", avatarURL: "a.jpg"))
        XCTAssertEqual(person.firstName, "Sam")
        XCTAssertEqual(person.friend, friend)
        // No display name: the username is the name.
        XCTAssertEqual(CrawlPerson(SBFriend(id: "u2", username: "jo", displayName: " ", avatarUrl: nil)).name, "jo")
        // Someone who asked on the web has no account.
        XCTAssertNil(CrawlPerson(id: "w1", name: "Riley").userId)
    }

    func testAVenueFromAVenuePage() {
        let venue = CrawlVenue(VenueInfo(id: "v1", name: "Juniper Room", latitude: 40.7338, longitude: -74.0021))
        XCTAssertEqual(venue, CrawlVenue(id: "v1", name: "Juniper Room", latitude: 40.7338, longitude: -74.0021))
        XCTAssertEqual(venue.place.name, "Juniper Room")
        XCTAssertEqual(venue.place.coordinate, venue.coordinate)
    }

    func testAPlaceFromAStopAndBack() throws {
        let stop = InviteStop(name: " Dante ", at: plan.startsAt, area: "West Village", latitude: 40.7352, longitude: -74.006,
                              category: .drinks)
        let place = try XCTUnwrap(CrawlPlace(stop))
        XCTAssertEqual(place, CrawlPlace(name: "Dante", area: "West Village", latitude: 40.7352, longitude: -74.006))
        XCTAssertEqual(place.inviteStop, InviteStop(name: "Dante", area: "West Village", latitude: 40.7352, longitude: -74.006,
                                                    category: .drinks))
        XCTAssertEqual(place.inviteStop(at: plan.startsAt).at, plan.startsAt)
        XCTAssertFalse(place.inviteStop.isPrivate, "a crawl stop is never private")
        XCTAssertNil(CrawlPlace(name: "Nowhere").coordinate)
    }

    func testSomeonesPlaceCantBeOnACrawl() {
        XCTAssertNil(CrawlPlace(InviteStop(name: "Sam's place", isPrivate: true)))
        XCTAssertNil(CrawlPlace(InviteStop(name: "  ")))
    }

    func testAStopIsTheBarByNameAndBySpot() {
        let bar = CrawlSeed.juniperRoom
        XCTAssertTrue(bar.isAt(bar.place))
        XCTAssertTrue(bar.isAt(CrawlPlace(name: "juniper  ROOM")), "no spot: the name is enough")
        XCTAssertFalse(bar.isAt(CrawlPlace(name: "Juniper Room", latitude: 40.75, longitude: -73.99)), "another Juniper Room")
        XCTAssertFalse(bar.isAt(CrawlSeed.theLantern.place))
    }

    func testTheHostIsAPersonOrABar() {
        XCTAssertEqual(CrawlHost.person(CrawlSeed.noah).name, "Noah")
        XCTAssertNil(CrawlHost.person(CrawlSeed.noah).venue)
        XCTAssertEqual(CrawlHost.bar(CrawlSeed.juniperRoom).name, "Juniper Room")
        XCTAssertEqual(CrawlHost.bar(CrawlSeed.juniperRoom).venue, CrawlSeed.juniperRoom)
        XCTAssertNil(CrawlHost.bar(CrawlSeed.juniperRoom).person)
    }

    // MARK: The crawl

    func testACrawlIsOverTwelveHoursAfterItStartsAndGoneAfterTwoDays() {
        XCTAssertFalse(plan.isOver(now: plan.startsAt.addingTimeInterval(12 * 3600 - 1)))
        XCTAssertTrue(plan.isOver(now: plan.startsAt.addingTimeInterval(12 * 3600)))
        XCTAssertEqual(plan.isOver(now: plan.startsAt.addingTimeInterval(12 * 3600)),
                       plan.asInvite.isOver(now: plan.startsAt.addingTimeInterval(12 * 3600)), "as a night people can join")
        XCTAssertFalse(plan.isGone(now: plan.startsAt.addingTimeInterval(48 * 3600 - 1)))
        XCTAssertTrue(plan.isGone(now: plan.startsAt.addingTimeInterval(48 * 3600)))
    }

    func testACrawlsLinkIsItsToken() {
        XCTAssertEqual(plan.link?.urlString, "https://loreapplication.github.io/Lore/crawl.html?t=\(CrawlSeed.westVillageToken)")
        var hidden = plan
        hidden.token = ""
        XCTAssertNil(hidden.link, "anyone's view but the host's has no code")
    }

    func testACrawlAsANightPeopleCanJoin() {
        let invite = plan.asInvite
        XCTAssertEqual(invite.id, plan.id)
        XCTAssertEqual(invite.title, "West Village Winter Crawl")
        XCTAssertEqual(invite.startsAt, plan.startsAt)
        XCTAssertEqual(invite.stops.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(invite.stops.map(\.at), plan.stops.map { Optional($0.arrivesAt) })
        XCTAssertEqual(invite.look, .midnight)
        XCTAssertNil(invite.host)
        XCTAssertEqual(invite.ownerName, "Noah")
        XCTAssertTrue(invite.linkJoins)
        XCTAssertNil(invite.token)
        XCTAssertTrue(invite.people.isEmpty)
        XCTAssertEqual(PlanInviteCopy.route(invite.stops, calendar: ny),
                       "Bar Pisellino at 8 PM, then Dante at 9:15 PM, then Employees Only at 10:30 PM, then Smalls at 11:45 PM")

        // A bar's crawl reuses the host line.
        let hosted = CrawlSeed.juniper.asInvite
        XCTAssertEqual(hosted.host.map(PlanInviteCopy.hosted), "Hosted by Juniper Room")
        XCTAssertNil(hosted.ownerName)
        XCTAssertFalse(CrawlSeed.birthday.asInvite.linkJoins, "ask to join")
        var cancelled = plan
        cancelled.cancelledAt = plan.createdAt
        XCTAssertFalse(cancelled.asInvite.isOpen)
    }

    func testASnapshotAsAnInviteCarriesOnlyWhatTheViewerSees() throws {
        let world = CrawlSeed.world(at: .weekBefore)
        let host = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: .person(CrawlSeed.noah.id),
                                                          now: CrawlSeed.Moment.weekBefore.date))
        XCTAssertEqual(host.asInvite.token, CrawlSeed.westVillageToken)
        XCTAssertTrue(host.asInvite.isMine)
        XCTAssertTrue(host.asInvite.isIn)
        XCTAssertEqual(host.asInvite.people.map(\.displayName), ["Noah", "Sam Okafor", "Ava", "Jo", "Leo", "Maya"])
        let stranger = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: .signedOut,
                                                              now: CrawlSeed.Moment.weekBefore.date))
        XCTAssertNil(stranger.asInvite.token)
        XCTAssertFalse(stranger.asInvite.isMine)
        XCTAssertFalse(stranger.asInvite.isIn)
        XCTAssertTrue(stranger.asInvite.people.isEmpty)
        XCTAssertEqual(stranger.id, plan.id)
    }

    func testTheRouteKnowsItsLegsAndItsHostStop() {
        XCTAssertEqual(plan.leg(from: "s1")?.toStopId, "s2")
        XCTAssertNil(plan.leg(from: "s4"), "nothing after the last stop")
        XCTAssertEqual(plan.totalMeters, plan.legs.map(\.meters).reduce(0, +), accuracy: 0.001)
        XCTAssertNil(plan.hostStop, "a person hosts it")
        XCTAssertEqual(CrawlSeed.juniper.hostStop?.id, "s1")
        XCTAssertTrue(CrawlSeed.juniper.involves(venueId: CrawlSeed.juniperRoom.id.uppercased()))
        XCTAssertTrue(CrawlSeed.juniper.involves(venueId: CrawlSeed.halfMoonSocial.id), "a partner that's only been asked")
        XCTAssertFalse(CrawlSeed.juniper.involves(venueId: CrawlSeed.velvetAnchor.id), "a plain stop")
        XCTAssertFalse(plan.involves(venueId: CrawlSeed.juniperRoom.id))
    }

    func testTheCrawlsOwnTimeZone() {
        XCTAssertEqual(plan.timeZone.identifier, "America/New_York")
        XCTAssertEqual(PlanTime.label(plan.startsAt, plan.calendar), "8 PM")
        XCTAssertEqual(PlanTime.day(plan.startsAt, plan.calendar), "Sat, Jan 16")
    }

    // MARK: The roster

    func testTheRosterIsInTheOrderPeopleAsked() {
        let roster = CrawlRoster(rsvps: [
            CrawlRSVP(person: CrawlSeed.ava, status: .waitlisted, order: 5),
            CrawlRSVP(person: CrawlSeed.sam, status: .going, order: 3),
            CrawlRSVP(person: CrawlSeed.noah, status: .going, order: 1),
            CrawlRSVP(person: CrawlSeed.jo, status: .waitlisted, order: 4),
            CrawlRSVP(person: CrawlSeed.leo, status: .asked, order: 6),
            CrawlRSVP(person: CrawlSeed.maya, status: .takenOff, order: 2),
            CrawlRSVP(person: CrawlSeed.theo, status: .left, order: 7),
            CrawlRSVP(person: CrawlSeed.dev, status: .turnedDown, order: 8),
        ])
        XCTAssertEqual(roster.going.map(\.person.name), ["Noah", "Sam Okafor"])
        XCTAssertEqual(roster.waitlist.map(\.person.name), ["Jo", "Ava"])
        XCTAssertEqual(roster.asked.map(\.person.name), ["Leo"])
        XCTAssertEqual(roster.rsvp(for: CrawlSeed.maya.id.uppercased())?.status, .takenOff)
        XCTAssertNil(roster.rsvp(for: CrawlSeed.ben.id))
        XCTAssertTrue(roster.isGoing(CrawlSeed.sam.id))
        XCTAssertFalse(roster.isGoing(CrawlSeed.ava.id))
        XCTAssertEqual(roster.nextOrder, 9)
        XCTAssertEqual(CrawlRoster().nextOrder, 1)
    }

    // MARK: The world

    func testTheWorldFindsItsOwn() {
        let world = CrawlSeed.world(at: .weekBefore)
        XCTAssertEqual(world.plan(id: CrawlSeed.juniperId.uppercased())?.name, "Juniper Room's Thursday Crawl")
        XCTAssertEqual(world.plan(token: CrawlSeed.birthdayToken.uppercased())?.name, "Jo's Birthday Crawl")
        XCTAssertNil(world.plan(token: ""), "a hidden code finds nothing")
        XCTAssertNil(world.plan(token: String(repeating: "f", count: 32)))
        XCTAssertEqual(world.roster(of: CrawlSeed.juniperId).going.count, 12)
        XCTAssertEqual(world.roster(of: "nothing"), CrawlRoster())
        XCTAssertEqual(world.person(id: CrawlSeed.sam.id)?.name, "Sam Okafor")
        XCTAssertEqual(world.venue(id: CrawlSeed.theLantern.id)?.name, "The Lantern")
        XCTAssertTrue(world.follows(CrawlSeed.noah.id, CrawlSeed.sam.id))
        XCTAssertFalse(world.follows(CrawlSeed.jordan.id, CrawlSeed.noah.id))
        XCTAssertTrue(world.speaks(CrawlSeed.noah.id, for: CrawlSeed.juniperRoom.id))
        XCTAssertFalse(world.speaks(CrawlSeed.sam.id, for: CrawlSeed.juniperRoom.id))
        XCTAssertFalse(world.speaks(CrawlSeed.noah.id, for: CrawlSeed.theLantern.id))
    }

    func testEveryModelSurvivesARoundTripThroughJSON() throws {
        for moment in CrawlSeed.Moment.allCases {
            let world = CrawlSeed.world(at: moment)
            let data = try world.encoded()
            XCTAssertEqual(try CrawlWorld.decoded(from: data), world, "\(moment)")
            XCTAssertEqual(try CrawlWorld.decoded(from: data).encoded(), data, "\(moment): the same world is the same bytes")
        }
        XCTAssertEqual(try CrawlWorld.decoded(from: CrawlWorld.empty.encoded()), .empty)
        let seed = CrawlNightSeed(crawlId: plan.id, nightDate: "2027-01-16", title: plan.name,
                                  stops: [.init(place: CrawlSeed.dante, minutes: 21 * 60 + 15)], people: [CrawlSeed.sam])
        XCTAssertEqual(try JSONDecoder().decode(CrawlNightSeed.self, from: JSONEncoder().encode(seed)), seed)
        for look in PlanLook.allCases {
            XCTAssertEqual(try JSONDecoder().decode([PlanLook].self, from: JSONEncoder().encode([look])), [look])
        }
    }
}
