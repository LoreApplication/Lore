import XCTest
@testable import LoreCore

/// The morning debrief and the "Out last night?" reminder share one rule
/// (`lastNightPrompt`), so only one of them ever asks about a given night.
final class LastNightPromptTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: lastNightPrompt

    func testDebriefTakesPrecedenceWithPermissionAndAVisitThatNight() {
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: true, visitNightDate: "2026-12-04"),
                       .morningDebrief)
    }

    func testReminderWithoutLocationPermission() {
        // A visit saved before permission was revoked doesn't take the night.
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: false, visitNightDate: "2026-12-04"),
                       .reminder)
    }

    func testReminderWithPermissionButNoVisit() {
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: true, visitNightDate: nil),
                       .reminder)
    }

    func testReminderWhenTheVisitIsFromAnotherNight() {
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: true, visitNightDate: "2026-12-03"),
                       .reminder)
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: true, visitNightDate: "2026-12-05"),
                       .reminder)
    }

    func testNothingAsksAboutALoggedNight() {
        for wentOff in [true, false] {
            for authorized in [true, false] {
                for visit in [nil, "2026-12-04"] as [String?] {
                    XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: true,
                                                   reminderWentOff: wentOff,
                                                   locationAuthorized: authorized, visitNightDate: visit),
                                   .none)
                }
            }
        }
    }

    /// The reminder went off at 11:00, then a visit for that night was recorded (leaving home
    /// at noon). The reminder already asked, so the debrief doesn't ask again.
    func testVisitAfterTheReminderWentOffDoesNotBringUpTheDebrief() {
        XCTAssertEqual(lastNightPrompt(nightDate: "2026-12-04", nightLogged: false, reminderWentOff: true,
                                       locationAuthorized: true, visitNightDate: "2026-12-04"),
                       .reminder)
    }

    /// Never both: in every combination exactly one of them owns an unlogged night, and
    /// neither owns a logged one.
    func testNeverBothForTheSameNight() {
        for logged in [true, false] {
            for wentOff in [true, false] {
                for authorized in [true, false] {
                    for visit in [nil, "2026-12-03", "2026-12-04"] as [String?] {
                        let prompt = lastNightPrompt(nightDate: "2026-12-04", nightLogged: logged,
                                                     reminderWentOff: wentOff,
                                                     locationAuthorized: authorized, visitNightDate: visit)
                        let owners = [prompt == .reminder, prompt == .morningDebrief].filter { $0 }.count
                        XCTAssertEqual(owners, logged ? 0 : 1)
                    }
                }
            }
        }
    }

    // MARK: lastNightReminderWentOff

    func testReminderWentOffOnlyForItsNightAndAfterItsTime() {
        let fire = local(2026, 12, 5, 11)
        XCTAssertFalse(lastNightReminderWentOff(scheduledNight: "2026-12-04", scheduledFire: fire,
                                                nightDate: "2026-12-04", now: local(2026, 12, 5, 10, 59)))
        XCTAssertTrue(lastNightReminderWentOff(scheduledNight: "2026-12-04", scheduledFire: fire,
                                               nightDate: "2026-12-04", now: fire))
        XCTAssertTrue(lastNightReminderWentOff(scheduledNight: "2026-12-04", scheduledFire: fire,
                                               nightDate: "2026-12-04", now: local(2026, 12, 5, 13)))
        XCTAssertFalse(lastNightReminderWentOff(scheduledNight: "2026-12-03", scheduledFire: fire,
                                                nightDate: "2026-12-04", now: local(2026, 12, 5, 13)))
        XCTAssertFalse(lastNightReminderWentOff(scheduledNight: nil, scheduledFire: nil,
                                                nightDate: "2026-12-04", now: local(2026, 12, 5, 13)))
    }

    // MARK: visitNightDate

    func testEveningVisitBelongsToThatNight() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 4, 21, 30), calendar: calendar), "2026-12-04")
    }

    func testAfterMidnightVisitBelongsToTheNightBefore() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 1), calendar: calendar), "2026-12-04")
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 4, 59), calendar: calendar), "2026-12-04")
    }

    func testFiveAMStartsTheNewDay() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 5), calendar: calendar), "2026-12-05")
    }

    func testAfterMidnightOnNewYearsDayIsNewYearsEve() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2027, 1, 1, 0, 30), calendar: calendar), "2026-12-31")
    }

    /// A visit at 1 AM and the reminder set when leaving the app at 1 AM are about the same night.
    func testVisitAndReminderAgreeOnTheNight() throws {
        let leftApp = local(2026, 12, 5, 1)
        let fire = try XCTUnwrap(lastNightReminderDate(now: leftApp, calendar: calendar))
        let reminderNight = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        let visitNight = visitNightDate(arrivedAt: local(2026, 12, 4, 23), calendar: calendar)
        XCTAssertEqual(reminderNight, visitNight)
        XCTAssertEqual(lastNightPrompt(nightDate: reminderNight, nightLogged: false, reminderWentOff: false,
                                       locationAuthorized: true, visitNightDate: visitNight),
                       .morningDebrief)
    }

    /// Stored nights are Gregorian, so a phone on the Buddhist calendar still matches them.
    func testVisitNightIsGregorianOnABuddhistCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 4, 22), calendar: buddhist), "2026-12-04")
    }
}
