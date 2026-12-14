import XCTest
@testable import LoreCore

/// A night out runs until 7 AM (it was 5 AM, and 4 AM for the reminder): one end hour,
/// `nightAfterMidnightEndHour`, for night dates, timeline order, "is the night over" and the
/// "Out last night?" reminder's window. Leaving the app between 4 and 7 AM is a late one, so
/// the reminder waits until 13:00. All in New York time so results don't depend on the machine.
final class NightEndsAtSevenTests: XCTestCase {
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

    // MARK: One end hour

    func testOneSharedEndHourAtSeven() {
        XCTAssertEqual(nightAfterMidnightEndHour, 7)
        XCTAssertEqual(lastNightReminderNightEndHour, nightAfterMidnightEndHour)
    }

    // MARK: 4:30, 5:30 and 6:59 AM are still last night; 7:00 AM is the new day

    func testSmallHoursUntilSevenAreThePreviousNight() {
        for (h, m) in [(4, 30), (5, 30), (6, 59)] {
            let t = local(2026, 12, 5, h, m)
            let label = "\(h):\(m)"
            XCTAssertEqual(visitNightDate(arrivedAt: t, calendar: calendar), "2026-12-04", label)
            XCTAssertEqual(currentNightDate(now: t, calendar: calendar), "2026-12-04", label)
            XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: t, calendar: calendar), "2026-12-04", label)
            XCTAssertFalse(nightIsOver("2026-12-04", now: t, calendar: calendar), label)
            XCTAssertEqual(nightDay(of: t, calendar: calendar), local(2026, 12, 4, 0), label)
        }
    }

    func testSevenAMIsTheNewDay() {
        let t = local(2026, 12, 5, 7)
        XCTAssertEqual(visitNightDate(arrivedAt: t, calendar: calendar), "2026-12-05")
        XCTAssertEqual(currentNightDate(now: t, calendar: calendar), "2026-12-05")
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: t, calendar: calendar), "2026-12-05")
        XCTAssertTrue(nightIsOver("2026-12-04", now: t, calendar: calendar))
        XCTAssertFalse(nightIsOver("2026-12-05", now: t, calendar: calendar))
        XCTAssertEqual(nightDay(of: t, calendar: calendar), local(2026, 12, 5, 0))
    }

    /// Logging the night at 5:30 AM with the add flow's default date (that day) counts as the
    /// evening before, and picking the evening's date stays the evening.
    func testNightLoggedAtFiveThirtyIsTheEveningBefore() {
        let loggedAt = local(2026, 12, 5, 5, 30)
        XCTAssertEqual(nightOfDate("2026-12-05", loggedAt: loggedAt, calendar: calendar), "2026-12-04")
        XCTAssertEqual(nightOfDate("2026-12-04", loggedAt: loggedAt, calendar: calendar), "2026-12-04")
    }

    // MARK: Reminder at 11:00 vs 13:00

    func testReminderAtElevenBeforeFourAndThirteenFromFourToSeven() {
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 4, 23), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 2), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 3, 59), calendar: calendar),
                       local(2026, 12, 5, 11))
        for (h, m) in [(4, 0), (4, 30), (5, 30), (6, 59)] {
            XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, h, m), calendar: calendar),
                           local(2026, 12, 5, 13), "\(h):\(m)")
        }
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 7), calendar: calendar))
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 12), calendar: calendar))
    }

    /// The 13:00 reminder asks about the same night the late stop, visit and log belong to.
    func testLateReminderAsksAboutTheSameNight() throws {
        let leftApp = local(2026, 12, 5, 5, 30)
        let fire = try XCTUnwrap(lastNightReminderDate(now: leftApp, calendar: calendar))
        let night = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        XCTAssertEqual(night, "2026-12-04")
        XCTAssertEqual(night, currentNightDate(now: leftApp, calendar: calendar))
        XCTAssertEqual(night, visitNightDate(arrivedAt: local(2026, 12, 5, 6, 10), calendar: calendar))
        // Opening Lore at 11:30 after a late one keeps the 13:00 reminder.
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 11, 30),
                                                           fireDate: fire, nightLogged: false))
    }

    // MARK: Stop order across midnight up to 7 AM

    func testStopsSortAcrossMidnightUntilSeven() {
        let eightPM = 20 * 60, elevenPM = 23 * 60, oneThirty = 90, fourFortyFive = 4 * 60 + 45
        let sixTen = 6 * 60 + 10, sixFiftyNine = 6 * 60 + 59, sevenAM = 7 * 60
        let typed = [sixTen, elevenPM, sevenAM, oneThirty, eightPM, sixFiftyNine, fourFortyFive]
        let sorted = typed.sorted { nightTimelineKey($0) < nightTimelineKey($1) }
        // 7:00 AM is the new day, so it sorts before the evening, as 5:00 AM used to.
        XCTAssertEqual(sorted, [sevenAM, eightPM, elevenPM, oneThirty, fourFortyFive, sixTen, sixFiftyNine])
        XCTAssertLessThan(nightTimelineKey(elevenPM), nightTimelineKey(sixTen))
    }

    // MARK: Daylight saving

    /// Clocks go forward at 2 AM on March 8, 2026. 6:30 AM EDT is still Saturday's night and
    /// reminds at 13:00 EDT (17:00 UTC); 7:00 AM EDT is Sunday.
    func testSpringForwardLateNight() {
        let sixThirty = utc("2026-03-08T10:30:00Z")
        XCTAssertEqual(calendar.component(.hour, from: sixThirty), 6)
        XCTAssertEqual(currentNightDate(now: sixThirty, calendar: calendar), "2026-03-07")
        XCTAssertEqual(lastNightReminderDate(now: sixThirty, calendar: calendar), utc("2026-03-08T17:00:00Z"))
        let seven = utc("2026-03-08T11:00:00Z")
        XCTAssertEqual(currentNightDate(now: seven, calendar: calendar), "2026-03-08")
        XCTAssertNil(lastNightReminderDate(now: seven, calendar: calendar))
    }

    /// Clocks go back at 2 AM on November 1, 2026. 6:30 AM EST is still Saturday's night and
    /// reminds at 13:00 EST (18:00 UTC); 7:00 AM EST is Sunday.
    func testFallBackLateNight() {
        let sixThirty = utc("2026-11-01T11:30:00Z")
        XCTAssertEqual(calendar.component(.hour, from: sixThirty), 6)
        XCTAssertEqual(currentNightDate(now: sixThirty, calendar: calendar), "2026-10-31")
        XCTAssertEqual(lastNightReminderDate(now: sixThirty, calendar: calendar), utc("2026-11-01T18:00:00Z"))
        let seven = utc("2026-11-01T12:00:00Z")
        XCTAssertEqual(currentNightDate(now: seven, calendar: calendar), "2026-11-01")
        XCTAssertNil(lastNightReminderDate(now: seven, calendar: calendar))
    }

    // MARK: Year boundary

    func testNewYearsEveRunsUntilSevenOnNewYearsDay() throws {
        let late = local(2027, 1, 1, 6, 30)
        XCTAssertEqual(currentNightDate(now: late, calendar: calendar), "2026-12-31")
        XCTAssertEqual(visitNightDate(arrivedAt: local(2027, 1, 1, 5, 30), calendar: calendar), "2026-12-31")
        XCTAssertEqual(nightOfDate("2027-01-01", loggedAt: local(2027, 1, 1, 4, 30), calendar: calendar),
                       "2026-12-31")
        XCTAssertFalse(nightIsOver("2026-12-31", now: local(2027, 1, 1, 6, 59), calendar: calendar))
        XCTAssertTrue(nightIsOver("2026-12-31", now: local(2027, 1, 1, 7), calendar: calendar))
        let fire = try XCTUnwrap(lastNightReminderDate(now: late, calendar: calendar))
        XCTAssertEqual(fire, local(2027, 1, 1, 13))
        XCTAssertEqual(lastNightReminderNightDate(fireDate: fire, calendar: calendar), "2026-12-31")
    }

    // MARK: Weekly recap week

    /// The Nights screen's recap is built from the night it is now (`currentNightDate`). Until
    /// 7 AM on Monday, Sunday's night is still going, so last week isn't recapped yet.
    func testRecapWeekWaitsForSundaysNightToEnd() {
        let mondayLate = currentNightDate(now: local(2026, 12, 14, 6, 30), calendar: calendar)
        XCTAssertEqual(mondayLate, "2026-12-13")
        XCTAssertEqual(lastFullWeek(before: mondayLate)?.start, "2026-11-30")
        let mondayMorning = currentNightDate(now: local(2026, 12, 14, 7), calendar: calendar)
        XCTAssertEqual(lastFullWeek(before: mondayMorning)?.start, "2026-12-07")
        XCTAssertEqual(lastFullWeek(before: mondayMorning)?.end, "2026-12-13")
    }
}
