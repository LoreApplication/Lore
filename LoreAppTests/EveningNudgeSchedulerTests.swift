import XCTest
import UserNotifications
import LoreCore
@testable import LoreApp

/// The evening photo nudge's notification (`EveningNudgeScheduler`). Only requests and stored
/// values are checked here; nothing is scheduled with iOS. The rules (window, one push a day and
/// a night, no place names) are tested in LoreCore (`EveningNudgeTests`).
final class EveningNudgeSchedulerTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private var defaults: UserDefaults!
    private let suite = "EveningNudgeSchedulerTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func local(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    func testLocationNudgeRequestIsGenericAndPointsToTheCamera() throws {
        let request = EveningNudgeScheduler.makeRequest(trigger: .settledIn, fireDate: local(18, 21, 30),
                                                        nightDate: "2026-12-18", calendar: calendar)
        XCTAssertEqual(request.identifier, "lore.eveningNudge")
        XCTAssertEqual(request.content.title, "Settled in somewhere good?")
        XCTAssertTrue(request.content.body.contains("camera"))
        XCTAssertEqual(request.content.categoryIdentifier, EveningNudgeScheduler.categoryId)
        XCTAssertEqual(request.content.userInfo["type"] as? String, "evening_nudge")
        XCTAssertEqual(request.content.userInfo["night_date"] as? String, "2026-12-18")
        XCTAssertEqual(request.content.userInfo["trigger"] as? String, "location")
        XCTAssertNil(request.content.userInfo["place"], "the payload carries no place")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.day, 18)
        XCTAssertEqual(trigger.dateComponents.hour, 21)
        XCTAssertEqual(trigger.dateComponents.minute, 30)
    }

    func testUsualNightTitleUsesTonightsWeekday() {
        // Dec 18 2026 is a Friday.
        let request = EveningNudgeScheduler.makeRequest(trigger: .usualNight, fireDate: local(18, 22),
                                                        nightDate: "2026-12-18", calendar: calendar)
        XCTAssertEqual(request.content.title, "Fridays tend to be good to you")
    }

    func testTurnOffActionIsOnTheNotificationAndOpensNothing() throws {
        let category = EveningNudgeScheduler.category
        XCTAssertEqual(category.identifier, "lore.evening")
        let action = try XCTUnwrap(category.actions.first)
        XCTAssertEqual(action.identifier, EveningNudgeScheduler.turnOffActionId)
        XCTAssertEqual(action.title, "Turn off photo nudges")
        XCTAssertFalse(action.options.contains(.foreground))
    }

    func testTappingTheNudgeHasNoRoute() {
        XCTAssertNil(PushRoute(userInfo: ["type": "evening_nudge", "night_date": "2026-12-18"]))
    }

    func testNotificationsMapToOnePushADayKinds() {
        let nudge = EveningNudgeScheduler.lorePush(identifier: "lore.eveningNudge",
                                                   userInfo: ["night_date": "2026-12-18"], date: local(18, 21))
        XCTAssertEqual(nudge, LorePush(kind: .eveningNudge, fireDate: local(18, 21), nightDate: "2026-12-18"))
        let morning = EveningNudgeScheduler.lorePush(identifier: LastNightReminderScheduler.identifier,
                                                     userInfo: ["night_date": "2026-12-17"], date: local(18, 11))
        XCTAssertEqual(morning, LorePush(kind: .lastNightReminder, fireDate: local(18, 11), nightDate: "2026-12-17"))
        let tag = EveningNudgeScheduler.lorePush(identifier: "some-apns-id",
                                                 userInfo: ["type": "night_tag", "night_id": UUID().uuidString],
                                                 date: local(18, 18))
        XCTAssertEqual(tag, LorePush(kind: .server, fireDate: local(18, 18), nightDate: nil))
    }

    func testPendingNudgeIsLeftOutOfOtherPushes() {
        // Far ahead, so iOS still has a next trigger date for it whenever this runs.
        let future = calendar.date(from: DateComponents(year: 2036, month: 12, day: 19, hour: 22))!
        let own = EveningNudgeScheduler.makeRequest(trigger: .usualNight, fireDate: future,
                                                    nightDate: "2036-12-19", calendar: calendar)
        XCTAssertTrue(EveningNudgeScheduler.otherPushes(pending: [own], delivered: [], now: local(18, 12)).isEmpty)
        let nudges = EveningNudgeScheduler.nudges(pending: [own], delivered: [])
        XCTAssertEqual(nudges.map(\.nightDate), ["2036-12-19"])
    }

    func testPhotoNudgesAreOnUntilTurnedOff() {
        XCTAssertTrue(PhotoNudgePreference.isOn(defaults))
        PhotoNudgePreference.set(false, defaults: defaults)
        XCTAssertFalse(PhotoNudgePreference.isOn(defaults))
    }

    func testNightsKeptOnThePhoneRoundTrip() {
        EveningNudgeScheduler.saveNights(["2026-12-11": 22 * 60, "2026-12-04": nil], defaults: defaults)
        let back = EveningNudgeScheduler.loadNights(defaults)
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back["2026-12-11"], .some(22 * 60))
        XCTAssertEqual(back["2026-12-04"], .some(nil))
        EveningNudgeScheduler.cancel(defaults: defaults)
        XCTAssertTrue(EveningNudgeScheduler.loadNights(defaults).isEmpty, "log out forgets them")
    }
}
