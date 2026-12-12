import XCTest
@testable import LoreCore

/// When the "Out last night?" reminder fires, which logged nights cancel it, and when
/// opening the app cancels it. All in a fixed time zone so the results don't depend on
/// the machine running the tests.
final class LastNightReminderTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func utc(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    // MARK: lastNightReminderDate

    func testNinePMRemindsAtElevenTheNextMorning() {
        let fire = lastNightReminderDate(now: local(2026, 12, 4, 21), calendar: calendar)
        XCTAssertEqual(fire, local(2026, 12, 5, 11))
    }

    func testOneAMRemindsAtElevenThatSameMorning() {
        let fire = lastNightReminderDate(now: local(2026, 12, 5, 1), calendar: calendar)
        XCTAssertEqual(fire, local(2026, 12, 5, 11))
    }

    func testAfternoonHasNoReminder() {
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 4, 15), calendar: calendar))
    }

    /// The night runs until 7 AM (`nightAfterMidnightEndHour`); 5 AM used to be out.
    func testSevenAMHasNoReminder() {
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 7), calendar: calendar))
    }

    func testWindowEdges() {
        // 6:00 PM is in; 5:59 PM is out.
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 4, 18), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 4, 17, 59), calendar: calendar))
        // Midnight and 3:59 AM remind at 11:00; 4:00 to 6:59 AM (a late one) at 13:00;
        // 7:00 AM is out. (4:00 AM used to be out: the night ended at 4.)
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 0), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 3, 59), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 4), calendar: calendar),
                       local(2026, 12, 5, 13))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 6, 59), calendar: calendar),
                       local(2026, 12, 5, 13))
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 7), calendar: calendar))
    }

    func testNewYearsEveRollsIntoTheNextYear() {
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 31, 23), calendar: calendar),
                       local(2027, 1, 1, 11))
    }

    /// Clocks go forward at 2 AM on March 8, 2026 in New York. The reminder is still
    /// 11:00 on the clock (15:00 UTC, EDT), only 13 hours after 9 PM the night before.
    func testSpringForwardStillFiresAtElevenOnTheClock() {
        let now = local(2026, 3, 7, 21)
        let fire = lastNightReminderDate(now: now, calendar: calendar)
        XCTAssertEqual(fire, utc("2026-03-08T15:00:00Z"))
        XCTAssertEqual(fire.map { calendar.component(.hour, from: $0) }, 11)
        XCTAssertEqual(fire?.timeIntervalSince(now), TimeInterval(13 * 3600))
        // 1:30 AM, before the jump, reminds the same morning.
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-03-08T06:30:00Z"), calendar: calendar),
                       utc("2026-03-08T15:00:00Z"))
    }

    /// Clocks go back at 2 AM on November 1, 2026, so 1:30 AM happens twice. Both are
    /// during the night, and both remind at 11:00 EST (16:00 UTC).
    func testFallBackStillFiresAtElevenOnTheClock() {
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 10, 31, 21), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-11-01T05:30:00Z"), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))   // 1:30 AM EDT
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-11-01T06:30:00Z"), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))   // 1:30 AM EST
    }

    func testUsesTheCalendarsTimeZone() {
        // 02:00 UTC is 9 PM the evening before in New York, but 11 AM in Tokyo.
        let now = utc("2026-12-05T02:00:00Z")
        XCTAssertEqual(lastNightReminderDate(now: now, calendar: calendar), local(2026, 12, 5, 11))
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertNil(lastNightReminderDate(now: now, calendar: tokyo))
    }

    // MARK: lastNightReminderNightDate

    func testNightDateIsTheEveningBefore() {
        XCTAssertEqual(lastNightReminderNightDate(fireDate: local(2026, 12, 5, 11), calendar: calendar),
                       "2026-12-04")
    }

    func testNightDateAcrossAMonthAndYear() {
        XCTAssertEqual(lastNightReminderNightDate(fireDate: local(2027, 1, 1, 11), calendar: calendar),
                       "2026-12-31")
        XCTAssertEqual(lastNightReminderNightDate(fireDate: local(2026, 3, 1, 11), calendar: calendar),
                       "2026-02-28")
    }

    // MARK: nightOfDate

    /// Friday's night logged at 1 AM Saturday keeps the add flow's default date, Saturday.
    /// It's about Friday, so it must not count as Saturday's night (and drop Saturday
    /// evening's reminder).
    func testNightLoggedAfterMidnightWithThatDaysDateIsTheEveningBefore() {
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 1), calendar: calendar),
                       "2026-12-04")
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 4, 59), calendar: calendar),
                       "2026-12-04")
        XCTAssertEqual(nightOfDate("2027-01-01", loggedAt: local(2027, 1, 1, 2), calendar: calendar),
                       "2026-12-31")
    }

    /// The night ends at 7 AM now (it was 5 AM): logged at 7:00 or later keeps the date.
    func testSevenAMAndLaterKeepTheDate() {
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 7), calendar: calendar),
                       "2026-12-05")
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 21), calendar: calendar),
                       "2026-12-05")
    }

    func testAnotherDateOrUnknownLogTimeKeepsTheDate() {
        // Picked the evening's date after midnight.
        XCTAssertEqual(nightOfDate("2026-12-04", loggedAt: local(2026, 12, 5, 1), calendar: calendar),
                       "2026-12-04")
        // Logged days later.
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 8, 1), calendar: calendar),
                       "2026-12-05")
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: nil, calendar: calendar), "2026-12-05")
    }

    // MARK: Non-Gregorian phone calendars

    /// Regression: on a phone set to the Buddhist or Japanese calendar, the reminder's night
    /// came out as "2569-12-04" or "0008-12-04". It never matched a logged night (stored
    /// Gregorian), so it was never cancelled, and tapping it dated the new night to that year.
    func testNightDatesAreGregorianOnNonGregorianCalendars() {
        for id in [Calendar.Identifier.buddhist, .japanese] {
            var other = Calendar(identifier: id)
            other.timeZone = calendar.timeZone
            XCTAssertEqual(lastNightReminderNightDate(fireDate: local(2026, 12, 5, 11), calendar: other),
                           "2026-12-04", "\(id)")
            XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 1), calendar: other),
                           "2026-12-04", "\(id)")
            XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: local(2026, 12, 5, 21), calendar: other),
                           "2026-12-05", "\(id)")
        }
    }

    // MARK: lastNightReminderShouldCancelOnOpen

    /// Home at 4:30 AM, a glance at the feed, then sleep: the reminder stays.
    func testJustOpeningTheNextMorningKeepsIt() {
        let fire = local(2026, 12, 5, 11)
        for now in [local(2026, 12, 5, 4), local(2026, 12, 5, 4, 30), local(2026, 12, 5, 9),
                    local(2026, 12, 5, 10, 59), local(2026, 12, 5, 1)] {
            XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: now, fireDate: fire, nightLogged: false))
        }
    }

    func testOpeningCancelsOnceThatNightIsLogged() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 9), fireDate: fire, nightLogged: true))
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 4, 23), fireDate: fire, nightLogged: true))
    }

    func testOpeningCancelsOnceItsTimeHasPassed() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: fire, fireDate: fire, nightLogged: false))
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 14), fireDate: fire, nightLogged: false))
    }
}
