import XCTest
import LoreCore
@testable import LoreApp

/// Changing your username, your email and your password. Offline: `StubNetwork`.
@MainActor
final class AccountChangesAppTests: XCTestCase {
    private var session: TestSession!
    private let uid = "55555555-5555-4555-8555-555555555555"
    private let other = "66666666-6666-4666-8666-666666666666"
    private let missing = (404, #"{"code":"PGRST202","message":"Could not find the function"}"#)

    override func setUp() async throws {
        session = .signedIn(uid, access: "old-access", refresh: "old-refresh", username: "sam")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    // MARK: Username

    private func serveUsername(mine: (Int, String)? = nil, change: (Int, String) = (200, #""saved""#)) {
        let mine = mine ?? (200, #"{"username":"sam","changes_left":2,"next_change_at":null}"#)
        StubNetwork.start { rq in
            switch rq.url?.path {
            case "/rest/v1/rpc/my_username": return mine
            case "/rest/v1/rpc/change_username": return change
            case "/rest/v1/rpc/username_is_available":
                return (200, StubNetwork.bodyData(rq).map { String(decoding: $0, as: UTF8.self).contains("ava") } == true ? "false" : "true")
            default: return (204, "")
            }
        }
    }

    private func loadedUsername() async -> MyUsernameModel {
        let model = MyUsernameModel(pause: 0)
        await model.load()
        return model
    }

    /// Until the migration is applied the username only shows, and Save asks for nothing new.
    func testNothingToChangeWhileTheFunctionIsMissing() async {
        serveUsername(mine: missing)
        let model = await loadedUsername()
        XCTAssertNil(model.field)
        let line = await model.save()
        XCTAssertNil(line)
        XCTAssertNil(model.problem)
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/change_username").count, 0)
    }

    func testAChangeReachesEverythingThatShowsIt() async throws {
        serveUsername()
        let auth = AuthModel()
        let model = await loadedUsername()
        model.field?.typed("Sam NYC")
        await model.field?.settle()
        XCTAssertEqual(model.field?.handle, "samnyc")
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/username_is_available").first?.auth, "Bearer old-access",
                       "asked as you, so one you had before is free")
        let line = await model.save()
        XCTAssertNil(line)
        XCTAssertEqual((sent("POST", "/rest/v1/rpc/change_username").first?.json as? [String: Any])?["p_username"] as? String, "samnyc")
        XCTAssertEqual(SupabaseAPI.shared.storedUsername, "samnyc", "invite links and new nights use this")
        let deadline = Date().addingTimeInterval(5)
        while auth.currentUsername != "samnyc", Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(auth.currentUsername, "samnyc")
        _ = await model.save()
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/change_username").count, 1, "nothing changed since")
    }

    func testATakenOneIsSaidAndNothingChanges() async {
        serveUsername()
        let model = await loadedUsername()
        model.field?.typed("ava")
        await model.field?.settle()
        XCTAssertEqual(model.problem, "That username's taken. Try another.")
        XCTAssertEqual(model.field?.suggestions, [])
        let line = await model.save()
        XCTAssertEqual(line, model.problem)
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/change_username").count, 0)
    }

    /// The rest of Edit profile saves only once this has nothing to say.
    func testTypingYourOwnNameBackWithoutItsCapitalsStopsNothing() async {
        serveUsername(mine: (200, #"{"username":"Ava","changes_left":2,"next_change_at":null}"#))
        let model = await loadedUsername()
        model.field?.typed("Av")
        model.field?.typed("ava")
        await model.field?.settle()
        XCTAssertNil(model.problem)
        let line = await model.save()
        XCTAssertNil(line)
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/change_username").count, 0, "and no change is used up")
    }

    func testWhatTheServerSaysIsShown() async {
        for (reply, expected) in [((200, #""taken""#), "That username's taken. Try another."),
                                  ((200, #""limit""#), "You can't change it again yet."),
                                  ((200, #""later""#), UsernameChange.failed),
                                  ((500, "oops"), UsernameChange.failed),
                                  ((-2, ""), "No connection. Try again.")] {
            serveUsername(change: reply)
            let model = await loadedUsername()
            model.field?.typed("sam.nyc")
            await model.field?.settle()
            let line = await model.save()
            XCTAssertEqual(line, expected)
            XCTAssertEqual(SupabaseAPI.shared.storedUsername, "sam")
        }
    }

    func testAChangeOnAnotherPhoneIsPickedUp() async throws {
        let uid = self.uid
        StubNetwork.start { _ in (200, #"[{"id":"\#(uid)","username":"sam.nyc"}]"#) }
        _ = try await SupabaseAPI.shared.fetchMyProfile()
        XCTAssertEqual(SupabaseAPI.shared.storedUsername, "sam.nyc")
    }

    func testAnOldInviteLinkOpensWhoeverHadTheName() async throws {
        let other = self.other
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/rpc/profile_for_old_username"
                ? (200, #"[{"id":"\#(other)","username":"noah.b","display_name":"Noah","avatar_url":null}]"#) : (200, "[]")
        }
        let person = try await SupabaseAPI.shared.fetchProfile(username: "noah")
        XCTAssertEqual(person?.username, "noah.b")
        // Before the migration: nobody, as it was.
        let missing = self.missing
        StubNetwork.start { rq in rq.url?.path == "/rest/v1/rpc/profile_for_old_username" ? missing : (200, "[]") }
        let nobody = try await SupabaseAPI.shared.fetchProfile(username: "noah")
        XCTAssertNil(nobody)
    }

    func testYourOwnOldLinkIsStillYours() async throws {
        let me = try JSONDecoder().decode(SBProfile.self, from: Data(#"{"id":"\#(uid)","username":"sam.nyc"}"#.utf8))
        let answer = await InviterHost.answer(PlainInvite(code: "AB12CD", username: "sam"), myCode: nil,
                                              myUsername: "sam.nyc", myId: uid.uppercased()) { _ in me }
        XCTAssertEqual(answer, .say(InviteNotice.ownLink))
    }

    // MARK: Email and password

    /// Supabase Auth, with one right password.
    private func serveAuth(password: String = "right-pw", put: (Int, String)? = nil, signedInAs: String? = nil,
                           onSignIn: @escaping () -> Void = {}) {
        let user = #"{"id":"\#(uid)","email":"sam@example.com"}"#
        let fresh = #"{"access_token":"new-access","refresh_token":"new-refresh","user":{"id":"\#(signedInAs ?? uid)"}}"#
        StubNetwork.start { rq in
            switch (rq.httpMethod, rq.url?.path) {
            case ("GET", "/auth/v1/user"): return (200, user)
            case ("PUT", "/auth/v1/user"): return put ?? (200, user)
            case (_, "/auth/v1/token"):
                let body = StubNetwork.bodyData(rq).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                guard body?["email"] as? String == "sam@example.com", body?["password"] as? String == password else {
                    return (400, #"{"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#)
                }
                onSignIn()
                return (200, fresh)
            default: return (204, "")
            }
        }
    }

    private func message(_ work: () async throws -> Void) async -> String? {
        do { try await work(); return nil } catch { return authFailureMessage(error, fallback: "fallback") }
    }

    func testANewEmailWaitsForItsLink() async throws {
        let sent = ISO8601DateFormatter().string(from: Date())
        serveAuth(put: (200, #"{"id":"\#(uid)","email":"sam@example.com","new_email":"sam@new.com","email_change_sent_at":"\#(sent)"}"#))
        let now = try await SupabaseAPI.shared.changeEmail(to: " sam@new.com ", password: "right-pw")
        XCTAssertEqual(now, AccountLogIn(email: "sam@example.com", pendingEmail: "sam@new.com"), "the old one still counts")
        let put = try XCTUnwrap(self.sent("PUT", "/auth/v1/user").first)
        XCTAssertEqual(put.query["redirect_to"], "https://loreapplication.github.io/Lore/reset-password.html?for=email")
        let body = try XCTUnwrap(put.json as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["email", "code_challenge", "code_challenge_method"], "never tokens in the link, never the password")
        XCTAssertEqual(body["email"] as? String, "sam@new.com")
        XCTAssertNil(SupabaseAPI.shared.resetVerifiers.pending, "a password reset's link is left alone")
        // Signed in throughout, with the session the password gave; the one before it has ended.
        XCTAssertEqual(put.auth, "Bearer new-access")
        XCTAssertEqual(session.refreshToken, "new-refresh")
        XCTAssertEqual(self.sent("POST", "/auth/v1/logout").map(\.auth), ["Bearer old-access"])
    }

    func testAWrongPasswordChangesNothing() async {
        serveAuth()
        let email = await message { _ = try await SupabaseAPI.shared.changeEmail(to: "sam@new.com", password: "wrong") }
        XCTAssertEqual(email, PasswordChange.wrongCurrent)
        let password = await message { try await SupabaseAPI.shared.changePassword(from: "wrong", to: "new-pw1") }
        XCTAssertEqual(password, PasswordChange.wrongCurrent)
        XCTAssertEqual(sent("PUT", "/auth/v1/user").count, 0)
        XCTAssertEqual(session.refreshToken, "old-refresh")
        XCTAssertEqual(self.sent("POST", "/auth/v1/logout").count, 0)
    }

    func testAnEmailSomeoneHasIsSaid() async {
        serveAuth(put: (422, #"{"error_code":"email_exists","msg":"A user with this email address has already been registered"}"#))
        let line = await message { _ = try await SupabaseAPI.shared.changeEmail(to: "ava@example.com", password: "right-pw") }
        XCTAssertEqual(line, EmailChange.taken)
    }

    func testANewPassword() async throws {
        serveAuth()
        try await SupabaseAPI.shared.changePassword(from: "right-pw", to: "new-pw1")
        let put = try XCTUnwrap(self.sent("PUT", "/auth/v1/user").first)
        XCTAssertEqual(put.json as? [String: String], ["password": "new-pw1", "current_password": "right-pw"])
        XCTAssertEqual(put.auth, "Bearer new-access", "the fresh session, so an old one is never asked for more")
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
    }

    /// The change went through and only its answer was lost: the old password is wrong now, but the try
    /// that follows isn't told so.
    func testALostAnswerIsNotAWrongPassword() async {
        serveAuth(put: (-2, ""))
        let lost = await message { try await SupabaseAPI.shared.changePassword(from: "right-pw", to: "new-pw1") }
        XCTAssertEqual(lost, "No connection. Try again.")
        serveAuth(password: "new-pw1")
        let again = await message { try await SupabaseAPI.shared.changePassword(from: "right-pw", to: "new-pw1") }
        XCTAssertNil(again)
        XCTAssertEqual(sent("PUT", "/auth/v1/user").count, 0, "it was set already")
    }

    func testOfflineIsPlain() async {
        StubNetwork.start { _ in (-2, "") }
        let line = await message { _ = try await SupabaseAPI.shared.changeEmail(to: "sam@new.com", password: "right-pw") }
        XCTAssertEqual(line, "No connection. Try again.")
        XCTAssertEqual(session.refreshToken, "old-refresh")
    }

    /// A log out while the password is checked stays a log out.
    func testALogOutMeanwhileIsNotUndone() async {
        serveAuth(onSignIn: { SupabaseAPI.shared.vault.clear() })
        let line = await message { try await SupabaseAPI.shared.changePassword(from: "right-pw", to: "new-pw1") }
        XCTAssertNotNil(line)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertEqual(sent("PUT", "/auth/v1/user").count, 0)
        XCTAssertEqual(self.sent("POST", "/auth/v1/logout").map(\.auth), ["Bearer new-access"], "the session nobody has")
    }

    // MARK: The link

    private let link = "https://loreapplication.github.io/Lore/reset-password.html"

    func testTheEmailLinkIsNotAPasswordReset() {
        func parse(_ s: String) -> PasswordResetLink { PasswordResetLink.parse(URL(string: s)!) }
        XCTAssertEqual(parse(link + "?code=abc&for=email"), .emailChange(failed: false))
        XCTAssertEqual(parse("lore://reset-password?for=email"), .emailChange(failed: false), "the page's button")
        XCTAssertEqual(parse(link + "?for=email&error=access_denied&error_code=otp_expired"), .emailChange(failed: true))
        XCTAssertEqual(parse(link + "?for=email#error_code=otp_expired"), .emailChange(failed: true))
        XCTAssertEqual(parse(link + "?for=email#access_token=a&refresh_token=b"), .rejected)
        XCTAssertEqual(parse(link + "?code=abc"), .code("abc"))
    }

    func testOpeningItSaysHowYouLogInAndNothingElseHappens() async throws {
        serveAuth()
        let auth = AuthModel()
        await auth.handlePasswordResetLink(URL(string: link + "?code=abc&for=email")!)
        XCTAssertEqual(auth.emailNotice, "You log in to Lore with sam@example.com.")
        XCTAssertEqual(auth.emailLinksOpened, 1)
        XCTAssertFalse(auth.passwordRecoveryPending)
        XCTAssertEqual(sent("POST", "/auth/v1/token").count, 0, "the code is never used")
        XCTAssertEqual(session.refreshToken, "old-refresh")
    }

    // MARK: Screens

    func testTheShotNamesAreTheOnesTheTourRuns() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/ci-screenshots.sh")
        guard let text = try? String(contentsOf: script, encoding: .utf8) else { throw XCTSkip("no repo beside the tests") }
        let words = Set(text.split(whereSeparator: { $0.isWhitespace || $0 == "\"" }).map(String.init))
        for name in AccountShots.screens { XCTAssertTrue(words.contains(name), name) }
    }
}
