import XCTest
@testable import LoreCore

/// The words for joining: no number in anything a guest reads but the room itself, and every state
/// has its lines. docs/universe/bar-crawls.md, section 3 (G1, G5, G8) and Part 3.
final class CrawlRSVPCopyTests: XCTestCase {

    private typealias S = CrawlSeed

    private let before = CrawlSeed.Moment.weekBefore.date
    private let world = CrawlSeed.world(at: .weekBefore)
    /// Someone who's on none of the seed's crawls. (Everyone in the seed is on Juniper Room's.)
    private let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")

    private func see(_ plan: CrawlPlan, as person: CrawlPerson?, at now: Date? = nil, in world: CrawlWorld? = nil) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world ?? self.world, for: person.map { .person($0.id) } ?? .signedOut,
                                               now: now ?? before))
    }

    private func join(_ plan: CrawlPlan, as person: CrawlPerson?, at now: Date? = nil, in world: CrawlWorld? = nil, rsvp: Bool = true,
                      movedUp: Bool = false, band: Int? = nil) throws -> CrawlJoinContent {
        CrawlJoinContent(try see(plan, as: person, at: now, in: world), now: now ?? before, rsvp: rsvp, signedIn: person != nil,
                         ageBandLowerBound: band, movedUp: movedUp)
    }

    /// The seed with one person's place on a crawl changed.
    private func world(_ crawlId: String, _ person: CrawlPerson, is status: CrawlRSVPStatus) -> CrawlWorld {
        var world = self.world
        var roster = world.roster(of: crawlId)
        if let i = roster.rsvps.firstIndex(where: { $0.person.id == person.id }) {
            roster.rsvps[i].status = status
        } else {
            roster.rsvps.append(CrawlRSVP(person: person, status: status, order: roster.nextOrder))
        }
        world.rosters[crawlId] = roster
        return world
    }

    private func everyLine(_ c: CrawlJoinContent) -> [String] {
        [c.room, c.button, c.answer, c.line, c.leave, c.whoSees, c.quiet].compactMap { $0 }
    }

    // MARK: Every state has its lines

    func testNotOnItYet() throws {
        // A link crawl with room.
        let open = try join(S.westVillage, as: S.ben)
        XCTAssertEqual(open.button, "I'm in")
        XCTAssertEqual(open.tap, .ask)
        XCTAssertTrue(open.needs21, "the seed's crawls all ask")
        XCTAssertNil(open.room, "no cap, so nothing to say about room")
        XCTAssertNil(open.line)
        XCTAssertNil(open.answer)
        XCTAssertNil(open.leave, "nothing to leave yet")
        XCTAssertEqual(open.whoSees, "People going see that you're in. The bars on the route see how many are coming, never who.")

        // Full: the waitlist.
        let full = try join(S.juniper, as: kit)
        XCTAssertEqual(full.room, "Room for 12")
        XCTAssertEqual(full.button, "Join the waitlist")
        XCTAssertEqual(full.line, "If a spot opens, you're in.")
        XCTAssertEqual(full.whoSees, "Friends who are going see that you're in. The bars on the route see how many are coming, never who.",
                       "on a bar's crawl, who's in is friends only")

        // Ask to join.
        let ask = try join(S.birthday, as: S.sam)
        XCTAssertEqual(ask.room, "Room for 8")
        XCTAssertEqual(ask.button, "Ask to join")
        XCTAssertNil(ask.line)
        XCTAssertEqual(ask.whoSees,
                       "The host sees that you asked, and people going see that you're in. The bars on the route see how many are coming, never who.")

        // Someone who left sees what anyone with the link does.
        XCTAssertEqual(try join(S.westVillage, as: S.sam, in: world(S.westVillageId, S.sam, is: .left)).button, "I'm in")
    }

    func testTwentyOneAndOverIsAskedOnlyWhenItHasntBeenAnswered() throws {
        XCTAssertTrue(try join(S.westVillage, as: S.ben).needs21)
        XCTAssertFalse(try join(S.westVillage, as: S.ben, band: 21).needs21, "their age band answers for them")
        XCTAssertTrue(try join(S.westVillage, as: S.ben, band: 18).needs21)
        // Back after leaving: the yes they gave is kept (the seed's people all said so).
        XCTAssertFalse(try join(S.westVillage, as: S.sam, in: world(S.westVillageId, S.sam, is: .left)).needs21)
        var world = self.world
        world.plans[0].asks21 = false
        XCTAssertFalse(try join(world.plans[0], as: S.ben, in: world).needs21, "a crawl that doesn't ask")
        XCTAssertEqual(CrawlRSVPCopy.over21Title, "This crawl is 21 and over.")
        XCTAssertEqual(CrawlRSVPCopy.over21Confirm, "I'm 21 or older")
        XCTAssertEqual(CrawlRSVPCopy.notNow, "Not now")
    }

    func testGoing() throws {
        let c = try join(S.westVillage, as: S.sam)
        XCTAssertEqual(c.answer, "You're in")
        XCTAssertEqual(c.leave, "Can't make it")
        XCTAssertNil(c.button)
        XCTAssertNil(c.line)
        XCTAssertNil(c.whoSees, "that's for before the first tap")
        // A spot opened since this phone last read it: said once, in place of "You're in".
        XCTAssertEqual(try join(S.westVillage, as: S.sam, movedUp: true).answer, "A spot opened. You're in.")
        // Through the night, leaving stays possible.
        let tonight = S.Moment.atStopTwo.date
        let night = try join(S.westVillage, as: S.sam, at: tonight, in: S.world(now: tonight))
        XCTAssertEqual(night.answer, "You're in")
        XCTAssertEqual(night.leave, "Can't make it")
    }

    func testWaiting() throws {
        let next = try join(S.juniper, as: S.morgan)
        XCTAssertEqual(next.answer, "You're next")
        XCTAssertEqual(next.line, "If a spot opens, you're in.")
        XCTAssertEqual(next.leave, "Can't make it")
        XCTAssertEqual(next.room, "Room for 12")
        XCTAssertNil(next.button)
        let later = try join(S.juniper, as: S.ben)
        XCTAssertEqual(later.answer, "You're on the waitlist", "words, never a place in line")
        XCTAssertEqual(later.line, "If a spot opens, you're in.")
        // "A spot opened" is only ever said to someone who's in.
        XCTAssertEqual(try join(S.juniper, as: S.ben, movedUp: true).answer, "You're on the waitlist")
    }

    func testAskedAndANoReadTheSame() throws {
        let asked = try join(S.birthday, as: S.theo)
        XCTAssertEqual(asked.answer, "Asked to join")
        XCTAssertEqual(asked.line, "You're in once Jo says yes.")
        XCTAssertEqual(asked.leave, "Can't make it")
        XCTAssertNil(asked.button)
        // The host said no: every word is the same (G8).
        let no = try join(S.birthday, as: S.theo, in: world(S.birthdayId, S.theo, is: .turnedDown))
        XCTAssertEqual(no, asked)
        XCTAssertEqual(CrawlRSVPCopy.askedLine(.bar(S.juniperRoom)), "You're in once the host says yes.")
    }

    func testOnceItHasStartedTheListIsClosed() throws {
        let night = S.at(21, 19, 30)   // Juniper Room's crawl started at 7
        for person in [kit, S.morgan] {
            let c = try join(S.juniper, as: person, at: night, in: S.world(now: night))
            XCTAssertEqual(c.quiet, "This crawl is under way.", person.name)
            XCTAssertNil(c.button, person.name)
            XCTAssertNil(c.answer, "someone who was waiting isn't left reading that they still are")
            XCTAssertNil(c.leave)
        }
        let birthdayNight = S.at(29, 21)
        let asked = try join(S.birthday, as: S.theo, at: birthdayNight, in: S.world(now: birthdayNight))
        XCTAssertEqual(asked.quiet, "This crawl is under way.", "asked, and never answered: it closes for them like any other")
        XCTAssertNil(asked.answer)
    }

    func testTakenOffOverAndCalledOff() throws {
        let off = try join(S.westVillage, as: S.sam, in: world(S.westVillageId, S.sam, is: .takenOff))
        XCTAssertEqual(off.quiet, "This crawl isn't open to join any more.", "quiet, and final")
        XCTAssertNil(off.button)
        XCTAssertNil(off.leave)
        // Over, or called off: the page says so itself, and this says nothing.
        let morning = S.Moment.morningAfter.date
        XCTAssertTrue(try join(S.westVillage, as: S.sam, at: morning, in: S.world(now: morning)).isEmpty)
        var cancelled = world
        cancelled.plans[0].cancelledAt = before
        XCTAssertTrue(try join(cancelled.plans[0], as: S.sam, in: cancelled).isEmpty)
        // The host's own page has its own row.
        XCTAssertTrue(try join(S.westVillage, as: S.noah).isEmpty)
    }

    func testNobodySignedInSeesTheRoomAndNothingToTap() throws {
        let c = try join(S.juniper, as: nil)
        XCTAssertEqual(c.room, "Room for 12")
        XCTAssertNil(c.button)
        XCTAssertNil(c.whoSees)
        XCTAssertTrue(try join(S.westVillage, as: nil).isEmpty, "no cap, so nothing at all")
    }

    func testWithTheFlagOffItIsThePlainYesOfANightPeopleCanJoin() throws {
        // No cap, no waitlist, no 21 and over, no asking: whatever the crawl was saved with.
        for (plan, person) in [(S.westVillage, S.ben), (S.juniper, kit), (S.juniper, S.morgan), (S.birthday, S.sam), (S.birthday, S.theo)] {
            let c = try join(plan, as: person, rsvp: false)
            XCTAssertEqual(c.button, "I'm in", "\(plan.name), \(person.name)")
            XCTAssertEqual(c.tap, .joinPlainly)
            XCTAssertFalse(c.needs21)
            XCTAssertNil(c.room)
            XCTAssertNil(c.line)
            XCTAssertNil(c.answer)
        }
        let going = try join(S.westVillage, as: S.sam, rsvp: false)
        XCTAssertEqual(going.answer, "You're in")
        XCTAssertEqual(going.leave, "Can't make it")
        XCTAssertTrue(try join(S.westVillage, as: S.noah, rsvp: false).isEmpty, "the host has nothing to join")
        XCTAssertTrue(try join(S.westVillage, as: nil, rsvp: false).isEmpty)
        XCTAssertTrue(CrawlHostJoinContent(try see(S.westVillage, as: S.noah), now: before, rsvp: false).isEmpty)
    }

    // MARK: No number in anything a guest reads

    func testNothingAGuestReadsCountsPeople() throws {
        var lines: [String] = [CrawlRSVPCopy.imIn, CrawlRSVPCopy.askToJoin, CrawlRSVPCopy.joinWaitlist, CrawlRSVPCopy.youreIn,
                               CrawlRSVPCopy.onWaitlist, CrawlRSVPCopy.youreNext, CrawlRSVPCopy.asked, CrawlRSVPCopy.movedUp,
                               CrawlRSVPCopy.cantMakeIt, CrawlRSVPCopy.waitlistLine, CrawlRSVPCopy.underWay, CrawlRSVPCopy.notOpen,
                               CrawlRSVPCopy.failed, CrawlRSVPCopy.notNow]
        lines += [S.westVillage, S.juniper, S.birthday].map(CrawlRSVPCopy.whoSees)
        lines += [CrawlHost.person(S.jo), .bar(S.juniperRoom)].map(CrawlRSVPCopy.askedLine)
        let outcomes: [CrawlRSVPOutcome] = [.going, .waitlisted(isNext: true), .waitlisted(isNext: false), .asked, .needs21, .closed,
                                            .notOpen, .unchanged, .done]
        lines += outcomes.compactMap(CrawlRSVPCopy.line)
        for line in lines {
            XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\"\(line)\" has a number in it")
        }
        // The only numbers are the age the crawl asks for, and the room: a fact about the night, said once.
        XCTAssertEqual(CrawlRSVPCopy.over21Title.filter(\.isNumber), "21")
        XCTAssertEqual(CrawlRSVPCopy.over21Confirm.filter(\.isNumber), "21")
        XCTAssertEqual(CrawlRSVPCopy.room(12), "Room for 12")

        // And the same for every state of every seed crawl, for everyone in the seed, at every moment.
        var states = 0
        for moment in S.Moment.allCases + [nil] {
            let now = moment?.date ?? S.at(21, 19, 30)
            let world = S.world(now: now)
            for plan in world.plans {
                for person in S.people.map(Optional.some) + [nil] {
                    for movedUp in [false, true] {
                        let c = try join(plan, as: person, at: now, in: world, movedUp: movedUp)
                        for line in everyLine(c) where line != c.room {
                            XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\(plan.name), \(person?.name ?? "signed out"): \"\(line)\"")
                        }
                        if let room = c.room { XCTAssertEqual(room, "Room for \(plan.spotCap ?? -1)") }
                        XCTAssertFalse(c.button != nil && c.answer != nil, "a button or where you stand, never both")
                        XCTAssertEqual(c.button == nil, c.tap == nil)
                        if c.quiet != nil { XCTAssertNil(c.button); XCTAssertNil(c.answer); XCTAssertNil(c.leave) }
                        states += 1
                    }
                }
            }
        }
        XCTAssertEqual(states, 4 * 4 * 15 * 2)
    }

    func testTheRoomIsNeverHowManyAreLeft() throws {
        // Juniper Room's crawl has 12 of 12 going and two waiting: none of that is said, only the room.
        for person in [kit, S.morgan, S.ben, S.sam, S.dana] {
            let c = try join(S.juniper, as: person)
            XCTAssertEqual(c.room, "Room for 12", person.name)
            let text = everyLine(c).filter { $0 != c.room }.joined(separator: " ").lowercased()
            for word in ["left", "remaining", "only", "last", "full", "two", "twelve", "third", "second"] {
                XCTAssertFalse(text.contains(word), "\(person.name): \"\(word)\" in \"\(text)\"")
            }
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), person.name)
        }
    }

    // MARK: What came back, in one line

    func testTheLineForWhatCameBack() {
        XCTAssertEqual(CrawlRSVPCopy.line(for: .going), "You're in")
        XCTAssertEqual(CrawlRSVPCopy.line(for: .waitlisted(isNext: true)), "You're next")
        XCTAssertEqual(CrawlRSVPCopy.line(for: .waitlisted(isNext: false)), "You're on the waitlist")
        XCTAssertEqual(CrawlRSVPCopy.line(for: .asked), "Asked to join")
        XCTAssertEqual(CrawlRSVPCopy.line(for: .closed), "This crawl is under way.")
        XCTAssertEqual(CrawlRSVPCopy.line(for: .notOpen), "This crawl isn't open to join any more.")
        XCTAssertNil(CrawlRSVPCopy.line(for: .needs21), "the sheet asks; nothing is said")
        XCTAssertNil(CrawlRSVPCopy.line(for: .unchanged))
        XCTAssertNil(CrawlRSVPCopy.line(for: .done))
    }

    // MARK: The host

    func testTheHostsOwnRow() throws {
        let plain = CrawlHostJoinContent(try see(S.westVillage, as: S.noah), now: before, rsvp: true)
        XCTAssertEqual(plain.roster, "Who's coming")
        XCTAssertEqual(plain.room, "No limit on room")
        XCTAssertTrue(plain.canSetRoom)
        XCTAssertNil(plain.asked)

        let birthday = CrawlHostJoinContent(try see(S.birthday, as: S.jo), now: before, rsvp: true)
        XCTAssertEqual(birthday.room, "Room for 8")
        XCTAssertEqual(birthday.asked, "Someone's asked to join.", "two have, and it doesn't say how many")

        let bar = CrawlHostJoinContent(try see(S.juniper, as: S.noah), now: before, rsvp: true)
        XCTAssertEqual(bar.room, "Room for 12")
        XCTAssertNil(bar.asked, "a bar's crawl has nobody asking")

        // Once it has started the room is what it is. The list is still there to read.
        let tonight = S.Moment.atStopTwo.date
        let night = CrawlHostJoinContent(try see(S.westVillage, as: S.noah, at: tonight, in: S.world(now: tonight)), now: tonight, rsvp: true)
        XCTAssertEqual(night.roster, "Who's coming")
        XCTAssertFalse(night.canSetRoom)
        // Not the host, over, or called off: nothing.
        XCTAssertTrue(CrawlHostJoinContent(try see(S.westVillage, as: S.sam), now: before, rsvp: true).isEmpty)
        let morning = S.Moment.morningAfter.date
        XCTAssertTrue(CrawlHostJoinContent(try see(S.westVillage, as: S.noah, at: morning, in: S.world(now: morning)), now: morning, rsvp: true).isEmpty)
    }

    func testTheHostsListIsNamesInThreeGroupsWithNoTotals() throws {
        let list = CrawlRosterContent(try see(S.birthday, as: S.jo), now: before)
        XCTAssertEqual(list.title, "Who's coming")
        XCTAssertEqual(list.groups.map(\.title), ["Asked", "Going"], "who's waiting on the host comes first")
        XCTAssertEqual(list.groups[0].rows.map(\.person.firstName), ["Theo", "Dev"])
        XCTAssertTrue(list.groups[0].rows.allSatisfy { $0.canAnswer && $0.canTakeOff })
        XCTAssertEqual(list.groups[1].rows.map(\.person.firstName), ["Jo", "Noah", "Ava", "Leo", "Maya"])
        XCTAssertEqual(list.groups[1].rows.map(\.canTakeOff), [false, true, true, true, true], "the host's own place stays")
        XCTAssertTrue(list.groups[1].rows.allSatisfy { !$0.canAnswer })
        XCTAssertNil(list.headcount, "a number is for a bar")
        XCTAssertNil(list.privacy)
        XCTAssertNil(list.empty)
        XCTAssertEqual(list.fine, "Taking someone off is quiet. The link won't let them back on.")
        // No totals in the headers.
        for title in [CrawlRSVPCopy.going, CrawlRSVPCopy.waitlist, CrawlRSVPCopy.askedGroup, CrawlRSVPCopy.whosComing] {
            XCTAssertNil(title.rangeOfCharacter(from: .decimalDigits), title)
        }

        // A waitlist, on a person's crawl.
        var world = self.world
        world.plans[0].spotCap = 6
        world.rosters[S.westVillageId]?.rsvps.append(CrawlRSVP(person: S.jordan, status: .waitlisted, order: 7))
        let waiting = CrawlRosterContent(try see(world.plans[0], as: S.noah, in: world), now: before)
        XCTAssertEqual(waiting.groups.map(\.title), ["Going", "Waitlist"])
        XCTAssertEqual(waiting.groups[1].rows.map(\.person.firstName), ["Jordan"])
        XCTAssertTrue(waiting.groups[1].rows[0].canTakeOff)
        XCTAssertFalse(waiting.groups[1].rows[0].canAnswer, "one yes was enough: the waitlist needs no second")

        // Only the host on it.
        let mine = CrawlRosterContent(try see(S.eightStop, as: S.noah, in: self.world(S.eightStopId, S.sam, is: .left)), now: before)
        XCTAssertEqual(mine.groups.map(\.title), ["Going"])
        XCTAssertEqual(mine.empty, "Nobody else yet.")
        XCTAssertNil(mine.fine)

        // Once the crawl starts there's no yes or no left to give. Taking someone off stays.
        let night = S.at(29, 21)
        let late = CrawlRosterContent(try see(S.birthday, as: S.jo, at: night, in: S.world(now: night)), now: night)
        XCTAssertTrue(late.groups[0].rows.allSatisfy { !$0.canAnswer && $0.canTakeOff })
    }

    func testOnABarsCrawlTheHostsListIsFriendsAndTheNumberTheBarGets() throws {
        // The host-visibility rule, as built: `CrawlVisibility.organizerOfABarsCrawlSees`.
        XCTAssertEqual(CrawlVisibility.organizerOfABarsCrawlSees, .asTheBar)
        let list = CrawlRosterContent(try see(S.juniper, as: S.noah), now: before)
        XCTAssertEqual(list.groups.map(\.title), ["Going"], "never who asked, never who's waiting")
        XCTAssertEqual(list.groups[0].rows.map(\.person.firstName), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"], "the friends Noah follows")
        XCTAssertEqual(list.headcount, "12 are coming")
        XCTAssertEqual(list.privacy, "On a bar's crawl, who's coming stays private. You see the friends you follow, and the number the bar sees.")
        XCTAssertNil(list.empty)
        XCTAssertEqual(CrawlRSVPCopy.headcount(1), "1 is coming")
        XCTAssertEqual(CrawlRSVPCopy.headcount(0), "0 are coming")
        // Neither Morgan nor Ben, who are waiting, is anywhere in it.
        let names = list.groups.flatMap(\.rows).map(\.person.name)
        XCTAssertFalse(names.contains("Morgan Vale"))
        XCTAssertFalse(names.contains("Ben"))
    }

    func testTheWordsForTheHostsButtons() {
        XCTAssertEqual(CrawlRSVPCopy.yes, "Yes")
        XCTAssertEqual(CrawlRSVPCopy.notThisTime, "Not this time")
        XCTAssertEqual(CrawlRSVPCopy.yesLabel("Theo"), "Yes to Theo")
        XCTAssertEqual(CrawlRSVPCopy.notThisTimeLabel("Theo"), "Not this time, Theo")
        XCTAssertEqual(CrawlRSVPCopy.takeOffLabel("Theo"), "Take Theo off the crawl")
        XCTAssertEqual(CrawlRSVPCopy.roomTitle, "Room for")
        XCTAssertEqual(CrawlRSVPCopy.noLimit, "No limit")
        XCTAssertEqual(CrawlRSVPCopy.roomFloor, "It can't go under who's already going.")
    }
}
