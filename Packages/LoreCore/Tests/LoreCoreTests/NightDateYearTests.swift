import XCTest
@testable import LoreCore

/// "Add past nights" keeps nights up to a year old. Without the year, "Dec 28" seen in December
/// or January reads like a date still to come.
final class NightDateYearTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    private func noon(_ year: Int, _ month: Int, _ day: Int) -> Date {
        storedDayCalendar().date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }
    private func label(_ s: String, now: Date) -> String { formatNightDate(s, now: now, locale: english) }

    func testThisYearHasNoYear() {
        XCTAssertEqual(label("2026-12-05", now: noon(2026, 12, 13)), "Dec 5")
        XCTAssertEqual(label("2026-01-01", now: noon(2026, 12, 31)), "Jan 1")
    }

    func testAnotherYearSaysWhich() {
        XCTAssertEqual(label("2025-12-28", now: noon(2026, 12, 13)), "Dec 28, 2025")
        XCTAssertEqual(label("2026-12-31", now: noon(2027, 1, 1)), "Dec 31, 2026", "last night, on New Year's Day")
    }

    func testAnythingElseIsUnchanged() {
        for s in ["", "May 3", "2026-12"] { XCTAssertEqual(label(s, now: noon(2026, 12, 13)), s) }
    }
}
