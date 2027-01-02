import XCTest
@testable import LoreCore

/// The crawl becomes last night's log: who gets a seed, which stops at which minutes, who is
/// offered on "Who was there?" and who is pre-picked, and which evening it belongs to.
/// docs/universe/bar-crawls.md, section 5.8, Part 5.
final class CrawlConversionTests: XCTestCase {

    private typealias S = CrawlSeed

    private let morning = CrawlSeed.Moment.morningAfter.date
    private var world: CrawlWorld { S.world(at: .morningAfter) }

    private func seed(for person: CrawlPerson, plan: CrawlPlan = CrawlSeed.westVillage, in world: CrawlWorld? = nil,
                      now: Date? = nil, rule: CrawlOrganizerView = CrawlVisibility.organizerOfABarsCrawlSees) -> CrawlNightSeed? {
        let world = world ?? self.world
        return CrawlConversion.seed(for: person.id, plan: plan, live: world.live[plan.id], roster: world.roster(of: plan.id),
                                    follows: world.follows[person.id], now: now ?? morning, onABarsCrawl: rule)
    }

    /// The same crawl under another id, moved by some hours.
    private func copy(_ plan: CrawlPlan, id: String, name: String? = nil, movedBy hours: Double = 0) -> CrawlPlan {
        let shift = hours * 3600
        var stops = plan.stops
        for i in stops.indices { stops[i].arrivesAt = stops[i].arrivesAt.addingTimeInterval(shift) }
        return CrawlPlan(id: id, token: String(repeating: "9", count: 32), name: name ?? plan.name,
                         startsAt: plan.startsAt.addingTimeInterval(shift), timeZoneId: plan.timeZoneId, look: plan.look,
                         host: plan.host, organizerId: plan.organizerId, stops: stops, legs: plan.legs, access: plan.access,
                         spotCap: plan.spotCap, asks21: plan.asks21, createdAt: plan.createdAt)
    }

    // MARK: Who gets one, and when

    func testOnlySomeoneWhoWasGoingGetsASeed() {
        for person in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] {
            XCTAssertNotNil(seed(for: person), person.name)
        }
        for person in [S.ben, S.jordan, S.morgan] {
            XCTAssertNil(seed(for: person), "\(person.name) wasn't on it")
        }
    }

    func testOnlyOnceTheNightIsOver() {
        let tonight = S.Moment.atStopTwo.date
        XCTAssertNil(seed(for: S.noah, in: S.world(now: tonight), now: tonight), "stop 2 of 4: it's still on")
        XCTAssertNil(seed(for: S.noah, in: S.world(at: .weekBefore), now: S.Moment.weekBefore.date))
        // The host's "That's the night", at 1:10 AM.
        let done = S.at(17, 1, 10)
        XCTAssertNil(seed(for: S.noah, in: S.world(now: S.at(17, 1, 9)), now: S.at(17, 1, 9)))
        XCTAssertNotNil(seed(for: S.noah, in: S.world(now: done), now: done))
    }

    func testTheClockEndsTheNightWhenTheHostNeverDoes() {
        // The night as it stood at midnight: nobody ever tapped "That's the night".
        let stranded = S.world(now: S.at(17, 0, 0))
        XCTAssertEqual(stranded.live[S.westVillageId]?.phase, .at(stopIndex: 3))
        XCTAssertNil(seed(for: S.sam, in: stranded, now: S.at(17, 2, 44)), "a minute short of three hours after the last stop's time")
        XCTAssertNotNil(seed(for: S.sam, in: stranded, now: S.at(17, 2, 45)))
        // The twelve hours on their own (`CrawlPlan.isOver`) would have been 8 AM: the morning doesn't wait for that.
        XCTAssertFalse(S.westVillage.isOver(now: S.at(17, 2, 45)))
    }

    func testSomeoneWhoLeftOrWasTakenOffGetsNothing() {
        for status in [CrawlRSVPStatus.left, .takenOff, .waitlisted, .asked, .turnedDown] {
            var changed = world
            let at = changed.rosters[S.westVillageId]!.rsvps.firstIndex { $0.person.id == S.leo.id }!
            changed.rosters[S.westVillageId]!.rsvps[at].status = status
            XCTAssertNil(seed(for: S.leo, in: changed), "\(status)")
            // And they aren't a face on anyone else's night either, though their taps are still kept.
            XCTAssertFalse(seed(for: S.noah, in: changed)?.people.contains(S.leo) ?? true, "\(status)")
        }
    }

    func testACrawlThatWasCalledOffGivesNothing() {
        var changed = world
        changed.plans[0].cancelledAt = S.at(16, 12)
        XCTAssertNil(seed(for: S.noah, plan: changed.plans[0], in: changed))
    }

    // MARK: The stops

    func testTheStopsAreTheOnesTheyTappedAtInRouteOrderAtTheirOwnTimes() throws {
        let noahs = try XCTUnwrap(seed(for: S.noah))
        XCTAssertEqual(noahs.crawlId, S.westVillageId)
        XCTAssertEqual(noahs.title, "West Village Winter Crawl")
        XCTAssertEqual(noahs.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(noahs.stops.map(\.minutes), [20 * 60 + 1, 21 * 60 + 14, 22 * 60 + 29, 23 * 60 + 46], "the minute of each tap")
        XCTAssertEqual(noahs.stops.map(\.place), S.westVillage.stops.map(\.place), "the whole place, spot and all")

        // Sam stayed behind at Dante without tapping, and caught up at Employees Only.
        let sams = try XCTUnwrap(seed(for: S.sam))
        XCTAssertEqual(sams.stops.map(\.place.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertEqual(sams.stops.map(\.minutes), [20 * 60 + 4, 22 * 60 + 34, 23 * 60 + 47])

        // Leo went home after Dante.
        let leos = try XCTUnwrap(seed(for: S.leo))
        XCTAssertEqual(leos.stops.map(\.place.name), ["Bar Pisellino", "Dante"])
        XCTAssertEqual(leos.stops.map(\.minutes), [20 * 60 + 20, 21 * 60 + 25])
    }

    func testTapsOutOfOrderStillReadInRouteOrder() throws {
        var changed = world
        changed.live[S.westVillageId]?.checkIns.reverse()
        XCTAssertEqual(seed(for: S.noah, in: changed)?.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
    }

    func testNoTapsAtAllMeansEveryStopAtThePlansTimes() throws {
        // Maya was going and never opened the app that night.
        let mayas = try XCTUnwrap(seed(for: S.maya))
        XCTAssertEqual(mayas.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(mayas.stops.map(\.minutes), [20 * 60, 21 * 60 + 15, 22 * 60 + 30, 23 * 60 + 45], "the plan's own times")
        XCTAssertFalse(CrawlConversion.tappedIn(S.maya.id, live: world.live[S.westVillageId]))
        XCTAssertTrue(CrawlConversion.tappedIn(S.sam.id.uppercased(), live: world.live[S.westVillageId]))
        // And with no night kept at all (nobody tapped anything).
        var bare = world
        bare.live = [:]
        XCTAssertEqual(seed(for: S.noah, in: bare, now: S.at(17, 2, 45))?.stops.map(\.minutes), mayas.stops.map(\.minutes))
        XCTAssertEqual(seed(for: S.noah, in: bare, now: S.at(17, 2, 45))?.people, [], "and nobody to offer: nobody tapped")
    }

    // MARK: The people

    func testThePeopleAreThoseWhoSharedAStop() throws {
        XCTAssertEqual(seed(for: S.noah)?.people, [S.sam, S.ava, S.jo, S.leo], "in the order they joined; Maya never tapped")
        XCTAssertEqual(seed(for: S.leo)?.people, [S.noah, S.sam, S.ava, S.jo], "everyone who tapped at his two bars")
        // Take Leo's first tap away: he was only at Dante, where Sam never tapped.
        var changed = world
        changed.live[S.westVillageId]?.checkIns.removeAll { $0.personId == S.leo.id && $0.stopId == "s1" }
        XCTAssertEqual(seed(for: S.leo, in: changed)?.people, [S.noah, S.ava, S.jo])
        XCTAssertEqual(seed(for: S.sam, in: changed)?.people, [S.noah, S.ava, S.jo], "and Sam wasn't anywhere Leo tapped")
        // With no taps of her own the best guess is every stop, so it's everyone who tapped anywhere.
        XCTAssertEqual(seed(for: S.maya)?.people, [S.noah, S.sam, S.ava, S.jo, S.leo])
        for person in [S.noah, S.sam, S.maya] {
            XCTAssertFalse(seed(for: person)?.people.contains(person) ?? true, "never themselves")
        }
    }

    func testOnlyTheFollowedOnesArePrePicked() throws {
        let noahs = try XCTUnwrap(seed(for: S.noah))
        XCTAssertEqual(noahs.prepickedIds, [S.sam, S.ava, S.jo, S.leo].map(\.id), "Noah follows all four")
        let sams = try XCTUnwrap(seed(for: S.sam))
        XCTAssertEqual(sams.people, [S.noah, S.ava, S.jo, S.leo])
        XCTAssertEqual(sams.prepickedIds, [S.noah.id, S.ava.id], "Sam follows Noah and Ava; Jo and Leo are faces to tap")
        XCTAssertEqual(CrawlConversion.prepicked(from: sams), [S.noah, S.ava])
        XCTAssertEqual(CrawlConversion.prepicked(from: sams, alreadyTagged: [S.noah.id.uppercased()]), [S.ava])
        // It's the existing rule, not a new one.
        XCTAssertEqual(sams.prepickedIds, PlanJoinRules.preselected(joinedIds: sams.people.map(\.id),
                                                                    followedIds: world.follows[S.sam.id], alreadyTagged: []))
        // Who they follow isn't known: nobody is picked for them.
        let unknown = CrawlConversion.seed(for: S.sam.id, plan: S.westVillage, live: world.live[S.westVillageId],
                                           roster: world.roster(of: S.westVillageId), follows: nil, now: morning)
        XCTAssertEqual(unknown?.people, [S.noah, S.ava, S.jo, S.leo])
        XCTAssertEqual(unknown?.prepickedIds, [])
    }

    func testOnABarsCrawlOnlyFriendsAreOffered() throws {
        // Juniper Room's Thursday Crawl, the morning after, with four taps at the first bar.
        let after = S.at(22, 10)
        var changed = S.world(now: after)
        changed.live[S.juniperId] = CrawlLiveState(phase: .over, since: S.at(22, 0, 30), checkIns: [S.noah, S.sam, S.jordan, S.nia].map {
            CrawlCheckIn(personId: $0.id, stopId: "s1", at: S.at(21, 19, 5))
        })
        let sams = try XCTUnwrap(seed(for: S.sam, plan: S.juniper, in: changed, now: after))
        XCTAssertEqual(sams.stops.map(\.place.name), ["Juniper Room"])
        XCTAssertEqual(sams.people, [S.noah], "Jordan and Nia tapped too, and Sam doesn't follow them")
        XCTAssertEqual(seed(for: S.jordan, plan: S.juniper, in: changed, now: after)?.people, [S.nia])
        // Whoever set it up sees what the bar sees plus friends: the one value.
        XCTAssertEqual(CrawlVisibility.organizerOfABarsCrawlSees, .asTheBar)
        XCTAssertEqual(seed(for: S.noah, plan: S.juniper, in: changed, now: after)?.people, [S.sam])
        XCTAssertEqual(seed(for: S.noah, plan: S.juniper, in: changed, now: after, rule: .everyone)?.people, [S.sam, S.jordan, S.nia])
        XCTAssertEqual(seed(for: S.sam, plan: S.juniper, in: changed, now: after, rule: .everyone)?.people, [S.noah],
                       "the other reading changes nothing for a guest")
        // With who they follow unknown, nobody is offered on a bar's crawl.
        let unknown = CrawlConversion.seed(for: S.sam.id, plan: S.juniper, live: changed.live[S.juniperId],
                                           roster: changed.roster(of: S.juniperId), follows: nil, now: after)
        XCTAssertEqual(unknown?.people, [])
    }

    // MARK: The night's date

    func testTheNightsDateIsTheEveningItStartedPastMidnightToo() throws {
        XCTAssertEqual(CrawlConversion.nightDate(of: S.westVillage), "2027-01-16")
        XCTAssertEqual(seed(for: S.noah)?.nightDate, "2027-01-16", "though it ended at 1:10 AM on the 17th")
        // The crawl's own time zone decides, wherever the phone is.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(CrawlConversion.nightDate(of: S.westVillage), "2027-01-16")
        XCTAssertEqual(CrawlConversion.nightDate(of: S.westVillage, calendar: tokyo), "2027-01-17", "only when a calendar is passed in")

        // A crawl that starts at half past midnight belongs to the evening before.
        let late = copy(S.westVillage, id: "late", movedBy: 4.5)
        XCTAssertEqual(S.calendar.component(.day, from: late.startsAt), 17)
        XCTAssertEqual(CrawlConversion.nightDate(of: late), "2027-01-16")
        var changed = world
        changed.plans.append(late)
        changed.rosters["late"] = changed.rosters[S.westVillageId]
        let mayas = try XCTUnwrap(seed(for: S.maya, plan: late, in: changed, now: S.at(17, 12)))
        XCTAssertEqual(mayas.nightDate, "2027-01-16")
        XCTAssertEqual(mayas.stops.map(\.minutes), [30, 105, 180, 255], "minutes after midnight, as the log keeps them")
    }

    func testATapAfterMidnightKeepsItsOwnMinute() throws {
        var changed = world
        changed.live[S.westVillageId]?.checkIns.append(CrawlCheckIn(personId: S.leo.id, stopId: "s4", at: S.at(17, 0, 20)))
        let leos = try XCTUnwrap(seed(for: S.leo, in: changed))
        XCTAssertEqual(leos.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertEqual(leos.stops.map(\.minutes), [20 * 60 + 20, 21 * 60 + 25, 20])
        XCTAssertEqual(leos.nightDate, "2027-01-16")
        XCTAssertEqual(CrawlConversion.minutes(of: S.at(17, 0, 0), calendar: S.calendar), 0)
        XCTAssertEqual(CrawlConversion.minutes(of: S.at(16, 23, 59), calendar: S.calendar), 1439)
    }

    // MARK: The morning's pick

    func testEveryCrawlSomeoneWentOnHasASeedUntilItIsGone() {
        XCTAssertEqual(CrawlConversion.seeds(for: S.noah.id, in: world, now: morning).map(\.crawlId), [S.westVillageId],
                       "the other three haven't happened yet")
        XCTAssertEqual(CrawlConversion.seeds(for: S.ben.id, in: world, now: morning), [])
        XCTAssertEqual(CrawlConversion.seeds(for: S.noah.id, in: world, now: morning).first, seed(for: S.noah))
        // Two days after it started it's gone, and so is its seed.
        let monday = S.at(18, 19, 59)
        XCTAssertEqual(CrawlConversion.seeds(for: S.noah.id, in: S.world(now: monday), now: monday).count, 1)
        let gone = S.at(18, 20, 0)
        XCTAssertEqual(CrawlConversion.seeds(for: S.noah.id, in: S.world(now: gone), now: gone), [])
    }

    func testNeverTonightsAndOnlyThatEvenings() throws {
        let seeds = CrawlConversion.seeds(for: S.noah.id, in: world, now: morning)
        XCTAssertEqual(CrawlConversion.morning(for: "2027-01-16", from: seeds, today: "2027-01-17")?.crawlId, S.westVillageId)
        XCTAssertEqual(CrawlConversion.morning(for: "2027-01-16T00:00:00Z", from: seeds, today: "2027-01-18")?.crawlId, S.westVillageId)
        XCTAssertNil(CrawlConversion.morning(for: "2027-01-16", from: seeds, today: "2027-01-16"),
                     "at 2 AM the day hasn't turned yet (`WeekRhythm.dayStartHour`): never tonight's")
        XCTAssertNil(CrawlConversion.morning(for: "2027-01-15", from: seeds, today: "2027-01-17"), "another evening")
        XCTAssertNil(CrawlConversion.morning(for: "2027-01-17", from: seeds, today: "2027-01-17"))
        XCTAssertNil(CrawlConversion.morning(for: "2027-01-16", from: [], today: "2027-01-17"))
    }

    func testWithTwoForOneEveningItIsTheOneTheyTappedInAt() throws {
        // An earlier crawl the same evening that Noah was also going on, and never tapped at.
        let early = copy(S.westVillage, id: "early", name: "An Early One", movedBy: -3)
        var changed = world
        changed.plans.insert(early, at: 0)
        changed.rosters["early"] = changed.rosters[S.westVillageId]
        let noahs = CrawlConversion.seeds(for: S.noah.id, in: changed, now: morning)
        XCTAssertEqual(noahs.map(\.title), ["West Village Winter Crawl", "An Early One"], "the one he tapped in at comes first")
        XCTAssertEqual(CrawlConversion.morning(for: "2027-01-16", from: noahs, today: "2027-01-17")?.title, "West Village Winter Crawl")
        // Maya tapped at neither: the earlier one.
        let mayas = CrawlConversion.seeds(for: S.maya.id, in: changed, now: morning)
        XCTAssertEqual(mayas.map(\.title), ["An Early One", "West Village Winter Crawl"])
        // And a newer evening comes before an older one.
        let next = copy(S.westVillage, id: "next", name: "The Night After", movedBy: 24)
        changed.plans.append(next)
        changed.rosters["next"] = changed.rosters[S.westVillageId]
        let later = S.at(18, 12)
        XCTAssertEqual(CrawlConversion.seeds(for: S.noah.id, in: changed, now: later).map(\.nightDate),
                       ["2027-01-17", "2027-01-16", "2027-01-16"])
    }

    // MARK: Nothing is saved

    func testASeedIsOnlyWhatALogOpensWith() throws {
        let before = world
        _ = CrawlConversion.seeds(for: S.noah.id, in: before, now: morning)
        XCTAssertEqual(before, world, "making a seed changes nothing")
        XCTAssertEqual(before.nights, [:], "and nobody has a night until they save one themselves")
        // The seed survives being written down, pre-picks and all.
        let noahs = try XCTUnwrap(seed(for: S.noah))
        XCTAssertEqual(try JSONDecoder().decode(CrawlNightSeed.self, from: JSONEncoder().encode(noahs)), noahs)
    }
}
