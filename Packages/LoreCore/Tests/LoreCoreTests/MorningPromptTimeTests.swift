import XCTest
@testable import LoreCore

/// A morning prompt must never come up in the middle of the night (it did at 12:24 AM on
/// Dec 23, 2026: the "Good morning" recap).
final class MorningPromptTimeTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ cal: Calendar, _ day: Int, _ hour: Int, _ minute: Int = 0,
                      month: Int = 12, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private let times: [(hour: Int, minute: Int, morning: Bool)] = [
        (0, 0, false), (0, 24, false), (0, 30, false), (3, 0, false), (5, 59, false), (6, 59, false),
        (7, 0, true), (9, 0, true), (12, 0, true), (18, 59, true),
        (19, 0, false), (23, 30, false),
    ]

    func testMorningPromptTimeIsTheLocalClock() {
        for zone in ["America/New_York", "America/Los_Angeles", "UTC", "Asia/Tokyo"] {
            let cal = calendar(zone)
            for t in times {
                XCTAssertEqual(isMorningPromptTime(now: date(cal, 23, t.hour, t.minute), calendar: cal),
                               t.morning, "\(zone) \(t.hour):\(t.minute)")
            }
        }
    }

    func testSameInstantDependsOnTheZone() {
        // 9 AM in New York is 6 AM in Los Angeles.
        let ny = calendar("America/New_York")
        let now = date(ny, 23, 9)
        XCTAssertTrue(isMorningPromptTime(now: now, calendar: ny))
        XCTAssertFalse(isMorningPromptTime(now: now, calendar: calendar("America/Los_Angeles")))
    }

    func testDaylightSavingDays() {
        let cal = calendar("America/New_York")
        // Clocks go forward Mar 8 and back Nov 1, 2026.
        for (month, day) in [(3, 8), (11, 1)] {
            XCTAssertFalse(isMorningPromptTime(now: date(cal, day, 6, 59, month: month), calendar: cal))
            XCTAssertTrue(isMorningPromptTime(now: date(cal, day, 7, month: month), calendar: cal))
            XCTAssertFalse(isMorningPromptTime(now: date(cal, day, 19, month: month), calendar: cal))
        }
    }

    func testDebriefNeverComesUpAtNight() {
        let cal = calendar("America/New_York")
        for t in times {
            let now = date(cal, 23, t.hour, t.minute)
            XCTAssertEqual(morningDebriefHasReason(now: now, calendar: cal, hasDraftNight: false,
                                                   hasRecentNight: true), t.morning)
            XCTAssertEqual(morningDebriefHasReason(now: now, calendar: cal, hasDraftNight: true,
                                                   hasRecentNight: false), t.morning)
        }
        XCTAssertFalse(morningDebriefHasReason(now: date(cal, 23, 9), calendar: cal,
                                               hasDraftNight: false, hasRecentNight: false))
    }

    func testRuleAgreesWithTheMorningDraft() {
        let cal = calendar("America/New_York")
        for t in times {
            let now = date(cal, 23, t.hour, t.minute)
            XCTAssertEqual(NightDraftRules.draftNight(now: now, calendar: cal) != nil, t.morning)
        }
    }

    func testPromptDayTurnsOverAtSevenNotMidnight() {
        let cal = calendar("America/New_York")
        let shown = morningPromptDay(now: date(cal, 22, 9), calendar: cal)
        XCTAssertEqual(shown, "2026-12-22")
        XCTAssertEqual(morningPromptDay(now: date(cal, 23, 0, 24), calendar: cal), shown)
        XCTAssertEqual(morningPromptDay(now: date(cal, 23, 6, 59), calendar: cal), shown)
        XCTAssertEqual(morningPromptDay(now: date(cal, 23, 7), calendar: cal), "2026-12-23")
    }

    func testDayLabelAfterMidnightIsNotMorning() {
        let cal = calendar("America/New_York")
        XCTAssertEqual(promptDayLabel(now: date(cal, 23, 0, 24), calendar: cal), "Wednesday night")
        XCTAssertEqual(promptDayLabel(now: date(cal, 23, 6, 59), calendar: cal), "Wednesday night")
        XCTAssertEqual(promptDayLabel(now: date(cal, 23, 7), calendar: cal), "Wednesday morning")
    }
}
