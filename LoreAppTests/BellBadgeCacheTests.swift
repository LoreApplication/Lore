import XCTest
import LoreCore
@testable import LoreApp

/// The bell's dot asked `my_activity` every time Lore came forward. Now an answer does for
/// `BellCheck.window`, unless something says it's old.
@MainActor
final class BellDotCacheTests: XCTestCase {
    private let uid = "77777777-7777-4777-8777-777777777777"
    private let other = "99999999-9999-4999-8999-999999999999"
    private var session: TestSession!
    private var clock = Date(timeIntervalSince1970: 1_798_800_000)
    private var signedIn: String?
    private var requests = 0
    private var fails = false
    private var events: [ActivityEvent] = []
    /// When a push nobody tapped came, if one did.
    private var deliveredPush: Date?

    override func setUp() async throws {
        signedIn = uid
        session = .signedIn(uid, also: ["activity.lastSeen.\(uid)"])
    }

    override func tearDown() async throws { session.end() }

    private func model() -> ActivityModel {
        let activity = ActivityModel()
        activity.checksDot = true
        activity.now = { self.clock }
        activity.account = { self.signedIn }
        activity.pushCame = { since in self.deliveredPush.map { $0 > since } ?? false }
        activity.fetch = { _ in
            self.requests += 1
            if self.fails { throw URLError(.notConnectedToInternet) }
            return ActivityPage(events: self.events)
        }
        return activity
    }

    private func like(at date: Date) -> ActivityEvent {
        ActivityEvent(id: "like:\(date.timeIntervalSince1970)", kind: .like, createdAt: date, actorId: "u-nia",
                      actorUsername: "niabrooks", actorDisplayName: "Nia Brooks",
                      nightId: "n1", nightTitle: "Birthday that ended on a ferry")
    }

    private func pass(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds) }

    func testASecondCheckInTheWindowAsksNothing() async {
        events = [like(at: clock)]
        let activity = model()
        await activity.refreshForDot()
        XCTAssertEqual(requests, 1, "launch")
        XCTAssertTrue(activity.hasUnread)
        pass(BellCheck.window - 1)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(activity.hasUnread, "the last answer stays")
    }

    func testAfterTheWindowItAsksAgain() async {
        let activity = model()
        await activity.refreshForDot()
        XCTAssertFalse(activity.hasUnread)
        pass(BellCheck.window)
        events = [like(at: clock)]
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
        XCTAssertTrue(activity.hasUnread)
    }

    func testAPushAsksAtOnce() async {
        let activity = model()
        await activity.refreshForDot()
        pass(5)
        events = [like(at: clock)]
        let came = clock
        pass(1)
        await activity.pushArrived(at: came)
        XCTAssertEqual(requests, 2)
        XCTAssertTrue(activity.hasUnread)
        // Tapped afterwards, and Lore coming forward with it: that check has it already.
        await activity.pushArrived(at: came)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
    }

    /// The check on its way when a push comes was asked too early to have it.
    func testAPushDuringACheckAsksAfterIt() async {
        let activity = model()
        let came = clock.addingTimeInterval(1)
        var push: Task<Void, Never>?
        activity.fetch = { [weak activity] _ in
            self.requests += 1
            if self.requests == 1 {
                self.pass(2)
                push = Task { [weak activity] in await activity?.pushArrived(at: came) }
                await Task.yield()
            }
            return ActivityPage(events: [])
        }
        await activity.refreshForDot()
        await push?.value
        XCTAssertEqual(requests, 2)
    }

    /// iOS doesn't tell Lore about a push that came while it was away: it's in Notification Center.
    func testAPushThatCameWhileAwayAsksOnComingBack() async {
        let activity = model()
        await activity.refreshForDot()
        pass(10)
        deliveredPush = clock
        pass(5)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
        pass(5)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2, "still in Notification Center, but seen to")
    }

    func testAPushCheckThatFailsIsMadeAgainOnComingBack() async {
        let activity = model()
        await activity.refreshForDot()
        pass(1)
        fails = true
        await activity.pushArrived(at: clock)
        fails = false
        await activity.refreshForDot()
        XCTAssertEqual(requests, 3)
    }

    /// Pulling down in Activity, and opening it, both call `refresh`.
    func testAPullDownAlwaysAsks() async {
        let activity = model()
        await activity.refreshForDot()
        pass(1)
        events = [like(at: clock)]
        await activity.refresh()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(activity.events.count, 1, "never the rows from before")
        pass(BellCheck.window - 1)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2, "the dot has the pull's answer")
    }

    func testComingBackToActivityItselfAsks() async {
        let activity = model()
        await activity.refreshForDot()
        activity.isOnScreen = true
        pass(1)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
    }

    func testAFailedCheckIsNotKept() async {
        fails = true
        let activity = model()
        await activity.refreshForDot()
        fails = false
        pass(1)
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
    }

    func testSigningOutClearsTheCheck() async {
        events = [like(at: clock)]
        let activity = model()
        await activity.refreshForDot()
        activity.reset()
        XCTAssertFalse(activity.hasUnread)
        // The same person, straight back in.
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
    }

    func testAnotherAccountNeverGetsTheLastOnesCheck() async {
        let activity = model()
        await activity.refreshForDot()
        signedIn = other
        await activity.refreshForDot()
        XCTAssertEqual(requests, 2)
    }

    func testThePhonesOwnRemindersAreNotPushes() {
        for id in LastNightReminderScheduler.identifiers + [EveningNudgeScheduler.identifier, OnThisDayScheduler.identifier] {
            XCTAssertFalse(PushManager.isFromServer(id), id)
        }
        XCTAssertTrue(PushManager.isFromServer(UUID().uuidString))
    }
}

/// Every look at your badges recounted them first (`refresh_my_badges`), though the server does by
/// itself as nights, stops, tags and follows are added.
@MainActor
final class BadgeRecountSessionTests: XCTestCase {
    private let uid = "77777777-7777-4777-8777-777777777777"
    private let other = "99999999-9999-4999-8999-999999999999"
    private let recount = "/rest/v1/rpc/refresh_my_badges", progress = "/rest/v1/rpc/my_badge_progress"
    private var session: TestSession!
    private var activity = 0

    override func setUp() async throws {
        session = .signedIn(uid, also: ["push.deviceToken", SupabaseAPI.signOutUnfinishedKey,
                                        SupabaseAPI.signOutUnfinishedUserKey])
        ProfileBadgesModel.forgetSession()
        answer()
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        ProfileBadgesModel.forgetSession()
        session.end()
    }

    private func answer(recountStatus: Int = 200) {
        let recount = self.recount, progress = self.progress
        StubNetwork.start { request in
            switch request.url?.path {
            case recount: return (recountStatus, "1")
            case progress: return (200, #"[{"kind":"explorer","value":22,"tier":3,"next_threshold":40}]"#)
            default: return (500, "")
            }
        }
    }

    /// Counts what a test did, not what an earlier test left on its way.
    private func model() -> ProfileBadgesModel {
        let badges = ProfileBadgesModel()
        badges.recountNow = { BadgeRecount(account: SupabaseAPI.shared.userId, activity: self.activity) }
        return badges
    }

    /// The badge calls since the last `answer()`, in order.
    private var calls: [String] { StubNetwork.requests.map(\.path).filter { [recount, progress].contains($0) } }

    func testRecountsOnceASessionThenOnlyReads() async {
        let badges = model()
        await badges.load()
        XCTAssertEqual(calls, [recount, progress])
        XCTAssertEqual(badges.earned.map(\.kind), [.explorer])
        await badges.load()
        await badges.load()
        XCTAssertEqual(calls, [recount, progress, progress, progress])
        // A new Profile screen is still the same session.
        await model().load()
        XCTAssertEqual(calls, [recount, progress, progress, progress, progress])
    }

    func testRecountsAgainAfterSomethingNew() async {
        let badges = model()
        await badges.load()
        activity += 1
        await badges.load()
        XCTAssertEqual(calls, [recount, progress, recount, progress])
        await badges.load()
        XCTAssertEqual(calls, [recount, progress, recount, progress, progress])
    }

    /// The app's own count: a saved night or a follow is something new, a like or a read isn't.
    func testSavingANightOrFollowingIsSomethingNew() async {
        let api = SupabaseAPI.shared
        for (method, path) in [("PATCH", "/rest/v1/nights"), ("POST", "/rest/v1/rpc/delete_night"),
                               ("POST", "/rest/v1/stops"), ("POST", "/rest/v1/follows"),
                               ("DELETE", "/rest/v1/follows"), ("POST", "/rest/v1/night_tags")] {
            let before = api.badgeRecount()
            _ = try? await api.call(path, method: method, body: [String: Any]())
            XCTAssertFalse(before.stillDoes(for: api.badgeRecount()), "\(method) \(path)")
        }
    }

    func testAFailedRecountIsTriedAgainAndStillReads() async {
        answer(recountStatus: 500)
        let badges = model()
        await badges.load()
        XCTAssertEqual(calls, [recount, progress])
        XCTAssertEqual(badges.earned.map(\.kind), [.explorer])
        answer()
        await badges.load()
        await badges.load()
        XCTAssertEqual(calls, [recount, progress, progress])
    }

    func testLoggingOutForgetsTheRecount() async {
        await model().load()
        await AuthModel().logOut()
        session.signIn(uid)
        answer()
        await model().load()
        XCTAssertEqual(calls, [recount, progress])
    }

    func testAnotherAccountGetsItsOwnRecount() async {
        await model().load()
        session.signIn(other)
        answer()
        await model().load()
        XCTAssertEqual(calls, [recount, progress])
    }

    func testSignedOutAsksNothing() async {
        SupabaseAPI.shared.clearSession()
        await model().load()
        XCTAssertEqual(calls, [])
    }
}
