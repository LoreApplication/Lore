import XCTest
@testable import LoreCore

/// What a crawl's page says, line by line, for each crawl in the made-up world and each kind of
/// viewer (docs/universe/bar-crawls.md, Part 2). Nothing on it counts people.
final class CrawlPageContentTests: XCTestCase {

    private typealias S = CrawlSeed

    private func seen(_ plan: CrawlPlan, as viewer: CrawlViewer, at moment: S.Moment = .weekBefore,
                          file: StaticString = #filePath, line: UInt = #line) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(at: moment), for: viewer, now: moment.date),
                      file: file, line: line)
    }

    private func content(_ plan: CrawlPlan, as viewer: CrawlViewer, at moment: S.Moment = .weekBefore,
                      file: StaticString = #filePath, line: UInt = #line) throws -> CrawlPageContent {
        CrawlPageContent(try seen(plan, as: viewer, at: moment, file: file, line: line), now: moment.date)
    }

    private func me(_ person: CrawlPerson) -> CrawlViewer { .person(person.id) }

    // MARK: Each seed crawl

    func testTheWestVillageCrawlAsSomeoneGoing() throws {
        let page = try content(S.westVillage, as: me(S.sam))
        XCTAssertEqual(page.title, "West Village Winter Crawl")
        XCTAssertEqual(page.kicker, "noah's planning a crawl")
        XCTAssertNil(page.hostLine, "a person hosts it: no badge")
        XCTAssertEqual(page.when, "sat, jan 16 \u{00B7} 8 pm")
        XCTAssertEqual(page.whenSpoken, "Sat, Jan 16, 8 PM")
        XCTAssertEqual(page.stops.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(page.stops.map(\.id), ["s1", "s2", "s3", "s4"])
        XCTAssertEqual(page.stops.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(page.stops.map(\.time), ["8 PM", "9:15 PM", "10:30 PM", "11:45 PM"])
        XCTAssertEqual(page.stops.map(\.walk), ["about 6 min walk", "about 6 min walk", "about 8 min walk", nil],
                       "the seed's walks are the grid rule's, so each says about; nothing after the last bar")
        XCTAssertEqual(page.stops.map(\.mark), [nil, nil, nil, nil])
        XCTAssertEqual(page.stops.map(\.area), Array(repeating: "West Village", count: 4))
        XCTAssertEqual(page.distance, "0.9 miles on foot")
        XCTAssertEqual(page.route, "Bar Pisellino at 8 PM, then about a 6 minute walk to Dante at 9:15 PM, "
                       + "then about a 6 minute walk to Employees Only at 10:30 PM, then about an 8 minute walk to Smalls at 11:45 PM")
        XCTAssertEqual(page.whosIn, "You, Noah and others are in", "names, and others past three")
        XCTAssertNil(page.status)
        XCTAssertNil(page.shareText, "only the host holds the link")
    }

    func testTheWestVillageCrawlAsItsHost() throws {
        let page = try content(S.westVillage, as: me(S.noah))
        XCTAssertEqual(page.kicker, "your crawl")
        XCTAssertNil(page.hostLine)
        XCTAssertEqual(page.whosIn, "You, Sam and others are in")
        XCTAssertEqual(page.shareText, """
            West Village Winter Crawl
            Sat, Jan 16, 8 PM
            8 PM Bar Pisellino
            9:15 PM Dante
            10:30 PM Employees Only
            11:45 PM Smalls
            0.9 miles on foot
            Join: https://loreapplication.github.io/Lore/crawl.html?t=0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a
            """)
    }

    func testTheRowsForVoiceOver() throws {
        let page = try content(S.juniper, as: me(S.sam))
        XCTAssertEqual(page.stops.map(\.spoken), [
            "Stop 1, Juniper Room, 7 PM, Host. Then about a 5 minute walk.",
            "Stop 2, The Lantern, 8:10 PM, Partner. Then about a 6 minute walk.",
            "Stop 3, Half Moon Social, 9:20 PM. Then about a 6 minute walk.",
            "Stop 4, Velvet Anchor, 10:30 PM. Then about a 6 minute walk.",
            "Stop 5, Night Heron, 11:40 PM.",
        ])
    }

    func testJuniperRoomsCrawlAsSomeoneGoing() throws {
        let page = try content(S.juniper, as: me(S.sam))
        XCTAssertEqual(page.title, "Juniper Room's Thursday Crawl")
        XCTAssertEqual(page.hostLine, "Hosted by Juniper Room")
        XCTAssertEqual(page.kicker, "a bar crawl", "the bar's line is drawn instead; the organizer isn't named")
        XCTAssertEqual(page.when, "thu, jan 21 \u{00B7} 7 pm")
        XCTAssertEqual(page.stops.map(\.name), ["Juniper Room", "The Lantern", "Half Moon Social", "Velvet Anchor", "Night Heron"])
        XCTAssertEqual(page.stops.map(\.time), ["7 PM", "8:10 PM", "9:20 PM", "10:30 PM", "11:40 PM"])
        XCTAssertEqual(page.stops.map(\.walk), ["about 5 min walk", "about 6 min walk", "about 6 min walk", "about 6 min walk", nil])
        XCTAssertEqual(page.stops.map(\.mark), ["Host", "Partner", nil, nil, nil],
                       "The Lantern has confirmed. Half Moon Social has only been asked, so it says nothing")
        XCTAssertEqual(page.distance, "1 mile on foot")
        XCTAssertEqual(page.whosIn, "You, Noah and Ava are in", "on a bar's crawl, only the ones Sam follows")
        XCTAssertNil(page.shareText)
    }

    func testJuniperRoomsCrawlAsWhoeverSetItUp() throws {
        let page = try content(S.juniper, as: me(S.noah))
        XCTAssertEqual(page.kicker, "your crawl")
        XCTAssertEqual(page.hostLine, "Hosted by Juniper Room")
        XCTAssertEqual(page.stops.map(\.mark), ["Host", "Partner", nil, nil, nil],
                       "a bar that's only been asked says nothing on the page, to the host too")
        XCTAssertEqual(page.whosIn, "You, Sam and others are in")
        XCTAssertEqual(page.shareText, """
            Juniper Room's Thursday Crawl
            Hosted by Juniper Room
            Thu, Jan 21, 7 PM
            7 PM Juniper Room
            8:10 PM The Lantern
            9:20 PM Half Moon Social
            10:30 PM Velvet Anchor
            11:40 PM Night Heron
            1 mile on foot
            Join: https://loreapplication.github.io/Lore/crawl.html?t=0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b
            """)
    }

    func testJosBirthdayCrawlFromItsLink() throws {
        for viewer in [CrawlViewer.signedOut, me(S.sam)] {
            let page = try content(S.birthday, as: viewer)
            XCTAssertEqual(page.title, "Jo's Birthday Crawl")
            XCTAssertEqual(page.kicker, "jo's planning a crawl")
            XCTAssertEqual(page.when, "fri, jan 29 \u{00B7} 8:30 pm")
            XCTAssertEqual(page.stops.map(\.name), ["Via Carota", "Dante", "Smalls"])
            XCTAssertEqual(page.stops.map(\.time), ["8:30 PM", "9:45 PM", "11 PM"])
            XCTAssertEqual(page.stops.map(\.walk), ["about 6 min walk", "about 5 min walk", nil])
            XCTAssertEqual(page.distance, "0.5 miles on foot")
            XCTAssertNil(page.whosIn, "holding the link shows the route and nobody")
            XCTAssertNil(page.shareText)
        }
    }

    func testTheEightStopCrawl() throws {
        let page = try content(S.eightStop, as: me(S.noah))
        XCTAssertEqual(page.stops.count, 8)
        XCTAssertEqual(page.stops.map(\.number), Array(1...8))
        XCTAssertEqual(page.stops.map(\.walk), ["about 7 min walk", "about 6 min walk", "about 3 min walk", "about 1 min walk",
                                                "about 8 min walk", "about 8 min walk", "about 2 min walk", nil])
        XCTAssertEqual(page.distance, "1.6 miles on foot")
        XCTAssertEqual(page.whosIn, "You and Sam are in")
        XCTAssertEqual(page.when, "sat, feb 6 \u{00B7} 6 pm")
    }

    // MARK: About, and not about

    private func mapped(_ minutes: [Int], source: CrawlLeg.Source = .maps) -> CrawlPlan {
        var plan = S.westVillage
        plan.legs = zip(plan.stops, plan.stops.dropFirst()).enumerated().map { i, pair in
            CrawlLeg(fromStopId: pair.0.id, toStopId: pair.1.id, meters: Double(minutes[i]) * 80, walkMinutes: minutes[i], source: source)
        }
        return plan
    }

    func testAnEstimatedLegSaysAboutAndARealOneDoesNot() {
        let real = CrawlPageContent(CrawlSnapshot(plan: mapped([6, 7, 11])), now: S.Moment.weekBefore.date)
        XCTAssertEqual(real.stops.map(\.walk), ["6 min walk", "7 min walk", "11 min walk", nil])
        XCTAssertTrue(real.route.hasPrefix("Bar Pisellino at 8 PM, then a 6 minute walk to Dante at 9:15 PM"), real.route)
        XCTAssertTrue(real.route.hasSuffix("then an 11 minute walk to Smalls at 11:45 PM"), real.route)
        XCTAssertEqual(real.stops[0].spoken, "Stop 1, Bar Pisellino, 8 PM. Then a 6 minute walk.")

        let guessed = CrawlPageContent(CrawlSnapshot(plan: mapped([6, 7, 11], source: .estimate)), now: S.Moment.weekBefore.date)
        XCTAssertEqual(guessed.stops.map(\.walk), ["about 6 min walk", "about 7 min walk", "about 11 min walk", nil])

        // One leg from the map, one from the rule: each says which it is.
        var mixed = mapped([6, 7, 11])
        mixed.legs[1].source = .estimate
        XCTAssertEqual(CrawlPageContent(CrawlSnapshot(plan: mixed), now: S.Moment.weekBefore.date).stops.map(\.walk),
                       ["6 min walk", "about 7 min walk", "11 min walk", nil])
    }

    func testMilesToOneDecimal() {
        func miles(_ minutes: [Int]) -> String? {
            CrawlPageContent(CrawlSnapshot(plan: mapped(minutes)), now: S.Moment.weekBefore.date).distance
        }
        XCTAssertEqual(miles([6, 7, 11]), "1.2 miles on foot", "1,920 metres")
        XCTAssertEqual(miles([7, 7, 6]), "1 mile on foot", "1,600 metres rounds to one")
        XCTAssertEqual(miles([1, 1, 1]), "0.1 miles on foot")
        XCTAssertEqual(miles([20, 20, 20]), "3.0 miles on foot")
    }

    func testWithAWalkMissingThereIsNoTotalAndTheRouteStillReads() {
        var plan = S.westVillage
        plan.legs.remove(at: 1)
        let page = CrawlPageContent(CrawlSnapshot(plan: plan), now: S.Moment.weekBefore.date)
        XCTAssertEqual(page.stops.map(\.walk), ["about 6 min walk", nil, "about 8 min walk", nil])
        XCTAssertNil(page.distance, "a total that leaves out a walk would be wrong")
        XCTAssertEqual(page.route, "Bar Pisellino at 8 PM, then about a 6 minute walk to Dante at 9:15 PM, "
                       + "then Employees Only at 10:30 PM, then about an 8 minute walk to Smalls at 11:45 PM")
        plan.legs = []
        let bare = CrawlPageContent(CrawlSnapshot(plan: plan), now: S.Moment.weekBefore.date)
        XCTAssertNil(bare.distance)
        XCTAssertEqual(bare.route, "Bar Pisellino at 8 PM, then Dante at 9:15 PM, then Employees Only at 10:30 PM, then Smalls at 11:45 PM")
        // A walk between two stops that are no longer next to each other isn't used.
        plan.legs = [CrawlLeg(fromStopId: "s1", toStopId: "s3", meters: 400, walkMinutes: 5)]
        XCTAssertEqual(CrawlPageContent(CrawlSnapshot(plan: plan), now: S.Moment.weekBefore.date).stops.map(\.walk), [nil, nil, nil, nil])
    }

    // MARK: No number of people anywhere

    func testNoNumberOfPeopleAnywhere() throws {
        let viewers: [CrawlViewer] = [.signedOut, me(S.noah), me(S.sam), me(S.jo), me(S.morgan), me(S.theo), me(S.dana),
                                      .venue(S.juniperRoom.id), .venue(S.theLantern.id)]
        var read = 0
        for plan in [S.westVillage, S.juniper, S.birthday, S.eightStop] {
            for viewer in viewers {
                for moment in S.Moment.allCases {
                    guard let snapshot = CrawlVisibility.snapshot(of: plan, in: S.world(at: moment), for: viewer, now: moment.date) else { continue }
                    let page = CrawlPageContent(snapshot, now: moment.date)
                    read += 1
                    // The lines that aren't a time, a walk or a distance have no digit in them at all.
                    for text in [page.title, page.kicker, page.hostLine, page.whosIn, page.status].compactMap({ $0 }) + page.stops.compactMap(\.mark) {
                        XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), "\(plan.name), \(viewer): \(text)")
                    }
                    // And nothing anywhere says how many are going, waiting or have room.
                    let all = ([page.title, page.kicker, page.hostLine, page.when, page.whenSpoken, page.distance, page.route,
                                page.whosIn, page.status, page.shareText].compactMap { $0 } + page.stops.map(\.spoken)).joined(separator: "\n").lowercased()
                    for word in ["going", "people", "spots", "room for", "waitlist", "waiting", "guests", "headcount"] {
                        XCTAssertFalse(all.contains(word), "\(plan.name), \(viewer): \(word)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(read, 60, "the check only means something if it reads the pages")
    }

    func testABarAndSomeoneSignedOutAreShownNobody() throws {
        for viewer in [CrawlViewer.signedOut, .venue(S.juniperRoom.id), .venue(S.theLantern.id)] {
            let page = try content(S.juniper, as: viewer)
            XCTAssertNil(page.whosIn, "\(viewer)")
            XCTAssertNil(page.shareText, "\(viewer)")
            XCTAssertEqual(page.kicker, "a bar crawl")
            XCTAssertEqual(page.hostLine, "Hosted by Juniper Room")
            for name in S.people.map(\.firstName) {
                XCTAssertFalse(([page.title, page.kicker, page.route] + page.stops.map(\.spoken)).joined().contains(name + " "), name)
            }
        }
        // A partner bar opening a person's crawl isn't told who made it.
        var plan = S.westVillage
        plan.stops[1].partner = CrawlPartnerSlot(venue: S.theLantern, token: S.lanternSlotToken, status: .confirmed)
        var world = S.world(at: .weekBefore)
        world.plans[0] = plan
        let seen = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: .venue(S.theLantern.id), now: S.Moment.weekBefore.date))
        XCTAssertEqual(CrawlPageContent(seen, now: S.Moment.weekBefore.date).kicker, "a bar crawl")
    }

    // MARK: Over, and called off

    func testTheStatusLine() throws {
        XCTAssertNil(try content(S.westVillage, as: me(S.sam), at: .atStopTwo).status, "under way isn't over")
        let morning = try content(S.westVillage, as: me(S.sam), at: .morningAfter)
        XCTAssertEqual(morning.status, "This crawl has been.")
        XCTAssertEqual(morning.whosIn, "You, Noah and others are in", "who went is still who went")

        var plan = S.westVillage
        plan.cancelledAt = S.at(10, 12)
        var world = S.world(at: .weekBefore)
        world.plans[0] = plan
        let seen = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: me(S.noah), now: S.Moment.weekBefore.date))
        let off = CrawlPageContent(seen, now: S.Moment.weekBefore.date)
        XCTAssertEqual(off.status, "This crawl was called off.")
        XCTAssertNil(off.whosIn)
        XCTAssertNil(off.shareText, "a crawl that's off isn't sent again")
    }

    // MARK: The crawl's own time zone

    func testTimesAreTheCrawlsOwnWhereverThePhoneIs() throws {
        let snapshot = try seen(S.westVillage, as: me(S.sam))
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(CrawlPageContent(snapshot, now: S.Moment.weekBefore.date).stops.first?.time, "8 PM")
        XCTAssertEqual(CrawlPageContent(snapshot, now: S.Moment.weekBefore.date, calendar: tokyo).stops.first?.time, "10 AM",
                       "only when a calendar is passed in on purpose")
    }

    // MARK: The crawl being made

    func testADraftsRows() {
        var draft = CrawlDraft(startsAt: S.at(21, 19), host: .bar(S.juniperRoom), look: .ember, timeZoneId: S.timeZoneId)
        XCTAssertEqual(draft.lines(), [])
        XCTAssertNil(draft.distance)
        XCTAssertEqual(draft.route(), "")
        for venue in [S.juniperRoom, S.theLantern, S.halfMoonSocial] { draft.add(venue.place) }
        draft.setPartner(S.theLantern, at: "s2")
        XCTAssertEqual(draft.lines().map(\.time), ["7 PM", "7:45 PM", "8:30 PM"], "a usual stay apart until the walks are in")
        XCTAssertEqual(draft.lines().map(\.walk), [nil, nil, nil])
        XCTAssertNil(draft.distance)
        XCTAssertEqual(draft.lines().map(\.mark), ["Host", "Partner, asked", nil],
                       "the maker is the host's own screen: a bar that's been asked says so here")

        draft.retime(legs: (try? GridWalkEstimator.legs(between: draft.crawlStops)) ?? [])
        XCTAssertEqual(draft.lines().map(\.time), ["7 PM", "7:50 PM", "8:41 PM"], "a usual stay and the walk")
        XCTAssertEqual(draft.lines().map(\.walk), ["about 5 min walk", "about 6 min walk", nil])
        XCTAssertEqual(draft.distance, "0.5 miles on foot")
        XCTAssertEqual(draft.route(), "Juniper Room at 7 PM, then about a 5 minute walk to The Lantern at 7:50 PM, "
                       + "then about a 6 minute walk to Half Moon Social at 8:41 PM")
        XCTAssertEqual(draft.calendar.timeZone.identifier, "America/New_York")

        // Once the bar has said yes it reads as it will on the page.
        var plan = S.juniper
        XCTAssertEqual(CrawlDraft(changing: plan).lines().map(\.mark), ["Host", "Partner", "Partner, asked", nil, nil])
        plan.stops[2].partner?.status = .confirmed
        XCTAssertEqual(CrawlDraft(changing: plan).lines().map(\.mark), ["Host", "Partner", "Partner", nil, nil])
        // And a saved crawl's rows are the page's rows, bar the asked mark.
        XCTAssertEqual(CrawlDraft(changing: S.westVillage).lines(),
                       CrawlPageContent(CrawlSnapshot(plan: S.westVillage), now: S.Moment.weekBefore.date).stops)
    }
}
