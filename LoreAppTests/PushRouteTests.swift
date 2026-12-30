import XCTest
import LoreCore
@testable import LoreApp

/// Payload → route for a tapped notification. The payload shape comes from
/// supabase/functions/push-notify: `{"aps": ..., "type": ..., "night_id": ...}`.
final class PushRouteTests: XCTestCase {
    private let nightId = "0B7E3C2A-1D4F-4A9B-8C6E-2F1A3B4C5D6E"

    func testFriendNightOpensThatNight() {
        let route = PushRoute(userInfo: ["type": "friend_night", "night_id": nightId])
        XCTAssertEqual(route, .feedNight(nightId: nightId.lowercased()))
    }

    func testNightTagOpensThatNight() {
        let route = PushRoute(userInfo: ["type": "night_tag", "night_id": nightId.lowercased()])
        XCTAssertEqual(route, .feedNight(nightId: nightId.lowercased()))
    }

    func testRankTakeOpensThatNight() {
        let route = PushRoute(userInfo: ["type": "rank_take", "night_id": nightId])
        XCTAssertEqual(route, .feedNight(nightId: nightId.lowercased()))
    }

    func testFollowOpensThatPerson() {
        let actor = "0B7E3C2A-1D4F-4A9B-8C6E-2F1A3B4C5D6E"
        XCTAssertEqual(PushRoute(userInfo: ["type": "follow", "actor_id": actor]),
                       .person(userId: actor.lowercased()))
        XCTAssertEqual(PushRoute(userInfo: ["type": "follow_request", "actor_id": actor.lowercased()]),
                       .person(userId: actor.lowercased()))
        XCTAssertNil(PushRoute(userInfo: ["type": "follow"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "follow", "actor_id": "maya"]))
    }

    /// A follow tap waits the way a night link does. Opening the person over
    /// the add flow or a night would show nothing.
    func testFollowTapWaitsWhileANightOrTheAddFlowIsOpen() {
        XCTAssertFalse(PushPersonOpen.canOpen(personAlreadyOpen: false, somethingOnScreen: true,
                                              nightOpen: false, nightWaiting: false, appActive: true))
        XCTAssertFalse(PushPersonOpen.canOpen(personAlreadyOpen: false, somethingOnScreen: false,
                                              nightOpen: true, nightWaiting: false, appActive: true))
        XCTAssertFalse(PushPersonOpen.canOpen(personAlreadyOpen: false, somethingOnScreen: false,
                                              nightOpen: false, nightWaiting: true, appActive: true))
        XCTAssertFalse(PushPersonOpen.canOpen(personAlreadyOpen: false, somethingOnScreen: false,
                                              nightOpen: false, nightWaiting: false, appActive: false))
        XCTAssertTrue(PushPersonOpen.canOpen(personAlreadyOpen: false, somethingOnScreen: false,
                                             nightOpen: false, nightWaiting: false, appActive: true))
        XCTAssertTrue(PushPersonOpen.canOpen(personAlreadyOpen: true, somethingOnScreen: true,
                                             nightOpen: false, nightWaiting: false, appActive: true))
    }

    /// The nightly "Maya and 1 other added to Dante" had no route: tapping it only opened Lore.
    func testTheNightlyDigestOpensThatNight() {
        XCTAssertEqual(PushRoute(userInfo: ["type": "night_digest", "night_id": nightId]),
                       .feedNight(nightId: nightId.lowercased()))
        XCTAssertNil(PushRoute(userInfo: ["type": "night_digest"]))
    }

    // MARK: A night that's gone says so instead of opening an empty page (`PushedNight`)

    func testOnlyAnAnswerWithNoNightMeansItsGone() async {
        let gone = await PushedNight.isGone(nightId, fetch: { _ in nil })
        XCTAssertTrue(gone)
        let offline = await PushedNight.isGone(nightId, fetch: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertFalse(offline, "its own page says it couldn't load, with Try again")
        let slow = await PushedNight.isGone(nightId, wait: 50_000_000, fetch: { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return nil
        })
        XCTAssertFalse(slow, "a slow answer doesn't hold the tap")
        let there = await PushedNight.isGone(nightId, fetch: { id in
            LinkedNight(night: try Self.night(id), taggedIds: [], profiles: [:])
        })
        XCTAssertFalse(there)
    }

    private static func night(_ id: String) throws -> SBNight {
        try JSONDecoder().decode(SBNight.self, from: Data("""
        {"id":"\(id)","user_id":"0de00000-0000-4000-8000-0000000000a1","title":"Dante","person":"",
         "date":"2026-12-11","score":9.1,"created_at":"2026-12-12T03:00:00Z","visibility":"public"}
        """.utf8))
    }

    func testTestPushHasNoRoute() {
        // The setup check from docs/push-notifications.md sends type "test" and no night.
        XCTAssertNil(PushRoute(userInfo: ["type": "test"]))
    }

    func testUnknownTypeHasNoRoute() {
        XCTAssertNil(PushRoute(userInfo: ["type": "something_new", "night_id": nightId]))
    }

    func testMissingOrMalformedNightIdHasNoRoute() {
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night", "night_id": "id1001"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night", "night_id": 42]))
        XCTAssertNil(PushRoute(userInfo: [:]))
    }

    // MARK: "Out last night?" reminder (local notification)

    func testLastNightReminderOpensTheAddFlowDatedThatNight() {
        let route = PushRoute(userInfo: ["type": "last_night", "night_date": "2026-12-04"])
        XCTAssertEqual(route, .logLastNight(nightDate: "2026-12-04"))
    }

    func testLastNightReminderWithoutAUsableDateStillOpensTheAddFlow() {
        XCTAssertEqual(PushRoute(userInfo: ["type": "last_night"]), .logLastNight(nightDate: nil))
        XCTAssertEqual(PushRoute(userInfo: ["type": "last_night", "night_date": "Dec 4"]),
                       .logLastNight(nightDate: nil))
        XCTAssertEqual(PushRoute(userInfo: ["type": "last_night", "night_date": 20261204]),
                       .logLastNight(nightDate: nil))
    }

    /// The payload `LastNightReminderScheduler` builds routes back to that night.
    func testScheduledReminderPayloadRoutesToTheAddFlow() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 22)))
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: now, calendar: calendar, loggedNightDates: []))
        XCTAssertEqual(PushRoute(userInfo: request.content.userInfo), .logLastNight(nightDate: "2026-12-04"))
    }

    // MARK: Where the reminder opens (`LastNightReminderScheduler.destination`)

    private func destination(_ nightDate: String?, logged: Set<String> = [], shown: String? = nil,
                             authorized: Bool = true, visit: String? = "2026-12-04") -> LastNightPrompt {
        LastNightReminderScheduler.destination(nightDate: nightDate, loggedNightDates: logged,
                                               debriefShownNight: shown, locationAuthorized: authorized,
                                               visitNightDate: visit)
    }

    /// Option (b) in #123: a detected visit for that night makes the tap open the debrief.
    func testReminderOpensTheDebriefWhenAVisitBelongsToThatNight() {
        XCTAssertEqual(destination("2026-12-04"), .morningDebrief)
    }

    func testReminderOpensTheLogFlowWithoutAVisitForThatNight() {
        XCTAssertEqual(destination("2026-12-04", visit: nil), .logFlow)
        XCTAssertEqual(destination("2026-12-04", visit: "2026-12-03"), .logFlow)
        // A visit without location permission doesn't count.
        XCTAssertEqual(destination("2026-12-04", authorized: false), .logFlow)
        // No usable date in the payload: the add flow, dated today as usual.
        XCTAssertEqual(destination(nil), .logFlow)
    }

    /// One ask per night: a logged night, or one the debrief already asked about (opening
    /// Lore brought it up first), opens nothing more.
    func testReminderOpensNothingOnceLoggedOrAsked() {
        XCTAssertEqual(destination("2026-12-04", logged: ["2026-12-04"]), .none)
        XCTAssertEqual(destination("2026-12-04", logged: ["2026-12-04"], visit: nil), .none)
        XCTAssertEqual(destination("2026-12-04", shown: "2026-12-04"), .none)
        XCTAssertEqual(destination("2026-12-04", shown: "2026-12-04", visit: nil), .none)
        // Another night's debrief or log doesn't count.
        XCTAssertEqual(destination("2026-12-04", logged: ["2026-12-03"], shown: "2026-12-03"), .morningDebrief)
    }

    /// End to end: the payload a scheduled reminder carries, tapped the next morning, opens
    /// the debrief for that night's visit, or the add flow dated that night without one.
    func testScheduledReminderTapRoutesByVisit() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23)))
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: now, calendar: calendar, loggedNightDates: []))
        guard case .logLastNight(let night)? = PushRoute(userInfo: request.content.userInfo) else {
            return XCTFail("not a last-night route")
        }
        let arrived = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 0, minute: 30)))
        let visit = visitNightDate(arrivedAt: arrived, calendar: calendar)
        XCTAssertEqual(destination(night, visit: visit), .morningDebrief)
        XCTAssertEqual(destination(night, visit: nil), .logFlow)
    }
}
