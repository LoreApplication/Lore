import XCTest
@testable import LoreApp

/// #220 review fixes: one refresh for many requests, a late refresh reply never revives a logged-out
/// or switched session, and only a refused refresh token (not being offline) signs anyone out.
@MainActor
final class SessionRefreshHardeningTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "push.pendingDelete", SupabaseAPI.signOutUnfinishedKey]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let otherUid = "99999999-9999-4999-8999-999999999999"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set(SessionRenewalTests.jwt(exp: Date().addingTimeInterval(-60)), forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "push.deviceToken")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func sessionJSON(access: String, refresh: String = "refresh-2") -> String {
        #"{"access_token":"\#(access)","refresh_token":"\#(refresh)","user":{"id":"\#(uid)"}}"#
    }

    private func refreshCalls() -> Int {
        StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.count
    }

    /// Waits until the stub has seen the refresh request, so the test can act while it is in flight.
    private func waitForRefreshToStart() async {
        for _ in 0..<200 where refreshCalls() == 0 { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    // MARK: Single flight

    func testSeveralRequestsWithAnExpiringTokenMakeExactlyOneRefresh() async throws {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = sessionJSON(access: fresh)
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.3)   // slow enough that every request piles on
                return (200, session)
            }
            return rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(fresh)"
                ? (200, "[]") : (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { _ = try await SupabaseAPI.shared.fetchMyNights() } }
            try await group.waitForAll()
        }
        XCTAssertEqual(refreshCalls(), 1, "one refresh, however many requests waited for it")
        let nights = StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }
        XCTAssertEqual(nights.count, 5)
        XCTAssertTrue(nights.allSatisfy { $0.auth == "Bearer \(fresh)" }, "every request used the new token")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-2")
    }

    // MARK: A late reply must not bring a session back

    func testRefreshFinishingAfterLogoutDoesNotSaveTheSession() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = sessionJSON(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.4)
                return (200, session)
            }
            return (200, "[]")
        }
        let refresh = Task { await SupabaseAPI.shared.refreshSessionIfExpiring() }
        await waitForRefreshToStart()
        SupabaseAPI.shared.clearSession()          // the person logs out while it is in flight
        await refresh.value
        XCTAssertNil(SupabaseAPI.shared.accessToken)
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "the next launch must not open signed in")
    }

    func testRefreshFinishingAfterAnAccountSwitchKeepsTheNewAccount() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = sessionJSON(access: fresh)
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.4)
                return (200, session)
            }
            return (200, "[]")
        }
        let refresh = Task { await SupabaseAPI.shared.refreshSessionIfExpiring() }
        await waitForRefreshToStart()
        // Another account signs in on this phone while the first one's refresh is in flight.
        UserDefaults.standard.set("other-access", forKey: "sb.access")
        UserDefaults.standard.set("other-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(otherUid, forKey: "sb.uid")
        UserDefaults.standard.set("other", forKey: "sb.username")
        await refresh.value
        XCTAssertEqual(SupabaseAPI.shared.accessToken, "other-access")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "other-refresh")
        XCTAssertEqual(SupabaseAPI.shared.userId, otherUid)
    }

    func testSameSessionCheck() {
        XCTAssertTrue(SupabaseAPI.isSameSession(startedRefresh: "r", startedUser: "ABC",
                                                currentRefresh: "r", currentUser: "abc"))
        XCTAssertFalse(SupabaseAPI.isSameSession(startedRefresh: "r", startedUser: "abc",
                                                 currentRefresh: nil, currentUser: nil), "logged out")
        XCTAssertFalse(SupabaseAPI.isSameSession(startedRefresh: "r", startedUser: "abc",
                                                 currentRefresh: "r2", currentUser: "abc"), "token changed")
        XCTAssertFalse(SupabaseAPI.isSameSession(startedRefresh: "r", startedUser: "abc",
                                                 currentRefresh: "r", currentUser: "xyz"), "other account")
    }

    // MARK: Rejected versus offline

    func testOnlyARefusedRefreshTokenCountsAsRejected() {
        func http(_ status: Int, _ code: String? = nil) -> Error {
            SupabaseAPI.Err.http(status: status, code: code, message: "x")
        }
        // Listed literally, so dropping a code from the production set fails this test.
        let refused = ["refresh_token_not_found", "refresh_token_already_used", "session_not_found",
                       "session_expired", "user_banned", "invalid_grant"]
        XCTAssertEqual(SupabaseAPI.refusedRefreshCodes, Set(refused))
        for code in refused {
            for status in [400, 401, 403] {
                XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(status, code)), .rejected, "\(status) \(code)")
            }
        }
        // A 4xx without a refusal reason is temporary: gateways, wrong keys, quota, conflicts.
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(400)), .unavailable, "no reason")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(401)), .unavailable, "gateway 401")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(403)), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(404)), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(402)), .unavailable, "over quota")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(409, "refresh_token_already_used")),
                       .unavailable, "concurrent refresh is retried, not a refusal")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(401, "PGRST301")), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(429)), .unavailable, "rate limited")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(408)), .unavailable, "timeout")
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(500)), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: http(503)), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: URLError(.notConnectedToInternet)), .unavailable)
        XCTAssertEqual(SupabaseAPI.refreshOutcome(forFailure: URLError(.timedOut)), .unavailable)
    }

    private func expectRejectionNotification(inverted: Bool) -> XCTestExpectation {
        let e = expectation(forNotification: .loreSessionRejected, object: nil)
        e.isInverted = inverted
        return e
    }

    func testRefusedRefreshTokenAnnouncesTheRejectionOnce() async {
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token")
                ? (400, #"{"error":"invalid_grant","error_description":"Invalid Refresh Token: Refresh Token Not Found"}"#)
                : (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
        }
        let heard = expectRejectionNotification(inverted: false)
        heard.expectedFulfillmentCount = 1
        heard.assertForOverFulfill = true
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        await fulfillment(of: [heard], timeout: 2)
        // Changed in #298 (Ben's decision): this used to assert the API left the session stored for
        // AuthModel to clear, which let requests go out with a refused (revoked) session until
        // AuthModel got to it. The API now takes it off the phone before it announces the refusal.
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"), "taken off the phone at once")
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
    }

    func testServerTroubleOrRateLimitNeverSignsAnyoneOut() async {
        let replies: [(Int, String)] = [
            (429, ""), (500, ""), (503, ""),
            // A 400/401/403 that doesn't name a refusal: a gateway's HTML page, no code at all, or a
            // code that isn't about the refresh token.
            (400, "<html><body>Bad Request</body></html>"),
            (401, "<html><body>Unauthorized</body></html>"),
            (403, "<html><body>Forbidden</body></html>"),
            (400, #"{"code":400,"msg":"Bad request"}"#),
            (401, #"{"message":"Invalid API key"}"#),
            (403, #"{"code":403,"error_code":"some_new_reason","msg":"Forbidden"}"#),
            (400, #"{"error":"unsupported_grant_type"}"#),
        ]
        for (status, body) in replies {
            StubNetwork.start { rq in
                (rq.url?.path ?? "").hasPrefix("/auth/v1/token") ? (status, body) : (200, "[]")
            }
            let quiet = expectRejectionNotification(inverted: true)
            await SupabaseAPI.shared.refreshSessionIfExpiring()
            await fulfillment(of: [quiet], timeout: 0.3)
            XCTAssertTrue(SupabaseAPI.shared.isLoggedIn, "\(status) \(body)")
            XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-1", "\(status) \(body)")
            StubNetwork.stop()
        }
    }

    /// Supabase Auth's current reply for a dead refresh token (numeric `code`, named `error_code`).
    func testAuthModelSignsOutOnTheCurrentAuthRefusalBody() async {
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token")
                ? (400, #"{"code":400,"error_code":"refresh_token_not_found","msg":"Invalid Refresh Token: Refresh Token Not Found"}"#)
                : (200, "[]")
        }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        for _ in 0..<100 where auth.isLoggedIn { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(auth.isLoggedIn, "sign-in is shown")
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
    }

    // MARK: Reading the error code

    func testErrorCodeReadsEachShape() {
        func code(_ path: String, _ body: String) -> String? {
            SupabaseAPI.errorCode(path: path, body: Data(body.utf8))
        }
        XCTAssertEqual(code("/rest/v1/nights", #"{"code":"PGRST301","message":"JWT expired"}"#), "PGRST301")
        XCTAssertEqual(code("/auth/v1/token", #"{"code":400,"error_code":"refresh_token_not_found","msg":"x"}"#),
                       "refresh_token_not_found")
        XCTAssertEqual(code("/auth/v1/token", #"{"error":"invalid_grant"}"#), "invalid_grant")
        XCTAssertEqual(code("/auth/v1/token", #"{"error_code":"session_expired","error":"invalid_grant"}"#),
                       "session_expired", "error_code wins over error")
        XCTAssertEqual(code("/auth/v1/token", #"{"error_code":"session_expired","error":{"detail":1}}"#),
                       "session_expired", "a non-string error doesn't hide error_code")
        XCTAssertNil(code("/auth/v1/token", "<html>Bad Gateway</html>"))
    }

    /// Regression: the OAuth `error` fallback gave a gateway's `{"error":"..."}` a code on database
    /// calls, so account deletion took a 502 for a rolled-back transaction.
    func testGatewayErrorOnADatabaseCallHasNoCode() async {
        XCTAssertNil(SupabaseAPI.errorCode(path: "/rest/v1/rpc/delete_my_account",
                                           body: Data(#"{"error":"Bad Gateway"}"#.utf8)))
        UserDefaults.standard.set(SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600)), forKey: "sb.access")
        StubNetwork.start { _ in (502, #"{"error":"Bad Gateway"}"#) }
        do {
            _ = try await SupabaseAPI.shared.fetchMyNights()
            XCTFail("should throw")
        } catch let SupabaseAPI.Err.http(status, code, _) {
            XCTAssertEqual(status, 502)
            XCTAssertNil(code, "a gateway reply is not a database error")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testRejectionForALoggedOutSessionIsNotAnnounced() async {
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                Thread.sleep(forTimeInterval: 0.3)
                return (400, #"{"error":"invalid_grant"}"#)
            }
            return (200, "[]")
        }
        let quiet = expectRejectionNotification(inverted: true)
        let refresh = Task { await SupabaseAPI.shared.refreshSessionIfExpiring() }
        await waitForRefreshToStart()
        SupabaseAPI.shared.clearSession()
        await refresh.value
        await fulfillment(of: [quiet], timeout: 0.3)
    }

    func testAuthModelSignsOutWhenTheRefreshTokenIsRefused() async {
        StubNetwork.start { _ in (400, #"{"error":"invalid_grant"}"#) }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        for _ in 0..<100 where auth.isLoggedIn { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(auth.isLoggedIn, "sign-in is shown")
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
    }

    func testAuthModelStaysSignedInWhenOffline() async {
        StubNetwork.start { _ in (503, "") }
        let auth = AuthModel()
        await SupabaseAPI.shared.refreshSessionIfExpiring()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
    }
}
