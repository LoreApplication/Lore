import XCTest
@testable import LoreCore

/// "Log last night" prefills the add flow with yesterday's date in the phone's time zone.
final class YesterdayNightDateTests: XCTestCase {

    private func calendar(_ id: Calendar.Identifier = .gregorian, zone: String = "America/New_York") -> Calendar {
        var cal = Calendar(identifier: id)
        cal.timeZone = TimeZone(identifier: zone)!
        return cal
    }

    /// A moment given as local wall-clock time in `cal`'s time zone.
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, in cal: Calendar) -> Date {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = cal.timeZone
        return greg.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testMorningAfterGivesThePreviousDay() {
        let cal = calendar()
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 12, 9, 10, in: cal), calendar: cal), "2026-12-08")
    }

    func testJustAfterMidnightIsStillTheDayBefore() {
        let cal = calendar()
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 12, 9, 0, 30, in: cal), calendar: cal), "2026-12-08")
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 12, 9, 23, 59, in: cal), calendar: cal), "2026-12-08")
    }

    func testCrossesMonthYearAndLeapDay() {
        let cal = calendar()
        XCTAssertEqual(yesterdayNightDate(now: at(2027, 1, 1, 9, in: cal), calendar: cal), "2026-12-31")
        XCTAssertEqual(yesterdayNightDate(now: at(2028, 3, 1, 9, in: cal), calendar: cal), "2028-02-29")
        XCTAssertEqual(yesterdayNightDate(now: at(2027, 3, 1, 9, in: cal), calendar: cal), "2027-02-28")
    }

    func testDayAfterClocksSpringForward() {
        // US clocks went forward at 2:00 AM on March 8, 2026.
        let cal = calendar()
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 3, 9, 1, 30, in: cal), calendar: cal), "2026-03-08")
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 3, 8, 12, in: cal), calendar: cal), "2026-03-07")
    }

    func testUsesTheCalendarsTimeZone() {
        // 03:00 UTC on Dec 9 is still Dec 8 evening in New York, but Dec 9 morning in Tokyo.
        let utc = calendar(zone: "UTC")
        let instant = at(2026, 12, 9, 3, in: utc)
        XCTAssertEqual(yesterdayNightDate(now: instant, calendar: calendar(zone: "America/New_York")), "2026-12-07")
        XCTAssertEqual(yesterdayNightDate(now: instant, calendar: calendar(zone: "Asia/Tokyo")), "2026-12-08")
    }

    func testNonGregorianPhoneCalendarStillWritesAnISODate() {
        let cal = calendar(.buddhist)
        XCTAssertEqual(yesterdayNightDate(now: at(2026, 12, 9, 10, in: cal), calendar: cal), "2026-12-08")
    }
}
