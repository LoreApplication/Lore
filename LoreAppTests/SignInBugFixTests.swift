import XCTest
@testable import LoreApp

/// #278 review, bugs 1 to 3: a log out cut short by a force-quit finishes at the next launch, a
/// refresh whose reply was lost is tried again instead of costing the session, and an early
/// renewal does not send a request that was cancelled while it waited.
@MainActor
final class SignInBugFixTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "sb.logoutPending"]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.removeObject(forKey: "sb.logoutPending")
        UserDefaults.standard.set(SessionRenewalTests.jwt(exp: Date().addingTimeInterval(-60)), forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func sessionJSON(access: String) -> String {
        #"{"access_token":"\#(access)","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
    }

    // MARK: Bug 1: force-quit during log out

    func testLogOutCutShortByAForceQuitFinishesAtTheNextLaunch() {
        SupabaseAPI.shared.markLogoutPending()          // log out started, then the app was killed
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn, "the session is still stored until launch")
        XCTAssertTrue(SupabaseAPI.shared.finishInterruptedLogout())
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
        XCTAssertFalse(SupabaseAPI.shared.isLogoutPending, "finished once, not again")
        XCTAssertFalse(AuthModel().isLoggedIn, "a new AuthModel (the next launch) opens signed out")
    }

    func testNormalLaunchKeepsTheSession() {
        XCTAssertFalse(SupabaseAPI.shared.finishInterruptedLogout())
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
    }

    func testClearingTheSessionClearsThePendingFlag() {
        SupabaseAPI.shared.markLogoutPending()
        SupabaseAPI.shared.clearSession()
        XCTAssertFalse(SupabaseAPI.shared.isLogoutPending, "a later sign-in must not be logged out at launch")
    }

    func testLogOutMarksItselfPendingBeforeWaitingAndLeavesNothingBehind() async {
        StubNetwork.start { _ in (200, "[]") }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)
        await auth.logOut()
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLogoutPending)
    }

    // MARK: Bug 2: a lost refresh reply

    func testOnlyAnUnansweredRefreshIsTriedAgain() {
        XCTAssertTrue(SupabaseAPI.mayHaveLostRefreshReply(URLError(.networkConnectionLost)))
        XCTAssertTrue(SupabaseAPI.mayHaveLostRefreshReply(URLError(.timedOut)))
        XCTAssertFalse(SupabaseAPI.mayHaveLostRefreshReply(URLError(.notConnectedToInternet)), "never sent")
        XCTAssertFalse(SupabaseAPI.mayHaveLostRefreshReply(
            SupabaseAPI.Err.http(status: 400, code: "refresh_token_already_used", message: "x")))
    }

    func testRetryHelperStopsAfterTheLimitAndSkipsOtherErrors() async {
        var calls = 0
        do {
            _ = try await SupabaseAPI.retryingLostReply(retries: 2, pause: 0) { () async throws -> Int in
                calls += 1
                throw URLError(.networkConnectionLost)
            }
            XCTFail("should have thrown")
        } catch {}
        XCTAssertEqual(calls, 3, "first try plus two retries")
        calls = 0
        do {
            _ = try await SupabaseAPI.retryingLostReply(retries: 2, pause: 0) { () async throws -> Int in
                calls += 1
                throw URLError(.notConnectedToInternet)
            }
            XCTFail("should have thrown")
        } catch {}
        XCTAssertEqual(calls, 1, "offline is not retried")
    }

    func testRefreshWhoseReplyWasLostIsRetriedAndKeepsTheSession() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = sessionJSON(access: fresh)
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
            var value: Int { lock.withLock { n } }
        }
        let attempts = Counter()
        StubNetwork.start { rq in
            guard (rq.url?.path ?? "").hasPrefix("/auth/v1/token") else { return (200, "[]") }
            return attempts.next() == 1 ? (-1, "") : (200, session)       // first reply lost, second arrives
        }
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        XCTAssertEqual(attempts.value, 2)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-2")
        XCTAssertEqual(SupabaseAPI.shared.accessToken, fresh)
    }

    // MARK: Bug 3: cancellation after early renewal

    func testRequestCancelledDuringEarlyRenewalIsNotSent() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = sessionJSON(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.4)
                return (200, session)
            }
            return (200, "[]")
        }
        let request = Task { try await SupabaseAPI.shared.fetchMyNights() }
        for _ in 0..<200 where StubNetwork.requests.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        request.cancel()                                  // log out gave up on it mid-renewal
        _ = try? await request.value
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.isEmpty,
                      "nothing goes out after the renewal for a cancelled request")
    }
}
