import XCTest
@testable import LoreCore

/// The week streak counts nights out only (Noah, Dec 19 2026: Lore is about nights out, so
/// "Stayed in" is gone). A week without a night out ends the streak; nothing else keeps it going.
/// Weeks are Monday to Sunday, as in `recapWeekStreak`.
final class StreakNightsOutOnlyTests: XCTestCase {

    /// Regression: a week with no night out used to be bridged by a "Stayed in" night. Now it
    /// ends the streak: out the weeks of Nov 16 and Nov 30, nothing the week of Nov 23.
    func testAWeekWithoutANightOutEndsTheStreak() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-18", "2026-12-01"], weekEnd: "2026-12-06"), 1)
    }

    /// Regression: the recap's own week with no night out is no streak, however many weeks before
    /// it had one (it used to be kept by a "Stayed in" night).
    func testNoNightOutInTheRecapWeekIsNoStreak() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-20", "2026-11-27"], weekEnd: "2026-12-06"), 0)
    }

    /// Every week with a night out adds one, and two nights in one week still count once.
    func testEachWeekOutAddsOne() {
        let nights = ["2026-11-17", "2026-11-22", "2026-11-23", "2026-12-04", "2026-12-06"]
        XCTAssertEqual(recapWeekStreak(nightDates: nights, weekEnd: "2026-12-06"), 3)
    }

    /// Nights after the recap's week still don't count.
    func testNightsAfterTheRecapWeekDontCount() {
        XCTAssertEqual(recapWeekStreak(nightDates: ["2026-11-24", "2026-12-08"], weekEnd: "2026-12-06"), 0)
    }

    /// "Were you out?" has no "Stayed in" answer any more, and a stored "stayed_in" reads as none.
    func testAStoredStayedInAnswerReadsAsNothing() {
        XCTAssertNil(WereYouOutAnswer(rawValue: "stayed_in"), "a stored \"stayed_in\" answer reads as nothing")
    }
}
