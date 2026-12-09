import XCTest
import UserNotifications
import LoreCore
@testable import LoreApp

/// The "Out last night?" local notification that `LastNightReminderScheduler` builds.
/// Only the request is checked here; nothing is scheduled with iOS. The timing rules
/// themselves are tested in LoreCore (`LastNightReminderTests`).
final class LastNightReminderSchedulerTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h))!
    }

    func testNinePMBuildsTheReminderForElevenTheNextMorning() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 21), calendar: calendar, loggedNightDates: []))
        XCTAssertEqual(request.identifier, "lore.lastNightReminder")
        XCTAssertEqual(request.content.title, "Out last night?")
        XCTAssertEqual(request.content.body, "Log it while it's fresh.")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.year, 2026)
        XCTAssertEqual(trigger.dateComponents.month, 12)
        XCTAssertEqual(trigger.dateComponents.day, 5)
        XCTAssertEqual(trigger.dateComponents.hour, 11)
        XCTAssertEqual(trigger.dateComponents.minute, 0)
        XCTAssertEqual(request.content.userInfo["type"] as? String, "last_night")
        XCTAssertEqual(request.content.userInfo["night_date"] as? String, "2026-12-04")
    }

    func testAfterMidnightRemindsThatMorningAboutTheEveningBefore() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 1), calendar: calendar, loggedNightDates: []))
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents.day, 5)
        XCTAssertEqual(trigger.dateComponents.hour, 11)
        XCTAssertEqual(request.content.userInfo["night_date"] as? String, "2026-12-04")
    }

    func testNoReminderOutsideTheNight() {
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 15), calendar: calendar, loggedNightDates: []))
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 5), calendar: calendar, loggedNightDates: []))
    }

    func testNoReminderWhenThatNightIsAlreadyLogged() {
        // Logged with the evening's date...
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar, loggedNightDates: ["2026-12-04"]))
        // ...or after midnight, with that day's date.
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 2), calendar: calendar, loggedNightDates: ["2026-12-05"]))
        // An older night doesn't count.
        XCTAssertNotNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar, loggedNightDates: ["2026-12-01"]))
    }

    func testLoggingThatNightCancelsAndOtherNightsDont() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 21), calendar: calendar, loggedNightDates: []))
        let info = request.content.userInfo
        XCTAssertTrue(LastNightReminderScheduler.covers(info, nightDate: "2026-12-04"))
        XCTAssertTrue(LastNightReminderScheduler.covers(info, nightDate: "2026-12-05"))
        XCTAssertFalse(LastNightReminderScheduler.covers(info, nightDate: "2026-12-03"))
        XCTAssertFalse(LastNightReminderScheduler.covers([:], nightDate: "2026-12-04"))
    }
}
