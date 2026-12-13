import XCTest
@testable import LoreCore

/// BB-9: the morning debrief asked about a visit from earlier the same day. A night is only
/// over once the after-midnight rule (7 AM) has moved on to the next night.
final class NightIsOverTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    /// The night ends at 7 AM now (it was 5 AM).
    func testCurrentNightIsTodayFromSevenAM() {
        XCTAssertEqual(currentNightDate(now: local(2026, 12, 4, 7), calendar: calendar), "2026-12-04")
        XCTAssertEqual(currentNightDate(now: local(2026, 12, 4, 21, 30), calendar: calendar), "2026-12-04")
        XCTAssertEqual(currentNightDate(now: local(2026, 12, 4, 23, 59), calendar: calendar), "2026-12-04")
    }

    func testAfterMidnightIsStillLastNight() {
        XCTAssertEqual(currentNightDate(now: local(2026, 12, 5, 1), calendar: calendar), "2026-12-04")
        XCTAssertEqual(currentNightDate(now: local(2026, 12, 5, 4, 59), calendar: calendar), "2026-12-04")
        XCTAssertEqual(currentNightDate(now: local(2027, 1, 1, 2), calendar: calendar), "2026-12-31")
    }

    /// The bug: a visit at 7 PM, Lore opened at 9:30 PM. That night isn't over.
    func testTonightIsNotOverInTheEvening() {
        let night = visitNightDate(arrivedAt: local(2026, 12, 4, 19), calendar: calendar)
        XCTAssertEqual(night, "2026-12-04")
        XCTAssertFalse(nightIsOver(night, now: local(2026, 12, 4, 21, 30), calendar: calendar))
        XCTAssertFalse(nightIsOver(night, now: local(2026, 12, 4, 18), calendar: calendar))
    }

    /// An afternoon visit (the office) is part of tonight too.
    func testAfternoonVisitIsNotOverThatEvening() {
        let night = visitNightDate(arrivedAt: local(2026, 12, 4, 9), calendar: calendar)
        XCTAssertFalse(nightIsOver(night, now: local(2026, 12, 4, 18), calendar: calendar))
        XCTAssertFalse(nightIsOver(night, now: local(2026, 12, 4, 22), calendar: calendar))
    }

    /// The night ends at 7 AM now (it was 5 AM, and 5:00 was already over).
    func testNightIsNotOverUntilSevenAM() {
        XCTAssertFalse(nightIsOver("2026-12-04", now: local(2026, 12, 5, 1), calendar: calendar))
        XCTAssertFalse(nightIsOver("2026-12-04", now: local(2026, 12, 5, 4, 59), calendar: calendar))
        XCTAssertFalse(nightIsOver("2026-12-04", now: local(2026, 12, 5, 6, 59), calendar: calendar))
        XCTAssertTrue(nightIsOver("2026-12-04", now: local(2026, 12, 5, 7), calendar: calendar))
    }

    func testLastNightIsOverTheNextMorning() {
        XCTAssertTrue(nightIsOver("2026-12-04", now: local(2026, 12, 5, 9), calendar: calendar))
        XCTAssertTrue(nightIsOver("2026-12-04", now: local(2026, 12, 5, 21), calendar: calendar))
        XCTAssertTrue(nightIsOver("2026-11-30", now: local(2026, 12, 5, 9), calendar: calendar))
        XCTAssertTrue(nightIsOver("2026-12-31", now: local(2027, 1, 1, 9), calendar: calendar))
    }

    func testALaterNightIsNotOver() {
        XCTAssertFalse(nightIsOver("2026-12-05", now: local(2026, 12, 4, 21), calendar: calendar))
    }
}
