import XCTest
import LoreCore
@testable import LoreApp

/// BB-9: opening Lore in the evening after a long visit earlier that day (the office) showed
/// "Good morning… looks like you were at <office>" and recorded tonight as asked
/// (`debriefAsked`). That dropped tonight's "Out last night?" reminder and left no debrief for
/// the next morning. The debrief now asks about a visit only once its night is over.
@MainActor
final class DebriefSameDayVisitTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "DebriefSameDayVisitTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func visit(arrivedAt: Date) -> PendingVisit {
        PendingVisit(placeName: "The Office", area: nil, arrivalISO: "2026-12-04", arrivedAt: arrivedAt)
    }

    private func debriefVisit(_ v: PendingVisit, now: Date) -> (place: String, night: String)? {
        LastNightReminderScheduler.debriefVisit(
            v, now: now, calendar: calendar, loggedNightDates: [],
            debriefShownNight: LastNightReminderScheduler.debriefShownNight(defaults: defaults),
            locationAuthorized: true)
    }

    private func begin(_ v: PendingVisit, now: Date) -> (place: String, night: String)? {
        LastNightReminderScheduler.beginDebrief(visit: v, now: now, calendar: calendar,
                                                loggedNightDates: [], locationAuthorized: true,
                                                defaults: defaults)
    }

    /// The reported case: a visit from 7 PM, Lore opened at 9:30 PM.
    func testEveningVisitDoesNotOpenTheDebriefThatEvening() throws {
        let v = visit(arrivedAt: local(2026, 12, 4, 19))
        let now = local(2026, 12, 4, 21, 30)

        XCTAssertNil(debriefVisit(v, now: now))
        XCTAssertNil(begin(v, now: now), "The debrief must not ask about tonight's visit tonight.")
        XCTAssertNil(LastNightReminderScheduler.debriefShownNight(defaults: defaults),
                     "Tonight's one ask must not be used up.")

        // Leaving Lore later tonight still sets the "Out last night?" reminder for tonight.
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: local(2026, 12, 4, 23), calendar: calendar, loggedNightDates: [],
            debriefShownNight: LastNightReminderScheduler.debriefShownNight(defaults: defaults)))
        XCTAssertEqual(request.content.userInfo["night_date"] as? String, "2026-12-04")
    }

    /// The office: a long visit in the morning, Lore opened at 6 PM and at 10 PM.
    func testDaytimeVisitDoesNotOpenTheDebriefThatEvening() {
        let v = visit(arrivedAt: local(2026, 12, 4, 9))
        for now in [local(2026, 12, 4, 18), local(2026, 12, 4, 22)] {
            XCTAssertNil(begin(v, now: now))
        }
        XCTAssertNil(LastNightReminderScheduler.debriefShownNight(defaults: defaults))
    }

    /// Still out after midnight: the night isn't over until 7 AM.
    func testAfterMidnightTheNightIsNotOverYet() {
        let v = visit(arrivedAt: local(2026, 12, 4, 23))
        XCTAssertNil(begin(v, now: local(2026, 12, 5, 1, 30)))
        XCTAssertNil(begin(v, now: local(2026, 12, 5, 6, 30)))
        XCTAssertNil(LastNightReminderScheduler.debriefShownNight(defaults: defaults))
    }

    /// From 7 AM the night is over, and the debrief asks about it.
    func testTheNightIsOverAtSevenAM() throws {
        let v = visit(arrivedAt: local(2026, 12, 4, 23))
        let asked = try XCTUnwrap(begin(v, now: local(2026, 12, 5, 7)))
        XCTAssertEqual(asked.night, "2026-12-04")
    }

    /// The same visit the next morning does open the debrief, once.
    func testTheSameVisitOpensTheDebriefTheNextMorning() throws {
        let v = visit(arrivedAt: local(2026, 12, 4, 19))
        XCTAssertNil(begin(v, now: local(2026, 12, 4, 21, 30)))

        let morning = local(2026, 12, 5, 9)
        let asked = try XCTUnwrap(debriefVisit(v, now: morning))
        XCTAssertEqual(asked.place, "The Office")
        XCTAssertEqual(asked.night, "2026-12-04")

        let begun = try XCTUnwrap(begin(v, now: morning))
        XCTAssertEqual(begun.night, "2026-12-04")
        XCTAssertEqual(LastNightReminderScheduler.debriefShownNight(defaults: defaults), "2026-12-04")
        // One ask per night: not again on the next open.
        XCTAssertNil(debriefVisit(v, now: local(2026, 12, 5, 10)))
    }

    /// Tapping last night's reminder at 11 still opens the debrief for that visit.
    func testReminderTapNextMorningStillOpensTheDebrief() {
        XCTAssertEqual(LastNightReminderScheduler.destination(
            nightDate: "2026-12-04", loggedNightDates: [], debriefShownNight: nil,
            locationAuthorized: true, visitNightDate: "2026-12-04"), .morningDebrief)
        XCTAssertNotNil(debriefVisit(visit(arrivedAt: local(2026, 12, 4, 19)), now: local(2026, 12, 5, 11)))
    }

    /// The rest of the rule is unchanged: no permission, a logged night or a stale visit don't ask.
    func testOtherRulesStillApplyInTheMorning() {
        let v = visit(arrivedAt: local(2026, 12, 4, 19))
        let morning = local(2026, 12, 5, 9)
        XCTAssertNil(LastNightReminderScheduler.debriefVisit(
            v, now: morning, calendar: calendar, loggedNightDates: [], debriefShownNight: nil,
            locationAuthorized: false))
        XCTAssertNil(LastNightReminderScheduler.debriefVisit(
            v, now: morning, calendar: calendar, loggedNightDates: ["2026-12-04"], debriefShownNight: nil,
            locationAuthorized: true))
        XCTAssertNil(LastNightReminderScheduler.debriefVisit(
            v, now: local(2026, 12, 5, 20), calendar: calendar, loggedNightDates: [], debriefShownNight: nil,
            locationAuthorized: true), "A visit a day old is stale.")
    }
}
