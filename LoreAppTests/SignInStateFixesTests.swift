import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// December 24 bug bash, sign-in and what a phone keeps: the username a log in saves, a link that
/// waits, whose name a sign-up sends, and the update screen over sheets. Offline.
@MainActor
final class SignInStateFixesTests: XCTestCase {
    private let uid = "42424242-4242-4242-8242-42424242424a"

    /// The email was saved as the username until the server's came back, and stayed if it didn't.
    func testAnEmailIsNeverKeptAsTheUsername() async throws {
        let session = TestSession.begin(also: ["sb.username"])
        CoverStub.start()
        defer { CoverStub.stop(); session.end() }
        let uid = self.uid
        let duringRead = Kept()
        CoverStub.reply = { seen in
            if seen.path.hasSuffix("/auth/v1/token") {
                return (200, #"{"access_token":"a","refresh_token":"r","user":{"id":"\#(uid)"}}"#)
            }
            if seen.path.hasSuffix("/rest/v1/users") {
                duringRead.value = UserDefaults.standard.string(forKey: "sb.username")
                return (200, #"[{"username":"noah"}]"#)
            }
            return (200, "[]")
        }
        try await SupabaseAPI.shared.signIn(email: "noah@example.com", password: "password1")
        XCTAssertNotEqual(duringRead.value, "noah@example.com")
        XCTAssertEqual(SupabaseAPI.shared.storedUsername, "noah")
        XCTAssertEqual(SupabaseAPI.shared.userId, uid)
    }

    private final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: String?
        var value: String? {
            get { lock.withLock { _value } }
            set { lock.withLock { _value = newValue } }
        }
    }

    /// Each launch read a waiting link back and kept it for another 24 hours, so it never ran out.
    func testReadingAHeldLinkBackDoesntRenewIt() {
        let session = TestSession.begin(also: [HeldNight.key, HeldNight.planSlot])
        defer { session.end() }
        let yesterday = Date().addingTimeInterval(-23 * 60 * 60)
        HeldNight(now: { yesterday }).keep("6b1f0000-0000-4000-8000-000000000001")
        HeldNight(slot: HeldNight.planSlot, now: { yesterday }).keep("plan-token")
        let auth = AuthModel()
        auth.restoreHeldNight()
        XCTAssertEqual(auth.pendingNightId, "6b1f0000-0000-4000-8000-000000000001")
        XCTAssertEqual(auth.pendingPlanToken, "plan-token")
        let tomorrow = Date().addingTimeInterval(2 * 60 * 60)
        XCTAssertNil(HeldNight(now: { tomorrow }).current())
        XCTAssertNil(HeldNight(slot: HeldNight.planSlot, now: { tomorrow }).current())
        auth.pendingNightId = nil
        XCTAssertNil(HeldNight().current(), "opened: it goes")
    }

    /// Signing up with an email and password that have an account logs in to it. The name typed on
    /// the form isn't its name.
    func testANameIsOnlySentForTheAccountJustMade() {
        XCTAssertTrue(AccountForm.isNewAccount(signedInAs: "Noah", asked: " noah "))
        XCTAssertFalse(AccountForm.isNewAccount(signedInAs: "ben", asked: "noah"))
        XCTAssertFalse(AccountForm.isNewAccount(signedInAs: "", asked: "noah"))
    }

    func testTheUpdateScreenIsOverSheets() throws {
        let shared = UpdateRequiredWindow.shared
        shared.show(true)
        let window = try XCTUnwrap(shared.window)
        XCTAssertGreaterThan(window.windowLevel, .alert)
        XCTAssertFalse(window.isHidden)
        shared.show(true)
        XCTAssertTrue(shared.window === window, "one, however often it's asked for")
        shared.show(false)
        XCTAssertNil(shared.window)
    }
}
