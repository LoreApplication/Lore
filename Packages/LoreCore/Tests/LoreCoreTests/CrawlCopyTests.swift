import XCTest
@testable import LoreCore

/// The words for planning a crawl, its route and its page (docs/universe/bar-crawls.md, Part 2).
/// `CrawlCopyGuardTests` reads every crawl file for what must never be said; this pins what is.
final class CrawlCopyTests: XCTestCase {

    private typealias S = CrawlSeed

    private func leg(_ minutes: Int, _ source: CrawlLeg.Source) -> CrawlLeg {
        CrawlLeg(fromStopId: "s1", toStopId: "s2", meters: Double(minutes) * 80, walkMinutes: minutes, source: source)
    }

    // MARK: The walk

    func testAWalk() {
        XCTAssertEqual(CrawlCopy.walk(leg(6, .maps)), "6 min walk")
        XCTAssertEqual(CrawlCopy.walk(leg(6, .estimate)), "about 6 min walk")
        XCTAssertEqual(CrawlCopy.walk(leg(1, .maps)), "1 min walk")
        XCTAssertEqual(CrawlCopy.walk(leg(14, .estimate)), "about 14 min walk")
    }

    func testAWalkForVoiceOver() {
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(6, .maps)), "a 6 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(6, .estimate)), "about a 6 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(1, .maps)), "a 1 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(8, .maps)), "an 8 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(8, .estimate)), "about an 8 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(11, .maps)), "an 11 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(18, .maps)), "an 18 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(80, .maps)), "an 80 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(10, .maps)), "a 10 minute walk")
        XCTAssertEqual(CrawlCopy.walkSpoken(leg(12, .maps)), "a 12 minute walk")
    }

    func testTheWholeRouteInMiles() {
        XCTAssertEqual(CrawlCopy.distance(meters: 1770), "1.1 miles on foot")
        XCTAssertEqual(CrawlCopy.distance(meters: 1457.5), "0.9 miles on foot")
        XCTAssertEqual(CrawlCopy.distance(meters: 1609.344), "1 mile on foot")
        XCTAssertEqual(CrawlCopy.distance(meters: 1584.5), "1 mile on foot", "0.98 reads as one")
        XCTAssertEqual(CrawlCopy.distance(meters: 3218.688), "2.0 miles on foot", "always one decimal")
        XCTAssertEqual(CrawlCopy.distance(meters: 16_093.44), "10.0 miles on foot")
        XCTAssertEqual(CrawlCopy.distance(meters: 100), "0.1 miles on foot")
        XCTAssertEqual(CrawlCopy.distance(meters: 20), "0.1 miles on foot", "a walk is never nothing")
        XCTAssertNil(CrawlCopy.distance(meters: 0))
        XCTAssertNil(CrawlCopy.distance(meters: -5))
        // A full stop, whatever the phone's own region writes.
        XCTAssertFalse(CrawlCopy.distance(meters: 2500)?.contains(",") ?? true)
    }

    // MARK: Why it can't be sent

    func testEveryProblemHasALineThatNamesTheBar() {
        var draft = CrawlDraft(startsAt: S.at(23, 20), host: .bar(S.juniperRoom), timeZoneId: S.timeZoneId)
        for place in [S.barPisellino, S.dante, S.smalls] { draft.add(place) }
        let lines: [(CrawlDraftProblem, String)] = [
            (.tooFewStops, "A crawl is three bars or more. Add another."),
            (.tooManyStops, "Eight bars is as long as a crawl gets."),
            (.outOfOrder(stopId: "s2"), "Dante is set before the bar before it. Give it a later time, or move it up."),
            (.notEnoughTimeToWalk(stopId: "s3", walkMinutes: 8), "Smalls is an 8 minute walk from the bar before it. Give it a little longer."),
            (.noSpot(stopId: "s1"), "Bar Pisellino has no spot on the map, so there's no walk to it. Pick it from the search."),
            (.capBelowGoing(cap: 4, going: 6), "6 are going already, so there has to be room for them."),
            (.capOutOfRange(cap: 1), "Room is for 2 to 60."),
            (.hostNotOnRoute, "Juniper Room hosts this crawl, so it has to be one of the stops."),
            (.barHostNeedsLink, "A bar's crawl is joined from the link."),
            (.hostIsSet, "People are on this crawl already, so who hosts it stays as it is."),
        ]
        for (problem, line) in lines {
            XCTAssertEqual(CrawlCopy.line(for: problem, in: draft), line)
        }
        XCTAssertEqual(Set(lines.map(\.1)).count, lines.count, "each problem reads differently")
        for (_, line) in lines {
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertFalse(line.contains("!"), line)
            XCTAssertFalse(line.lowercased().contains("error"), line)
            XCTAssertFalse(line.lowercased().contains("invalid"), line)
        }
        // A stop that's gone still gets a sentence.
        XCTAssertEqual(CrawlCopy.line(for: .noSpot(stopId: "s9"), in: draft),
                       "That stop has no spot on the map, so there's no walk to it. Pick it from the search.")
    }

    func testWhatTheRouteStillNeeds() {
        XCTAssertEqual(CrawlCopy.barsToGo(have: 0), "A crawl is three bars or more.")
        XCTAssertEqual(CrawlCopy.barsToGo(have: 1), "Two more bars make it a crawl.")
        XCTAssertEqual(CrawlCopy.barsToGo(have: 2), "One more bar makes it a crawl.")
        XCTAssertNil(CrawlCopy.barsToGo(have: 3))
        XCTAssertNil(CrawlCopy.barsToGo(have: 8))
        XCTAssertEqual(CrawlRules.minStops, 3, "the lines above say three")
        XCTAssertEqual(CrawlRules.maxStops, 8, "and the full line says eight")
        XCTAssertTrue(CrawlCopy.makeLine.hasPrefix("Three to eight bars"))
    }

    // MARK: Explore

    private func seen(_ plan: CrawlPlan, as viewer: CrawlViewer) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(at: .weekBefore), for: viewer, now: S.Moment.weekBefore.date))
    }

    func testARowOnExploreSaysWhoseItIsAndHowManyBars() throws {
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.westVillage, as: .person(S.noah.id))), "Your crawl \u{00B7} 4 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.westVillage, as: .person(S.sam.id))), "Noah's crawl \u{00B7} 4 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.juniper, as: .person(S.noah.id))), "Hosted by Juniper Room \u{00B7} 5 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.juniper, as: .person(S.morgan.id))), "Hosted by Juniper Room \u{00B7} 5 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.birthday, as: .person(S.noah.id))), "Jo's crawl \u{00B7} 3 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.eightStop, as: .person(S.sam.id))), "Noah's crawl \u{00B7} 8 bars")
        XCTAssertEqual(CrawlCopy.rowLine(try seen(S.juniper, as: .venue(S.theLantern.id))), "Hosted by Juniper Room \u{00B7} 5 bars")
        XCTAssertEqual(CrawlCopy.bars(1), "1 bar")
        // The number is the bars. Juniper Room's has twelve going and two waiting, and the row says neither.
        for viewer in [CrawlViewer.person(S.noah.id), .person(S.morgan.id), .signedOut] {
            let line = CrawlCopy.rowLine(try seen(S.juniper, as: viewer))
            XCTAssertFalse(line.contains("12") || line.contains("14") || line.contains("2 "), line)
        }
    }

    func testTheKickerOverTheName() {
        XCTAssertEqual(CrawlCopy.kicker(S.westVillage, isHost: true), "your crawl")
        XCTAssertEqual(CrawlCopy.kicker(S.westVillage, isHost: false), "noah's planning a crawl")
        XCTAssertEqual(CrawlCopy.kicker(S.birthday, isHost: false), "jo's planning a crawl")
        XCTAssertEqual(CrawlCopy.kicker(S.juniper, isHost: false), "a bar crawl")
        XCTAssertEqual(CrawlCopy.kicker(S.juniper, isHost: true), "your crawl")
        var sams = S.westVillage
        sams.host = .person(S.sam)
        XCTAssertEqual(CrawlCopy.kicker(sams, isHost: false), "sam's planning a crawl", "a first name")
        sams.host = .person(CrawlPerson(id: "", name: ""))
        XCTAssertEqual(CrawlCopy.kicker(sams, isHost: false), "a bar crawl", "as a bar on the route sees it: nobody's name")
    }

    // MARK: Who hosts

    func testTheHostLine() {
        XCTAssertEqual(CrawlCopy.hosted(.bar(S.juniperRoom)), "Hosted by Juniper Room")
        XCTAssertEqual(CrawlCopy.hosted(.bar(S.juniperRoom)), PlanInviteCopy.hosted("Juniper Room"), "the plan's own words")
        XCTAssertEqual(CrawlCopy.hosted(.person(S.noah)), "Hosted by you")
        XCTAssertEqual(CrawlCopy.mark(.host), "Host")
        XCTAssertEqual(CrawlCopy.mark(.partner), "Partner")
        XCTAssertNil(CrawlCopy.mark(nil))
    }

    // MARK: The words borrowed from a night people can join

    func testAPlansWordsAreReusedNotRewritten() {
        XCTAssertEqual(CrawlCopy.send, "Send it")
        XCTAssertEqual(CrawlCopy.save, "Save")
        XCTAssertEqual(CrawlCopy.change, "Change it")
        XCTAssertEqual(CrawlCopy.takeOff, "Take it off")
        XCTAssertEqual(CrawlCopy.make, "Plan a crawl", "one row on Explore, under Plan a night (G10)")
        XCTAssertEqual(PlanInviteCopy.make, "Plan a night")
    }

    func testAPrivatePlaceIsRefusedWithOneLine() {
        XCTAssertEqual(CrawlCopy.privatePlace, "Someone's place can't be on a crawl. Pick a bar.")
        XCTAssertNil(CrawlPlace(InviteStop(name: "Sam's place", isPrivate: true)), "and it never becomes a stop")
    }

    func testTheLinesAreSentences() {
        for line in [CrawlCopy.routeFull, CrawlCopy.privatePlace, CrawlCopy.saveFailed, CrawlCopy.nobodyToSave, CrawlCopy.partnerLine,
                     CrawlCopy.partnerAsked, CrawlCopy.partnerConfirmed, CrawlCopy.hostBarLine, CrawlCopy.codeLine, CrawlCopy.cancelMessage,
                     CrawlCopy.cancelFailed, CrawlCopy.over, CrawlCopy.calledOff, CrawlCopy.notACrawl] {
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertFalse(line.contains("!"), line)
        }
        for title in [CrawlCopy.make, CrawlCopy.addBar, CrawlCopy.sendAgain, CrawlCopy.showCode, CrawlCopy.cancel, CrawlCopy.keep,
                      CrawlCopy.sectionTitle, CrawlCopy.partnerBar, CrawlCopy.hostYou, CrawlCopy.codeTitle] {
            XCTAssertFalse(title.hasSuffix("."), title)
        }
        XCTAssertTrue(CrawlCopy.cancelTitle.hasSuffix("?"))
        XCTAssertTrue(CrawlCopy.hostTitle.hasSuffix("?"))
    }
}
