import XCTest
@testable import LoreCore

/// The weekly recap covers its own Monday-to-Sunday week, never the phone's week (Sunday-first in
/// the US). Kept from BB-37's tests; the recap card's streak itself is gone (Ben's rule of Dec 14
/// 2026). `recapWeekStreak` stays for the ranking's Saved screen and is tested in
/// `RecapWeekStreakTests`.
final class RecapWeekBoundaryTests: XCTestCase {

    /// A US phone's calendar: Sunday-first weeks.
    private var usCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "en_US")
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func usDay(_ y: Int, _ m: Int, _ d: Int) -> Date {
        usCalendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    /// US locale, nights on Mon Nov 30 and Sun Dec 6: one recap week holding both nights, even
    /// though the phone's Sunday-first weeks split them.
    func testUSPhoneNightsOnMondayAndSundayAreOneRecapWeek() {
        let us = usCalendar
        XCTAssertEqual(us.firstWeekday, 1)
        XCTAssertNotEqual(us.dateInterval(of: .weekOfYear, for: usDay(2026, 11, 30))?.start,
                          us.dateInterval(of: .weekOfYear, for: usDay(2026, 12, 6))?.start)

        var db = AppDatabase()
        for (i, date) in ["2026-11-30", "2026-12-06"].enumerated() {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: date, stopIds: [])
        }
        let recap = weeklyRecap(db: db, today: "2026-12-09")
        XCTAssertEqual(recap?.weekStart, "2026-11-30")
        XCTAssertEqual(recap?.weekEnd, "2026-12-06")
        XCTAssertEqual(recap?.nights, 2)
    }

    /// Every recap week of a year runs Monday to Sunday and follows the one before it.
    func testEveryRecapWeekIsMondayToSunday() {
        var start = "2026-01-05"
        for _ in 0..<53 {
            guard let week = lastFullWeek(before: nextMonday(after: start)) else { return XCTFail() }
            XCTAssertEqual(week.start, start)
            XCTAssertEqual(week.end, sixDays(after: start), "\(week.start) to \(week.end)")
            start = nextMonday(after: start)
        }
    }

    private var formatter: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    private func nextMonday(after monday: String) -> String {
        let f = formatter
        return f.string(from: f.date(from: monday)!.addingTimeInterval(7 * 86_400))
    }

    private func sixDays(after monday: String) -> String {
        let f = formatter
        return f.string(from: f.date(from: monday)!.addingTimeInterval(6 * 86_400))
    }
}
