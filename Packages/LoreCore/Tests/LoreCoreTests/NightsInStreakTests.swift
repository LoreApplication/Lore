import XCTest
@testable import LoreCore

/// Stayed in and the week streak (ALGORITHMS.md §4): a week with a night in and no night out keeps
/// the streak going but doesn't add to it. Weeks are Monday to Sunday, as in `recapWeekStreak`.
final class NightsInStreakTests: XCTestCase {

    func testNightInKeepsTheWeekWithoutAddingToIt() {
        // Out in the weeks of Nov 16 and Nov 23; only a night in the week of Nov 30.
        let out = ["2026-11-20", "2026-11-27"]
        XCTAssertEqual(recapWeekStreak(nightDates: out, weekEnd: "2026-12-06"), 0)
        XCTAssertEqual(recapWeekStreak(nightDates: out, nightsInDates: ["2026-12-04"], weekEnd: "2026-12-06"), 2)
    }

    func testNightInBridgesAGapInTheMiddle() {
        // Out Nov 16 week, in only Nov 23 week, out Nov 30 week: 2 weeks counted, unbroken.
        let out = ["2026-11-18", "2026-12-01"]
        XCTAssertEqual(recapWeekStreak(nightDates: out, weekEnd: "2026-12-06"), 1)
        XCTAssertEqual(recapWeekStreak(nightDates: out, nightsInDates: ["2026-11-25"], weekEnd: "2026-12-06"), 2)
    }

    func testOnlyNightsInIsNoStreak() {
        XCTAssertEqual(recapWeekStreak(nightDates: [], nightsInDates: ["2026-11-25", "2026-12-02"],
                                       weekEnd: "2026-12-06"), 0)
    }

    func testANightInTheSameWeekAsANightOutChangesNothing() {
        let out = ["2026-11-30", "2026-11-23"]
        XCTAssertEqual(recapWeekStreak(nightDates: out, nightsInDates: ["2026-12-01"], weekEnd: "2026-12-06"),
                       recapWeekStreak(nightDates: out, weekEnd: "2026-12-06"))
    }

    func testNightsInAfterTheRecapWeekDontCount() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-24"], nightsInDates: ["2026-12-08"],
                                       weekEnd: "2026-12-06"), 0)
    }

    func testDefaultIsTheOldBehaviour() {
        let nights = ["2026-11-22", "2026-11-23", "2026-12-06"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 3)
        XCTAssertEqual(recapWeekStreak(nightDates: nights, nightsInDates: [], weekEnd: "2026-12-06"), 3)
    }

    // MARK: The strip

    func testStripShowsFlamesMoonAndGaps() {
        // Saturday Dec 12: this week (from Dec 7) has only a night in.
        let weeks = streakWeeks(nightDates: ["2026-11-03", "2026-11-10", "2026-11-17", "2026-11-24", "2026-12-05"],
                                nightsInDates: ["2026-12-11"], through: "2026-12-11")
        XCTAssertEqual(weeks.map(\.start), ["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23",
                                           "2026-11-30", "2026-12-07"])
        XCTAssertEqual(weeks.map(\.mark), [.out, .out, .out, .out, .out, .stayedIn])
        // The streak those weeks make: 5 counted, the moon week kept.
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-03", "2026-11-10", "2026-11-17", "2026-11-24", "2026-12-05"],
                                       nightsInDates: ["2026-12-11"], weekEnd: "2026-12-11"), 5)
    }

    func testStripMarksEmptyWeeks() {
        let weeks = streakWeeks(nightDates: ["2026-11-03"], nightsInDates: [], through: "2026-12-11", count: 3)
        XCTAssertEqual(weeks.map(\.mark), [.none, .none, .none])
        XCTAssertEqual(streakWeeks(nightDates: [], nightsInDates: [], through: "not a date"), [])
    }
}
