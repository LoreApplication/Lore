import XCTest
@testable import LoreApp
import LoreCore

/// Sign-in fixes from Ben's review of #278, and the #298 review's revoked-session fixes:
/// 1. A force-quit while log out waited for the push-token delete left the session stored, so the
///    next launch opened signed in.
/// 2. A refresh whose reply was lost signed the person out; it is now retried inside Auth's reuse
///    window. But `refresh_token_already_used` means Auth has revoked the session, so (Ben's
///    decision on #298) it signs out at once: the app never keeps using a revoked session, never
///    keeps sending refreshes bound to fail, doesn't trust the phone's clock about it, and
///    doesn't delete an account with it.
/// 3. The early renewal in `send` skipped the cancellation (and signed-out) check the 401 retry
///    path makes.
@MainActor
final class SignInFixesTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit", "push.pendingDelete",
                        SupabaseAPI.signOutUnfinishedKey]
    private var savedHoldLimit: TimeInterval = 0
    private var saved: [String: Any] = [:]
    private var savedServerLogOutTimeout: TimeInterval = 0
    private let otherUid = "99999999-9999-4999-8999-999999999999"
    private var savedGrace: TimeInterval = 0
    private var savedDeleteTimeout: TimeInterval = 0
    private var savedRetryPause: TimeInterval = 0
    private var savedHold: ((String) async -> (() async -> Void))!
    private let uid = "11111111-1111-4111-8111-111111111111"

    private static let alreadyUsed =
        #"{"code":400,"error_code":"refresh_token_already_used","msg":"Invalid Refresh Token: Already Used"}"#
    /// The same refusal from Auth without the API version header.
    private static let alreadyUsedOAuth =
        #"{"error":"invalid_grant","error_description":"Invalid Refresh Token: Already Used"}"#
    private static let expired = #"{"code":"PGRST301","message":"JWT expired"}"#

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "push.deviceToken")
        UserDefaults.standard.removeObject(forKey: "push.pendingDelete")
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        savedHoldLimit = SupabaseAPI.refusalHoldLimit
        savedServerLogOutTimeout = AuthModel.serverLogOutTimeout
        savedGrace = PushManager.uploadGrace
        savedDeleteTimeout = PushManager.deleteTimeout
        savedRetryPause = SupabaseAPI.lostReplyRetryPause
        savedHold = SupabaseAPI.holdAppAwake
        // The real pause is 1 s; the retry logic is the same with a short one.
        SupabaseAPI.lostReplyRetryPause = 0.01
        // Nothing held over from an earlier test's refusal.
        _ = SupabaseAPI.shared.takeRefusedSession()
    }

    override func tearDown() async throws {
        SlowStubNetwork.stop()
        StubNetwork.stop()
        SignUpStub.stop()
        PushManager.uploadGrace = savedGrace
        PushManager.deleteTimeout = savedDeleteTimeout
        SupabaseAPI.lostReplyRetryPause = savedRetryPause
        SupabaseAPI.holdAppAwake = savedHold
        AuthModel.serverLogOutTimeout = savedServerLogOutTimeout
        _ = SupabaseAPI.shared.takeRefusedSession()
        await SupabaseAPI.shared.releaseRefusalHold()
        SupabaseAPI.refusalHoldLimit = savedHoldLimit
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func storeAccess(expiresIn seconds: TimeInterval) {
        UserDefaults.standard.set(SessionRenewalTests.jwt(exp: Date().addingTimeInterval(seconds)),
                                  forKey: "sb.access")
    }

    private func session(access: String, refresh: String = "refresh-2") -> String {
        #"{"access_token":"\#(access)","refresh_token":"\#(refresh)","user":{"id":"\#(uid)"}}"#
    }

    private func waitUntil(_ condition: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func rejection(expected: Bool) -> XCTestExpectation {
        let e = expectation(forNotification: .loreSessionRejected, object: nil)
        e.isInverted = !expected
        return e
    }

    private func tokenCalls() -> Int {
        StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.count
    }

    /// What the app sent, leaving out error reports: ErrorReporter flushes on its own timer, and
    /// one queued by an earlier test can go out in the middle of this one.
    private func appRequests() -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.path != "/rest/v1/app_errors" }
    }

    /// What a relaunch would read right now: no session at all.
    private func assertSessionOffThePhone(_ message: String = "",
                                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.access"), message, file: file, line: line)
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"), message, file: file, line: line)
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.uid"), message, file: file, line: line)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, message, file: file, line: line)
        XCTAssertFalse(AuthModel().isLoggedIn, "a relaunch opens signed out. \(message)", file: file, line: line)
    }

    // MARK: 1. Force-quit during log out

    /// Regression: log out cleared the session only after the push-token delete (up to ~5 s).
    /// Now the session, and this account's data, are off the phone before the delete goes out.
    func testSessionIsOffThePhoneWhileLogOutWaitsForThePushDelete() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        PushManager.deleteTimeout = 3
        RankedCopies.record(source: "source-1", copy: "copy-1")
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204, delay: 0.8) : .init(status: 500)
        }
        let auth = AuthModel()
        let logOut = Task { await auth.logOut() }
        await waitUntil { SlowStubNetwork.events.contains("start DELETE /rest/v1/device_tokens") }

        // The app is force-quit here, mid log out. What the next launch reads:
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.access"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.uid"))
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(AuthModel().isLoggedIn, "a relaunch now opens signed out")
        XCTAssertFalse(auth.isLoggedIn, "finding 9: the signed-out screen shows before the network steps")
        XCTAssertTrue(RankedCopies.all.isEmpty, "this account's data is gone too")
        XCTAssertFalse(SlowStubNetwork.events.contains("finish DELETE /rest/v1/device_tokens"),
                       "the delete is still out")

        let cleared = await logOut.value
        XCTAssertEqual(cleared, "old-access")
        // The delete still went out with the session, held in memory.
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/rest/v1/device_tokens" }.map(\.auth),
                       ["Bearer old-access"])
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertNil(UserDefaults.standard.string(forKey: "push.deviceToken"))
    }

    func testLogOutSignedOutDoesNothingOnTheNetwork() async {
        UserDefaults.standard.removeObject(forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        SlowStubNetwork.start { _ in .init(status: 204) }
        let cleared = await AuthModel().logOut()
        XCTAssertNil(cleared)
        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
    }

    // MARK: 2. Lost refresh reply

    /// Regression: a dropped connection on the refresh wasn't retried, so the next try came after
    /// Auth's reuse window and was refused. Retried within it (after a short pause), the same
    /// token gets the session.
    func testLostRefreshReplyIsRetriedAfterAShortPauseAndTheSessionKept() async throws {
        storeAccess(expiresIn: -60)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        let tokenCalls = Counter()
        let expired = Self.expired
        SignUpStub.start { s in
            if s.path == "/auth/v1/token" {
                return tokenCalls.next() == 1 ? (0, "") : (200, renewed)   // 0: the reply is lost
            }
            return s.auth == "Bearer \(fresh)" ? (200, "[]") : (401, expired)
        }
        let quiet = rejection(expected: false)

        _ = try await SupabaseAPI.shared.fetchMyNights()

        await fulfillment(of: [quiet], timeout: 0.3)
        let refreshes = SignUpStub.requests.filter { $0.path == "/auth/v1/token" }
        XCTAssertEqual(refreshes.count, 2, "one retry was enough")
        XCTAssertTrue(refreshes.allSatisfy { $0.body.contains("refresh-1") }, "same token, inside the window")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-2")
        XCTAssertEqual(SupabaseAPI.shared.accessToken, fresh)
        XCTAssertEqual(SignUpStub.requests.filter { $0.path == "/rest/v1/nights" }.map(\.auth), ["Bearer \(fresh)"])
    }

    /// Every try loses its reply: two retries, then the session is kept (not signed out) for the
    /// next request to try again. The server never refused it, so it isn't known to be revoked.
    func testLostRefreshRepliesAreRetriedTwiceAtMostAndTheSessionKept() async {
        storeAccess(expiresIn: -60)
        SignUpStub.start { s in s.path == "/auth/v1/token" ? (0, "") : (200, "[]") }
        let quiet = rejection(expected: false)

        await SupabaseAPI.shared.refreshSessionIfExpiring()

        await fulfillment(of: [quiet], timeout: 0.3)
        XCTAssertEqual(SignUpStub.requests.filter { $0.path == "/auth/v1/token" }.count, 3,
                       "the first try and two retries")
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-1")
    }

    /// A lost reply that is retried after the reuse window gets `already_used`: Auth revoked the
    /// session, so the retry signs out like any other already-used reply.
    func testARetryToldAlreadyUsedSignsOut() async {
        storeAccess(expiresIn: 120)
        let tokenCalls = Counter()
        let alreadyUsed = Self.alreadyUsed
        SignUpStub.start { s in
            if s.path == "/auth/v1/token" { return tokenCalls.next() == 1 ? (0, "") : (400, alreadyUsed) }
            return (200, "[]")
        }
        let heard = rejection(expected: true)

        await SupabaseAPI.shared.refreshSessionIfExpiring()

        await fulfillment(of: [heard], timeout: 2)
        XCTAssertEqual(SignUpStub.requests.filter { $0.path == "/auth/v1/token" }.count, 2)
        assertSessionOffThePhone()
    }

    /// Regression (#298 review, finding 3): iOS suspended the app with a refresh out, the reply
    /// was lost, and the next try got `already_used`. The refresh now holds a background task
    /// (`beginBackgroundTask`) from before it is sent until it is done, so it can finish.
    func testARefreshKeepsTheAppAwakeUntilItIsDone() async {
        storeAccess(expiresIn: -60)
        let events = Events()
        SupabaseAPI.holdAppAwake = { name in
            events.add("hold \(name)")
            return { events.add("release") }
        }
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                events.add("refresh sent")
                return (200, renewed)
            }
            return (200, "[]")
        }

        await SupabaseAPI.shared.refreshSessionIfExpiring()

        XCTAssertEqual(events.all, ["hold Lore session refresh", "refresh sent", "release"])
        XCTAssertEqual(SupabaseAPI.shared.accessToken, fresh)
    }

    // MARK: 2b. A revoked session is never used again

    /// Regression (#298 review, the revoked-session gap): `refresh_token_already_used` kept the
    /// session while its access token hadn't expired, so for up to about 5 minutes the app kept
    /// sending a token Auth had revoked. Now the session is off the phone before the request that
    /// was waiting on the refresh can go out, and the person is signed out. Both reply shapes.
    func testAlreadyUsedTakesTheSessionOffThePhoneAtOnce() async {
        for body in [Self.alreadyUsed, Self.alreadyUsedOAuth] {
            storeAccess(expiresIn: 120)   // inside the early-renewal window, not expired
            UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
            UserDefaults.standard.set(uid, forKey: "sb.uid")
            UserDefaults.standard.set("tester", forKey: "sb.username")
            StubNetwork.start { rq in
                (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, body) : (200, "[]")
            }
            let auth = AuthModel()
            let heard = rejection(expected: true)

            do {
                _ = try await SupabaseAPI.shared.fetchMyNights()
                XCTFail("the request should not go out. \(body)")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(error)")
            }

            XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.isEmpty,
                          "nothing sent with the revoked token. \(body)")
            assertSessionOffThePhone(body)
            await fulfillment(of: [heard], timeout: 2)
            await waitUntil { !auth.isLoggedIn }
            StubNetwork.stop()
        }
    }

    /// The access token has expired too: still signed out, as before.
    func testAlreadyUsedWithAnExpiredAccessTokenStillSignsOut() async {
        storeAccess(expiresIn: -60)
        let alreadyUsed = Self.alreadyUsed, expired = Self.expired
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (401, expired)
        }
        let heard = rejection(expected: true)
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        await fulfillment(of: [heard], timeout: 2)
        assertSessionOffThePhone()
    }

    /// Regression (#298 review, finding 5): in the gap, every request (and every return to the
    /// front) first waited on another refresh bound to get `already_used`, each one reported to
    /// ErrorReporter. Now the first one ends the session, and nothing after it refreshes or sends
    /// the revoked token.
    func testOnlyOneRefreshIsSpentOnARevokedSession() async {
        storeAccess(expiresIn: 120)
        let revoked = SupabaseAPI.shared.accessToken
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (200, "[]")
        }
        let heard = rejection(expected: true)

        for _ in 0..<3 { _ = try? await SupabaseAPI.shared.fetchMyNights() }
        await SupabaseAPI.shared.refreshSessionIfExpiring()   // the app comes to the front
        _ = try? await SupabaseAPI.shared.fetchMyNights()

        await fulfillment(of: [heard], timeout: 2)
        XCTAssertEqual(tokenCalls(), 1, "one refresh, not one per request")
        XCTAssertFalse(appRequests().contains { $0.auth == "Bearer \(revoked ?? "")" },
                       "the revoked token is never sent")
    }

    /// Regression (#298 review, finding 6): the phone's clock runs behind, so the access token
    /// looks good for another hour but the server says it has expired. The refresh then gets
    /// `already_used`, and the old check (expiry against the phone's clock) kept the session:
    /// "signed in" with every request failing. Now the person is signed out at once, and later
    /// requests neither refresh again nor send the revoked token.
    func testAPhoneClockRunningBehindDoesNotKeepARevokedSession() async {
        storeAccess(expiresIn: 3600)   // what the phone's slow clock thinks
        let revoked = SupabaseAPI.shared.accessToken
        let alreadyUsed = Self.alreadyUsed, expired = Self.expired
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (401, expired)
        }
        let auth = AuthModel()
        let heard = rejection(expected: true)

        do {
            _ = try await SupabaseAPI.shared.fetchMyNights()
            XCTFail("should throw")
        } catch {
            // The server's 401: the request isn't retried.
        }
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.count, 1)
        assertSessionOffThePhone()
        await fulfillment(of: [heard], timeout: 2)
        await waitUntil { !auth.isLoggedIn }

        _ = try? await SupabaseAPI.shared.fetchMyNights()
        XCTAssertEqual(tokenCalls(), 1)
        XCTAssertEqual(appRequests().filter { $0.auth == "Bearer \(revoked ?? "")" }.count, 1,
                       "only the one request the server answered with 401")
    }

    /// Regression (#298 review, finding 7): account deletion refreshes first, without checking
    /// the result. After `already_used` it went ahead on the revoked session (its access token
    /// can have most of an hour left). Now nothing is deleted.
    func testAccountDeletionStopsWhenItsRefreshIsToldAlreadyUsed() async {
        storeAccess(expiresIn: 3500)
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (200, "[]")
        }
        let heard = rejection(expected: true)

        do {
            try await SupabaseAPI.shared.deleteAccount()
            XCTFail("should not delete")
        } catch {
            XCTAssertEqual(error as? DeleteAccountError, .sessionExpired)
        }

        XCTAssertEqual(appRequests().map(\.path), ["/auth/v1/token"], "nothing but the refresh went out")
        assertSessionOffThePhone()
        await fulfillment(of: [heard], timeout: 2)
    }

    /// The same path with a refresh that works still deletes, with the new session.
    func testAccountDeletionGoesAheadAfterARenewedSession() async throws {
        storeAccess(expiresIn: 3500)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (200, renewed) : (200, "[]")
        }

        try await SupabaseAPI.shared.deleteAccount()

        let calls = appRequests().filter { !$0.path.hasPrefix("/auth/v1/token") }
        XCTAssertEqual(calls.map(\.path), ["/rest/v1/rpc/delete_my_account", "/rest/v1/rpc/list_my_account_files",
                                           "/rest/v1/rpc/delete_my_account"])
        XCTAssertTrue(calls.allSatisfy { $0.auth == "Bearer \(fresh)" })
    }

    /// After a refusal, the sign-out still deletes this phone's push token (BB-38), with the
    /// refused session's access token, once, and without spending its dead refresh token again.
    func testSignOutAfterARefusalDeletesThePushTokenWithoutAnotherRefresh() async {
        storeAccess(expiresIn: 120)
        let revoked = SupabaseAPI.shared.accessToken
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.deleteTimeout = 3
        let alreadyUsed = Self.alreadyUsed, expired = Self.expired
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") { return (400, alreadyUsed) }
            return path == "/rest/v1/device_tokens" ? (401, expired) : (200, "[]")
        }
        let auth = AuthModel()

        await SupabaseAPI.shared.refreshSessionIfExpiring()
        // Signed out on screen comes first now (finding 9); the delete follows.
        await waitUntil { !auth.isLoggedIn
            && StubNetwork.requests.contains { $0.path == "/rest/v1/device_tokens" } }
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/device_tokens" }.map(\.auth),
                       ["Bearer \(revoked ?? "")"])
        XCTAssertEqual(tokenCalls(), 1, "a 401 on the delete doesn't try the dead refresh token")
        XCTAssertNil(UserDefaults.standard.string(forKey: "push.deviceToken"))
        XCTAssertNil(SupabaseAPI.shared.takeRefusedSession(), "handed over once")
    }

    /// Regression (#298 re-review, N1): the refresh let its background hold go before the sign-out
    /// that follows a refusal had run, so iOS could suspend the app with the session already off
    /// the phone but this account's data and push token still on it. The hold now lasts until the
    /// sign-out is done.
    func testTheBackgroundHoldLastsUntilTheSignOutAfterARefusalIsDone() async {
        storeAccess(expiresIn: 120)
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.deleteTimeout = 3
        AuthModel.serverLogOutTimeout = 0.5
        SupabaseAPI.refusalHoldLimit = 60   // so only the sign-out can let it go here
        RankedCopies.record(source: "source-1", copy: "copy-1")
        let events = Events()
        SupabaseAPI.holdAppAwake = { _ in
            events.add("hold")
            return { events.add("release") }
        }
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") { return (400, alreadyUsed) }
            if path == "/rest/v1/device_tokens" {
                events.add(RankedCopies.all.isEmpty ? "delete, data cleared" : "delete, data still here")
                Thread.sleep(forTimeInterval: 0.3)
                return (204, "")
            }
            return (200, "[]")
        }
        let auth = AuthModel()

        await SupabaseAPI.shared.refreshSessionIfExpiring()
        XCTAssertFalse(events.all.contains("release"), "still held once the refresh has returned")
        await waitUntil { events.all.contains("release") }

        XCTAssertEqual(events.all, ["hold", "delete, data cleared", "release"])
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey),
                       "the sign-out finished")
    }

    /// Regression (#298 re-review, N1): if the app was killed after a refusal took the session off
    /// the phone but before log out cleared this account's data, nothing cleaned it up: the next
    /// launch opened signed out and the next person inherited it. The next launch now finishes it,
    /// and the push-token row is noted for that account's next sign-in.
    func testASignOutCutShortByAKillIsFinishedAtTheNextLaunch() async {
        storeAccess(expiresIn: 120)
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        RankedCopies.record(source: "source-1", copy: "copy-1")
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (200, "[]")
        }

        // No signed-in AuthModel hears the refusal: as if the app were killed right after it.
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey))
        XCTAssertFalse(RankedCopies.all.isEmpty, "the data the kill left behind")
        XCTAssertEqual(PendingPushTokenDelete.load(), PendingPushTokenDelete(token: "device-token", userId: uid))

        let relaunch = AuthModel()
        await waitUntil { RankedCopies.all.isEmpty }

        XCTAssertFalse(relaunch.isLoggedIn)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey))
    }

    /// Regression (#298 re-review, N4): when no signed-in AuthModel took the refused session (the
    /// screen already showed signed out), its access token stayed in memory until the next
    /// sign-in. It is now dropped after `refusalHoldLimit`.
    func testARefusedSessionNobodyTakesIsDroppedAfterTheLimit() async {
        storeAccess(expiresIn: 120)
        SupabaseAPI.refusalHoldLimit = 0.2
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (200, "[]")
        }

        await SupabaseAPI.shared.refreshSessionIfExpiring()
        XCTAssertTrue(SupabaseAPI.shared.holdsRefusedSession, "held for a sign-out for a moment")
        await waitUntil { !SupabaseAPI.shared.holdsRefusedSession }
    }

    /// Regression (#298 re-review, N3): the first refresh try kept URLSession's 60 s timeout,
    /// longer than the ~30 s background hold around it.
    func testTheFirstRefreshTryTimesOutInsideTheBackgroundHold() async {
        storeAccess(expiresIn: -60)
        let timeouts = Events()
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        StubNetwork.start { rq in
            guard (rq.url?.path ?? "").hasPrefix("/auth/v1/token") else { return (200, "[]") }
            timeouts.add("\(Int(rq.timeoutInterval))")
            return (200, renewed)
        }

        await SupabaseAPI.shared.refreshSessionIfExpiring()

        XCTAssertEqual(timeouts.all, ["\(Int(SessionRefreshRecovery.firstTryTimeout))"])
    }

    /// The held refused session is only for the sign-out its refusal causes: a later, ordinary
    /// log out with nobody signed in sends nothing.
    func testARefusedSessionIsNotUsedByALaterLogOut() async {
        storeAccess(expiresIn: 120)
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (204, "")
        }
        await SupabaseAPI.shared.refreshSessionIfExpiring()   // no AuthModel signed in to hear it
        StubNetwork.stop()
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        SlowStubNetwork.start { _ in .init(status: 204) }

        let cleared = await AuthModel().logOut()

        XCTAssertNil(cleared)
        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
    }

    /// Regression: a newer session stored while the refresh was out (its token refused because
    /// it had already been swapped) was dropped, and the request went out with the expired token.
    /// It is still used, not signed out.
    func testNewerStoredSessionIsUsedAfterARefusedRefresh() async throws {
        storeAccess(expiresIn: -60)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let alreadyUsed = Self.alreadyUsed, expired = Self.expired
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                UserDefaults.standard.set(fresh, forKey: "sb.access")
                UserDefaults.standard.set("refresh-2", forKey: "sb.refresh")
                return (400, alreadyUsed)
            }
            return rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(fresh)"
                ? (200, "[]") : (401, expired)
        }
        let quiet = rejection(expected: false)

        _ = try await SupabaseAPI.shared.fetchMyNights()

        await fulfillment(of: [quiet], timeout: 0.3)
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.map(\.auth), ["Bearer \(fresh)"])
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-2")
    }

    func testRefreshFailuresAreReadForRecovery() {
        func http(_ status: Int, _ code: String?, _ message: String = "x") -> Error {
            SupabaseAPI.Err.http(status: status, code: code, message: message)
        }
        XCTAssertEqual(SupabaseAPI.refreshFailure(URLError(.networkConnectionLost)), .replyLost)
        XCTAssertEqual(SupabaseAPI.refreshFailure(URLError(.timedOut)), .replyLost)
        XCTAssertEqual(SupabaseAPI.refreshFailure(URLError(.notConnectedToInternet)), .temporary)
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "refresh_token_already_used")), .alreadyUsed)
        // Finding 18: the code decides, never the sentence the app would show. Older Auth's raw
        // reply gets the already-used code from its body (`errorCode`).
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "invalid_grant", "Invalid Refresh Token: Already Used")),
                       .refused, "the display text is not read; a refusal signs out the same way")
        XCTAssertEqual(SupabaseAPI.errorCode(path: "/auth/v1/token", body: Data(Self.alreadyUsedOAuth.utf8)),
                       "refresh_token_already_used")
        XCTAssertEqual(SupabaseAPI.errorCode(path: "/auth/v1/token",
                                             body: Data(#"{"error":"invalid_grant","error_description":"Invalid Refresh Token: Refresh Token Not Found"}"#.utf8)),
                       "invalid_grant")
        XCTAssertEqual(SupabaseAPI.errorCode(path: "/auth/v1/token",
                                             body: Data(#"{"error":"invalid_grant","error_description":{"x":1}}"#.utf8)),
                       "invalid_grant", "a description that isn't text doesn't hide the error")
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "invalid_grant", "Invalid Refresh Token: Refresh Token Not Found")),
                       .refused)
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "invalid_grant", "some new wording")), .refused,
                       "if Auth's text changes, it is still a refusal, which signs out the same way")
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "refresh_token_not_found")), .refused)
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(409, "refresh_token_already_used")), .temporary,
                       "a 409 is a concurrent refresh, not a refusal")
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(503, nil)), .temporary)
    }

    // MARK: 3. Early renewal honours cancellation and sign-out

    /// Regression: a sign-out while the request waited for its early renewal still sent it, with
    /// the signed-out account's token.
    func testSignOutDuringAnEarlyRenewalStopsTheRequest() async {
        storeAccess(expiresIn: 120)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.4)
                return (200, renewed)
            }
            return (200, "[]")
        }
        let request = Task { try await SupabaseAPI.shared.fetchMyNights() }
        await waitUntil { StubNetwork.requests.contains { $0.path.hasPrefix("/auth/v1/token") } }
        SupabaseAPI.shared.clearSession()   // signed out while the request waits

        do {
            _ = try await request.value
            XCTFail("should not be sent")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.isEmpty)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "the late renewal stored nothing")
    }

    /// Regression: a request cancelled while it waited for its early renewal (log out gave up on
    /// it) went on to URLSession instead of stopping at the cancellation check.
    func testCancelledDuringAnEarlyRenewalIsNotSent() async {
        storeAccess(expiresIn: 120)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.4)
                return (200, renewed)
            }
            return (200, "[]")
        }
        let request = Task { try await SupabaseAPI.shared.fetchMyNights() }
        await waitUntil { StubNetwork.requests.contains { $0.path.hasPrefix("/auth/v1/token") } }
        request.cancel()

        do {
            _ = try await request.value
            XCTFail("should not be sent")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.isEmpty)
        // The renewal itself isn't wasted: the next request uses it.
        XCTAssertEqual(SupabaseAPI.shared.accessToken, fresh)
    }

    // MARK: #298 review, Noah's side (findings 8-15)

    /// Findings 8 and 14: log out ends the session on the server too, with its newest access
    /// token. The push delete refreshed it, so the unfinished sign-up's revoke used to go out with
    /// the refused, pre-refresh token.
    func testUnfinishedSignUpEndsTheSessionWithTheRefreshedToken() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        let renewed = session(access: "new-access")
        let expired = Self.expired
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/rest/v1/users": return .init(status: 200, body: "[]")   // no profile row
            case "/auth/v1/token": return .init(status: 200, body: renewed)
            case "/rest/v1/device_tokens":
                return rq.value(forHTTPHeaderField: "Authorization") == "Bearer new-access"
                    ? .init(status: 204) : .init(status: 401, body: expired)
            case "/auth/v1/logout": return .init(status: 204)
            default: return .init(status: 500)
            }
        }
        let auth = AuthModel()

        await auth.signOutIfSignUpUnfinished()

        XCTAssertFalse(auth.isLoggedIn)
        let logouts = SlowStubNetwork.requests.filter { $0.path == "/auth/v1/logout" }
        XCTAssertEqual(logouts.map(\.auth), ["Bearer new-access"], "once, with the newest token")
        XCTAssertEqual(logouts.first?.query, "scope=local")
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.access"), "nothing refreshed was stored")
    }

    /// Finding 14: an ordinary log out ends the server session, and never waits long for it.
    func testLogOutEndsTheServerSessionWithoutWaitingLong() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        AuthModel.serverLogOutTimeout = 0.3
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/auth/v1/logout" ? .init(status: 204, delay: 10) : .init(status: 500)
        }
        let auth = AuthModel()
        let started = Date()

        await auth.logOut()

        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/auth/v1/logout" }.map(\.auth),
                       ["Bearer old-access"])
        XCTAssertFalse(auth.isLoggedIn)
    }

    /// Finding 14: an access token that has run out is renewed (in memory) first, or the server
    /// would refuse the log out.
    func testLogOutRenewsAnExpiredTokenToEndTheServerSession() async {
        storeAccess(expiresIn: -60)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/auth/v1/token": return .init(status: 200, body: renewed)
            case "/auth/v1/logout": return .init(status: 204)
            default: return .init(status: 500)
            }
        }
        let cleared = await AuthModel().logOut()

        XCTAssertEqual(cleared, fresh)
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/auth/v1/logout" }.map(\.auth),
                       ["Bearer \(fresh)"])
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "the renewed session was not stored")
    }

    /// Finding 10: a log out cut short before its push-token delete landed leaves a record (no
    /// credential in it) for the next sign-in.
    func testPushDeleteCutShortIsRecordedWithoutACredential() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        PushManager.deleteTimeout = 0.2
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204, delay: 5) : .init(status: 500)
        }
        await AuthModel().logOut()

        XCTAssertEqual(PendingPushTokenDelete.load(), PendingPushTokenDelete(token: "device-token", userId: uid))
        let stored = UserDefaults.standard.dictionary(forKey: PendingPushTokenDelete.key) ?? [:]
        XCTAssertEqual(Set(stored.keys), ["token", "user"], "no access or refresh token in it")
    }

    func testPushDeleteThatLandsLeavesNoRecord() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204) : .init(status: 500)
        }
        await AuthModel().logOut()
        XCTAssertNil(PendingPushTokenDelete.load())
    }

    /// Finding 10: the same account signing in again deletes the row the cut-short log out left.
    func testSameAccountSigningInFinishesThePendingDelete() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        PendingPushTokenDelete(token: "device-token", userId: uid.uppercased()).save()
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204) : .init(status: 500)
        }
        await PushManager.shared.finishPendingTokenDelete()

        let deletes = SlowStubNetwork.requests.filter { $0.path == "/rest/v1/device_tokens" }
        XCTAssertEqual(deletes.map(\.query), ["token=eq.device-token"])
        XCTAssertEqual(deletes.map(\.auth), ["Bearer old-access"])
        XCTAssertNil(PendingPushTokenDelete.load())
    }

    func testPendingDeleteIsKeptWhenTheServerCantBeReached() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        PendingPushTokenDelete(token: "device-token", userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 503) }
        await PushManager.shared.finishPendingTokenDelete()
        XCTAssertNotNil(PendingPushTokenDelete.load(), "tried again at the next sign-in")
    }

    /// Regression (noah-mac run on 541c4a5): sign-in's pending-delete check ran after a log out
    /// that followed at once, found nobody signed in, took that for "another account" and dropped
    /// the record log out had just written. Signed out, it leaves the record for the next sign-in.
    func testPendingDeleteWaitsWhileSignedOut() async {
        UserDefaults.standard.removeObject(forKey: "sb.access")
        UserDefaults.standard.removeObject(forKey: "sb.uid")
        PendingPushTokenDelete(token: "device-token", userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 204) }
        await PushManager.shared.finishPendingTokenDelete()
        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
        XCTAssertEqual(PendingPushTokenDelete.load(), PendingPushTokenDelete(token: "device-token", userId: uid))
    }

    /// Another account can't delete the old row (RLS): nothing is sent, and the record is dropped.
    func testAnotherAccountSigningInDropsThePendingDelete() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        PendingPushTokenDelete(token: "device-token", userId: otherUid).save()
        SlowStubNetwork.start { _ in .init(status: 204) }
        await PushManager.shared.finishPendingTokenDelete()
        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
        XCTAssertNil(PendingPushTokenDelete.load())
    }

    /// Finding 13: log out's refresh waits for the app's refresh already in flight with the same
    /// token and uses its reply, instead of spending the single-use token a second time.
    func testLogOutUsesTheInFlightRefreshInsteadOfSpendingTheTokenTwice() async {
        storeAccess(expiresIn: -60)
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        PushManager.deleteTimeout = 3
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        let expired = Self.expired
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/auth/v1/token": return .init(status: 200, body: renewed, delay: 0.5)
            case "/rest/v1/device_tokens":
                return rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(fresh)"
                    ? .init(status: 204) : .init(status: 401, body: expired)
            default: return .init(status: 204)
            }
        }
        let appRefresh = Task { await SupabaseAPI.shared.refreshSessionIfExpiring() }
        await waitUntil { SlowStubNetwork.events.contains("start POST /auth/v1/token") }

        await AuthModel().logOut()
        await appRefresh.value

        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/auth/v1/token" }.count, 1)
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/rest/v1/device_tokens" }.last?.auth,
                       "Bearer \(fresh)")
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "the in-flight reply was not stored")
    }

    /// Finding 14: the sign-out after a refusal doesn't send the refused session to the server
    /// log out (Auth already ended it; its access token goes out once, for the push delete only).
    func testSignOutAfterARefusalDoesNotCallTheServerLogOut() async {
        storeAccess(expiresIn: 120)
        let alreadyUsed = Self.alreadyUsed
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (200, "[]")
        }
        let auth = AuthModel()
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        await waitUntil { !auth.isLoggedIn }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/auth/v1/logout" }.isEmpty)
    }

    // MARK: #298-23 coverage

    /// Finding 9, end to end: a write made while log out waits for the push delete went out with
    /// the old account's session. Now the session is already gone: nothing carries its token but
    /// log out's own delete, and the screen already shows signed out.
    func testAWriteDuringTheLogOutWindowDoesNotUseTheOldSession() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        PushManager.deleteTimeout = 3
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204, delay: 0.8) : .init(status: 401)
        }
        let auth = AuthModel()
        let logOut = Task { await auth.logOut() }
        await waitUntil { SlowStubNetwork.events.contains("start DELETE /rest/v1/device_tokens") }

        XCTAssertFalse(auth.isLoggedIn, "signed-in screens are gone already")
        try? await SupabaseAPI.shared.leaveNight(id: "55555555-5555-4555-8555-555555555555")
        _ = await logOut.value

        let writes = SlowStubNetwork.requests.filter { $0.path == "/rest/v1/rpc/leave_night" }
        XCTAssertEqual(writes.count, 1)
        XCTAssertNotEqual(writes.first?.auth, "Bearer old-access", "not as the account that logged out")
    }

    /// Finding 10, end to end: the app is killed while log out's push delete is out (here, log out
    /// gives up on it). The same account's next sign-in deletes the row with its new session.
    func testAPushDeleteCutShortIsFinishedAtTheNextSignIn() async {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        PushManager.shared.sessionDidStart()
        PushManager.deleteTimeout = 0.2
        SlowStubNetwork.start { rq in
            guard (rq.url?.path ?? "") == "/rest/v1/device_tokens" else { return .init(status: 500) }
            // The first delete never lands; the next sign-in's does.
            return rq.value(forHTTPHeaderField: "Authorization") == "Bearer old-access"
                ? .init(status: 204, delay: 30) : .init(status: 204)
        }
        await AuthModel().logOut()
        XCTAssertNotNil(PendingPushTokenDelete.load())

        // Next launch, the same account signs in again.
        UserDefaults.standard.set("new-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-2", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        XCTAssertTrue(AuthModel().isLoggedIn)
        PushManager.shared.sessionDidStart()
        await waitUntil { PendingPushTokenDelete.load() == nil }

        let finished = SlowStubNetwork.requests.filter {
            $0.path == "/rest/v1/device_tokens" && $0.auth == "Bearer new-access"
        }
        XCTAssertEqual(finished.map(\.query), ["token=eq.device-token"])
    }

    /// `replyLost` through a timeout, end to end (the other tests drop the connection): the
    /// refresh is tried again, and the session renewed.
    func testATimedOutRefreshIsRetriedAndTheSessionKept() async {
        storeAccess(expiresIn: -60)
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let renewed = session(access: fresh)
        let tries = Counter()
        StubNetwork.start { rq in
            guard (rq.url?.path ?? "").hasPrefix("/auth/v1/token") else { return (200, "[]") }
            return tries.next() == 1 ? (-2, "") : (200, renewed)   // -2: timed out, no reply
        }
        let quiet = rejection(expected: false)

        await SupabaseAPI.shared.refreshSessionIfExpiring()

        await fulfillment(of: [quiet], timeout: 0.3)
        XCTAssertEqual(tokenCalls(), 2)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-2")
        XCTAssertEqual(SupabaseAPI.shared.accessToken, fresh)
    }
}

/// Counts calls from the stub's thread.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
}

/// Keeps events in order from any thread.
private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ event: String) { lock.withLock { list.append(event) } }
    var all: [String] { lock.withLock { list } }
}
