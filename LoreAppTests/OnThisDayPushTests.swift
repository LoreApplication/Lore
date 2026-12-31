import XCTest
import UserNotifications
import LoreCore
@testable import LoreApp

/// "A year ago tonight" (`OnThisDayScheduler`) and the Jan 1 pack's seen-state. Only requests and
/// stored values are checked here; nothing is scheduled with iOS. The rules (the anniversary,
/// 6 PM, one push a day, the pack's days) are tested in LoreCore (`OnThisDayTests`,
/// `JanFirstPackTests`).
final class OnThisDayPushTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private var defaults: UserDefaults!
    private let suite = "OnThisDayPushTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let night = OnThisDayNight(nightId: "3f1c0f5e-6a49-4b8e-9a43-0c3a4f1b2d77", day: "2025-12-22",
                                       title: "WV Holiday Bar Crawl", person: "Ben and Jake", score: 9.1)

    func testRequestSaysAYearAgoTonightAndCarriesTheNight() throws {
        let fire = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 18))!
        let plan = OnThisDayPlan(nightId: night.nightId, fireDate: fire, day: "2026-12-22")
        let request = OnThisDayScheduler.makeRequest(plan, night: night, calendar: calendar)
        XCTAssertEqual(request.identifier, "lore.onThisDay")
        XCTAssertEqual(request.content.title, "A year ago tonight")
        XCTAssertEqual(request.content.body, "A Hall of Fame night. WV Holiday Bar Crawl with Ben and Jake.")
        XCTAssertEqual(request.content.categoryIdentifier, OnThisDayScheduler.categoryId)
        XCTAssertEqual(request.content.userInfo["type"] as? String, "on_this_day")
        XCTAssertEqual(request.content.userInfo["night_id"] as? String, night.nightId)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.day, 22)
        XCTAssertEqual(trigger.dateComponents.hour, 18)
    }

    func testTappingItOpensTheMemoryScreen() {
        XCTAssertEqual(PushRoute(userInfo: ["type": "on_this_day", "night_id": night.nightId]),
                       .onThisDay(nightId: night.nightId))
        XCTAssertNil(PushRoute(userInfo: ["type": "on_this_day"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "on_this_day", "night_id": " "]))
    }

    func testTurnOffActionIsOnTheNotificationAndOpensNothing() throws {
        let category = OnThisDayScheduler.category
        XCTAssertEqual(category.identifier, "lore.onThisDay")
        let action = try XCTUnwrap(category.actions.first)
        XCTAssertEqual(action.identifier, OnThisDayScheduler.turnOffActionId)
        XCTAssertEqual(action.title, "Turn off On this day")
        XCTAssertFalse(action.options.contains(.foreground))
    }

    func testItCountsAsALorePushForTheOthers() {
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 18))!
        let push = EveningNudgeScheduler.lorePush(identifier: OnThisDayScheduler.identifier,
                                                  userInfo: ["night_id": night.nightId], date: date)
        XCTAssertEqual(push, LorePush(kind: .onThisDay, fireDate: date))
        // Gone off and swiped away, it still counts for that day.
        LocalPushLog.record(id: OnThisDayScheduler.identifier, fireDate: date, nightDate: "2026-12-22", defaults: defaults)
        let later = date.addingTimeInterval(3600)
        XCTAssertTrue(LocalPushLog.fired(now: later, defaults: defaults).contains { $0.kind == .onThisDay })
    }

    func testNightsAreKeptOnThePhone() {
        OnThisDayScheduler.saveNights([night], defaults: defaults)
        XCTAssertEqual(OnThisDayScheduler.loadNights(defaults), [night])
    }

    func testRefreshTakesOutAPendingOnThisDayNoteAndSetsNone() async throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("LoreApp/OnThisDayPush.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("removePendingNotificationRequests(withIdentifiers: [identifier])"))
        XCTAssertFalse(source.contains("center.add"))
        await OnThisDayScheduler.refresh(nights: [night], now: Date(), defaults: defaults)
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        XCTAssertFalse(pending.contains { $0.identifier == OnThisDayScheduler.identifier })
    }

    func testSettingsCopyDoesNotPromiseFriendNightPushes() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let settings = try String(contentsOf: root.appendingPathComponent("LoreApp/Views/SettingsView.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("Hear when someone follows you, tags you, or ranks a night you were on."))
        XCTAssertFalse(settings.contains("when friends log nights"))
    }

    func testSettingsHasNoOnThisDaySwitchOrFooter() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("LoreApp/Views/SettingsView.swift"), encoding: .utf8)
        let settings = source.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        XCTAssertFalse(settings.localizedCaseInsensitiveContains("On this day"))
        XCTAssertFalse(settings.contains("onThisDay"))
        XCTAssertFalse(settings.contains("OnThisDay"))
        XCTAssertTrue(settings.contains("photoNudgesToggle"))
        XCTAssertTrue(settings.contains("EveningNudgeCopy.settingsFooter"))
    }

    @MainActor
    func testNightsComeFromThisPhonesLibrary() {
        let model = AppModel()
        var db = AppDatabase()
        db.evenings["ABC"] = Evening(id: "ABC", title: "Smalls", person: "Sam", date: "2025-12-27", stopIds: [])
        model.db = db
        let marks = [HallOfFameMark(nightId: "abc", day: "2025-12-27"),
                     HallOfFameMark(nightId: "not-here", day: "2025-12-28")]
        let nights = OnThisDayScheduler.nights(model: model, marks: marks)
        XCTAssertEqual(nights.map(\.nightId), ["ABC"])
        XCTAssertEqual(nights.first?.title, "Smalls")
        XCTAssertEqual(nights.first?.person, "Sam")
    }

    @MainActor
    func testThePackIsSeenOncePerAccountPerYear() {
        let presenter = JanFirstPackPresenter()
        XCTAssertNil(presenter.seenYear(userId: "u1", defaults: defaults))
        presenter.markSeen(2026, userId: "U1", defaults: defaults)
        XCTAssertEqual(presenter.seenYear(userId: "u1", defaults: defaults), 2026)
        XCTAssertNil(presenter.seenYear(userId: "u2", defaults: defaults))
        XCTAssertNil(presenter.seenYear(userId: nil, defaults: defaults))
    }
}
