import XCTest
@testable import LoreCore

/// BB-37: the weekly streak (now shown on the ranking's Saved screen, no longer on the recap card)
/// is counted in the recap's own Monday-to-Sunday weeks, as of the given last day, never in the
/// phone's weeks or up to today.
final class RecapWeekStreakTests: XCTestCase {

    /// A US phone's calendar: Sunday-first weeks. The old streak used `Calendar.current`.
    private var usCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "en_US")
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func usDay(_ y: Int, _ m: Int, _ d: Int) -> Date {
        usCalendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    // MARK: The repro

    /// US locale, nights on Mon Nov 30 and Sun Dec 6, recap for Nov 30 to Dec 6: one week, so a
    /// 1-week streak. The phone's Sunday-first weeks put the two nights in different weeks and
    /// showed "2-week streak" on a recap that covers one.
    func testUSPhoneNightsOnMondayAndSundayOfTheRecapWeekAreOneWeek() {
        // The data really does split on a US phone's weeks.
        let us = usCalendar
        XCTAssertEqual(us.firstWeekday, 1)
        XCTAssertNotEqual(us.dateInterval(of: .weekOfYear, for: usDay(2026, 11, 30))?.start,
                          us.dateInterval(of: .weekOfYear, for: usDay(2026, 12, 6))?.start)

        let nights = ["2026-11-30", "2026-12-06"]
        var db = AppDatabase()
        for (i, date) in nights.enumerated() {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: date, stopIds: [])
        }
        let recap = weeklyRecap(db: db, today: "2026-12-09")
        XCTAssertEqual(recap?.weekStart, "2026-11-30")
        XCTAssertEqual(recap?.weekEnd, "2026-12-06")
        XCTAssertEqual(recap?.nights, 2)

        let streak = recapWeekStreak(nightDates: db.evenings.values.map(\.date), weekEnd: recap!.weekEnd)
        XCTAssertEqual(streak, 1)
    }

    // MARK: Weeks and cut-off

    func testCountsConsecutiveMondayWeeksBackFromTheRecapWeek() {
        // Weeks of Nov 16, Nov 23 and Nov 30 (each Monday to Sunday).
        let nights = ["2026-11-22", "2026-11-23", "2026-12-06"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 3)
    }

    func testNightsAfterTheRecapWeekDontCount() {
        // Tue Dec 8 is in the week still going when the recap is read. It doesn't add a week.
        let nights = ["2026-11-30", "2026-12-08", "2026-12-12"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 1)
    }

    func testSundayBelongsToTheWeekBeforeIt() {
        // Sun Nov 29 closes the week of Nov 23, so it joins Mon Nov 30's week in a streak of 2.
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-29", "2026-11-30"], weekEnd: "2026-12-06"), 2)
        // Sun Nov 22 is two weeks back: a gap.
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-22", "2026-11-30"], weekEnd: "2026-12-06"), 1)
    }

    func testAGapEndsTheStreak() {
        let nights = ["2026-11-02", "2026-11-09", "2026-11-30"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 1)
    }

    func testEmptyRecapWeekIsZero() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-23", "2026-12-08"], weekEnd: "2026-12-06"), 0)
        XCTAssertEqual(recapWeekStreak(nightDates: [], weekEnd: "2026-12-06"), 0)
    }

    func testCrossesNewYear() {
        // Weeks of Dec 21, Dec 28 (Mon Dec 28 to Sun Jan 3) and Jan 4.
        let nights = ["2026-12-27", "2027-01-01", "2027-01-10"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2027-01-10"), 3)
    }

    func testStoredDatesWithATimeAndUndatedNights() {
        let nights = ["2026-11-24T23:30:00", "2026-12-06T21:00:00Z", "May 3", ""]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 2)
    }

    func testBadWeekEndIsZero() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-12-06"], weekEnd: "May 3"), 0)
    }

    /// The streak's weeks are the recap's weeks, every week of a year.
    func testEveryRecapWeekIsOneStreakWeek() {
        var start = "2026-01-05"
        for _ in 0..<53 {
            guard let week = lastFullWeek(before: nextMonday(after: start)) else { return XCTFail() }
            XCTAssertEqual(week.start, start)
            XCTAssertEqual(recapWeekStreak(nightDates: [week.start, week.end], weekEnd: week.end), 1,
                           "\(week.start) to \(week.end)")
            start = nextMonday(after: start)
        }
    }

    private func nextMonday(after monday: String) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: f.date(from: monday)!.addingTimeInterval(7 * 86_400))
    }
}
