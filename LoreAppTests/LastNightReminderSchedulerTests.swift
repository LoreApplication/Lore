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
        // The night runs until 7 AM now (5 AM used to be outside it).
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 7), calendar: calendar, loggedNightDates: []))
    }

    /// Out past 4 AM: still last night, but the reminder waits until 13:00.
    func testLateNightRemindsAtOnePMAboutTheEveningBefore() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 5), calendar: calendar, loggedNightDates: []))
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents.day, 5)
        XCTAssertEqual(trigger.dateComponents.hour, 13)
        XCTAssertEqual(trigger.dateComponents.minute, 0)
        XCTAssertEqual(request.content.userInfo["night_date"] as? String, "2026-12-04")
        // A night logged at 6 AM with that day's date is that same evening's: no reminder.
        let logged = LastNightReminderScheduler.loggedNightDates(
            [night("2026-12-05", loggedAt: local(2026, 12, 5, 6))], calendar: calendar)
        XCTAssertEqual(logged, ["2026-12-04"])
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 6), calendar: calendar, loggedNightDates: logged))
    }

    func testNoReminderWhenThatNightIsAlreadyLogged() {
        // Logged in the evening with the evening's date...
        let evening = [night("2026-12-04", loggedAt: local(2026, 12, 4, 22))]
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar,
            loggedNightDates: LastNightReminderScheduler.loggedNightDates(evening, calendar: calendar)))
        // ...or after midnight, with that day's date.
        let afterMidnight = [night("2026-12-05", loggedAt: local(2026, 12, 5, 1))]
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 2), calendar: calendar,
            loggedNightDates: LastNightReminderScheduler.loggedNightDates(afterMidnight, calendar: calendar)))
        // An older night doesn't count.
        let older = [night("2026-12-01", loggedAt: local(2026, 12, 2, 12))]
        XCTAssertNotNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar,
            loggedNightDates: LastNightReminderScheduler.loggedNightDates(older, calendar: calendar)))
    }

    /// Regression: Friday's night logged at 1 AM Saturday is dated Saturday. It used to
    /// count as Saturday's night, so leaving the app Saturday evening set no reminder.
    func testFridayLoggedAfterMidnightDoesNotStandInForSaturday() {
        let friday = [night("2026-12-05", loggedAt: local(2026, 12, 5, 1))]
        let logged = LastNightReminderScheduler.loggedNightDates(friday, calendar: calendar)
        XCTAssertEqual(logged, ["2026-12-04"])
        let request = LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 21), calendar: calendar, loggedNightDates: logged)
        XCTAssertEqual(request?.content.userInfo["night_date"] as? String, "2026-12-05")
    }

    func testLoggingThatNightCancelsAndOtherNightsDont() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 21), calendar: calendar, loggedNightDates: []))
        let info = request.content.userInfo
        XCTAssertTrue(LastNightReminderScheduler.covers(info, nightDates: ["2026-12-04"]))
        // Saturday's own night (dated Saturday, logged Saturday evening) isn't Friday's.
        XCTAssertFalse(LastNightReminderScheduler.covers(info, nightDates: ["2026-12-05"]))
        XCTAssertFalse(LastNightReminderScheduler.covers(info, nightDates: ["2026-12-03"]))
        XCTAssertFalse(LastNightReminderScheduler.covers([:], nightDates: ["2026-12-04"]))
    }

    /// Option (b) in #123: a detected visit for that night no longer stops the reminder. It's
    /// built as usual, and tapping it opens the morning debrief instead of the add flow.
    func testReminderIsSetEvenWhenTheDebriefHasAVisitForThatNight() throws {
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar, loggedNightDates: []))
        let route = try XCTUnwrap(PushRoute(userInfo: request.content.userInfo))
        guard case .logLastNight(let nightDate) = route else { return XCTFail("\(route)") }
        XCTAssertEqual(LastNightReminderScheduler.destination(
            nightDate: nightDate, loggedNightDates: [], debriefShownNight: nil,
            locationAuthorized: true, visitNightDate: "2026-12-04"), .morningDebrief)
    }

    /// Once the morning debrief asked about a night (opening Lore at 1 AM or 9 AM), leaving
    /// the app again doesn't set a reminder for that night. Another night's debrief doesn't count.
    func testNoReminderWhenTheDebriefAlreadyAskedAboutThatNight() {
        XCTAssertNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 1), calendar: calendar, loggedNightDates: [],
            debriefShownNight: "2026-12-04"))
        XCTAssertNotNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 1), calendar: calendar, loggedNightDates: [],
            debriefShownNight: "2026-12-03"))
        XCTAssertNotNil(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 5, 21), calendar: calendar, loggedNightDates: [],
            debriefShownNight: "2026-12-04"))
    }

    /// Every combination of logged, debrief asked, permission and visit: the reminder is
    /// built exactly when the night is unlogged and the debrief hasn't asked about it,
    /// whatever the visit and permission.
    func testReminderIsBuiltRegardlessOfTheVisitUnlessLoggedOrAsked() {
        let now = local(2026, 12, 4, 22)
        for logged in [true, false] {
            for shown in [true, false] {
                let request = LastNightReminderScheduler.makeRequest(
                    now: now, calendar: calendar,
                    loggedNightDates: logged ? ["2026-12-04"] : [],
                    debriefShownNight: shown ? "2026-12-04" : nil)
                XCTAssertEqual(request != nil, !logged && !shown, "logged \(logged) shown \(shown)")
            }
        }
    }

    func testDebriefShownNightReadsTheSavedNight() throws {
        let suite = "LastNightReminderSchedulerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(LastNightReminderScheduler.debriefShownNight(defaults: defaults))
        defaults.set("2026-12-04", forKey: LastNightReminderScheduler.debriefNightKey)
        XCTAssertEqual(LastNightReminderScheduler.debriefShownNight(defaults: defaults), "2026-12-04")
    }

    // MARK: New Year's Eve

    func testJanuaryFirstsReminderOpensWhatTheOrdinaryOneDoes() throws {
        let request = LastNightReminderScheduler.makeNewYearsRequest(fire: local(2027, 1, 1, 11), calendar: calendar)
        XCTAssertEqual(request.identifier, "lore.newYearsReminder")
        XCTAssertEqual(request.content.title, "Out last night?")
        XCTAssertEqual(request.content.body, "Add your New Year's Eve. Something special is waiting.")
        XCTAssertEqual(PushRoute(userInfo: request.content.userInfo), .logLastNight(nightDate: "2026-12-31"))
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.year, 2027)
        XCTAssertEqual(trigger.dateComponents.month, 1)
        XCTAssertEqual(trigger.dateComponents.day, 1)
        XCTAssertEqual(trigger.dateComponents.hour, 11)
        XCTAssertEqual(EveningNudgeScheduler.lorePush(identifier: request.identifier, userInfo: request.content.userInfo,
                                                      date: local(2027, 1, 1, 11)),
                       LorePush(kind: .lastNightReminder, fireDate: local(2027, 1, 1, 11), nightDate: "2026-12-31"))
    }

    /// Never two that morning: the ordinary reminder isn't built for New Year's Eve, at any hour.
    func testTheOrdinaryReminderLeavesNewYearsEveAlone() {
        for now in [local(2026, 12, 31, 18), local(2026, 12, 31, 23), local(2027, 1, 1, 1), local(2027, 1, 1, 5)] {
            XCTAssertNil(LastNightReminderScheduler.makeRequest(now: now, calendar: calendar, loggedNightDates: []))
        }
        for now in [local(2026, 12, 30, 22), local(2027, 1, 1, 20)] {
            XCTAssertNotNil(LastNightReminderScheduler.makeRequest(now: now, calendar: calendar, loggedNightDates: []))
        }
    }

    /// Logging that night, and log out (an account switch), drop January 1's too. Its record says so:
    /// it goes when the notification does. A year far ahead, so it is always still to come.
    func testLoggingTheNightAndLogOutDropIt() {
        let id = LastNightReminderScheduler.newYearsIdentifier
        func set() { LocalPushLog.record(id: id, fireDate: local(2037, 1, 1, 11), nightDate: "2036-12-31") }
        defer { LocalPushLog.clear(id: id) }
        set()
        LastNightReminderScheduler.nightLogged(date: "2036-12-30", now: local(2036, 12, 30, 22), calendar: calendar)
        XCTAssertNotNil(LocalPushLog.entry(id: id))
        LastNightReminderScheduler.nightLogged(date: "2036-12-31", now: local(2036, 12, 31, 22), calendar: calendar)
        XCTAssertNil(LocalPushLog.entry(id: id))
        set()
        LastNightReminderScheduler.cancel()
        XCTAssertNil(LocalPushLog.entry(id: id))
    }

    /// The badge goes by the evening a night is about, as the card in the feed does.
    @MainActor
    func testNewYearsBadgeFromTheNightsOnThePhone() throws {
        let suite = "LastNightReminderSchedulerTests.badge"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func earns(_ date: String, _ loggedAt: Date?) -> Bool {
            ProfileView.earnsNewYearsBadge([night("2026-12-04", loggedAt: nil), night(date, loggedAt: loggedAt)],
                                           calendar: calendar, defaults: defaults)
        }
        XCTAssertTrue(earns("2026-12-31", local(2027, 1, 1, 12)))
        XCTAssertTrue(earns("2026-12-31", nil))
        XCTAssertTrue(earns("2027-01-01", local(2027, 1, 1, 1)), "logged after midnight")
        XCTAssertFalse(earns("2027-01-01", local(2027, 1, 1, 22)))
        XCTAssertFalse(earns("2026-12-31", local(2026, 12, 31, 2)), "the night of the 30th")
        XCTAssertFalse(earns("2025-12-31", nil))
    }

    private func night(_ date: String, loggedAt: Date?) -> Evening {
        Evening(id: UUID().uuidString, title: "", person: "", date: date, stopIds: [], loggedAt: loggedAt)
    }
}
