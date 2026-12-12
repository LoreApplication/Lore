import XCTest
import LoreCore
@testable import LoreApp

/// BB-37: the recap sheet's streak comes from the recap's own weeks (`AppModel.recapStreak`),
/// not from the phone's `Calendar.current` weeks counted up to today.
@MainActor
final class RecapStreakTests: XCTestCase {

    private func model(_ dates: [String]) -> AppModel {
        let m = AppModel()
        var db = AppDatabase()
        for (i, date) in dates.enumerated() {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: date, stopIds: [])
        }
        m.db = db
        return m
    }

    /// The repro: nights on Mon Nov 30 and Sun Dec 6, recap for Nov 30 to Dec 6, read on
    /// Wed Dec 9 with a night on Tue Dec 8 too. A US phone showed "2-week streak"; it's one week.
    func testRecapOfOneWeekShowsAOneWeekStreak() throws {
        let m = model(["2026-11-30", "2026-12-06", "2026-12-08"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(recap.weekStart, "2026-11-30")
        XCTAssertEqual(recap.weekEnd, "2026-12-06")
        XCTAssertEqual(m.recapStreak(for: recap), 1)
    }

    func testStreakCountsTheRecapsWeeksBack() throws {
        let m = model(["2026-11-16", "2026-11-29", "2026-12-01"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(m.recapStreak(for: recap), 3)
    }

    /// The profile's "Weeks in a row" is unchanged: the phone's weeks, counted up to now.
    func testProfileStreakStillUsesThePhonesWeeks() {
        var us = Calendar(identifier: .gregorian)
        us.timeZone = TimeZone(identifier: "UTC")!
        us.firstWeekday = 1
        let day = { (m: Int, d: Int) in us.date(from: DateComponents(year: 2026, month: m, day: d))! }
        let r = NightStats.weekStreaks(days: [day(11, 30), day(12, 6)], now: day(12, 9), calendar: us)
        XCTAssertEqual(r?.current, 2)
    }
}
