import AuthenticationServices
import LoreCore
import XCTest
@testable import LoreApp

/// Sign in with Apple in the full app, and telling Apple before a delete. In-memory Keychain and
/// `SignUpStub`'s server: no network, and Apple's sheet never comes up.
@MainActor
final class AppleSignInTests: XCTestCase {
    private var session: TestSession!
    private var server = FakeSignUpServer()
    private var realVisits: VisitMonitoring!
    private let api = SupabaseAPI.shared
    /// What Supabase says to Apple's identity token, and what `apple-revoke` answers.
    private static let accepted = (200, FakeSignUpServer.session)

    override func setUp() async throws {
        session = .begin()
        server = FakeSignUpServer()
        start()
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
    }

    override func tearDown() async throws {
        SignUpStub.stop()
        LocationManager.shared.visits = realVisits
        session.end()
    }

    private func start(token: (Int, String) = AppleSignInTests.accepted, revoke: (Int, String) = (200, #"{"revoked":true}"#)) {
        let s = server
        SignUpStub.start { rq in
            if rq.path == "/auth/v1/token", rq.query == "grant_type=id_token" { return token }
            if rq.path == "/functions/v1/apple-revoke" { return revoke }
            return s.handle(rq)
        }
    }

    private func requests(_ path: String) -> [SignUpStub.Seen] { SignUpStub.requests.filter { $0.path == path } }

    private func held(by auth: AuthModel, file: StaticString = #filePath, line: UInt = #line) async throws -> SupabaseAPI.AppleSignUp {
        guard case let .needsProfile(held) = await auth.signInWithApple(idToken: "apple-token", nonce: "raw") else {
            XCTFail("someone new should need a profile", file: file, line: line)
            throw CancellationError()
        }
        return held
    }

    // MARK: Signing in

    /// The bug: someone who joined in the App Clip had no way in to the app.
    func testSomeoneFromTheClipLandsInTheAccountTheyHave() async throws {
        server.profileUsername = "sam_park"
        let auth = AuthModel()
        guard case .signedIn = await auth.signInWithApple(idToken: "apple-token", nonce: "raw") else {
            return XCTFail("should be signed in")
        }
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "sam_park")
        XCTAssertEqual(api.userId, FakeSignUpServer.uid)
        let sent = try XCTUnwrap(requests("/auth/v1/token").first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? [String: String])
        XCTAssertEqual(body, ["provider": "apple", "id_token": "apple-token", "nonce": "raw"])
        XCTAssertFalse(SignUpStub.requests.contains { $0.method == "POST" && $0.path == "/rest/v1/users" })
    }

    func testSomeoneNewIsNotSignedInUntilTheyHaveAProfile() async throws {
        let auth = AuthModel()
        let held = try await held(by: auth)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertTrue(session.keychain.isEmpty, "nothing is stored yet")

        let problem = await auth.finishAppleSignUp(held, username: "dana", phone: nil, inviteCode: "maya2345")
        XCTAssertNil(problem)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "dana")
        XCTAssertEqual(session.refreshToken, "new-refresh")
        XCTAssertTrue(try XCTUnwrap(requests("/rest/v1/rpc/redeem_invite").first).body.contains("MAYA2345"))
    }

    func testATakenUsernameCanBeChangedWithoutAskingAppleAgain() async throws {
        let auth = AuthModel()
        let held = try await held(by: auth)
        server.usernameTaken = true
        let taken = await auth.finishAppleSignUp(held, username: "maya", phone: nil, inviteCode: "")
        XCTAssertEqual(taken, usernameTakenMessage)
        XCTAssertEqual(requests("/auth/v1/logout").count, 0, "the session is still good")
        server.usernameTaken = false
        let second = await auth.finishAppleSignUp(held, username: "dana", phone: nil, inviteCode: "")
        XCTAssertNil(second)
        XCTAssertTrue(auth.isLoggedIn)
    }

    /// The name went between the check and the save. The session was ended all the same, so the next
    /// name signed in with a session the server had already closed, and was signed out within the hour.
    func testAUsernameTakenAtTheLastMomentCanBeChangedToo() async throws {
        let auth = AuthModel()
        let held = try await held(by: auth)
        server.insertReply = (409, #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#)
        let taken = await auth.finishAppleSignUp(held, username: "maya", phone: nil, inviteCode: "")
        XCTAssertEqual(taken, usernameTakenMessage)
        XCTAssertEqual(requests("/auth/v1/logout").count, 0, "the session is still good")
        XCTAssertFalse(auth.isLoggedIn)
        server.insertReply = nil
        let second = await auth.finishAppleSignUp(held, username: "dana", phone: nil, inviteCode: "")
        XCTAssertNil(second)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(requests("/auth/v1/logout").count, 0)
    }

    func testAProfileThatDoesNotSaveLeavesThePhoneSignedOut() async throws {
        let auth = AuthModel()
        let held = try await held(by: auth)
        server.insertReply = (500, "{}")
        let problem = await auth.finishAppleSignUp(held, username: "dana", phone: nil, inviteCode: "")
        XCTAssertEqual(problem, appleSignUpUnfinishedMessage)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertTrue(session.keychain.isEmpty)
        XCTAssertEqual(requests("/auth/v1/logout").map(\.auth), ["Bearer new-access"])
    }

    func testTheProviderBeingOffIsOnePlainSentence() async {
        start(token: (400, #"{"code":400,"error_code":"provider_disabled","msg":"Provider (issuer \"https://appleid.apple.com\") is not enabled"}"#))
        guard case let .failed(problem) = await AuthModel().signInWithApple(idToken: "t", nonce: "n") else {
            return XCTFail("should fail")
        }
        XCTAssertEqual(problem, appleSignInFailedMessage)
        XCTAssertFalse(api.isLoggedIn)
    }

    func testNotKnowingWhetherThereIsAProfileNeverStartsASecondAccount() async {
        server.profileReadReply = (503, "{}")
        guard case let .failed(problem) = await AuthModel().signInWithApple(idToken: "t", nonce: "n") else {
            return XCTFail("should fail")
        }
        XCTAssertEqual(problem, signInUnfinishedMessage)
        XCTAssertTrue(session.keychain.isEmpty)
        XCTAssertEqual(requests("/auth/v1/logout").count, 1)
    }

    func testAppleSignUpOnlyNeedsAUsername() {
        XCTAssertNil(AccountForm.usernameProblem("dana"))
        XCTAssertEqual(AccountForm.usernameProblem("  "), "Choose a username.")
    }

    // MARK: Apple's sheet

    func testClosingTheSheetSaysNothing() {
        XCTAssertEqual(AppleSignIn.read(.failure(ASAuthorizationError(.canceled))), .cancelled)
        XCTAssertEqual(AppleSignIn.read(.failure(ASAuthorizationError(.failed))), .failed)
        XCTAssertEqual(AppleSignIn.read(.failure(URLError(.notConnectedToInternet))), .failed)
    }

    func testTheRequestCarriesTheHashAndSupabaseGetsTheNonce() {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let raw = AppleSignIn.prepare(request)
        XCTAssertEqual(raw.count, 64)
        XCTAssertNotEqual(raw, AppleSignIn.randomNonce())
        XCTAssertEqual(request.nonce, AppleSignIn.hashed(raw))
        XCTAssertEqual(request.requestedScopes, [.fullName, .email])
        XCTAssertEqual(AppleSignIn.hashed("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: Before a delete

    private static func token(providers: [String]) -> String {
        let claims: [String: Any] = ["exp": Date().addingTimeInterval(3_600).timeIntervalSince1970,
                                     "app_metadata": ["provider": providers.first ?? "", "providers": providers]]
        let payload = (try? JSONSerialization.data(withJSONObject: claims)) ?? Data()
        let part = payload.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "e30.\(part).sig"
    }

    private func signIn(providers: [String]) {
        session.signIn(FakeSignUpServer.uid, access: Self.token(providers: providers))
    }

    func testOnlyAnAccountThatUsesAppleIsAskedByApple() async {
        XCTAssertTrue(SupabaseAPI.usesApple(Self.token(providers: ["email", "apple"])))
        XCTAssertFalse(SupabaseAPI.usesApple("not-a-token"))
        signIn(providers: ["email"])
        var asked = false
        let result = await AuthModel().revokeApple { asked = true; return "code" }
        XCTAssertEqual(result, .done)
        XCTAssertFalse(asked)
        XCTAssertEqual(requests("/functions/v1/apple-revoke").count, 0)
    }

    func testTheFreshCodeGoesToTheFunctionAsThePerson() async throws {
        signIn(providers: ["apple"])
        let result = await AuthModel().revokeApple { "c0de" }
        XCTAssertEqual(result, .done)
        let sent = try XCTUnwrap(requests("/functions/v1/apple-revoke").first)
        XCTAssertTrue(sent.body.contains("c0de"))
        XCTAssertEqual(sent.auth, "Bearer \(api.accessToken ?? "")")
    }

    /// Apple (TN3194): the delete still has to be possible. The screen then says how to take Lore off
    /// by hand, and offers the delete.
    func testAppleNotAnsweringNeverStopsTheDelete() async {
        signIn(providers: ["apple"])
        let closed = await AuthModel().revokeApple { nil }
        XCTAssertEqual(closed, .notDone)
        // Not deployed, no secrets, Apple said no, the connection dropped.
        for reply in [(404, "{}"), (503, "{}"), (502, "{}"), (409, "{}"), (0, "")] {
            start(revoke: reply)
            let result = await AuthModel().revokeApple { "c0de" }
            XCTAssertEqual(result, .notDone, "\(reply.0)")
        }
    }

    // MARK: The App Clip's hand-off

    func testTheHandoffIsReadOnceFromTheSharedFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(ClipHandoff.fileName)
        try ClipHandoff(accessToken: "clip-access", refreshToken: "clip-refresh", userId: FakeSignUpServer.uid,
                        username: "sam_park", savedAt: Date()).encoded().write(to: file)
        api.importClipHandoff(from: folder)
        XCTAssertEqual(session.refreshToken, "clip-refresh")
        XCTAssertEqual(api.storedUsername, "sam_park")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testNoSharedFolderOrNothingInItIsQuiet() {
        api.importClipHandoff(from: nil)
        api.importClipHandoff(from: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertFalse(api.isLoggedIn)
    }
}
