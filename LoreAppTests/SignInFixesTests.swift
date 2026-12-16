import XCTest
@testable import LoreApp
import LoreCore

/// Sign-in fixes from Ben's review of #278:
/// 1. A force-quit while log out waited for the push-token delete left the session stored, so the
///    next launch opened signed in.
/// 2. A refresh whose reply was lost (`refresh_token_already_used` on the next try) signed the
///    person out.
/// 3. The early renewal in `send` skipped the cancellation (and signed-out) check the 401 retry
///    path makes.
@MainActor
final class SignInFixesTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"]
    private var saved: [String: Any] = [:]
    private var savedGrace: TimeInterval = 0
    private var savedDeleteTimeout: TimeInterval = 0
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
        savedGrace = PushManager.uploadGrace
        savedDeleteTimeout = PushManager.deleteTimeout
    }

    override func tearDown() async throws {
        SlowStubNetwork.stop()
        StubNetwork.stop()
        SignUpStub.stop()
        PushManager.uploadGrace = savedGrace
        PushManager.deleteTimeout = savedDeleteTimeout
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
    /// Auth's reuse window and was refused. Retried within it, the same token gets the session.
    func testLostRefreshReplyIsRetriedAtOnceAndTheSessionKept() async throws {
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
    /// next request to try again.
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

    /// Regression: `refresh_token_already_used` signed out at once, though the access token still
    /// worked. It now keeps the session while the access token works.
    func testAlreadyUsedKeepsTheSessionWhileTheAccessTokenWorks() async throws {
        for body in [Self.alreadyUsed, Self.alreadyUsedOAuth] {
            storeAccess(expiresIn: 120)   // inside the early-renewal window, not expired
            UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
            let access = SupabaseAPI.shared.accessToken
            StubNetwork.start { rq in
                (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, body) : (200, "[]")
            }
            let auth = AuthModel()
            let quiet = rejection(expected: false)

            _ = try await SupabaseAPI.shared.fetchMyNights()

            await fulfillment(of: [quiet], timeout: 0.3)
            XCTAssertTrue(auth.isLoggedIn, body)
            XCTAssertTrue(SupabaseAPI.shared.isLoggedIn, body)
            XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-1", body)
            XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.map(\.auth),
                           ["Bearer \(access ?? "")"], body)
            StubNetwork.stop()
        }
    }

    /// Nothing to recover: the access token has expired too. Signing in again is the only way.
    func testAlreadyUsedWithAnExpiredAccessTokenStillSignsOut() async {
        storeAccess(expiresIn: -60)
        let alreadyUsed = Self.alreadyUsed, expired = Self.expired
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (400, alreadyUsed) : (401, expired)
        }
        let heard = rejection(expected: true)
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        await fulfillment(of: [heard], timeout: 2)
    }

    /// Regression: a newer session stored while the refresh was out (its token refused because
    /// it had already been swapped) was dropped, and the request went out with the expired token.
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
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "invalid_grant", "Invalid Refresh Token: Already Used")),
                       .alreadyUsed)
        XCTAssertEqual(SupabaseAPI.refreshFailure(http(400, "invalid_grant", "Invalid Refresh Token: Refresh Token Not Found")),
                       .refused)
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
}

/// Counts calls from the stub's thread.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
}
