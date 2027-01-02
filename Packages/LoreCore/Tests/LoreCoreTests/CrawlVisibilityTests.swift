import XCTest
@testable import LoreCore

/// For each seed crawl and each kind of viewer: exactly what's in the snapshot.
/// docs/universe/bar-crawls.md, sections 3 (G1, G2, G5, G8) and 5.6.
final class CrawlVisibilityTests: XCTestCase {

    private typealias S = CrawlSeed

    private let before = CrawlSeed.Moment.weekBefore.date
    private let tonight = CrawlSeed.Moment.atStopTwo.date
    private let morning = CrawlSeed.Moment.morningAfter.date

    private func see(_ plan: CrawlPlan, as viewer: CrawlViewer, at now: Date? = nil, in world: CrawlWorld? = nil,
                     file: StaticString = #filePath, line: UInt = #line) throws -> CrawlSnapshot {
        let now = now ?? before
        return try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world ?? S.world(now: now), for: viewer, now: now),
                             file: file, line: line)
    }

    private func names(_ people: [CrawlPerson]) -> [String] { people.map(\.firstName) }

    /// The seed with one person's place on a crawl changed.
    private func world(_ crawlId: String, _ person: CrawlPerson, is status: CrawlRSVPStatus, now: Date? = nil) -> CrawlWorld {
        var world = S.world(now: now ?? before)
        var roster = world.roster(of: crawlId)
        if let i = roster.rsvps.firstIndex(where: { $0.person.id == person.id }) {
            roster.rsvps[i].status = status
        } else {
            roster.rsvps.append(CrawlRSVP(person: person, status: status, order: roster.nextOrder))
        }
        world.rosters[crawlId] = roster
        return world
    }

    private func json(_ plan: CrawlPlan) throws -> String {
        String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
    }

    // MARK: The plain crawl: a person hosts, whoever has the link

    func testSignedOutSeesTheRouteAndNobody() throws {
        let s = try see(S.westVillage, as: .signedOut)
        XCTAssertEqual(s.plan.name, "West Village Winter Crawl")
        XCTAssertEqual(s.plan.stops, S.westVillage.stops, "the whole route, with its times")
        XCTAssertEqual(s.plan.legs, S.westVillage.legs)
        XCTAssertEqual(s.plan.host, .person(S.noah), "the host line")
        XCTAssertEqual(s.plan.token, "", "the code is the host's to pass on")
        XCTAssertNil(s.mine)
        XCTAssertFalse(s.isHost)
        XCTAssertEqual(s.people, [])
        XCTAssertEqual(s.asked, [])
        XCTAssertEqual(s.waitlist, [])
        XCTAssertFalse(s.isFull)
        XCTAssertNil(s.live)
        XCTAssertNil(s.headcount)
    }

    func testTheHostSeesEveryoneAndHoldsTheLink() throws {
        let s = try see(S.westVillage, as: .person(S.noah.id))
        XCTAssertEqual(s.plan, S.westVillage, "all of it, the code too")
        XCTAssertTrue(s.isHost)
        XCTAssertEqual(s.mine?.status, .going)
        XCTAssertEqual(s.mine?.order, 1)
        XCTAssertEqual(names(s.people), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertEqual(s.asked, [])
        XCTAssertEqual(s.waitlist, [])
        XCTAssertFalse(s.isFull, "no cap")
        XCTAssertNil(s.live, "a week before, there's no night yet")
        XCTAssertNil(s.headcount, "a number is for a bar")
        // Ids are compared as the server compares them.
        XCTAssertTrue(try see(S.westVillage, as: .person(S.noah.id.uppercased())).isHost)
    }

    func testSomeoneGoingSeesWhoElseIsGoing() throws {
        let s = try see(S.westVillage, as: .person(S.sam.id))
        XCTAssertFalse(s.isHost)
        XCTAssertEqual(s.mine?.status, .going)
        XCTAssertEqual(names(s.people), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertEqual(s.plan.token, "")
        XCTAssertEqual(s.asked, [])
        XCTAssertEqual(s.waitlist, [])
        XCTAssertNil(s.headcount)
    }

    func testAStrangerWithTheLinkSeesWhatSignedOutDoes() throws {
        let stranger = try see(S.westVillage, as: .person(S.jordan.id))
        let signedOut = try see(S.westVillage, as: .signedOut)
        XCTAssertEqual(stranger, signedOut)
    }

    // MARK: The night

    func testWhereTheCrawlIsShowsOnlyToPeopleGoingAndOnlyWhileItIsOn() throws {
        for viewer in [S.noah, S.sam, S.maya] {
            let live = try XCTUnwrap(try see(S.westVillage, as: .person(viewer.id), at: tonight).live, viewer.name)
            XCTAssertEqual(live.phase, .at(stopIndex: 1), "stop 2 of 4")
            XCTAssertEqual(live.since, S.at(16, 21, 13))
            XCTAssertEqual(live.checkIns.count, 9)
            XCTAssertEqual(live.late, [CrawlLateNote(personId: S.sam.id, meetsAtStopId: "s3", at: S.at(16, 21, 30))])
            XCTAssertEqual(live.moves, [CrawlMove(toStopId: "s2", sentBy: S.noah.id, at: S.at(16, 21, 5))])
        }
        XCTAssertNil(try see(S.westVillage, as: .signedOut, at: tonight).live)
        XCTAssertNil(try see(S.westVillage, as: .person(S.jordan.id), at: tonight).live, "a stranger with the link")
        // Once the host says that's the night, it's gone from the page, though the crawl isn't over by the clock.
        let afterDone = S.at(17, 2)
        XCTAssertFalse(S.westVillage.isOver(now: afterDone))
        XCTAssertNil(try see(S.westVillage, as: .person(S.noah.id), at: afterDone).live)
        // And the morning after.
        for viewer in [CrawlViewer.person(S.noah.id), .person(S.sam.id), .signedOut] {
            XCTAssertNil(try see(S.westVillage, as: viewer, at: morning).live)
        }
        // Who's going is still there to read in the morning: the recap is theirs.
        XCTAssertEqual(try see(S.westVillage, as: .person(S.sam.id), at: morning).people.count, 6)
    }

    func testWithNoTapsFromTheHostTheCrawlIsOnByItsOwnTimes() throws {
        var world = S.world(now: tonight)
        world.live = [:]
        let live = try XCTUnwrap(try see(S.westVillage, as: .person(S.sam.id), at: tonight, in: world).live)
        XCTAssertEqual(live, CrawlLiveState(phase: .notStarted, since: S.westVillage.startsAt),
                       "nothing tapped: the plan's own times decide (Part 4)")
        XCTAssertNil(try see(S.westVillage, as: .person(S.sam.id), at: S.at(16, 19, 59), in: world).live, "a minute early")
    }

    func testWhenTheCrawlIsOn() {
        let plan = S.westVillage
        let started = CrawlLiveState(phase: .at(stopIndex: 0), since: S.at(16, 19, 50))
        XCTAssertFalse(CrawlVisibility.isOn(plan, state: nil, now: S.at(16, 19, 59)))
        XCTAssertTrue(CrawlVisibility.isOn(plan, state: nil, now: S.at(16, 20)))
        XCTAssertTrue(CrawlVisibility.isOn(plan, state: started, now: S.at(16, 19, 55)), "the host started it a little early")
        XCTAssertTrue(CrawlVisibility.isOn(plan, state: CrawlLiveState(phase: .walking(toStopIndex: 2), since: tonight), now: tonight))
        XCTAssertFalse(CrawlVisibility.isOn(plan, state: CrawlLiveState(phase: .over, since: tonight), now: tonight))
        XCTAssertFalse(CrawlVisibility.isOn(plan, state: started, now: S.at(17, 8)), "twelve hours after the start")
        var cancelled = plan
        cancelled.cancelledAt = before
        XCTAssertFalse(CrawlVisibility.isOn(cancelled, state: started, now: tonight))
    }

    // MARK: A bar's crawl: full, with a waitlist and partners

    func testSignedOutOnABarsCrawlSeesTheCapAndThatItIsFull() throws {
        let s = try see(S.juniper, as: .signedOut)
        XCTAssertEqual(s.plan.host, .bar(S.juniperRoom))
        XCTAssertEqual(s.plan.spotCap, 12, "Room for 12: a fact about the night")
        XCTAssertTrue(s.isFull)
        XCTAssertEqual(s.people, [])
        XCTAssertEqual(s.waitlist, [])
        XCTAssertNil(s.headcount)
        XCTAssertEqual(s.plan.stops.map(\.place.name), ["Juniper Room", "The Lantern", "Half Moon Social", "Velvet Anchor", "Night Heron"])
        // A confirmed partner shows, without its code. One that's only been asked says nothing.
        XCTAssertEqual(s.plan.stops[1].partner, CrawlPartnerSlot(venue: S.theLantern, token: "", status: .confirmed,
                                                                 confirmedAt: S.at(12, 16, 5)))
        XCTAssertNil(s.plan.stops[2].partner)
    }

    func testOnABarsCrawlSomeoneGoingSeesOnlyFriends() throws {
        let sam = try see(S.juniper, as: .person(S.sam.id))
        XCTAssertEqual(names(sam.people), ["Noah", "Sam", "Ava"], "the ones Sam follows, and Sam")
        XCTAssertNil(sam.headcount)
        XCTAssertEqual(sam.waitlist, [])
        XCTAssertTrue(sam.isFull)
        XCTAssertEqual(names(try see(S.juniper, as: .person(S.jordan.id)).people), ["Jordan", "Nia"])
        XCTAssertEqual(names(try see(S.juniper, as: .person(S.dana.id)).people), ["Dana"], "follows nobody on it")
        // Partners, as anyone sees them.
        XCTAssertEqual(sam.plan.stops[1].partner?.token, "")
        XCTAssertNil(sam.plan.stops[2].partner)
    }

    func testWhoeverSpeaksForTheBarSeesWhatTheBarSeesAndTheirOwnFriends() throws {
        let s = try see(S.juniper, as: .person(S.noah.id))
        XCTAssertTrue(s.isHost)
        XCTAssertEqual(s.plan, S.juniper, "all of it: the link, and both partners' codes")
        XCTAssertEqual(names(s.people), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"], "friends only, as for anyone going")
        XCTAssertEqual(s.asked, [], "a bar never sees who asks")
        XCTAssertEqual(s.waitlist, [], "or who waits")
        XCTAssertEqual(s.headcount, 12, "the number the bar gets")
        XCTAssertTrue(s.isFull)
    }

    /// The host-visibility rule for a bar's crawl lives in one place, `organizerOfABarsCrawlSees`,
    /// and is kept as built: whoever set the crawl up sees what the bar sees. Changing the reading is
    /// changing that one value; this is the test that then has to change, on purpose.
    func testTheHostVisibilityRuleForABarsCrawlIsOneValue() throws {
        XCTAssertEqual(CrawlVisibility.organizerOfABarsCrawlSees, .asTheBar, "Ben's decision: keep as built")
        XCTAssertEqual(CrawlVisibility.organizerSees(S.juniper), .asTheBar)
        XCTAssertEqual(CrawlVisibility.organizerSees(S.westVillage), .everyone, "a person's own crawl: everyone, whatever the rule")
        XCTAssertEqual(CrawlVisibility.organizerSees(S.birthday), .everyone)
        XCTAssertEqual(CrawlVisibility.organizerSees(S.westVillage, onABarsCrawl: .asTheBar), .everyone)
        XCTAssertEqual(CrawlVisibility.organizerSees(S.juniper, onABarsCrawl: .everyone), .everyone)

        // As built: friends by name, the number, and never who asked or who's waiting.
        let world = S.world(now: before)
        let built = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.noah.id), now: before))
        XCTAssertEqual(built, try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.noah.id), now: before,
                                                                     onABarsCrawl: .asTheBar)))
        XCTAssertEqual(names(built.people), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertEqual(built.waitlist, [])
        XCTAssertEqual(built.asked, [])
        XCTAssertEqual(built.headcount, 12)

        // The other reading, so that changing the value is known to work: every name, and the line.
        let other = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.noah.id), now: before,
                                                           onABarsCrawl: .everyone))
        XCTAssertEqual(other.people.count, 12)
        XCTAssertEqual(names(other.waitlist.map(\.person)), ["Morgan", "Ben"])
        XCTAssertEqual(other.headcount, 12, "they still speak for the bar")

        // The rule is about whoever set it up, and nobody else: for everyone else nothing moves with it.
        for viewer in [CrawlViewer.signedOut, .person(S.sam.id), .person(S.morgan.id), .person(S.theo.id), .venue(S.juniperRoom.id),
                       .venue(S.theLantern.id)] {
            XCTAssertEqual(CrawlVisibility.snapshot(of: S.juniper, in: world, for: viewer, now: before, onABarsCrawl: .everyone),
                           CrawlVisibility.snapshot(of: S.juniper, in: world, for: viewer, now: before, onABarsCrawl: .asTheBar),
                           "\(viewer)")
        }
        // And it changes nothing on a crawl a person hosts.
        for plan in [S.westVillage, S.birthday, S.eightStop] {
            let host = CrawlViewer.person(plan.organizerId)
            XCTAssertEqual(CrawlVisibility.snapshot(of: plan, in: world, for: host, now: before, onABarsCrawl: .everyone),
                           CrawlVisibility.snapshot(of: plan, in: world, for: host, now: before, onABarsCrawl: .asTheBar), plan.name)
        }
    }

    func testSomeoneWaitingIsToldWhenTheyAreFirstInLineAndNothingElse() throws {
        XCTAssertTrue(try see(S.juniper, as: .person(S.morgan.id)).isNext)
        XCTAssertFalse(try see(S.juniper, as: .person(S.ben.id)).isNext)
        // Only someone waiting is ever "next".
        for viewer in [CrawlViewer.signedOut, .person(S.noah.id), .person(S.sam.id), .person(S.theo.id), .venue(S.juniperRoom.id)] {
            XCTAssertFalse(try see(S.juniper, as: viewer).isNext, "\(viewer)")
        }
        XCTAssertFalse(try see(S.birthday, as: .person(S.theo.id)).isNext, "asking isn't waiting")
        // Morgan leaves: Ben is next.
        XCTAssertTrue(try see(S.juniper, as: .person(S.ben.id), in: world(S.juniperId, S.morgan, is: .left)).isNext)
        // A cancelled crawl has no line.
        var off = S.world(now: before)
        off.plans[1].cancelledAt = before
        XCTAssertFalse(try see(off.plans[1], as: .person(S.morgan.id), in: off).isNext)
    }

    func testSomeoneWaitingSeesTheirOwnPlaceAndNobodyElse() throws {
        let first = try see(S.juniper, as: .person(S.morgan.id))
        XCTAssertEqual(first.mine?.status, .waitlisted)
        XCTAssertEqual(first.mine?.order, 13)
        XCTAssertEqual(first.people, [], "Morgan follows Noah, and still sees nobody: only people going do")
        XCTAssertEqual(first.waitlist, [], "the line is the host's to see")
        XCTAssertTrue(first.isFull)
        XCTAssertNil(first.live)
        XCTAssertNil(first.headcount)
        XCTAssertEqual(try see(S.juniper, as: .person(S.ben.id)).mine?.order, 14)
    }

    func testABarOnTheRouteGetsANumberAndNeverAName() throws {
        for venue in [S.juniperRoom, S.theLantern, S.halfMoonSocial] {
            let s = try see(S.juniper, as: .venue(venue.id))
            XCTAssertEqual(s.headcount, 12, venue.name)
            XCTAssertEqual(s.people, [], venue.name)
            XCTAssertEqual(s.asked, [], venue.name)
            XCTAssertEqual(s.waitlist, [], venue.name)
            XCTAssertNil(s.mine, venue.name)
            XCTAssertNil(s.live, venue.name)
            XCTAssertFalse(s.isHost, "a bar can't change the crawl; a person who speaks for it can")
            XCTAssertEqual(s.plan.organizerId, "", venue.name)
            XCTAssertEqual(s.plan.token, "", venue.name)
            XCTAssertEqual(s.plan.stops.map(\.arrivesAt), S.juniper.stops.map(\.arrivesAt), "the times are what it's for")
        }
        // Its own slot, code and all; another bar's only once confirmed, and never its code.
        let lantern = try see(S.juniper, as: .venue(S.theLantern.id))
        XCTAssertEqual(lantern.plan.stops[1].partner, S.juniper.stops[1].partner)
        XCTAssertNil(lantern.plan.stops[2].partner)
        let halfMoon = try see(S.juniper, as: .venue(S.halfMoonSocial.id))
        XCTAssertEqual(halfMoon.plan.stops[2].partner, S.juniper.stops[2].partner, "asked: it can see its own ask")
        XCTAssertEqual(halfMoon.plan.stops[1].partner?.token, "")
        let host = try see(S.juniper, as: .venue(S.juniperRoom.id))
        XCTAssertEqual(host.plan.stops[1].partner?.token, "")
        XCTAssertNil(host.plan.stops[2].partner)
    }

    func testABarWithNothingToDoWithACrawlSeesNothing() {
        XCTAssertNil(CrawlVisibility.snapshot(of: S.juniper, in: S.world(now: before), for: .venue(S.velvetAnchor.id), now: before),
                     "a plain stop is not a partner")
        XCTAssertNil(CrawlVisibility.snapshot(of: S.westVillage, in: S.world(now: before), for: .venue(S.juniperRoom.id), now: before))
        XCTAssertNil(CrawlVisibility.snapshot(of: S.juniper, in: S.world(now: before), for: .venue("nobody"), now: before))
    }

    func testTheHeadcountIsNeverUnderACancelledCrawl() throws {
        var world = S.world(now: before)
        world.plans[1].cancelledAt = before
        let s = try see(world.plans[1], as: .venue(S.theLantern.id), in: world)
        XCTAssertNil(s.headcount)
        XCTAssertNotNil(s.plan.cancelledAt, "the bar can see it's off")
    }

    // MARK: Ask to join

    func testTheHostOfAnAskToJoinCrawlSeesWhoAsked() throws {
        let s = try see(S.birthday, as: .person(S.jo.id))
        XCTAssertTrue(s.isHost)
        XCTAssertEqual(names(s.people), ["Jo", "Noah", "Ava", "Leo", "Maya"])
        XCTAssertEqual(s.asked.map(\.person.firstName), ["Theo", "Dev"])
        XCTAssertEqual(s.waitlist, [])
        XCTAssertFalse(s.isFull, "five of eight")
    }

    func testOnlyTheHostSeesWhoAsked() throws {
        let going = try see(S.birthday, as: .person(S.noah.id))
        XCTAssertFalse(going.isHost)
        XCTAssertEqual(going.people.count, 5)
        XCTAssertEqual(going.asked, [])
        let asked = try see(S.birthday, as: .person(S.theo.id))
        XCTAssertEqual(asked.mine?.status, .asked)
        XCTAssertEqual(asked.people, [], "Theo follows Jo, and sees nobody until it's a yes")
        XCTAssertEqual(asked.asked, [], "not even Dev, who asked too")
    }

    func testANoIsSilent() throws {
        let world = self.world(S.birthdayId, S.dev, is: .turnedDown)
        let dev = try see(S.birthday, as: .person(S.dev.id), in: world)
        XCTAssertEqual(dev.mine?.status, .asked, "turned down reads as still asked")
        XCTAssertEqual(dev.people, [])
        // The host knows, and the list of asks no longer has them.
        let jo = try see(S.birthday, as: .person(S.jo.id), in: world)
        XCTAssertEqual(jo.asked.map(\.person.firstName), ["Theo"])
        XCTAssertEqual(world.roster(of: S.birthdayId).rsvp(for: S.dev.id)?.status, .turnedDown)
    }

    func testSomeoneTakenOffOrWhoLeftSeesNobody() throws {
        for status in [CrawlRSVPStatus.takenOff, .left] {
            let world = self.world(S.birthdayId, S.leo, is: status, now: tonight)
            let leo = try see(S.birthday, as: .person(S.leo.id), at: tonight, in: world)
            XCTAssertEqual(leo.mine?.status, status, "their own place is theirs to know")
            XCTAssertEqual(leo.people, [])
            XCTAssertNil(leo.live)
            XCTAssertEqual(names(try see(S.birthday, as: .person(S.jo.id), at: tonight, in: world).people),
                           ["Jo", "Noah", "Ava", "Maya"])
        }
        // On the night itself, someone taken off sees none of it.
        let world = self.world(S.westVillageId, S.leo, is: .takenOff, now: tonight)
        XCTAssertNil(try see(S.westVillage, as: .person(S.leo.id), at: tonight, in: world).live)
        let sam = try XCTUnwrap(try see(S.westVillage, as: .person(S.sam.id), at: tonight, in: world).live)
        XCTAssertFalse(sam.checkIns.contains { $0.personId == S.leo.id }, "and their taps go with them")
    }

    func testACancelledCrawlShowsNobody() throws {
        var world = S.world(now: before)
        world.plans[0].cancelledAt = before
        let plan = world.plans[0]
        let host = try see(plan, as: .person(S.noah.id), in: world)
        XCTAssertTrue(host.isHost)
        XCTAssertEqual(host.plan.cancelledAt, before)
        XCTAssertEqual(host.people, [])
        let sam = try see(plan, as: .person(S.sam.id), in: world)
        XCTAssertEqual(sam.mine?.status, .going, "their own yes is still theirs")
        XCTAssertEqual(sam.people, [])
        XCTAssertNil(sam.live)
    }

    // MARK: On a bar's crawl, the night is friends only too

    func testCheckInsOnABarsCrawlAreOnlyFromThePeopleYouSee() throws {
        let night = S.at(21, 19, 30)
        var world = S.world(now: night)
        world.live[S.juniperId] = CrawlLiveState(phase: .at(stopIndex: 0), since: S.at(21, 19), checkIns: [
            CrawlCheckIn(personId: S.sam.id, stopId: "s1", at: S.at(21, 19, 2)),
            CrawlCheckIn(personId: S.jordan.id, stopId: "s1", at: S.at(21, 19, 3)),
        ], late: [CrawlLateNote(personId: S.dana.id, meetsAtStopId: "s2", at: S.at(21, 19, 10))])
        let noah = try XCTUnwrap(try see(S.juniper, as: .person(S.noah.id), at: night, in: world).live)
        XCTAssertEqual(noah.checkIns.map(\.personId), [S.sam.id])
        XCTAssertEqual(noah.late, [])
        let jordan = try XCTUnwrap(try see(S.juniper, as: .person(S.jordan.id), at: night, in: world).live)
        XCTAssertEqual(jordan.checkIns.map(\.personId), [S.jordan.id])
        let dana = try XCTUnwrap(try see(S.juniper, as: .person(S.dana.id), at: night, in: world).live)
        XCTAssertEqual(dana.checkIns, [])
        XCTAssertEqual(dana.late.map(\.personId), [S.dana.id], "your own note is yours")
        XCTAssertEqual(dana.phase, .at(stopIndex: 0), "where the crawl is, is the crawl's")
        // Never the bar, and never someone waiting.
        XCTAssertNil(try see(S.juniper, as: .venue(S.juniperRoom.id), at: night, in: world).live)
        XCTAssertNil(try see(S.juniper, as: .person(S.morgan.id), at: night, in: world).live)
    }

    // MARK: No name ever reaches someone signed out, or a bar

    func testNoNameEverReachesSignedOutOrABar() throws {
        for moment in S.Moment.allCases {
            var world = S.world(at: moment)
            // A person's crawl with a partner bar on it, so a bar looks at a crawl a person hosts.
            world.plans[0].stops[1].partner = CrawlPartnerSlot(venue: S.nightHeron, token: String(repeating: "2a", count: 16))
            // And one with every kind of answer on it.
            world.rosters[S.birthdayId]?.rsvps[5].status = .turnedDown
            world.rosters[S.birthdayId]?.rsvps[2].status = .takenOff
            world.rosters[S.birthdayId]?.rsvps[3].status = .left
            for plan in world.plans {
                let out = try see(plan, as: .signedOut, at: moment.date, in: world)
                XCTAssertEqual(out.people, [], plan.name)
                XCTAssertEqual(out.asked, [], plan.name)
                XCTAssertEqual(out.waitlist, [], plan.name)
                XCTAssertNil(out.mine, plan.name)
                XCTAssertNil(out.live, plan.name)
                XCTAssertNil(out.headcount, plan.name)
                let text = try json(out.plan)
                for person in S.people where person.id != plan.organizerId {
                    XCTAssertFalse(text.contains(person.id), "\(plan.name): \(person.name) reached someone signed out")
                }
                XCTAssertFalse(text.contains(plan.token), "\(plan.name): the link's code")

                for venue in S.venues {
                    guard let seen = CrawlVisibility.snapshot(of: plan, in: world, for: .venue(venue.id), now: moment.date) else {
                        XCTAssertFalse(plan.involves(venueId: venue.id), "\(venue.name) is on \(plan.name) and saw nothing")
                        continue
                    }
                    XCTAssertTrue(plan.involves(venueId: venue.id), "\(venue.name) isn't on \(plan.name)")
                    XCTAssertEqual(seen.people, [])
                    XCTAssertEqual(seen.asked, [])
                    XCTAssertEqual(seen.waitlist, [])
                    XCTAssertNil(seen.mine)
                    XCTAssertNil(seen.live)
                    XCTAssertNil(seen.plan.host.person.map(\.name).flatMap { $0.isEmpty ? nil : $0 },
                                 "\(plan.name): \(venue.name) was told who hosts")
                    let text = try json(seen.plan)
                    for person in S.people {
                        XCTAssertFalse(text.contains(person.id), "\(plan.name): \(person.name) reached \(venue.name)")
                        if person.name.contains(" ") {
                            XCTAssertFalse(text.contains(person.name), "\(plan.name): \(person.name) reached \(venue.name)")
                        }
                    }
                    XCTAssertFalse(text.contains(plan.token), "\(plan.name): the link's code reached \(venue.name)")
                }
            }
        }
    }

    // MARK: Your crawls

    func testYourCrawlsAreTheOnesYouHostGoOnWaitForOrAskedFor() {
        let world = S.world(now: before)
        func listed(_ viewer: CrawlViewer, _ now: Date? = nil, in w: CrawlWorld? = nil) -> [String] {
            (w ?? world).plans.filter { CrawlVisibility.isListed($0, in: w ?? world, for: viewer, now: now ?? before) }.map(\.name)
        }
        let all = ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl", "East Village, All Eight"]
        XCTAssertEqual(listed(.person(S.noah.id)), all, "hosting two, speaking for a bar on one, going on one")
        XCTAssertEqual(listed(.person(S.theo.id)), ["Juniper Room's Thursday Crawl", "Jo's Birthday Crawl"], "going, and asked")
        XCTAssertEqual(listed(.person(S.morgan.id)), ["Juniper Room's Thursday Crawl"], "waiting")
        XCTAssertEqual(listed(.person(S.ben.id.uppercased())), ["Juniper Room's Thursday Crawl"])
        XCTAssertEqual(listed(.signedOut), [], "a crawl is never listed: the link is the only way in")
        XCTAssertEqual(listed(.person("nobody")), [])
        XCTAssertEqual(listed(.venue(S.theLantern.id)), ["Juniper Room's Thursday Crawl"])
        XCTAssertEqual(listed(.venue(S.velvetAnchor.id)), [])

        // Waiting or asked: until it starts. The list closes then.
        XCTAssertEqual(listed(.person(S.morgan.id), S.juniper.startsAt), [])
        XCTAssertEqual(listed(.person(S.theo.id), S.birthday.startsAt), [], "Juniper's has gone by then, and the ask has closed")
        // A no reads as an ask until the crawl starts, then it closes like any other.
        let turnedDown = self.world(S.birthdayId, S.dev, is: .turnedDown)
        XCTAssertEqual(listed(.person(S.dev.id), in: turnedDown), ["Juniper Room's Thursday Crawl", "Jo's Birthday Crawl"])
        XCTAssertEqual(listed(.person(S.dev.id), S.birthday.startsAt, in: turnedDown), [])
        // Taken off, or left: not yours any more.
        XCTAssertEqual(listed(.person(S.leo.id), in: self.world(S.birthdayId, S.leo, is: .takenOff)),
                       ["West Village Winter Crawl", "Juniper Room's Thursday Crawl"])
        XCTAssertEqual(listed(.person(S.leo.id), in: self.world(S.birthdayId, S.leo, is: .left)),
                       ["West Village Winter Crawl", "Juniper Room's Thursday Crawl"])

        // Going: through the night and the morning after, until the crawl is gone two days on.
        XCTAssertTrue(listed(.person(S.sam.id), morning).contains("West Village Winter Crawl"))
        XCTAssertFalse(listed(.person(S.sam.id), S.at(18, 20)).contains("West Village Winter Crawl"))
        XCTAssertFalse(listed(.person(S.noah.id), S.at(18, 20)).contains("West Village Winter Crawl"), "the host's too")

        // A cancelled one is nobody's.
        var cancelled = world
        cancelled.plans[0].cancelledAt = before
        XCTAssertEqual(listed(.person(S.noah.id), in: cancelled), Array(all.dropFirst()))
        XCTAssertEqual(listed(.person(S.sam.id), in: cancelled), ["Juniper Room's Thursday Crawl", "East Village, All Eight"])
    }
}
