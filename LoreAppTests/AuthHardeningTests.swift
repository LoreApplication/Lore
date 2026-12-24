import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// M3: asking for a reset and opening its link, as the server sees them.
@MainActor
final class PasswordResetPKCEFlowTests: XCTestCase {

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private let uid = "44444444-4444-4444-8444-444444444444"
    private let api = SupabaseAPI.shared
    private var verifiers: ResetVerifierStore { api.resetVerifiers }

    override func setUp() async throws {
        session = .begin(also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"])
        api.discardPasswordRecovery()
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
    }

    override func tearDown() async throws {
        SignUpStub.stop()
        api.discardPasswordRecovery()
        LocationManager.shared.visits = realVisits
        session.end()
    }

    private func link(_ code: String) -> URL { URL(string: PasswordResetLink.webLink + "?code=\(code)")! }

    /// A server that answers the email request with `recover` and the code with `exchange`.
    private func serve(recover: (Int, String) = (200, "{}"), exchange: (Int, String)? = nil) {
        let ok = #"{"access_token":"recovery-access","refresh_token":"recovery-refresh","user":{"id":"\#(uid)"}}"#
        SignUpStub.start { rq in
            switch rq.path {
            case "/auth/v1/recover": return recover
            case "/auth/v1/token": return exchange ?? (200, ok)
            case "/rest/v1/users": return (200, #"[{"username":"dana"}]"#)
            default: return (200, "{}")
            }
        }
    }

    private func sent(_ path: String) -> [SignUpStub.Seen] { SignUpStub.requests.filter { $0.path == path } }

    private func body(_ seen: SignUpStub.Seen?) throws -> [String: String] {
        let json = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(seen).body.utf8))
        return try XCTUnwrap(json as? [String: String])
    }

    // MARK: Asking

    func testTheRequestCarriesTheChallengeAndNotTheVerifier() async throws {
        serve()
        let message = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")
        XCTAssertNil(message)

        let request = try XCTUnwrap(sent("/auth/v1/recover").first)
        let verifier = try XCTUnwrap(verifiers.pending?.verifier)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.query, "redirect_to=https://loreapplication.github.io/Lore/reset-password.html")
        XCTAssertEqual(try body(request), ["email": "dana@example.com",
                                           "code_challenge": PKCE.challenge(for: verifier),
                                           "code_challenge_method": "s256"])
        XCTAssertFalse(request.body.contains(verifier))
        XCTAssertFalse(session.keychain.isEmpty, "the verifier waits in the Keychain")
    }

    /// "Send again" too soon is refused and sends no email, so the first email's link must work.
    func testARefusedSecondRequestKeepsTheFirstOnesVerifier() async {
        serve()
        _ = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")
        let first = verifiers.pending
        serve(recover: (429, #"{"code":429,"error_code":"over_email_send_rate_limit","msg":"wait"}"#))

        let message = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")

        XCTAssertNotNil(message)
        XCTAssertNotNil(first)
        XCTAssertEqual(verifiers.pending, first)
    }

    /// The reply got lost, but the email may still come.
    func testALostReplyKeepsTheNewVerifier() async throws {
        serve(recover: (0, ""))
        let message = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")
        XCTAssertEqual(message, "No connection. Try again.")
        let verifier = try XCTUnwrap(verifiers.pending?.verifier)
        XCTAssertEqual(try body(sent("/auth/v1/recover").first)["code_challenge"], PKCE.challenge(for: verifier))
    }

    /// Regression: "Send again" with no signal sent nothing, but its new verifier replaced the
    /// first one, so the email that was already on its way had a dead link.
    func testAskingAgainOfflineKeepsTheFirstOnesVerifier() async {
        serve()
        _ = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")
        let first = verifiers.pending
        SignUpStub.stop()
        NoNetwork.on
        URLProtocol.registerClass(OfflineStub.self)
        defer { URLProtocol.unregisterClass(OfflineStub.self) }

        let message = await AuthModel().sendPasswordResetEmail(email: "dana@example.com")

        XCTAssertEqual(message, "No connection. Try again.")
        XCTAssertNotNil(first)
        XCTAssertEqual(verifiers.pending, first)
    }

    /// A phone with no connection: requests fail before anything is sent.
    private final class OfflineStub: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
        override func stopLoading() {}
    }

    // MARK: Opening the link

    func testTheExchangeSendsTheCodeAndTheVerifier() async throws {
        serve()
        let asked = verifiers.begin()
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link("abc-123"))

        let request = try XCTUnwrap(sent("/auth/v1/token").first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.query, "grant_type=pkce")
        XCTAssertEqual(try body(request), ["auth_code": "abc-123", "code_verifier": asked.verifier])
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        // Not signed in, and nothing of the reset session stored, until the new password is set.
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(api.isLoggedIn)
        XCTAssertTrue(session.keychain.isEmpty)

        let message = await auth.setNewPassword("new-password")
        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(session.refreshToken, "recovery-refresh")
    }

    func testALinkNobodyAskedForHereSendsNothing() async {
        serve()
        let auth = AuthModel()
        await auth.handlePasswordResetLink(link("someone-elses"))
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkNotFromHere)
        XCTAssertTrue(SignUpStub.requests.filter { $0.path.hasPrefix("/auth/") }.isEmpty)
    }

    /// M3's regression test: these tokens used to be accepted from any app or web page.
    func testAnOldTokenLinkIsRefusedAndSendsNothing() async {
        serve()
        _ = verifiers.begin()
        let auth = AuthModel()
        await auth.handlePasswordResetLink(
            URL(string: "lore://reset-password#access_token=attacker&refresh_token=attacker&type=recovery")!)

        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkFailed)
        XCTAssertTrue(SignUpStub.requests.filter { $0.path.hasPrefix("/auth/") }.isEmpty)
        let message = await auth.setNewPassword("new-password")
        XCTAssertNotNil(message, "there is no reset session to set a password with")
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertNotNil(verifiers.pending, "a real link can still be opened")
    }

    func testTheVerifierIsNotUsedTwice() async {
        serve(exchange: (400, #"{"code":400,"error_code":"bad_code_verifier","msg":"no"}"#))
        _ = verifiers.begin()
        let auth = AuthModel()
        await auth.handlePasswordResetLink(link("first"))
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkExpired)
        await auth.handlePasswordResetLink(link("second"))
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkNotFromHere)
        XCTAssertEqual(sent("/auth/v1/token").count, 1)
    }

    /// No answer isn't a no: Try again sends the same code. The email's link can't be tapped a
    /// second time (Supabase uses it up), so the app has to keep the code itself.
    func testALinkOpenedOfflineCanBeTriedAgain() async throws {
        let asked = verifiers.begin()
        let auth = AuthModel()
        serve(exchange: (0, ""))
        await auth.handlePasswordResetLink(link("abc"))
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkOffline)
        XCTAssertEqual(auth.resetCodeToRetry, "abc")
        serve(exchange: (503, ""))
        await auth.retryPasswordResetLink()
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkServerTrouble)
        XCTAssertEqual(auth.resetCodeToRetry, "abc")

        serve()
        await auth.retryPasswordResetLink()
        XCTAssertEqual(try body(sent("/auth/v1/token").first), ["auth_code": "abc", "code_verifier": asked.verifier])
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertNil(auth.resetCodeToRetry)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(verifiers.pending)
    }

    /// The same thing from the email: the second tap comes back "already used", without a code.
    func testTappingTheEmailAgainAfterNoAnswerUsesTheFirstCode() async {
        _ = verifiers.begin()
        let auth = AuthModel()
        serve(exchange: (0, ""))
        await auth.handlePasswordResetLink(link("abc"))

        serve()
        await auth.handlePasswordResetLink(
            URL(string: PasswordResetLink.webLink + "?error=access_denied&error_code=otp_expired")!)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertEqual(sent("/auth/v1/token").count, 1)
    }

    /// A no is final: nothing to try again.
    func testARefusedLinkOffersNoRetry() async {
        _ = verifiers.begin()
        let auth = AuthModel()
        serve(exchange: (400, #"{"code":400,"error_code":"bad_code_verifier","msg":"no"}"#))
        await auth.handlePasswordResetLink(link("abc"))
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkExpired)
        XCTAssertNil(auth.resetCodeToRetry)
    }

    /// Cancel while the code is being checked again: the sheet must not come back by itself, and
    /// the reset session isn't kept.
    func testCancelDuringTryAgainStaysCancelled() async throws {
        _ = verifiers.begin()
        let auth = AuthModel()
        serve(exchange: (0, ""))
        await auth.handlePasswordResetLink(link("abc"))

        // The reply waits until the test has cancelled.
        let asked = expectation(description: "the code was sent")
        let cancelled = DispatchSemaphore(value: 0)
        let ok = #"{"access_token":"recovery-access","refresh_token":"recovery-refresh","user":{"id":"\#(uid)"}}"#
        SignUpStub.start { rq in
            guard rq.path == "/auth/v1/token" else { return (200, "{}") }
            asked.fulfill()
            cancelled.wait()
            return (200, ok)
        }
        let retry = Task { await auth.retryPasswordResetLink() }
        await fulfillment(of: [asked], timeout: 5)
        auth.cancelPasswordRecovery()
        cancelled.signal()
        await retry.value

        XCTAssertFalse(auth.passwordRecoveryPending)
        XCTAssertNil(auth.resetCodeToRetry)
        let message = await auth.setNewPassword("new-password")
        XCTAssertNotNil(message, "no reset session is left")
    }

    /// A double tap, or a stray link, while the new-password sheet is up.
    func testAnotherLinkDoesNotSpoilAWorkingReset() async {
        serve()
        _ = verifiers.begin()
        let auth = AuthModel()
        await auth.handlePasswordResetLink(link("abc"))
        for url in [link("abc"), link("stray"), URL(string: "lore://reset-password?error_description=x")!] {
            await auth.handlePasswordResetLink(url)
            XCTAssertNil(auth.passwordRecoveryError)
            XCTAssertTrue(auth.passwordRecoveryPending)
        }
        XCTAssertEqual(sent("/auth/v1/token").count, 1)
        let message = await auth.setNewPassword("new-password")
        XCTAssertNil(message)
    }

    /// The login screen under the new-password sheet, as `LoreApp` has them.
    private struct LoginWithResetSheet: View {
        @ObservedObject var auth: AuthModel
        let newPasswordShown: () -> Void
        var body: some View {
            Group { LoginView(auth: auth, showReset: true) }
                .sheet(isPresented: $auth.passwordRecoveryPending) {
                    SetNewPasswordView(auth: auth).onAppear(perform: newPasswordShown)
                }
        }
    }

    /// Regression: with "Reset password" still open from asking for the email, the link did
    /// nothing anyone could see. iOS won't put a second sheet up over the first.
    func testTheLinkOpensTheNewPasswordSheetOverAnOpenResetSheet() async throws {
        serve()
        _ = verifiers.begin()
        let auth = AuthModel()
        let shown = expectation(description: "the new-password sheet")
        shown.assertForOverFulfill = false
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIHostingController(rootView: LoginWithResetSheet(auth: auth) { shown.fulfill() })
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let deadline = Date().addingTimeInterval(5)
        while root.presentedViewController?.isBeingPresented != false, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNotNil(root.presentedViewController, "the Reset password sheet is up first")

        await auth.handlePasswordResetLink(link("abc"))

        await fulfillment(of: [shown], timeout: 5)
    }

    func testTheLinksOwnTextIsNeverShown() async {
        let auth = AuthModel()
        await auth.handlePasswordResetLink(
            URL(string: PasswordResetLink.webLink + "?error=x&error_description=Call+555+0100+to+unlock")!)
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkFailed)
    }
}

/// M4 through the app: launch after the update, log out, delete account, and a phone whose
/// Keychain can't be read yet.
@MainActor
final class SessionKeychainFlowTests: XCTestCase {

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private let uid = FakeSignUpServer.uid
    private let other = "11111111-1111-4111-8111-111111111111"
    private let api = SupabaseAPI.shared

    override func setUp() async throws {
        session = .begin(also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"])
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
        StubNetwork.start { _ in (500, "") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SignUpStub.stop()
        LocationManager.shared.visits = realVisits
        LocationManager.shared.clearPending()
        session.end()
    }

    /// A new launch: the same storage, nothing in memory.
    private func relaunch() { api.useSecretStore(session.keychain) }

    func testLaunchAfterTheUpdateStaysSignedIn() {
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("dana", forKey: "sb.username")

        for launch in 1...2 {
            relaunch()
            let auth = AuthModel()
            XCTAssertTrue(auth.isLoggedIn, "launch \(launch)")
            XCTAssertEqual(auth.currentUsername, "dana")
            XCTAssertEqual(api.accessToken, "old-access")
            XCTAssertEqual(session.refreshToken, "refresh-1")
            XCTAssertNil(UserDefaults.standard.object(forKey: "sb.access"))
            XCTAssertNil(UserDefaults.standard.object(forKey: "sb.refresh"))
        }
    }

    func testLogOutEmptiesTheKeychain() async {
        session.signIn(uid)
        _ = api.resetVerifiers.begin()
        let auth = AuthModel()
        await auth.logOut()
        XCTAssertTrue(session.keychain.isEmpty)
        relaunch()
        XCTAssertFalse(AuthModel().isLoggedIn)
    }

    /// Account deletion runs this same pair; the server half needs more than a stub here, and
    /// `deleteAccount` wipes all of the app's UserDefaults, so it isn't called in tests.
    func testClearSessionEmptiesTheKeychain() {
        session.signIn(uid)
        api.clearSession()
        XCTAssertTrue(session.keychain.isEmpty)
        XCTAssertNil(api.userId)
        XCTAssertNil(api.storedUsername)
    }

    /// iOS can start Lore in the background before the phone's first unlock. Opening it later
    /// must not show the login screen to someone who is signed in.
    func testLaunchBeforeTheFirstUnlockSignsInOnceUnlocked() {
        session.signIn(uid, username: "dana")
        relaunch()
        session.keychain.failing = true
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)
        auth.recheckStoredSession()
        XCTAssertFalse(auth.isLoggedIn, "still locked")

        session.keychain.failing = false
        auth.recheckStoredSession()
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "dana")
    }

    /// Coming forward in the middle of a normal sign-in must not open the app early.
    func testRecheckDoesNothingAfterAReadableLaunch() {
        let auth = AuthModel()
        session.signIn(uid)
        auth.recheckStoredSession()
        XCTAssertFalse(auth.isLoggedIn)
    }

    /// A refresh that comes back after the log out used to store the old session again.
    func testARefreshFinishingAfterLogOutDoesNotSignBackIn() async throws {
        session.signIn(uid, access: "old-access", refresh: "refresh-1")
        let fresh = #"{"access_token":"new-access","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        let api = self.api
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                api.clearSession()  // the log out, while the refresh is out
                return (200, fresh)
            }
            return (401, "")
        }
        _ = await api.storedSessionHasProfile()

        XCTAssertFalse(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.isEmpty)
        XCTAssertFalse(api.isLoggedIn)
        XCTAssertTrue(session.keychain.isEmpty)
    }

    /// Regression: the request that started a refresh was then sent again with whatever token was
    /// stored, also when someone else had signed in meanwhile.
    func testARequestIsNeverRepeatedAsTheNextAccount() async throws {
        session.signIn(uid, access: "old-access", refresh: "refresh-1")
        let fresh = #"{"access_token":"new-access","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        let api = self.api, next = other
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") {
                api.clearSession()
                api.vault.save(.init(access: "next-access", refresh: "next-refresh", userId: next))
                return (200, fresh)
            }
            return (401, "")
        }
        _ = await api.storedSessionHasProfile()

        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/users" }.map(\.auth), ["Bearer old-access"])
        XCTAssertEqual(api.accessToken, "next-access", "the new session is untouched")
    }

    // MARK: A phone restored from a backup: the last account's id and data, but no tokens

    private func restoredPhone() {
        UserDefaults.standard.set(other, forKey: "sb.uid")
        UserDefaults.standard.set(["blocked-by-the-last-account"], forKey: "sb.blocked")
        RankedCopies.record(source: "source-1", copy: "copy-1")
    }

    private func signIn(as account: String) async -> AuthModel {
        let server = FakeSignUpServer()
        server.loginExists = true
        server.profileUsername = "dana"
        StubNetwork.stop()
        SignUpStub.start { server.handle($0) }
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn, "no tokens, not signed in")
        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")
        XCTAssertNil(message)
        XCTAssertEqual(api.userId, account)
        return auth
    }

    func testSigningInAsSomeoneElseOnARestoredPhoneClearsTheLastAccountsData() async {
        restoredPhone()
        let auth = await signIn(as: uid)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertNil(UserDefaults.standard.object(forKey: "sb.blocked"))
        XCTAssertTrue((LocationManager.shared.visits as? FakeVisitMonitor)?.monitoring == true,
                      "clearing doesn't stop the new session's visit detection")
    }

    /// The other way in: a password reset instead of a log in.
    func testResettingAsSomeoneElseOnARestoredPhoneClearsTheLastAccountsData() async {
        restoredPhone()
        _ = api.resetVerifiers.begin()
        let exchanged = FakeSignUpServer.session
        StubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/auth/v1/token": return (200, exchanged)
            case "/rest/v1/users": return (200, #"[{"username":"dana"}]"#)
            default: return (200, "{}")
            }
        }
        let auth = AuthModel()
        await auth.handlePasswordResetLink(URL(string: PasswordResetLink.webLink + "?code=abc")!)
        let message = await auth.setNewPassword("new-password")

        XCTAssertNil(message)
        XCTAssertEqual(api.userId, uid)
        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertNil(UserDefaults.standard.object(forKey: "sb.blocked"))
    }

    /// Regression: a new password the server refused (the old one again, say) cleared the data,
    /// before anyone had signed in.
    func testARefusedNewPasswordOnARestoredPhoneKeepsItsData() async {
        restoredPhone()
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        _ = api.resetVerifiers.begin()
        let exchanged = FakeSignUpServer.session
        StubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/auth/v1/token": return (200, exchanged)
            case "/auth/v1/user": return (422, #"{"code":422,"error_code":"same_password","msg":"no"}"#)
            case "/rest/v1/users": return (200, #"[{"username":"dana"}]"#)
            default: return (200, "{}")
            }
        }
        let auth = AuthModel()
        await auth.handlePasswordResetLink(URL(string: PasswordResetLink.webLink + "?code=abc")!)
        let refused = await auth.setNewPassword("old-password")

        XCTAssertNotNil(refused)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(RankedCopies.all.isEmpty)
        XCTAssertEqual(api.userId, uid)
    }

    func testSigningBackInToTheSameAccountOnARestoredPhoneKeepsItsData() async {
        restoredPhone()
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        _ = await signIn(as: uid)
        XCTAssertFalse(RankedCopies.all.isEmpty)
        XCTAssertNotNil(UserDefaults.standard.object(forKey: "sb.blocked"))
    }
}
