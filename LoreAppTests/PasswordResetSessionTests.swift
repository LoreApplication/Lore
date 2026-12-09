import XCTest
@testable import LoreApp

/// A password-reset link opened while signed in. Cancel, or a link that doesn't work, must
/// leave the person signed in exactly as before: never with `isLoggedIn` true and no stored
/// session, which is the state that used to put the sample feed in front of a real user.
@MainActor
final class PasswordResetSessionTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let resetUid = "44444444-4444-4444-8444-444444444444"
    private let link = URL(string: "lore://reset-password#access_token=recovery-access&expires_in=3600&refresh_token=recovery-refresh&type=recovery")!

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        SupabaseAPI.shared.discardPasswordRecovery()
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SupabaseAPI.shared.discardPasswordRecovery()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func assertOriginalSessionIntact(_ auth: AuthModel, file: StaticString = #filePath, line: UInt = #line) {
        let api = SupabaseAPI.shared
        XCTAssertEqual(api.accessToken, "old-access", file: file, line: line)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-1", file: file, line: line)
        XCTAssertEqual(api.userId, uid, file: file, line: line)
        XCTAssertEqual(api.storedUsername, "tester", file: file, line: line)
        XCTAssertTrue(api.isLoggedIn, file: file, line: line)
        XCTAssertTrue(auth.isLoggedIn, file: file, line: line)
        XCTAssertEqual(auth.isLoggedIn, api.isLoggedIn, "never half signed in", file: file, line: line)
    }

    private func requests(_ prefix: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.path.hasPrefix(prefix) }
    }

    /// Regression: the failed link used to clear the stored session while `isLoggedIn` stayed true.
    func testFailedResetLinkKeepsTheSignedInSession() async {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (401, #"{"message":"invalid JWT"}"#) }
            if path.hasPrefix("/auth/v1/token") { return (400, #"{"error":"invalid_grant"}"#) }
            return (201, "")
        }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNotNil(auth.passwordRecoveryError)
        assertOriginalSessionIntact(auth)
        XCTAssertTrue(requests("/auth/v1/token").isEmpty,
                      "The signed-in session's refresh token must not be spent on a reset token.")
    }

    /// Regression: a working link used to overwrite the stored session, and Cancel then cleared it.
    func testCancelAfterAWorkingResetLinkKeepsTheSignedInSession() async {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            (rq.url?.path ?? "") == "/auth/v1/user" ? (200, resetUser) : (201, "")
        }
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertEqual(requests("/auth/v1/user").map(\.auth), ["Bearer recovery-access"])
        assertOriginalSessionIntact(auth)

        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.passwordRecoveryPending)
        assertOriginalSessionIntact(auth)
    }

    func testCancelWhenSignedOutStaysSignedOut() async {
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            (rq.url?.path ?? "") == "/auth/v1/user" ? (200, resetUser) : (201, "")
        }
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "The reset session is not a sign-in.")
        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(SupabaseAPI.shared.accessToken)
    }

    func testNewPasswordSignsInWithTheResetSession() async throws {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (200, resetUser) }
            if path == "/rest/v1/users" { return (200, #"[{"username":"newname"}]"#) }
            return (201, "")
        }
        let api = SupabaseAPI.shared
        try await api.beginPasswordRecovery(accessToken: "recovery-access", refreshToken: "recovery-refresh")
        try await api.setNewPassword("new-password")

        XCTAssertEqual(requests("/auth/v1/user").map(\.auth),
                       ["Bearer recovery-access", "Bearer recovery-access"],
                       "The new password is set with the reset session, not the stored one.")
        XCTAssertEqual(api.accessToken, "recovery-access")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "recovery-refresh")
        XCTAssertEqual(api.userId, resetUid)
        XCTAssertEqual(api.storedUsername, "newname")
    }

    func testNewPasswordWithoutAResetLinkLeavesTheSessionAlone() async {
        StubNetwork.start { _ in (200, "{}") }
        let auth = AuthModel()

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/") }.isEmpty)
        assertOriginalSessionIntact(auth)
    }

    /// The password is set, but looking up the username after it fails, which clears the stored
    /// session. The app must then show the login screen, not stay half signed in.
    func testSignInFailingAfterTheNewPasswordSignsOutFully() async {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (200, resetUser) }
            if path == "/rest/v1/users" { return (500, #"{"message":"upstream error"}"#) }
            return (201, "")
        }
        let auth = AuthModel()
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "")
    }
}
