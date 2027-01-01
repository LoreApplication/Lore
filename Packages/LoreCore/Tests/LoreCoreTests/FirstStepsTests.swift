import XCTest
@testable import LoreCore

/// The guide on the feed and the unlit pieces (`FirstSteps`): what's asked when, that nothing is
/// asked twice, that both halves agree, and when they go for good.
final class FirstStepsTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // November 2026: the 15th is a Sunday, the 18th a Wednesday, the 21st a Saturday.
    private var wednesdayAfternoon: Date { at(11, 18, 15) }
    private var saturdayMorning: Date { at(11, 21, 10) }

    private let new = FirstStepsFacts(hasPerson: false, hasPlace: false)

    private func record(_ facts: FirstStepsFacts, _ now: Date) -> FirstStepsRecord {
        var r = FirstStepsRecord()
        _ = r.update(facts, now: now, calendar: calendar)
        return r
    }

    private func ask(_ r: FirstStepsRecord, _ facts: FirstStepsFacts, _ now: Date) -> GuideQuestion? {
        FirstSteps.question(r, facts: facts, now: now, calendar: calendar)
    }

    // MARK: What's asked

    func testEveryNoLeadsSomewhereThenItRests() {
        let now = saturdayMorning
        var r = record(new, now)
        var asked: [GuideQuestion] = []
        while let q = ask(r, new, now), asked.count < 10 {
            asked.append(q)
            r.answer(q, now: now, calendar: calendar)
        }
        XCTAssertEqual(asked, [.lastNight("2026-11-20"), .people, .plan(.tonight)])
    }

    func testMidweekAsksAboutTheWeekend() {
        let r = record(new, wednesdayAfternoon)
        XCTAssertEqual(ask(r, new, wednesdayAfternoon), .weekend(["2026-11-13", "2026-11-14", "2026-11-15"]))
        XCTAssertEqual(ask(r, new, at(11, 16, 9)), .weekend(["2026-11-13", "2026-11-14", "2026-11-15"]), "Monday")
        XCTAssertEqual(ask(r, new, at(11, 19, 15)), .lastNight("2026-11-18"), "Thursday")
    }

    func testEveryHourOfTheWeekReadsRight() {
        for hour in 0..<(24 * 7) {
            let now = calendar.date(byAdding: .hour, value: hour, to: at(11, 15, 0))!
            let parts = calendar.dateComponents([.weekday, .hour], from: now)
            var r = record(new, now)
            var asked: [GuideQuestion] = []
            while let q = ask(r, new, now), asked.count < 10 {
                asked.append(q)
                r.answer(q, now: now, calendar: calendar)
            }
            XCTAssertTrue(asked.contains(.people), "\(now): there's always a way on")
            for q in asked {
                switch q {
                case .lastNight:
                    XCTAssertTrue((7..<19).contains(parts.hour!), "last night isn't asked about at \(parts.hour!)")
                    XCTAssertFalse((2...4).contains(parts.weekday!))
                case .weekend: XCTAssertTrue((2...4).contains(parts.weekday!) && parts.hour! >= 7)
                case .plan(.tonight): XCTAssertTrue((6...7).contains(parts.weekday!) && parts.hour! >= 7)
                case .plan: XCTAssertGreaterThanOrEqual(parts.hour!, 7, "no plans while the night is still going")
                case .foundNights: XCTFail("none were found")
                case .people: break
                }
            }
        }
    }

    func testPlansAroundNewYears() {
        XCTAssertEqual(FirstSteps.planTime(now: at(12, 26, 12), calendar: calendar), .tonight)
        XCTAssertEqual(FirstSteps.planTime(now: at(12, 28, 12), calendar: calendar), .weekend)
        XCTAssertEqual(FirstSteps.planTime(now: at(12, 31, 12), calendar: calendar), .tonight)
        XCTAssertEqual(FirstSteps.planTime(now: at(1, 3, 12, year: 2027), calendar: calendar), .nextWeekend)
        XCTAssertNil(FirstSteps.planTime(now: at(12, 31, 2), calendar: calendar))
    }

    func testANightLoggedOrAskedAboutIsNeverAskedAbout() {
        var facts = new
        facts.loggedNights = ["2026-11-20"]
        facts.nightCount = 1
        XCTAssertEqual(ask(record(facts, saturdayMorning), facts, saturdayMorning), .people, "a night in: who with comes before a plan")
        var debriefed = new
        debriefed.askedNight = "2026-11-20"
        XCTAssertEqual(ask(record(debriefed, saturdayMorning), debriefed, saturdayMorning), .people,
                       "the morning draft asked already")
        // A no on Saturday morning also covers Monday's question about the weekend.
        var r = record(new, saturdayMorning)
        r.answer(.lastNight("2026-11-20"), now: saturdayMorning, calendar: calendar)
        XCTAssertEqual(ask(r, new, at(11, 23, 12)), .people)
    }

    func testTheNightsFirstRunFoundComeFirstUntilOneIsLogged() {
        var facts = new
        facts.hasFoundNights = true
        XCTAssertEqual(ask(record(facts, saturdayMorning), facts, saturdayMorning), .foundNights)
        facts.nightCount = 1
        facts.loggedNights = ["2026-11-07"]
        XCTAssertEqual(ask(record(facts, saturdayMorning), facts, saturdayMorning), .lastNight("2026-11-20"))
    }

    func testAnAnswerHoldsForTheDayAndOffersWaitLonger() {
        let now = saturdayMorning
        var r = record(new, now)
        for q in [GuideQuestion.lastNight("2026-11-20"), .plan(.tonight), .people] {
            r.answer(q, now: now, calendar: calendar)
        }
        XCTAssertNil(ask(r, new, at(11, 21, 23)), "nothing twice in a day")
        XCTAssertNil(ask(r, new, at(11, 22, 2)), "2 AM is still the same day")
        XCTAssertEqual(ask(r, new, at(11, 22, 10)), .lastNight("2026-11-21"), "a new night is a new question")
        XCTAssertEqual(ask(r, new, at(11, 24, 10)), .people, "three days on")
    }

    func testPeopleAreOnlyOfferedWhenThereAreKnownToBeNone() {
        var r = record(new, saturdayMorning)
        r.answer(.lastNight("2026-11-20"), now: saturdayMorning, calendar: calendar)
        r.answer(.plan(.tonight), now: saturdayMorning, calendar: calendar)
        var offline = new
        offline.hasPerson = nil
        XCTAssertNil(ask(r, offline, saturdayMorning))
    }

    /// The button under the stars on People does the next thing: the first night, then finding someone,
    /// then a night with them.
    func testPeoplesButtonIsTheNextStep() {
        for someone in [false, true] {
            XCTAssertEqual(FirstStepsCopy.person(hasNight: false, hasSomeone: someone).line, "Add a night and who was there.")
            XCTAssertEqual(FirstStepsCopy.person(hasNight: false, hasSomeone: someone).action, "Add a night")
        }
        XCTAssertEqual(FirstStepsCopy.person(hasNight: true, hasSomeone: false).action, "Find friends")
        XCTAssertEqual(FirstStepsCopy.person(hasNight: true, hasSomeone: true).action, "Add a night")
    }

    // MARK: Lighting up

    func testAPieceLightsOnceAndNeverGoesDark() {
        var r = record(new, saturdayMorning)
        XCTAssertTrue(r.isUnlit(.place))
        var facts = new
        facts.hasPlace = true
        XCTAssertEqual(r.update(facts, now: saturdayMorning, calendar: calendar), [.place])
        XCTAssertFalse(r.isUnlit(.place))
        XCTAssertEqual(r.update(new, now: saturdayMorning, calendar: calendar), [], "taken off the list again")
        XCTAssertFalse(r.isUnlit(.place))
        XCTAssertEqual(r.update(facts, now: saturdayMorning, calendar: calendar), [], "no second glow")
    }

    func testWhatWasAlreadyThereLightsQuietly() {
        var r = FirstStepsRecord()
        var facts = new
        facts.nightCount = 1
        XCTAssertEqual(r.update(facts, now: saturdayMorning, calendar: calendar), [])
        XCTAssertFalse(r.isUnlit(.night))
    }

    func testNothingIsUnlitUntilItsKnownToBeEmpty() {
        let r = record(FirstStepsFacts(), saturdayMorning)
        XCTAssertFalse(r.isUnlit(.person))
        XCTAssertFalse(r.isUnlit(.place))
    }

    // MARK: Agreeing

    func testTheGuideAndTheBreathingPieceAgree() {
        let now = saturdayMorning
        var r = record(new, now)
        while let q = ask(r, new, now) {
            XCTAssertEqual(FirstSteps.breathing(r, asking: q), q.piece)
            r.answer(q, now: now, calendar: calendar)
        }
        XCTAssertEqual(FirstSteps.breathing(r, asking: nil), .night, "resting: the first one still unlit")
        var facts = new
        facts.nightCount = 1
        _ = r.update(facts, now: now, calendar: calendar)
        XCTAssertNil(FirstSteps.breathing(r, asking: .lastNight("2026-11-21")), "it's lit, and nothing else is next")
        XCTAssertEqual(FirstSteps.breathing(r, asking: nil), .person)
    }

    // MARK: Up and running

    func testItRetiresWithThreeNightsAndSomeone() {
        var facts = new
        facts.nightCount = 3
        XCTAssertFalse(record(facts, saturdayMorning).retired, "nobody yet")
        facts.nightCount = 2
        facts.hasPerson = true
        XCTAssertFalse(record(facts, saturdayMorning).retired)
        facts.nightCount = 3
        var r = record(facts, saturdayMorning)
        XCTAssertTrue(r.retired, "a place isn't needed")
        XCTAssertNil(ask(r, facts, saturdayMorning))
        XCTAssertNil(FirstSteps.breathing(r, asking: nil))
        _ = r.update(new, now: saturdayMorning, calendar: calendar)
        XCTAssertTrue(r.retired, "for good, even with the nights deleted")
    }

    func testItRetiresAfterAMonthEitherWay() {
        var r = record(new, saturdayMorning)
        _ = r.update(new, now: at(12, 20, 10), calendar: calendar)
        XCTAssertFalse(r.retired)
        _ = r.update(new, now: at(12, 21, 10), calendar: calendar)
        XCTAssertTrue(r.retired)
    }

    func testTheRecordSurvivesBeingSaved() throws {
        var r = record(new, saturdayMorning)
        r.answer(.lastNight("2026-11-20"), now: saturdayMorning, calendar: calendar)
        let back = try JSONDecoder().decode(FirstStepsRecord.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        XCTAssertNil(FirstStepsRecord.key(userId: " "))
        XCTAssertNotEqual(FirstStepsRecord.key(userId: "a"), FirstStepsRecord.key(userId: "b"))
    }

    // MARK: One card at a time

    func testOnlyOneTopCardShows() {
        XCTAssertEqual(FeedTopCard.pick(Set(FeedTopCard.allCases)), .newYears)
        XCTAssertEqual(FeedTopCard.pick([.guide, .lastNight]), .lastNight)
        XCTAssertEqual(FeedTopCard.pick([.guide, .logNight]), .logNight)
        XCTAssertEqual(FeedTopCard.pick([.logNight, .lastNight]), .lastNight)
        XCTAssertEqual(FeedTopCard.pick([.guide]), .guide)
        XCTAssertNil(FeedTopCard.pick([]))
        // The tip goes before the guide and the first-night card, never before New Year's or last night.
        XCTAssertEqual(FeedTopCard.pick([.tip, .logNight, .guide, .week, .invite]), .tip)
        XCTAssertEqual(FeedTopCard.pick([.tip, .lastNight]), .lastNight)
        XCTAssertEqual(FeedTopCard.pick([.tip, .newYears]), .newYears)
        XCTAssertEqual(FeedTopCard.pick([.guide, .week, .invite]), .guide)
        XCTAssertEqual(FeedTopCard.pick([.week, .invite]), .week)
    }

    /// The feed asks `FeedTopCard` before drawing each of them. Without it, New Year's, "Is this the
    /// Theo…", "Were you out?" and "Out this weekend?" could all ask at once.
    func testTheFeedDrawsOnlyTheTopCard() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let feed = try String(contentsOf: root.appendingPathComponent("LoreApp/Views/FeedView.swift"), encoding: .utf8)
        // Every card is a case of the one switch, and drawn nowhere else.
        for card in ["case .joined: JoinedLinkCards(", "case .lastNight: leadCard", "case .tip: FirstTipSlot(.feed)",
                     "case .week: if let today { weekLead(today) }", "case .invite: if !showsFirstRun { inviteButtons }",
                     "showsGuide: top == .guide", "if top == .invite {\n            FeedFirstRunCard(",
                     "if top == .invite {\n            PrimaryButton(title: \"Invite friends\""] {
            XCTAssertTrue(feed.contains(card), card)
        }
        for piece in ["JoinedLinkCards(", "FirstTipSlot(.feed)", "LogNightCardView(", "weekLead(today)"] {
            XCTAssertEqual(feed.components(separatedBy: piece).count, 2, "\(piece) is drawn once")
        }
    }

    func testTheCopyHasNoCountsOrPressure() {
        let questions: [GuideQuestion] = [.foundNights, .lastNight("2026-11-20"), .weekend(["2026-11-13"]),
                                          .plan(.tonight), .plan(.weekend), .plan(.nextWeekend),
                                          .people]
        for q in questions {
            for line in [FirstStepsCopy.title(q), FirstStepsCopy.yes(q), FirstStepsCopy.no(q),
                         FirstStepsCopy.replyToYes(q), FirstStepsCopy.replyToNo(q)] {
                XCTAssertFalse(line.isEmpty)
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
                XCTAssertFalse(line.contains("!"), line)
            }
        }
        XCTAssertNil(FirstStepsCopy.faces(0))
    }
}
