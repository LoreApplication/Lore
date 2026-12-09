import XCTest
@testable import LoreCore

/// When the "Out last night?" reminder fires, which logged nights cancel it, and when
/// opening the app cancels it. All in a fixed time zone so the results don't depend on
/// the machine running the tests.
final class LastNightReminderTests: XCTestCase {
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

    // MARK: lastNightReminderDate

    func testNinePMRemindsAtElevenTheNextMorning() {
        let fire = lastNightReminderDate(now: local(2026, 12, 4, 21), calendar: calendar)
        XCTAssertEqual(fire, local(2026, 12, 5, 11))
    }

    func testOneAMRemindsAtElevenThatSameMorning() {
        let fire = lastNightReminderDate(now: local(2026, 12, 5, 1), calendar: calendar)
        XCTAssertEqual(fire, local(2026, 12, 5, 11))
    }

    func testAfternoonHasNoReminder() {
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 4, 15), calendar: calendar))
    }

    func testFiveAMHasNoReminder() {
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 5), calendar: calendar))
    }

    func testWindowEdges() {
        // 6:00 PM is in; 5:59 PM is out.
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 4, 18), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 4, 17, 59), calendar: calendar))
        // Midnight and 3:59 AM are in; 4:00 AM is out.
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 0), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 5, 3, 59), calendar: calendar),
                       local(2026, 12, 5, 11))
        XCTAssertNil(lastNightReminderDate(now: local(2026, 12, 5, 4), calendar: calendar))
    }

    func testNewYearsEveRollsIntoTheNextYear() {
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 12, 31, 23), calendar: calendar),
                       local(2027, 1, 1, 11))
    }

    /// Clocks go forward at 2 AM on March 8, 2026 in New York. The reminder is still
    /// 11:00 on the clock (15:00 UTC, EDT), only 13 hours after 9 PM the night before.
    func testSpringForwardStillFiresAtElevenOnTheClock() {
        let now = local(2026, 3, 7, 21)
        let fire = lastNightReminderDate(now: now, calendar: calendar)
        XCTAssertEqual(fire, utc("2026-03-08T15:00:00Z"))
        XCTAssertEqual(fire.map { calendar.component(.hour, from: $0) }, 11)
        XCTAssertEqual(fire?.timeIntervalSince(now), TimeInterval(13 * 3600))
        // 1:30 AM, before the jump, reminds the same morning.
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-03-08T06:30:00Z"), calendar: calendar),
                       utc("2026-03-08T15:00:00Z"))
    }

    /// Clocks go back at 2 AM on November 1, 2026, so 1:30 AM happens twice. Both are
    /// during the night, and both remind at 11:00 EST (16:00 UTC).
    func testFallBackStillFiresAtElevenOnTheClock() {
        XCTAssertEqual(lastNightReminderDate(now: local(2026, 10, 31, 21), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-11-01T05:30:00Z"), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))   // 1:30 AM EDT
        XCTAssertEqual(lastNightReminderDate(now: utc("2026-11-01T06:30:00Z"), calendar: calendar),
                       utc("2026-11-01T16:00:00Z"))   // 1:30 AM EST
    }

    func testUsesTheCalendarsTimeZone() {
        // 02:00 UTC is 9 PM the evening before in New York, but 11 AM in Tokyo.
        let now = utc("2026-12-05T02:00:00Z")
        XCTAssertEqual(lastNightReminderDate(now: now, calendar: calendar), local(2026, 12, 5, 11))
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertNil(lastNightReminderDate(now: now, calendar: tokyo))
    }

    // MARK: lastNightReminderNightDates

    func testNightDatesAreTheEveningBeforeAndTheReminderDay() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertEqual(lastNightReminderNightDates(fireDate: fire, calendar: calendar),
                       ["2026-12-04", "2026-12-05"])
    }

    func testNightDatesAcrossAMonthAndYear() {
        XCTAssertEqual(lastNightReminderNightDates(fireDate: local(2027, 1, 1, 11), calendar: calendar),
                       ["2026-12-31", "2027-01-01"])
        XCTAssertEqual(lastNightReminderNightDates(fireDate: local(2026, 3, 1, 11), calendar: calendar),
                       ["2026-02-28", "2026-03-01"])
    }

    // MARK: lastNightReminderShouldCancelOnOpen

    func testOpeningTheNextMorningBeforeElevenCancels() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 9), fireDate: fire, calendar: calendar))
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 4), fireDate: fire, calendar: calendar))
        XCTAssertTrue(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 10, 59), fireDate: fire, calendar: calendar))
    }

    func testOpeningDuringTheNightKeepsIt() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 4, 23), fireDate: fire, calendar: calendar))
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 1), fireDate: fire, calendar: calendar))
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 3, 59), fireDate: fire, calendar: calendar))
    }

    func testOpeningAtOrAfterElevenDoesNothing() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: fire, fireDate: fire, calendar: calendar))
        XCTAssertFalse(lastNightReminderShouldCancelOnOpen(now: local(2026, 12, 5, 14), fireDate: fire, calendar: calendar))
    }
}
