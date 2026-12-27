import XCTest
@testable import LoreCore

/// Last weekend's people, from sign-up to the night (`WeekendPicks`): which weekend, how long they're
/// kept, which night opens, what the guide asks first, and that they go on the night once.
final class WeekendPicksTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    // November 2026: the 14th and 21st are Saturdays.
    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private let ava = WeekendPicks.Person(name: "Ava Work", userId: "A1", username: "ava.b", displayName: "Ava Brooks")
    private let sam = WeekendPicks.Person(name: "Sam Park", contactId: "card-sam")

    private func picks(_ now: Date) -> WeekendPicks {
        WeekendPicks(people: [sam, ava], now: now, calendar: calendar)!
    }

    // MARK: Which weekend

    func testLastWeekendIsTheOneJustOver() {
        let last = ["2026-11-13", "2026-11-14", "2026-11-15"]
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(16, 9), calendar: calendar), last, "Monday")
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(20, 22), calendar: calendar), last, "Friday night")
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(21, 12), calendar: calendar), last, "Saturday, before going out")
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(22, 3), calendar: calendar), last, "still Saturday night")
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(22, 12), calendar: calendar), ["2026-11-20", "2026-11-21"],
                       "Sunday: Sunday night hasn't happened")
        XCTAssertEqual(WeekendPicks.lastWeekend(now: at(23, 3), calendar: calendar), ["2026-11-20", "2026-11-21"],
                       "Sunday night, still going")
    }

    // MARK: Which night opens

    func testTheNightWithTheMostPhotosElseSaturday() {
        let nights = ["2026-11-13", "2026-11-14", "2026-11-15"]
        XCTAssertEqual(WeekendPicks.nightToBuild(nights, photos: [:]), "2026-11-14", "no photo access")
        XCTAssertEqual(WeekendPicks.nightToBuild(nights, photos: ["2026-11-13": 12, "2026-11-14": 3]), "2026-11-13")
        XCTAssertEqual(WeekendPicks.nightToBuild(nights, photos: ["2026-11-13": 5, "2026-11-14": 5]), "2026-11-14")
        XCTAssertEqual(WeekendPicks.nightToBuild(nights, photos: ["2026-11-13": 0]), "2026-11-14")
        XCTAssertEqual(WeekendPicks.nightToBuild(["2026-11-13", "2026-11-15"], photos: [:]), "2026-11-13", "Saturday is logged")
        XCTAssertNil(WeekendPicks.nightToBuild([], photos: ["2026-11-13": 4]))
    }

    // MARK: Kept for a week

    func testTheyreForgottenAfterAWeek() {
        let p = picks(at(16, 9))
        XCTAssertTrue(p.isCurrent(now: at(22, 23), calendar: calendar))
        XCTAssertFalse(p.isCurrent(now: at(23, 9), calendar: calendar))
        XCTAssertFalse(p.isCurrent(now: at(10, 9), calendar: calendar), "a clock set back")
        XCTAssertNil(WeekendPicks(people: [], now: at(16, 9), calendar: calendar), "Skip keeps nothing")
        XCTAssertNil(WeekendPicks.key(userId: " "))
        XCTAssertNotEqual(WeekendPicks.key(userId: "u1"), WeekendPicks.key(userId: "u2"))
    }

    /// No phone number is kept with them, whatever else changes.
    func testWhatIsKeptHasNoNumber() throws {
        let data = try JSONEncoder().encode(picks(at(16, 9)))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let people = try XCTUnwrap(json["people"] as? [[String: Any]])
        let allowed: Set<String> = ["name", "userId", "username", "displayName", "avatarUrl", "contactId"]
        for person in people { XCTAssertTrue(Set(person.keys).isSubset(of: allowed), "\(person.keys)") }
    }

    // MARK: On the night

    func testEveryoneGoesOnTheNightOnce() {
        let p = picks(at(16, 9))
        let once = p.adding(to: WhoPeople(person: "Dana Cole", tagged: []))
        XCTAssertEqual(once.tagged.map(\.id), ["A1"])
        XCTAssertEqual(once.pending, ["Dana Cole", "Sam Park"])
        XCTAssertEqual(p.adding(to: once), once)
        // An account goes by its own name: what you call someone in your contacts isn't shown to anyone.
        XCTAssertEqual(once.tagged.map(whoName(of:)), ["Ava Brooks"])
        XCTAssertFalse(once.person.contains("Ava Work"))
        XCTAssertTrue(p.adding(to: WhoPeople(person: "", tagged: []), blockedIds: ["a1"]).tagged.isEmpty)
    }

    // MARK: The guide

    private func ask(_ facts: FirstStepsFacts, _ now: Date, answered: [GuideQuestion] = []) -> GuideQuestion? {
        var r = FirstStepsRecord()
        _ = r.update(facts, now: now, calendar: calendar)
        for q in answered { r.answer(q, now: now, calendar: calendar) }
        return FirstSteps.question(r, facts: facts, now: now, calendar: calendar)
    }

    func testTheirNightIsAskedAboutFirst() {
        let now = at(17, 12)
        var facts = FirstStepsFacts(hasPerson: false, hasPlace: false, hasFoundNights: true, weekendPicks: picks(now))
        let build = GuideQuestion.build(with: "Sam and Ava", nights: ["2026-11-13", "2026-11-14", "2026-11-15"])
        XCTAssertEqual(ask(facts, now), build)
        XCTAssertEqual(FirstStepsCopy.title(build), "Build your night with Sam and Ava")
        XCTAssertEqual(build.nightToLog, "2026-11-14")
        XCTAssertEqual(ask(facts, now, answered: [build]), .foundNights, "Not now puts it away")
        facts.hasFoundNights = false
        XCTAssertEqual(ask(facts, now, answered: [build]), .people, "the same weekend isn't asked about twice")

        facts.weekendPicks = nil
        XCTAssertEqual(ask(facts, now), .weekend(["2026-11-13", "2026-11-14", "2026-11-15"]), "no picks: as before")
    }

    /// Ranking a night can tell followers and tagged friends on Lore, so the card never says it won't.
    func testTheCardDoesNotSayNobodyIsTold() {
        let build = GuideQuestion.build(with: "Sam and Ava", nights: ["2026-11-14"])
        let words = [FirstStepsCopy.title(build), FirstStepsCopy.detail(build) ?? "", FirstStepsCopy.yes(build)]
            .joined(separator: " ").lowercased()
        for claim in ["nobody", "nothing is sent", "message"] { XCTAssertFalse(words.contains(claim), words) }
    }

    func testLoggedNightsAndOldPicksArentAskedAbout() {
        let now = at(17, 12)
        var facts = FirstStepsFacts(loggedNights: ["2026-11-14"], hasPerson: false, hasPlace: false, weekendPicks: picks(now))
        XCTAssertEqual(ask(facts, now)?.nights, ["2026-11-13", "2026-11-15"])
        facts.loggedNights = ["2026-11-13", "2026-11-14", "2026-11-15"]
        XCTAssertEqual(ask(facts, now), .people)
        facts.loggedNights = []
        XCTAssertEqual(ask(facts, at(25, 12)), .weekend(["2026-11-20", "2026-11-21", "2026-11-22"]), "a week on: as before")
    }
}
