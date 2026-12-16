import XCTest
@testable import LoreApp

/// BB-2: Supabase Auth, called without an `X-Supabase-Api-Version` header, puts its text in `msg`
/// (`{"code":422,"error_code":"weak_password","msg":"..."}`). The app only read
/// message / error / error_description, so sign-up and log-in errors all showed
/// "Something went wrong." These check both body shapes end to end with stubbed replies.
final class AuthErrorMessageTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for k in keys {
            saved[k] = UserDefaults.standard.object(forKey: k)
            UserDefaults.standard.removeObject(forKey: k)
        }
    }

    override func tearDown() {
        StubNetwork.stop()
        Self.bodies.withLock { $0 = [:] }
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
        super.tearDown()
    }

    // MARK: Stub helpers

    /// Request bodies seen by the stub, by path.
    private static let bodies = Box()

    /// A value guarded by a lock: the stub's handler runs off the main thread.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String: [String: Any]] = [:]
        func withLock<R>(_ body: (inout [String: [String: Any]]) -> R) -> R {
            lock.lock(); defer { lock.unlock() }
            return body(&value)
        }
    }

    /// URLProtocol usually sees the body as a stream, not `httpBody`.
    private static func body(of rq: URLRequest) -> [String: Any]? {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            var out = Data()
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                out.append(buf, count: n)
            }
            data = out
        }
        guard let d = data else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    /// Answers `/auth/v1/...` with `auth`, and the sign-up checks (invite code, username) with true.
    private func stubAuth(_ status: Int, _ body: String) {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if let b = Self.body(of: rq) { Self.bodies.withLock { $0[path] = b } }
            if path.hasPrefix("/auth/v1/") { return (status, body) }
            if path.hasSuffix("/rpc/code_is_valid") || path.hasSuffix("/rpc/username_is_available") {
                return (200, "true")
            }
            return (500, "")
        }
    }

    private func signUp(email: String = "new@example.com", password: String = "abc") async -> String? {
        await AuthModel().signUp(email: email, password: password, username: "newperson",
                                 phone: nil, inviteCode: "FRIEND1234")
    }

    private func signIn(email: String = "me@example.com") async -> String? {
        await AuthModel().signIn(email: email, password: "wrong-password")
    }

    // MARK: Weak password

    func testWeakPasswordMsgBody() async {
        stubAuth(422, #"{"code":422,"error_code":"weak_password","msg":"Password should be at least 6 characters.","weak_password":{"reasons":["length"]}}"#)
        let message = await signUp()
        XCTAssertEqual(message, "Use at least 6 characters for your password.")
    }

    func testWeakPasswordMessageBody() async {
        stubAuth(422, #"{"code":"weak_password","message":"Password should be at least 6 characters.","weak_password":{"reasons":["length"]}}"#)
        let message = await signUp()
        XCTAssertEqual(message, "Use at least 6 characters for your password.")
    }

    // MARK: Wrong password

    func testInvalidCredentialsMsgBody() async {
        stubAuth(400, #"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#)
        let message = await signIn()
        XCTAssertEqual(message, "That email and password don't match.")
    }

    func testInvalidCredentialsMessageBody() async {
        stubAuth(400, #"{"code":"invalid_credentials","message":"Invalid login credentials"}"#)
        let message = await signIn()
        XCTAssertEqual(message, "That email and password don't match.")
    }

    func testInvalidCredentialsOAuthStyleBody() async {
        stubAuth(400, #"{"error":"invalid_grant","error_description":"Invalid login credentials"}"#)
        let message = await signIn()
        XCTAssertEqual(message, "That email and password don't match.")
    }

    // MARK: Already registered

    func testAlreadyRegisteredMsgBody() async {
        stubAuth(422, #"{"code":422,"error_code":"user_already_exists","msg":"User already registered"}"#)
        let message = await signUp(password: "long-enough")
        // Sign-up treats an existing login as a half-made account and tries to sign in to it
        // (BB-1); this stub refuses that too, so BB-1's sentence is what shows.
        XCTAssertEqual(message, accountAlreadyExistsMessage)
    }

    func testAlreadyRegisteredMessageBody() async {
        stubAuth(422, #"{"code":"user_already_exists","message":"User already registered"}"#)
        let message = await signUp(password: "long-enough")
        // Sign-up treats an existing login as a half-made account and tries to sign in to it
        // (BB-1); this stub refuses that too, so BB-1's sentence is what shows.
        XCTAssertEqual(message, accountAlreadyExistsMessage)
    }

    // MARK: Mapping, both body shapes

    private func authMessage(_ status: Int, _ body: String, path: String = "/auth/v1/signup") -> String {
        SupabaseAPI.errorMessage(path: path, status: status, body: Data(body.utf8))
    }

    func testInvalidEmailFormat() {
        let expected = "That email address doesn't look right. Check it and try again."
        XCTAssertEqual(authMessage(400, #"{"code":400,"error_code":"validation_failed","msg":"Unable to validate email address: invalid format"}"#), expected)
        XCTAssertEqual(authMessage(400, #"{"code":"email_address_invalid","message":"Email address \"x@y\" is invalid"}"#), expected)
    }

    func testEmailNotConfirmed() {
        let expected = "Confirm your email first. Open the link we sent you, then log in."
        XCTAssertEqual(authMessage(400, #"{"code":400,"error_code":"email_not_confirmed","msg":"Email not confirmed"}"#,
                                   path: "/auth/v1/token"), expected)
        XCTAssertEqual(authMessage(400, #"{"message":"Email not confirmed"}"#, path: "/auth/v1/token"), expected)
    }

    func testRateLimits() {
        let tooMany = "Too many tries. Wait a minute and try again."
        XCTAssertEqual(authMessage(429, #"{"code":429,"error_code":"over_request_rate_limit","msg":"Request rate limit reached"}"#), tooMany)
        XCTAssertEqual(authMessage(429, #"{"code":"over_request_rate_limit","message":"Request rate limit reached"}"#), tooMany)
        XCTAssertEqual(authMessage(429, #"{"code":429,"error_code":"over_email_send_rate_limit","msg":"Email rate limit exceeded"}"#,
                                   path: "/auth/v1/recover"),
                       "We've sent a lot of emails to that address. Wait a few minutes and try again.")
        XCTAssertEqual(authMessage(429, "not json"), tooMany)
    }

    func testUnknownAuthErrorKeepsServerTextThenGenericSentence() {
        XCTAssertEqual(authMessage(400, #"{"code":400,"error_code":"something_new","msg":"Some new problem."}"#),
                       "Some new problem.")
        XCTAssertEqual(authMessage(400, #"{"message":"Another problem."}"#), "Another problem.")
        // The copy review's fallback: it says what to do next.
        let fallback = "Something went wrong. Try again."
        XCTAssertEqual(authMessage(400, #"{"code":400}"#), fallback)
        XCTAssertEqual(authMessage(500, #"{"code":500}"#), fallback)
        XCTAssertEqual(authMessage(500, "<html>bad gateway</html>"), fallback)
    }

    /// When the server itself failed, its words mean nothing to the person signing up.
    func testServerFailureTextIsNotShown() {
        XCTAssertEqual(authMessage(500, #"{"code":500,"error_code":"unexpected_failure","msg":"Database error saving new user"}"#),
                       "Something went wrong. Try again.")
    }

    /// Database replies are not Auth replies: their text is shown as before.
    func testNonAuthRepliesAreUnchanged() {
        XCTAssertEqual(authMessage(400, #"{"code":"23505","message":"duplicate key value"}"#, path: "/rest/v1/users"),
                       "duplicate key value")
        XCTAssertEqual(authMessage(500, "upstream error", path: "/rest/v1/nights"), "HTTP 500")
        XCTAssertEqual(authMessage(429, #"{"message":"rate limit"}"#, path: "/rest/v1/nights"), "rate limit")
    }

    // MARK: Email trimming

    func testSignInSendsTrimmedEmail() async {
        stubAuth(400, #"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#)
        _ = await signIn(email: "me@example.com \n")
        let sent = Self.bodies.withLock { $0["/auth/v1/token"] }
        XCTAssertEqual(sent?["email"] as? String, "me@example.com")
    }

    func testSignUpSendsTrimmedEmail() async {
        stubAuth(422, #"{"code":422,"error_code":"user_already_exists","msg":"User already registered"}"#)
        _ = await signUp(email: " new@example.com ", password: "long-enough")
        let sent = Self.bodies.withLock { $0["/auth/v1/signup"] }
        XCTAssertEqual(sent?["email"] as? String, "new@example.com")
    }

    func testPasswordResetSendsTrimmedEmail() async {
        stubAuth(200, "{}")
        let message = await AuthModel().sendPasswordResetEmail(email: "me@example.com ")
        XCTAssertNil(message)
        let sent = Self.bodies.withLock { $0["/auth/v1/recover"] }
        XCTAssertEqual(sent?["email"] as? String, "me@example.com")
    }

    func testCleanEmail() {
        XCTAssertEqual(SupabaseAPI.cleanEmail("  a@b.co \n\t"), "a@b.co")
        XCTAssertEqual(SupabaseAPI.cleanEmail("a@b.co"), "a@b.co")
    }
}

