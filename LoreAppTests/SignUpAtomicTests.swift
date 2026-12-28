import XCTest
@testable import LoreApp

/// Answers every request from a small in-memory sign-up server while a test runs, and records
/// what was sent. Nothing leaves the simulator. Same `URLProtocol` seam as `StubNetwork`
/// (SessionExpiryTests.swift), with the method, query and body kept as well.
final class SignUpStub: URLProtocol {
    struct Seen { let method: String; let path: String; let query: String; let auth: String?; let body: String }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((Seen) -> (Int, String))?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ handler: @escaping (Seen) -> (Int, String)) {
        lock.withLock { self.handler = handler; seen = [] }
        NoNetwork.on
        URLProtocol.registerClass(SignUpStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(SignUpStub.self)
        lock.withLock { handler = nil; seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let s = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "",
                     query: request.url?.query ?? "",
                     auth: request.value(forHTTPHeaderField: "Authorization"),
                     body: String(data: Self.bodyData(request) ?? Data(), encoding: .utf8) ?? "")
        let reply = Self.lock.withLock { () -> (Int, String) in
            Self.seen.append(s)
            return Self.handler?(s) ?? (500, "")
        }
        if reply.0 == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

/// A Supabase Auth + PostgREST stand-in for one sign-up: one login, one profile row.
final class FakeSignUpServer: @unchecked Sendable {
    static let uid = "55555555-5555-4555-8555-555555555555"
    static let session = #"{"access_token":"new-access","refresh_token":"new-refresh","user":{"id":"\#(uid)"}}"#
    /// Supabase Auth's reply without an API version header.
    static let alreadyRegistered = #"{"code":422,"error_code":"user_already_exists","msg":"User already registered"}"#

    private let lock = NSLock()
    var password = "hunter22"
    var loginExists = false
    var usernameTaken = false
    var usernameReply: (Int, String)? = nil
    var profileUsername: String?
    /// Replies that replace the normal answer: status 0 drops the connection.
    var redeemReply: (Int, String)? = nil
    var insertReply: (Int, String)? = nil
    var profileReadReply: (Int, String)? = nil
    /// The stored access token at the moment the profile insert arrived.
    var storedTokenAtInsert: String?? = .none

    func handle(_ r: SignUpStub.Seen) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        switch (r.method, r.path) {
        case ("POST", "/rest/v1/rpc/code_is_valid"):
            return (200, "true")
        case ("POST", "/rest/v1/rpc/username_is_available"):
            return usernameReply ?? (200, usernameTaken ? "false" : "true")
        case ("POST", "/auth/v1/signup"):
            if loginExists { return (422, Self.alreadyRegistered) }
            loginExists = true
            return (200, Self.session)
        case ("POST", "/auth/v1/token"):
            guard loginExists, r.body.contains(#""password":"\#(password)""#) else {
                return (400, #"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#)
            }
            return (200, Self.session)
        case ("POST", "/rest/v1/rpc/redeem_invite"):
            return redeemReply ?? (200, "true")
        case ("GET", "/rest/v1/users"):
            if let reply = profileReadReply { return reply }
            guard let name = profileUsername else { return (200, "[]") }
            return (200, #"[{"id":"\#(Self.uid)","username":"\#(name)"}]"#)
        case ("POST", "/rest/v1/users"):
            storedTokenAtInsert = .some(SupabaseAPI.shared.accessToken)
            if let reply = insertReply { return reply }
            profileUsername = "dana"
            return (201, #"[{"invite_code":"SRVCODE1234"}]"#)
        case ("POST", "/auth/v1/logout"):
            return (204, "")
        default:
            return (404, #"{"message":"no route"}"#)
        }
    }
}

/// BB-1: sign-up used to store the new session right after `/auth/v1/signup`, before the invite
/// was redeemed and the profile row inserted. A failure after that left the phone signed in to
/// a login with no profile, a retry hit "User already registered", and a relaunch opened a
/// broken signed-in app.
@MainActor
final class SignUpAtomicTests: XCTestCase {

    private var session: TestSession!
    private var server = FakeSignUpServer()
    private let api = SupabaseAPI.shared
    private var realVisits: VisitMonitoring!

    override func setUp() async throws {
        session = .begin()
        server = FakeSignUpServer()
        let s = server
        SignUpStub.start { s.handle($0) }
        // A sign-up asks for location and starts visit detection: keep Core Location out of
        // these tests.
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
    }

    override func tearDown() async throws {
        SignUpStub.stop()
        LocationManager.shared.visits = realVisits
        session.end()
    }

    // MARK: Helpers

    private func signUp(username: String = "dana", code: String = "MAYA2345") async throws {
        try await api.signUp(email: "dana@example.com", password: "hunter22", username: username,
                             phone: nil, inviteCode: code)
    }

    private func signUpError(username: String = "dana", code: String = "MAYA2345") async -> String? {
        do {
            try await signUp(username: username, code: code)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func requests(_ method: String, _ path: String) -> [SignUpStub.Seen] {
        SignUpStub.requests.filter { $0.method == method && $0.path == path }
    }

    private func assertNothingStored(file: StaticString = #filePath, line: UInt = #line) {
        for k in ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite"] {
            XCTAssertNil(UserDefaults.standard.object(forKey: k), "\(k) must not be stored", file: file, line: line)
        }
        XCTAssertTrue(session.keychain.isEmpty, "no token in the Keychain", file: file, line: line)
        XCTAssertFalse(api.isLoggedIn, file: file, line: line)
        XCTAssertFalse(AuthModel().isLoggedIn, "A relaunch must not open signed in", file: file, line: line)
    }

    private func assertNewSessionSignedOut(file: StaticString = #filePath, line: UInt = #line) {
        let logouts = requests("POST", "/auth/v1/logout")
        XCTAssertEqual(logouts.map(\.auth), ["Bearer new-access"], file: file, line: line)
        XCTAssertEqual(logouts.first?.query, "scope=local", file: file, line: line)
    }

    private func assertSignedInAsNewAccount(username: String = "dana",
                                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(api.accessToken, "new-access", file: file, line: line)
        XCTAssertEqual(session.refreshToken, "new-refresh", file: file, line: line)
        XCTAssertEqual(api.userId, FakeSignUpServer.uid, file: file, line: line)
        XCTAssertEqual(api.storedUsername, username, file: file, line: line)
        XCTAssertTrue(api.isLoggedIn, file: file, line: line)
    }

    // MARK: Happy path

    func testHappyPathStoresTheSessionOnlyAfterTheProfileExists() async throws {
        try await signUp()

        // Only the sign-up's own requests (error reports or push work from other tests can land here too).
        let signUpPaths = SignUpStub.requests.map(\.path).filter {
            $0.hasPrefix("/auth/") || $0.hasPrefix("/rest/v1/rpc/") || $0 == "/rest/v1/users"
        }
        // Open sign-up: the code is never checked first (no code_is_valid); it is only redeemed.
        XCTAssertEqual(signUpPaths, [
            "/rest/v1/rpc/username_is_available", "/auth/v1/signup",
            "/rest/v1/rpc/redeem_invite", "/rest/v1/users",
        ])
        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").first?.body.contains(#""code":"MAYA2345""#) ?? false,
                      "the link's code is redeemed, so the friend is credited")
        XCTAssertEqual(requests("POST", "/rest/v1/rpc/redeem_invite").map(\.auth), ["Bearer new-access"])
        XCTAssertEqual(requests("POST", "/rest/v1/users").map(\.auth), ["Bearer new-access"],
                       "Later steps use the new login's token from memory.")
        XCTAssertEqual(server.storedTokenAtInsert, .some(nil),
                       "Nothing is stored until the profile insert has succeeded.")
        assertSignedInAsNewAccount()
        XCTAssertEqual(api.myInviteCode, "SRVCODE1234")
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testHappyPathThroughAuthModelLogsIn() async {
        let auth = AuthModel()
        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "MAYA2345")
        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "dana")
    }

    /// Bad signal: the check gives up before anything is made, and trying again makes one account.
    func testNoAnswerAboutTheUsernameMakesNothing() async throws {
        server.usernameReply = (0, "")
        let failed = await signUpError()
        XCTAssertNotNil(failed)
        XCTAssertTrue(requests("POST", "/auth/v1/signup").isEmpty)
        XCTAssertTrue(requests("POST", "/rest/v1/users").isEmpty)
        assertNothingStored()
        XCTAssertLessThanOrEqual(SupabaseAPI.usernameCheckTimeout, 6)

        server.usernameReply = nil
        try await signUp()
        XCTAssertEqual(requests("POST", "/auth/v1/signup").count, 1)
        assertSignedInAsNewAccount()
    }

    // MARK: The username is taken, by you

    /// The bug: the first try made the whole account, every reply after it was lost, and trying again
    /// said the person's own username was taken.
    func testAUsernameTakenByYourOwnFinishedAccountSignsYouIn() async throws {
        server.loginExists = true
        server.profileUsername = "dana"
        server.usernameTaken = true

        try await signUp()

        assertSignedInAsNewAccount()
        XCTAssertTrue(requests("POST", "/auth/v1/signup").isEmpty, "no second login")
        XCTAssertTrue(requests("POST", "/rest/v1/users").isEmpty, "no second profile")
    }

    func testAUsernameTakenBySomeoneElseStillSaysSo() async {
        server.usernameTaken = true

        let message = await signUpError()

        XCTAssertEqual(message, usernameAvailabilityMessage(.taken, username: "dana"))
        XCTAssertTrue(requests("POST", "/auth/v1/signup").isEmpty)
        assertNothingStored()
    }

    /// Your login is there but its profile isn't, so the name belongs to someone else.
    func testATakenUsernameWithAnUnfinishedLoginStoresNothing() async {
        server.loginExists = true
        server.usernameTaken = true

        let message = await signUpError()

        XCTAssertEqual(message, usernameAvailabilityMessage(.taken, username: "dana"))
        assertNothingStored()
        assertNewSessionSignedOut()
    }

    // MARK: A failure after the login is created stores nothing

    func testDroppedConnectionAtRedeemStoresNothing() async {
        server.redeemReply = (0, "")

        let message = await signUpError()

        XCTAssertEqual(message, signUpUnfinishedMessage)
        assertNothingStored()
        assertNewSessionSignedOut()
        XCTAssertTrue(requests("POST", "/rest/v1/users").isEmpty)
    }

    func testProfileInsertFailureStoresNothing() async {
        server.insertReply = (500, #"{"message":"upstream error"}"#)

        let message = await signUpError()

        XCTAssertEqual(message, signUpUnfinishedMessage)
        assertNothingStored()
        assertNewSessionSignedOut()
    }

    /// Open sign-up: a code the server can't use (an old link) no longer stops the sign-up. It
    /// used to fail with "That invite code couldn't be used".
    func testACodeThatCannotBeRedeemedStillSignsUp() async {
        server.redeemReply = (200, "false")

        let message = await signUpError()

        XCTAssertNil(message)
        assertSignedInAsNewAccount()
        XCTAssertEqual(requests("POST", "/rest/v1/users").count, 1)
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testUsernameTakenAtInsertStoresNothing() async {
        server.insertReply = (409, #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#)

        let message = await signUpError()

        XCTAssertEqual(message, "That username's taken. Try another.")
        assertNothingStored()
        assertNewSessionSignedOut()
    }

    func testFailureThroughAuthModelStaysOnTheForm() async {
        server.redeemReply = (0, "")
        let auth = AuthModel()

        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "MAYA2345")

        XCTAssertEqual(message, signUpUnfinishedMessage)
        XCTAssertFalse(auth.isLoggedIn)
        assertNothingStored()
    }

    // MARK: Retrying after a half-made account

    /// The bug bash flow: the connection drops after the login is created, then Sign up again.
    func testRetryAfterAHalfMadeAccountFinishesIt() async {
        let auth = AuthModel()
        server.redeemReply = (0, "")
        let first = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                      phone: nil, inviteCode: "MAYA2345")
        XCTAssertEqual(first, signUpUnfinishedMessage)
        XCTAssertTrue(server.loginExists)
        XCTAssertNil(server.profileUsername)
        assertNothingStored()

        server.redeemReply = nil
        let second = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                       phone: nil, inviteCode: "MAYA2345")

        XCTAssertNil(second, "The retry finishes the account instead of failing with 'User already registered'")
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "dana")
        XCTAssertEqual(server.profileUsername, "dana")
        assertSignedInAsNewAccount()
        XCTAssertEqual(api.myInviteCode, "SRVCODE1234")
        XCTAssertEqual(requests("POST", "/auth/v1/signup").count, 2)
        XCTAssertEqual(requests("POST", "/auth/v1/token").map(\.query), ["grant_type=password"])
        XCTAssertEqual(requests("POST", "/rest/v1/rpc/redeem_invite").count, 2)
        XCTAssertEqual(requests("POST", "/rest/v1/users").map(\.auth), ["Bearer new-access"])
        XCTAssertEqual(requests("POST", "/auth/v1/logout").count, 1, "Only the failed first try signs out")
    }

    func testAlreadyRegisteredWithTheWrongPasswordSaysLogIn() async {
        server.loginExists = true
        server.password = "something-else"

        let message = await signUpError()

        XCTAssertEqual(message, accountAlreadyExistsMessage)
        assertNothingStored()
        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").isEmpty)
        XCTAssertTrue(requests("POST", "/rest/v1/users").isEmpty)
    }

    func testAlreadyRegisteredCompleteAccountSignsInAsItself() async throws {
        server.loginExists = true
        server.profileUsername = "dana_og"
        let auth = AuthModel()

        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "MAYA2345")

        XCTAssertNil(message)
        XCTAssertEqual(auth.currentUsername, "dana_og")
        assertSignedInAsNewAccount(username: "dana_og")
        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").isEmpty)
        XCTAssertTrue(requests("POST", "/rest/v1/users").isEmpty)
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testResumeThatFailsAgainStoresNothing() async {
        server.loginExists = true
        server.insertReply = (0, "")

        let message = await signUpError()

        XCTAssertEqual(message, signUpUnfinishedMessage)
        assertNothingStored()
        assertNewSessionSignedOut()
    }

    /// The profile was made and only the reply was lost: the account is whole, so it signs in. It
    /// used to say "unfinished", and the next try said their own username was taken.
    func testAProfileWhoseReplyWasLostSignsIn() async {
        server.insertReply = (0, "")
        server.profileUsername = "dana"

        let message = await signUpError()

        XCTAssertNil(message)
        assertSignedInAsNewAccount()
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testAlreadyRegisteredIsRecognisedInEitherErrorShape() {
        typealias Err = SupabaseAPI.Err
        XCTAssertTrue(Err.http(status: 422, code: "user_already_exists", message: "Something went wrong.").isUserAlreadyRegistered)
        XCTAssertTrue(Err.http(status: 422, code: "email_exists", message: "x").isUserAlreadyRegistered)
        XCTAssertTrue(Err.http(status: 400, code: nil, message: "User already registered").isUserAlreadyRegistered)
        XCTAssertFalse(Err.http(status: 400, code: "invalid_credentials", message: "Invalid login credentials").isUserAlreadyRegistered)
        XCTAssertFalse(Err.api("User already registered").isUserAlreadyRegistered)
    }

    // MARK: Open sign-up: no code

    /// Someone who came on their own (no friend's link) signs up with no code: nothing about an
    /// invite is sent, and the account is made.
    func testNoCodeSignsUpWithoutAnyInviteStep() async throws {
        try await signUp(code: "")

        XCTAssertTrue(requests("POST", "/rest/v1/rpc/code_is_valid").isEmpty)
        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").isEmpty)
        XCTAssertEqual(requests("POST", "/rest/v1/users").map(\.auth), ["Bearer new-access"])
        XCTAssertEqual(server.storedTokenAtInsert, .some(nil))
        assertSignedInAsNewAccount()
        XCTAssertEqual(api.myInviteCode, "SRVCODE1234", "they get their own code to bring friends")
    }

    func testABlankCodeIsNoCode() async throws {
        try await signUp(code: "   ")

        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").isEmpty)
        assertSignedInAsNewAccount()
    }

    func testNoCodeThroughAuthModelLogsIn() async {
        let auth = AuthModel()
        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "")
        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertTrue(requests("POST", "/rest/v1/rpc/redeem_invite").isEmpty)
    }

    /// With no code the profile insert is still the step that can fail, and it still stores nothing.
    func testNoCodeProfileRefusedStoresNothing() async {
        server.insertReply = (403, #"{"code":"42501","message":"new row violates row-level security policy"}"#)

        let message = await signUpError(code: "")

        XCTAssertEqual(message, signUpUnfinishedMessage)
        assertNothingStored()
        assertNewSessionSignedOut()
    }

    // MARK: A stored session with no profile (left by the old bug)

    private func storeOldSession() {
        session.signIn(FakeSignUpServer.uid, access: "old-access", refresh: "old-refresh", username: "dana")
    }

    func testLaunchWithAProfilelessSessionSignsOutToTheSignUpForm() async {
        storeOldSession()
        server.loginExists = true
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)

        await auth.signOutIfSignUpUnfinished()

        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "")
        XCTAssertEqual(auth.signUpNotice, unfinishedSignUpNotice)
        assertNothingStored()
        XCTAssertEqual(requests("POST", "/auth/v1/logout").map(\.auth), ["Bearer old-access"])
    }

    func testLaunchWithAProfileStaysSignedIn() async {
        storeOldSession()
        server.profileUsername = "dana"
        let auth = AuthModel()

        await auth.signOutIfSignUpUnfinished()

        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertNil(auth.signUpNotice)
        XCTAssertEqual(api.accessToken, "old-access")
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testLaunchOfflineOrServerTroubleStaysSignedIn() async {
        for reply in [(0, ""), (500, #"{"message":"upstream error"}"#)] {
            storeOldSession()
            server.profileReadReply = reply
            let auth = AuthModel()

            await auth.signOutIfSignUpUnfinished()

            XCTAssertTrue(auth.isLoggedIn, "status \(reply.0)")
            XCTAssertNil(auth.signUpNotice)
            XCTAssertEqual(api.accessToken, "old-access")
        }
        XCTAssertTrue(requests("POST", "/auth/v1/logout").isEmpty)
    }

    func testLogInToAProfilelessAccountDoesNotOpenTheApp() async {
        server.loginExists = true
        let auth = AuthModel()

        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertEqual(message, unfinishedSignUpNotice)
        XCTAssertFalse(auth.isLoggedIn)
        assertNothingStored()
        assertNewSessionSignedOut()
    }
}
