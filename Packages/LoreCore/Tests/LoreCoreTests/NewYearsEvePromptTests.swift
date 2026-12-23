import XCTest
@testable import LoreCore

/// When the New Year's Eve card shows: January 1 to 7 on the phone's clock, once your nights have
/// loaded, while that night isn't logged or waved off. And what January 1 alone does.
final class NewYearsEvePromptTests: XCTestCase {

    private func calendar(_ zone: String, _ id: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0,
                    in zone: String = "America/New_York") -> Date {
        calendar(zone).date(from: DateComponents(year: year, month: month, day: day,
                                                 hour: hour, minute: minute, second: second))!
    }

    private func prompt(_ now: Date, zone: String = "America/New_York", loaded: Bool = true,
                        logged: Set<String> = [], dismissed: String? = nil) -> String? {
        newYearsEvePromptNight(now: now, calendar: calendar(zone), libraryLoaded: loaded,
                               loggedNightDates: logged, dismissedNight: dismissed)
    }

    // MARK: The window

    func testShowsAllOfJanuaryFirst() {
        for now in [at(2027, 1, 1, 0), at(2027, 1, 1, 3), at(2027, 1, 1, 10), at(2027, 1, 1, 23, 59, 59)] {
            XCTAssertEqual(prompt(now), "2026-12-31", "\(now)")
        }
    }

    func testShowsForTheWeek() {
        for now in [at(2027, 1, 2, 0), at(2027, 1, 4, 12), at(2027, 1, 7, 23, 59, 59)] {
            XCTAssertEqual(prompt(now), "2026-12-31", "\(now)")
            XCTAssertNil(prompt(now, logged: ["2026-12-31"]), "logged: \(now)")
            XCTAssertNil(prompt(now, dismissed: "2026-12-31"), "closed for good: \(now)")
        }
    }

    func testHiddenOutsideTheWeek() {
        for now in [at(2026, 12, 31, 23, 59, 59), at(2027, 1, 8, 0), at(2027, 2, 1, 10), at(2026, 12, 1, 10)] {
            XCTAssertNil(prompt(now), "\(now)")
        }
    }

    func testAsksAboutTheYearThatJustEnded() {
        XCTAssertEqual(prompt(at(2028, 1, 1, 9)), "2027-12-31")
    }

    // MARK: Time zones

    /// One moment, three phones: 10 PM on Dec 31 in New York is already Jan 1 in London and Tokyo.
    func testTheWindowFollowsThePhonesTimeZone() {
        let now = at(2026, 12, 31, 22)
        XCTAssertNil(prompt(now))
        XCTAssertEqual(prompt(now, zone: "Europe/London"), "2026-12-31")
        XCTAssertEqual(prompt(now, zone: "Asia/Tokyo"), "2026-12-31")
    }

    /// And 10 AM on Jan 8 in Auckland is still Jan 7 in Honolulu.
    func testTheWindowClosesByThePhonesTimeZone() {
        let now = at(2027, 1, 8, 10, in: "Pacific/Auckland")
        XCTAssertNil(prompt(now, zone: "Pacific/Auckland"))
        XCTAssertEqual(prompt(now, zone: "Pacific/Honolulu"), "2026-12-31")
    }

    /// Nights are stored in the Gregorian calendar, so a phone set to another one asks the same.
    func testOtherPhoneCalendarsAskAboutTheSameNight() {
        for id in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .hebrew] {
            XCTAssertEqual(newYearsEveToAskAbout(now: at(2027, 1, 1, 9), calendar: calendar("America/New_York", id)),
                           "2026-12-31", "\(id)")
        }
    }

    // MARK: Already logged, not loaded, dismissed

    func testHiddenOnceTheNightIsLogged() {
        XCTAssertNil(prompt(at(2027, 1, 1, 10), logged: ["2026-12-31"]))
        XCTAssertNotNil(prompt(at(2027, 1, 1, 10), logged: ["2026-12-30", "2025-12-31"]))
    }

    /// Logged at 2 AM from "+", the night is dated Jan 1 but is about Dec 31.
    func testANightLoggedAfterMidnightCounts() {
        let cal = calendar("America/New_York")
        let evening = nightOfDate("2027-01-01", loggedAt: at(2027, 1, 1, 2), calendar: cal)
        XCTAssertNil(prompt(at(2027, 1, 1, 10), logged: [evening]))
    }

    /// Dec 30's night, logged at 2 AM on Dec 31, isn't New Year's Eve.
    func testTheNightBeforeLoggedAfterMidnightDoesNotCount() {
        let cal = calendar("America/New_York")
        let evening = nightOfDate("2026-12-31", loggedAt: at(2026, 12, 31, 2), calendar: cal)
        XCTAssertEqual(prompt(at(2027, 1, 1, 10), logged: [evening]), "2026-12-31")
    }

    func testWaitsForYourNightsToLoad() {
        XCTAssertNil(prompt(at(2027, 1, 1, 10), loaded: false))
    }

    func testADismissalLastsForThatNewYearsEveOnly() {
        XCTAssertNil(prompt(at(2027, 1, 1, 10), dismissed: "2026-12-31"))
        XCTAssertEqual(prompt(at(2028, 1, 1, 10), dismissed: "2026-12-31"), "2027-12-31")
    }

    // MARK: One morning prompt a day

    func testTheMorningIsTakenOnlyOnJanuaryFirstWithTheNightUnlogged() {
        let cal = calendar("America/New_York")
        func owns(_ now: Date, _ logged: Set<String> = []) -> Bool {
            newYearsEveOwnsTheMorning(now: now, calendar: cal, loggedNightDates: logged)
        }
        XCTAssertTrue(owns(at(2027, 1, 1, 10)))
        XCTAssertFalse(owns(at(2027, 1, 1, 10), ["2026-12-31"]))
        for day in 2...7 { XCTAssertFalse(owns(at(2027, 1, day, 10)), "Jan \(day): the draft has its mornings") }
        XCTAssertFalse(owns(at(2026, 12, 31, 10)))
    }

    // MARK: What Lore opens on

    private func opens(_ now: Date, loaded: Bool = true, logged: Set<String> = [], dismissed: String? = nil,
                       opened: String? = nil, draft: String? = nil) -> String? {
        newYearsEveToOpenOn(now: now, calendar: calendar("America/New_York"), libraryLoaded: loaded,
                            loggedNightDates: logged, dismissedNight: dismissed, openedNight: opened, draftNight: draft)
    }

    func testOpensOnTheNightOnJanuaryFirstOnceItIsOver() {
        XCTAssertEqual(opens(at(2027, 1, 1, 7)), "2026-12-31")
        XCTAssertEqual(opens(at(2027, 1, 1, 23, 59)), "2026-12-31")
        for now in [at(2026, 12, 31, 22), at(2027, 1, 1, 0, 1), at(2027, 1, 1, 6, 59), at(2027, 1, 2, 9)] {
            XCTAssertNil(opens(now), "\(now)")
        }
    }

    func testOpensOnceAndNeverOverAnAnswer() {
        let morning = at(2027, 1, 1, 10), night = "2026-12-31"
        XCTAssertNil(opens(morning, opened: night))
        XCTAssertNil(opens(morning, logged: [night]))
        XCTAssertNil(opens(morning, dismissed: night))
        XCTAssertNil(opens(morning, loaded: false))
        XCTAssertEqual(opens(at(2028, 1, 1, 10), opened: night), "2027-12-31", "last year's doesn't count")
    }

    /// New night out would put another night's draft back instead of New Year's Eve.
    func testAnotherNightsDraftKeepsItFromOpening() {
        XCTAssertNil(opens(at(2027, 1, 1, 10), draft: "2026-12-29"))
        XCTAssertEqual(opens(at(2027, 1, 1, 10), draft: "2026-12-31"), "2026-12-31")
    }

    // MARK: The words

    func testTheTitleFitsTheDay() {
        let cal = calendar("America/New_York")
        XCTAssertEqual(NewYearsEvePromptCopy.title(now: at(2027, 1, 1, 9), calendar: cal), "Log your New Year's Eve")
        for day in 2...7 {
            XCTAssertEqual(NewYearsEvePromptCopy.title(now: at(2027, 1, day, 9), calendar: cal),
                           "What did you do on New Year's?")
        }
    }

    func testIsNewYearsEve() {
        XCTAssertTrue(isNewYearsEve("2026-12-31"))
        for other in ["2026-12-30", "2027-01-01", "Dec 31", "", "2026-12-31T00:00:00"] {
            XCTAssertFalse(isNewYearsEve(other), other)
        }
    }
}
