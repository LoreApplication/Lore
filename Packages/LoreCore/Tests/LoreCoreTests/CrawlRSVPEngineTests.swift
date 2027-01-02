import XCTest
@testable import LoreCore

/// Who's coming: one test per rule in docs/universe/bar-crawls.md, section 5.6, by name. Then the
/// plain yes for while the flag is off, the cap's own rules, and the page's first look.
final class CrawlRSVPEngineTests: XCTestCase {

    private typealias S = CrawlSeed

    /// Six days before the crawl (Sat Jan 16 2027, 8 PM in New York).
    private let before = CrawlSeed.at(10, 12)
    private let start = CrawlSeed.at(16, 20)
    private let night = CrawlSeed.at(16, 21, 30)

    /// A crawl being acted on, one action after another.
    private struct Table {
        var plan: CrawlPlan
        var roster: CrawlRoster
        var events: [CrawlRSVPEvent] = []

        @discardableResult
        mutating func act(_ action: CrawlRSVPAction, at now: Date) -> CrawlRSVPOutcome {
            let result = CrawlRSVPEngine.apply(action, to: roster, plan: plan, now: now)
            plan = CrawlRSVPEngine.plan(plan, after: action, outcome: result.outcome)
            roster = result.roster
            events = result.events
            return result.outcome
        }

        var going: [String] { roster.going.map(\.person.firstName) }
        var waiting: [String] { roster.waitlist.map(\.person.firstName) }
        var asked: [String] { roster.asked.map(\.person.firstName) }
        func status(_ person: CrawlPerson) -> CrawlRSVPStatus? { roster.rsvp(for: person.id)?.status }
    }

    /// Noah's crawl, with only Noah on it.
    private func table(cap: Int? = nil, access: CrawlAccess = .link, asks21: Bool = true, bar: Bool = false) -> Table {
        var plan = S.westVillage
        plan.spotCap = cap
        plan.access = access
        plan.asks21 = asks21
        if bar { plan.host = .bar(S.juniperRoom) }
        return Table(plan: plan, roster: CrawlRoster(rsvps: [CrawlRSVP(person: S.noah, status: .going, order: 1, confirmed21At: before)]))
    }

    private func ask(_ person: CrawlPerson, yes: Bool = true, via: CrawlRSVP.Via = .app) -> CrawlRSVPAction {
        .ask(person, confirmed21: yes, via: via)
    }

    private let noah = CrawlSeed.noah.id

    // MARK: The nine rules

    func testRule1TwentyOneAndOverComesFirst() {
        var t = table()
        let asIs = t.roster
        XCTAssertEqual(t.act(ask(S.sam, yes: false), at: before), .needs21)
        XCTAssertEqual(t.roster, asIs, "and changes nothing")
        XCTAssertEqual(t.act(ask(S.sam), at: before), .going)
        XCTAssertEqual(t.roster.rsvp(for: S.sam.id)?.confirmed21At, before, "kept as a time")
        XCTAssertEqual(t.roster.rsvp(for: S.sam.id)?.via, .app)

        // An ask-to-join crawl asks first too: the host is never sent an ask from someone who hasn't said so.
        var approval = table(access: .approval)
        XCTAssertEqual(approval.act(ask(S.sam, yes: false), at: before), .needs21)
        XCTAssertEqual(approval.asked, [])

        // A crawl that doesn't ask keeps nothing about it.
        var open = table(asks21: false)
        XCTAssertEqual(open.act(ask(S.sam, yes: false), at: before), .going)
        XCTAssertNil(open.roster.rsvp(for: S.sam.id)?.confirmed21At)

        // The yes is kept with their row: back after leaving, they aren't asked twice.
        t.act(.leave(personId: S.sam.id), at: before)
        XCTAssertEqual(t.act(ask(S.sam, yes: false), at: S.at(11, 9)), .going)
        XCTAssertEqual(t.roster.rsvp(for: S.sam.id)?.confirmed21At, before, "the first yes, not a new one")
    }

    func testRule2ALinkCrawlIsGoingWhileTheresRoomAndWaitlistedAfter() {
        var t = table(cap: 3)
        XCTAssertEqual(t.act(ask(S.sam), at: before), .going)
        XCTAssertEqual(t.act(ask(S.ava), at: before), .going)
        XCTAssertEqual(t.act(ask(S.jo), at: before), .waitlisted(isNext: true))
        XCTAssertEqual(t.act(ask(S.leo), at: before), .waitlisted(isNext: false))
        XCTAssertEqual(t.going, ["Noah", "Sam", "Ava"])
        XCTAssertEqual(t.waiting, ["Jo", "Leo"])
        XCTAssertEqual(t.events, [], "nobody moved: they were never let on")

        var noCap = table()
        for person in [S.sam, S.ava, S.jo, S.leo, S.maya] { XCTAssertEqual(noCap.act(ask(person), at: before), .going) }
        XCTAssertEqual(noCap.going.count, 6)

        // Someone with no account, from the web page: the same rules.
        var web = table(cap: 2)
        let kit = CrawlPerson(id: "web-1", name: "Kit")
        XCTAssertEqual(web.act(ask(kit, via: .web), at: before), .going)
        XCTAssertEqual(web.roster.rsvp(for: "web-1")?.via, .web)
        XCTAssertNil(web.roster.rsvp(for: "web-1")?.person.userId)
        XCTAssertEqual(web.act(ask(S.sam), at: before), .waitlisted(isNext: true))
    }

    func testRule3AnAskToJoinCrawlWaitsForTheHost() {
        var t = table(cap: 3, access: .approval)
        XCTAssertEqual(t.act(ask(S.sam), at: before), .asked)
        XCTAssertEqual(t.act(ask(S.ava), at: before), .asked)
        XCTAssertEqual(t.act(ask(S.jo), at: before), .asked)
        XCTAssertEqual(t.going, ["Noah"], "asking isn't being on it")
        XCTAssertEqual(t.asked, ["Sam", "Ava", "Jo"])

        XCTAssertEqual(t.act(.approve(personId: S.ava.id, by: noah), at: before), .going)
        XCTAssertEqual(t.act(.approve(personId: S.sam.id, by: noah), at: before), .going)
        XCTAssertEqual(t.going, ["Noah", "Sam", "Ava"], "in the order they asked")
        // One yes is enough: with no room they wait, and move up without a second yes.
        XCTAssertEqual(t.act(.approve(personId: S.jo.id, by: noah), at: before), .waitlisted(isNext: true))
        XCTAssertEqual(t.asked, [])
        XCTAssertEqual(t.act(.leave(personId: S.sam.id), at: before), .done)
        XCTAssertEqual(t.going, ["Noah", "Ava", "Jo"])
        XCTAssertEqual(t.events, [.movedUp(personId: S.jo.id)])

        // The host's no is silent: the asker's own asking again changes nothing, so it reads the same to them.
        XCTAssertEqual(t.act(ask(S.leo), at: before), .asked)
        XCTAssertEqual(t.act(.turnDown(personId: S.leo.id, by: noah), at: before), .done)
        XCTAssertEqual(t.status(S.leo), .turnedDown)
        XCTAssertEqual(t.asked, [], "off the host's list")
        XCTAssertEqual(t.act(ask(S.leo), at: before), .unchanged)
        XCTAssertEqual(t.status(S.leo), .turnedDown)
        XCTAssertEqual(t.act(.approve(personId: S.leo.id, by: noah), at: before), .unchanged, "the no stands")

        // Only the host answers.
        XCTAssertEqual(t.act(ask(S.maya), at: before), .asked)
        XCTAssertEqual(t.act(.approve(personId: S.maya.id, by: S.ava.id), at: before), .notOpen)
        XCTAssertEqual(t.act(.approve(personId: S.maya.id, by: S.maya.id), at: before), .notOpen)
        XCTAssertEqual(t.act(.turnDown(personId: S.maya.id, by: S.ava.id), at: before), .notOpen)
        XCTAssertEqual(t.asked, ["Maya"])
        // And a yes to someone who isn't asking is nothing.
        XCTAssertEqual(t.act(.approve(personId: S.ava.id, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.act(.approve(personId: S.dev.id, by: noah), at: before), .unchanged)
    }

    func testRule4MovingUpIsAutomatic() {
        // Someone leaves.
        var t = table(cap: 2)
        t.act(ask(S.sam), at: before)
        t.act(ask(S.ava), at: before)
        t.act(ask(S.jo), at: before)
        t.act(ask(S.leo), at: before)
        XCTAssertEqual(t.waiting, ["Ava", "Jo", "Leo"])
        XCTAssertEqual(t.act(.leave(personId: S.sam.id), at: before), .done)
        XCTAssertEqual(t.going, ["Noah", "Ava"], "the one who's waited longest")
        XCTAssertEqual(t.waiting, ["Jo", "Leo"])
        XCTAssertEqual(t.events, [.movedUp(personId: S.ava.id)])

        // Someone is taken off.
        XCTAssertEqual(t.act(.takeOff(personId: S.ava.id, by: noah), at: before), .done)
        XCTAssertEqual(t.going, ["Noah", "Jo"])
        XCTAssertEqual(t.events, [.movedUp(personId: S.jo.id)])

        // The cap is raised: as many as there's room for, in order.
        t.act(ask(S.maya), at: before)
        t.act(ask(S.theo), at: before)
        XCTAssertEqual(t.waiting, ["Leo", "Maya", "Theo"])
        XCTAssertEqual(t.act(.setCap(4, by: noah), at: before), .done)
        XCTAssertEqual(t.plan.spotCap, 4)
        XCTAssertEqual(t.going, ["Noah", "Jo", "Leo", "Maya"])
        XCTAssertEqual(t.waiting, ["Theo"])
        XCTAssertEqual(t.events, [.movedUp(personId: S.leo.id), .movedUp(personId: S.maya.id)])

        // The cap is taken away: everyone.
        XCTAssertEqual(t.act(.setCap(nil, by: noah), at: before), .done)
        XCTAssertNil(t.plan.spotCap)
        XCTAssertEqual(t.waiting, [])
        XCTAssertEqual(t.events, [.movedUp(personId: S.theo.id)])

        // Someone waiting leaves: nobody moves, and the line closes up.
        var line = table(cap: 2)
        line.act(ask(S.sam), at: before)
        line.act(ask(S.ava), at: before)
        line.act(ask(S.jo), at: before)
        XCTAssertEqual(line.act(.leave(personId: S.ava.id), at: before), .done)
        XCTAssertEqual(line.events, [])
        XCTAssertEqual(line.waiting, ["Jo"])
        XCTAssertEqual(line.act(ask(S.leo), at: before), .waitlisted(isNext: false), "Jo is next now")
    }

    func testRule5LoweringTheCapNeverTakesAnyoneOff() {
        var t = table(cap: 5)
        t.act(ask(S.sam), at: before)
        t.act(ask(S.ava), at: before)
        XCTAssertEqual(t.act(.setCap(2, by: noah), at: before), .unchanged, "three are going")
        XCTAssertEqual(t.plan.spotCap, 5)
        XCTAssertEqual(t.going, ["Noah", "Sam", "Ava"])
        XCTAssertEqual(t.act(.setCap(3, by: noah), at: before), .done, "down to who's going is fine")
        XCTAssertEqual(t.plan.spotCap, 3)
        XCTAssertEqual(t.going, ["Noah", "Sam", "Ava"])
        XCTAssertEqual(t.act(ask(S.jo), at: before), .waitlisted(isNext: true))
        // Nothing moves up until there's room.
        XCTAssertEqual(t.act(.setCap(3, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.waiting, ["Jo"])
        // Room is for 2 to 60.
        XCTAssertEqual(t.act(.setCap(1, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.act(.setCap(61, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.act(.setCap(0, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.plan.spotCap, 3)
        // Only the host sets it.
        XCTAssertEqual(t.act(.setCap(10, by: S.sam.id), at: before), .notOpen)
        XCTAssertEqual(t.plan.spotCap, 3)
        // The draft says the same of a cap under who's going.
        var draft = CrawlDraft(changing: t.plan)
        draft.spotCap = 2
        XCTAssertEqual(draft.problems(legs: t.plan.legs, going: t.roster.going.count), [.capBelowGoing(cap: 2, going: 3)])
    }

    func testRule6TheHostHasAPlaceAndCounts() {
        var t = table(cap: 2)
        XCTAssertEqual(t.going, ["Noah"])
        XCTAssertEqual(t.act(ask(S.sam), at: before), .going)
        XCTAssertEqual(t.act(ask(S.ava), at: before), .waitlisted(isNext: true), "room for 2 is the host and one more")
        // The host's place is theirs: a crawl is called off, not left.
        XCTAssertEqual(t.act(.leave(personId: noah), at: before), .unchanged)
        XCTAssertEqual(t.act(.takeOff(personId: noah, by: noah), at: before), .unchanged)
        XCTAssertEqual(t.act(ask(S.noah), at: before), .unchanged)
        XCTAssertEqual(t.going, ["Noah", "Sam"])
        XCTAssertEqual(t.events, [])
    }

    func testRule7LeftAndBackTakenOffAndAskingTwice() {
        var t = table(cap: 2)
        t.act(ask(S.sam), at: before)
        t.act(ask(S.ava), at: before)
        t.act(ask(S.jo), at: before)
        // Asking twice is nothing, going or waiting.
        XCTAssertEqual(t.act(ask(S.sam), at: before), .unchanged)
        XCTAssertEqual(t.act(ask(S.ava), at: before), .unchanged)
        XCTAssertEqual(t.roster.rsvps.map(\.order), [1, 2, 3, 4])

        // Left and back: a new place, at the back of the line.
        XCTAssertEqual(t.act(.leave(personId: S.ava.id), at: before), .done)
        XCTAssertEqual(t.status(S.ava), .left)
        XCTAssertEqual(t.act(.leave(personId: S.ava.id), at: before), .unchanged, "nothing left to leave")
        XCTAssertEqual(t.act(ask(S.ava), at: before), .waitlisted(isNext: false))
        XCTAssertEqual(t.waiting, ["Jo", "Ava"])
        XCTAssertEqual(t.roster.rsvp(for: S.ava.id)?.order, 5)
        XCTAssertEqual(t.roster.rsvps.count, 4, "one row each, however often they come and go")

        // Taken off: not open, always.
        XCTAssertEqual(t.act(.takeOff(personId: S.sam.id, by: S.jo.id), at: before), .notOpen, "only the host")
        XCTAssertEqual(t.act(.takeOff(personId: S.sam.id, by: noah), at: before), .done)
        XCTAssertEqual(t.status(S.sam), .takenOff)
        XCTAssertEqual(t.act(ask(S.sam), at: before), .notOpen)
        XCTAssertEqual(t.act(ask(S.sam, yes: false), at: before), .notOpen, "before 21 is even asked")
        XCTAssertEqual(t.act(.joinPlainly(S.sam), at: before), .notOpen)
        XCTAssertEqual(t.act(.leave(personId: S.sam.id), at: before), .unchanged)
        XCTAssertEqual(t.act(.takeOff(personId: S.sam.id, by: noah), at: before), .unchanged, "already off")
        XCTAssertEqual(t.status(S.sam), .takenOff)
        XCTAssertFalse(t.going.contains("Sam"))
        // Someone who was never on it has nothing to leave or be taken off.
        XCTAssertEqual(t.act(.leave(personId: S.dev.id), at: before), .unchanged)
        XCTAssertEqual(t.act(.takeOff(personId: S.dev.id, by: noah), at: before), .unchanged)
        // Ids are the server's: the same whatever their case.
        XCTAssertEqual(t.act(.leave(personId: S.jo.id.uppercased()), at: before), .done)
        XCTAssertEqual(t.status(S.jo), .left)
    }

    func testRule8TheListClosesWhenTheCrawlStarts() {
        var t = table(cap: 2, access: .approval)
        t.act(ask(S.sam), at: before)
        t.act(ask(S.ava), at: before)
        t.act(ask(S.jo), at: before)
        t.act(.approve(personId: S.sam.id, by: noah), at: before)
        t.act(.approve(personId: S.ava.id, by: noah), at: before)
        XCTAssertEqual(t.going, ["Noah", "Sam"])
        XCTAssertEqual(t.waiting, ["Ava"])
        XCTAssertEqual(t.asked, ["Jo"])
        XCTAssertTrue(CrawlRSVPEngine.isListOpen(t.plan, now: start.addingTimeInterval(-1)))
        XCTAssertFalse(CrawlRSVPEngine.isListOpen(t.plan, now: start))

        // From the minute it starts: nobody new, no yes or no, no change of room.
        for now in [start, night] {
            XCTAssertEqual(t.act(ask(S.leo), at: now), .closed)
            XCTAssertEqual(t.act(.approve(personId: S.jo.id, by: noah), at: now), .closed)
            XCTAssertEqual(t.act(.turnDown(personId: S.jo.id, by: noah), at: now), .closed)
            XCTAssertEqual(t.act(.setCap(5, by: noah), at: now), .closed)
        }
        XCTAssertEqual(t.asked, ["Jo"])
        // Leaving stays possible, and nobody moves up: nobody gets "you're in" at 11 for a crawl that left at 8.
        XCTAssertEqual(t.act(.leave(personId: S.sam.id), at: night), .done)
        XCTAssertEqual(t.going, ["Noah"])
        XCTAssertEqual(t.waiting, ["Ava"])
        XCTAssertEqual(t.events, [])
        // The host can still take someone off.
        XCTAssertEqual(t.act(.takeOff(personId: S.ava.id, by: noah), at: night), .done)
        XCTAssertEqual(t.waiting, [])
        XCTAssertEqual(CrawlRSVPEngine.settle(t.roster, plan: t.plan, now: night).events, [])

        // Twelve hours after the start, everything is closed.
        let over = start.addingTimeInterval(Double(CrawlRules.openFor) * 3600)
        let asIs = t.roster
        for action in [ask(S.leo), .joinPlainly(S.leo), .leave(personId: S.jo.id), .takeOff(personId: S.jo.id, by: noah),
                       .approve(personId: S.jo.id, by: noah), .turnDown(personId: S.jo.id, by: noah), .setCap(nil, by: noah)] {
            XCTAssertEqual(t.act(action, at: over), .closed, "\(action)")
        }
        XCTAssertEqual(t.roster, asIs)
        XCTAssertEqual(t.act(.leave(personId: S.jo.id), at: over.addingTimeInterval(-60)), .done, "a minute before, it isn't")

        // A crawl that was called off is closed the same way.
        var off = table()
        off.plan.cancelledAt = before
        XCTAssertEqual(off.act(ask(S.sam), at: before), .closed)
        XCTAssertEqual(off.act(.setCap(4, by: noah), at: before), .closed)
        XCTAssertFalse(CrawlRSVPEngine.isListOpen(off.plan, now: before))
    }

    func testRule9ABarsCrawlIsAlwaysALinkCrawl() {
        // Saved as ask-to-join by mistake: it's joined from the link all the same.
        var t = table(cap: 2, access: .approval, bar: true)
        XCTAssertEqual(CrawlRSVPEngine.access(of: t.plan), .link)
        XCTAssertEqual(t.act(ask(S.sam), at: before), .going, "never asked")
        XCTAssertEqual(t.act(ask(S.ava), at: before), .waitlisted(isNext: true))
        XCTAssertEqual(t.asked, [])
        // A bar never sees who asks, so nobody says yes or no for it.
        XCTAssertEqual(t.act(.approve(personId: S.ava.id, by: noah), at: before), .notOpen)
        XCTAssertEqual(t.act(.turnDown(personId: S.ava.id, by: noah), at: before), .notOpen)
        XCTAssertEqual(t.waiting, ["Ava"])
        // And the draft refuses it in the first place.
        var draft = CrawlDraft(changing: S.juniper)
        draft.access = .approval
        XCTAssertEqual(draft.problems(legs: S.juniper.legs, going: 12), [.barHostNeedsLink])
        XCTAssertEqual(CrawlRSVPEngine.access(of: S.birthday), .approval)
        XCTAssertEqual(CrawlRSVPEngine.access(of: S.juniper), .link)
    }

    // MARK: With the flag off

    func testThePlainYesOfANightPeopleCanJoin() {
        // No cap, no waitlist, no 21 and over, no asking the host: whoever has the link is in.
        var t = table(cap: 2, access: .approval)
        XCTAssertEqual(t.act(.joinPlainly(S.sam), at: before), .going)
        XCTAssertEqual(t.act(.joinPlainly(S.ava), at: before), .going)
        XCTAssertEqual(t.going, ["Noah", "Sam", "Ava"])
        XCTAssertNil(t.roster.rsvp(for: S.sam.id)?.confirmed21At, "nothing was asked, so no yes is kept")
        XCTAssertEqual(t.act(.joinPlainly(S.sam), at: before), .unchanged)
        // It stays joinable through the night, as a night people can join does.
        XCTAssertEqual(t.act(.joinPlainly(S.jo), at: night), .going)
        XCTAssertEqual(t.act(.leave(personId: S.jo.id), at: night), .done)
        XCTAssertEqual(t.act(.joinPlainly(S.jo), at: night), .going)
        XCTAssertEqual(t.roster.rsvps.filter { $0.person.id == S.jo.id }.count, 1)
    }

    // MARK: The cap's own rules, and saving

    func testWhatTheRoomCanBeSetTo() {
        XCTAssertTrue(CrawlCapRules.canSet(nil, going: 40), "no limit is always fine")
        XCTAssertTrue(CrawlCapRules.canSet(2, going: 1))
        XCTAssertTrue(CrawlCapRules.canSet(60, going: 60))
        XCTAssertFalse(CrawlCapRules.canSet(1, going: 1))
        XCTAssertFalse(CrawlCapRules.canSet(61, going: 3))
        XCTAssertFalse(CrawlCapRules.canSet(5, going: 6))
        XCTAssertEqual(CrawlCapRules.range(going: 1), 2...60)
        XCTAssertEqual(CrawlCapRules.range(going: 12), 12...60)
        XCTAssertNil(CrawlCapRules.range(going: 61), "more are going than a cap can hold")
        XCTAssertEqual(CrawlCapRules.start(cap: nil, going: 3), 12, "the usual")
        XCTAssertEqual(CrawlCapRules.start(cap: nil, going: 20), 20)
        XCTAssertEqual(CrawlCapRules.start(cap: 8, going: 3), 8)
        XCTAssertEqual(CrawlCapRules.start(cap: 8, going: 9), 9)
        XCTAssertNil(CrawlCapRules.start(cap: nil, going: 61))
    }

    func testSettlingMovesPeopleUpIntoRoomThatWasSaved() {
        var plan = S.juniper
        let roster = S.world(now: before).roster(of: S.juniperId)
        XCTAssertEqual(CrawlRSVPEngine.settle(roster, plan: plan, now: before).events, [], "full: nobody moves")
        plan.spotCap = 13
        let one = CrawlRSVPEngine.settle(roster, plan: plan, now: before)
        XCTAssertEqual(one.events, [.movedUp(personId: S.morgan.id)])
        XCTAssertEqual(one.roster.waitlist.map(\.person), [S.ben])
        plan.spotCap = nil
        XCTAssertEqual(CrawlRSVPEngine.settle(roster, plan: plan, now: before).events,
                       [.movedUp(personId: S.morgan.id), .movedUp(personId: S.ben.id)])
        XCTAssertEqual(CrawlRSVPEngine.settle(roster, plan: plan, now: S.at(21, 19)).events, [], "not once it has started")
        plan.cancelledAt = before
        XCTAssertEqual(CrawlRSVPEngine.settle(roster, plan: plan, now: before).roster, roster)
    }

    func testASpotThatOpenedIsSaidOnce() {
        XCTAssertTrue(CrawlRSVPEngine.spotOpened(lastSeen: .waitlisted, now: .going))
        XCTAssertFalse(CrawlRSVPEngine.spotOpened(lastSeen: .going, now: .going), "said already, or never waited")
        XCTAssertFalse(CrawlRSVPEngine.spotOpened(lastSeen: nil, now: .going))
        XCTAssertFalse(CrawlRSVPEngine.spotOpened(lastSeen: .asked, now: .going), "the host said yes: that's not a spot opening")
        XCTAssertFalse(CrawlRSVPEngine.spotOpened(lastSeen: .waitlisted, now: .waitlisted))
        XCTAssertFalse(CrawlRSVPEngine.spotOpened(lastSeen: .waitlisted, now: .left))
    }

    // MARK: The page's first look

    /// The crawl as someone sees it, fresh from the store.
    private func read(_ crawl: String, from store: LocalCrawlStore, as person: CrawlPerson) async throws -> CrawlSnapshot {
        let seen = try await store.crawl(id: crawl, for: .person(person.id))
        return try XCTUnwrap(seen, person.name)
    }

    private func store(_ world: CrawlWorld) -> LocalCrawlStore {
        let now = before
        return LocalCrawlStore(world: world, now: { now }, makeId: CrawlSerialIds().maker)
    }

    /// The seed, with the first crawl given room for 6 and two people waiting: a person's crawl with a line.
    private var worldWithALine: CrawlWorld {
        var world = S.world(now: before)
        world.plans[0].spotCap = 6
        var roster = world.roster(of: S.westVillageId)
        roster.rsvps.append(CrawlRSVP(person: S.jordan, status: .waitlisted, order: 7, confirmed21At: before))
        roster.rsvps.append(CrawlRSVP(person: S.nia, status: .waitlisted, order: 8, confirmed21At: before))
        world.rosters[S.westVillageId] = roster
        return world
    }

    func testForAPersonWhoHostsTheFirstLookIsExactlyWhatTheStoreThenSays() async throws {
        let cases: [(world: CrawlWorld, crawl: String, host: CrawlPerson, action: CrawlRSVPAction)] = [
            (S.world(now: before), S.birthdayId, S.jo, .approve(personId: S.theo.id, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .turnDown(personId: S.dev.id, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .takeOff(personId: S.leo.id, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .takeOff(personId: S.theo.id, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .setCap(5, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .setCap(nil, by: S.jo.id)),
            (S.world(now: before), S.birthdayId, S.jo, .setCap(4, by: S.jo.id)),
            (worldWithALine, S.westVillageId, S.noah, .takeOff(personId: S.sam.id, by: S.noah.id)),
            (worldWithALine, S.westVillageId, S.noah, .takeOff(personId: S.jordan.id, by: S.noah.id)),
            (worldWithALine, S.westVillageId, S.noah, .setCap(7, by: S.noah.id)),
            (worldWithALine, S.westVillageId, S.noah, .setCap(nil, by: S.noah.id)),
            (worldWithALine, S.westVillageId, S.noah, .setCap(6, by: S.noah.id)),
        ]
        for (world, crawl, host, action) in cases {
            let store = self.store(world)
            let seen = try await read(crawl, from: store, as: host)
            let first = CrawlRSVPEngine.preview(action, on: seen, now: before)
            let outcome = try await store.rsvp(action, crawlId: crawl)
            let after = try await read(crawl, from: store, as: host)
            XCTAssertEqual(first.outcome, outcome, "\(action)")
            XCTAssertEqual(first.snapshot, after, "\(action)")
        }
    }

    func testForAnyoneElseTheFirstLookIsTheirOwnPlaceAndNoNameTheyCouldntSee() async throws {
        let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")
        let cases: [(crawl: String, who: CrawlPerson, action: CrawlRSVPAction, status: CrawlRSVPStatus?)] = [
            (S.westVillageId, S.ben, ask(S.ben), .going),
            (S.westVillageId, S.ben, ask(S.ben, yes: false), nil),
            (S.westVillageId, S.sam, .leave(personId: S.sam.id), .left),
            (S.juniperId, S.ben, .leave(personId: S.ben.id), .left),
            (S.juniperId, kit, ask(kit), .waitlisted),
            (S.juniperId, S.morgan, .leave(personId: S.morgan.id), .left),
            (S.juniperId, S.sam, .leave(personId: S.sam.id), .left),
            (S.birthdayId, S.sam, ask(S.sam), .asked),
            (S.birthdayId, S.theo, .leave(personId: S.theo.id), .left),
            (S.birthdayId, S.theo, ask(S.theo), .asked),
            (S.juniperId, S.noah, .setCap(14, by: S.noah.id), .going),
            (S.juniperId, S.noah, .takeOff(personId: S.sam.id, by: S.noah.id), .going),
        ]
        for (crawl, who, action, status) in cases {
            let store = self.store(S.world(now: before))
            let seen = try await read(crawl, from: store, as: who)
            let first = CrawlRSVPEngine.preview(action, on: seen, now: before)
            let outcome = try await store.rsvp(action, crawlId: crawl)
            let after = try await read(crawl, from: store, as: who)
            XCTAssertEqual(first.outcome, outcome, "\(who.name): \(action)")
            XCTAssertEqual(first.snapshot.mine?.status, status, "\(who.name): \(action)")
            XCTAssertEqual(first.snapshot.mine?.status, after.mine?.status, "\(who.name): \(action)")
            XCTAssertEqual(first.snapshot.isNext, after.isNext, "\(who.name): \(action)")
            XCTAssertEqual(first.snapshot.plan.spotCap, after.plan.spotCap, "\(who.name): \(action)")
            // Nobody they couldn't see is named, or stood in for on the page.
            for person in first.snapshot.people {
                XCTAssertTrue(after.people.contains(person), "\(who.name) was shown \(person.name)")
                XCTAssertFalse(person.id.hasPrefix("unseen"))
                XCTAssertFalse(person.name.isEmpty)
            }
            XCTAssertEqual(first.snapshot.asked, [], "\(who.name): only a person who hosts sees who asked")
            XCTAssertEqual(first.snapshot.waitlist, [], "\(who.name): or who's waiting")
            if outcome == .needs21 { XCTAssertEqual(first.snapshot, seen, "nothing changes until they say so") }
        }
    }

    func testTheFirstLookKnowsAFullCrawlIsFullWithoutSeeingWhoIsOnIt() throws {
        // Kit isn't on Juniper Room's crawl, and follows nobody on it: they see that it's full, and no one.
        let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")
        let world = S.world(now: before)
        var seen = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(kit.id), now: before))
        XCTAssertEqual(seen.people, [])
        XCTAssertTrue(seen.isFull)
        XCTAssertEqual(CrawlRSVPEngine.preview(ask(kit), on: seen, now: before).outcome, .waitlisted(isNext: false))
        // The same crawl with room reads as room.
        seen.isFull = false
        XCTAssertEqual(CrawlRSVPEngine.preview(ask(kit), on: seen, now: before).outcome, .going)
        // And whoever speaks for the bar keeps the number the bar gets, less the friend they took off.
        let noahs = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.noah.id), now: before))
        let off = CrawlRSVPEngine.preview(.takeOff(personId: S.sam.id, by: S.noah.id), on: noahs, now: before).snapshot
        XCTAssertEqual(off.headcount, 11)
        XCTAssertEqual(off.people.map(\.firstName), ["Noah", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertFalse(off.isFull)
        XCTAssertEqual(noahs.goingCount, 12, "what the cap can't go under is the number, not the friends")
        XCTAssertEqual(CrawlRSVPEngine.preview(.setCap(11, by: S.noah.id), on: noahs, now: before).outcome, .unchanged)
    }
}
