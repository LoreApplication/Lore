import XCTest
import LoreCore
@testable import LoreApp

/// Sign-up first (growth canvas C2): where a signed-out launch opens, and what sign-up says when
/// an invite link holds a spot on a night.
@MainActor
final class SignUpFirstTests: XCTestCase {
    private let suite = "SignUpFirstTests"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        PendingClaimStore().clear()
        super.tearDown()
    }

    func testANewInstallOpensOnSignUp() {
        XCTAssertEqual(LoginView.firstMode(hasHadAccount: false), .signUp)
        XCTAssertEqual(LoginView.firstMode(hasHadAccount: true), .signIn)
    }

    func testThePhoneRemembersItHadAnAccount() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let phone = AccountOnThisPhone(defaults: defaults)
        XCTAssertFalse(phone.hasHadAccount, "a new install")
        phone.remember()
        XCTAssertTrue(AccountOnThisPhone(defaults: defaults).hasHadAccount, "after a sign-in, and after log out")
    }

    func testTheButtonAndTheLinkUnderIt() {
        XCTAssertEqual(AccountForm.submitTitle(.signUp, loading: false, holdsNight: false), "Sign up")
        XCTAssertEqual(AccountForm.submitTitle(.signUp, loading: false, holdsNight: true), "Sign up and get the night")
        XCTAssertEqual(AccountForm.submitTitle(.signUp, loading: true, holdsNight: true), "Signing up…")
        XCTAssertEqual(AccountForm.submitTitle(.signIn, loading: false, holdsNight: true), "Log in")
        XCTAssertEqual(AccountForm.submitTitle(.signIn, loading: true, holdsNight: false), "Logging in…")
        XCTAssertEqual(AccountForm.switchTitle(.signUp), "Already on Lore? Log in")
        XCTAssertEqual(AccountForm.switchTitle(.signIn), "Don't have an account? Sign up")
    }

    /// Open sign-up: the link's code goes with the sign-up as it is (it credits the friend);
    /// there is no code box to check it against.
    func testTheCodeFromTheLinkGoesWithTheSignUp() throws {
        let auth = AuthModel()
        auth.holdLink(try XCTUnwrap(URL(string: "lore://invite/AB12CD")))
        XCTAssertEqual(AccountForm.signUpCode(fromLink: auth.pendingInviteCode), "AB12CD")
        XCTAssertNil(AccountForm.signUpCode(fromLink: AuthModel().pendingInviteCode),
                     "a cold launch has no code")
    }

    /// Opened from lore://invite/CODE?t=TOKEN#…: the code, the night's preview and the token are
    /// all kept for sign-up.
    func testAnInviteLinkKeepsTheCodeAndTheNight() throws {
        let auth = AuthModel()
        let url = try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=0123456789abcdef0123456789abcdef"
                                    + "#from=Noah&title=WV%20Holiday%20Bar%20Crawl&stop=Dante"))
        auth.holdLink(url)
        XCTAssertEqual(auth.pendingInviteCode, "AB12CD")
        XCTAssertEqual(auth.pendingInviteNight?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(auth.pendingInviteNight?.from, "Noah")
    }

    func testAPlainInviteLinkHasNoNight() throws {
        let auth = AuthModel()
        auth.holdLink(try XCTUnwrap(URL(string: "lore://invite/AB12CD")))
        XCTAssertEqual(auth.pendingInviteCode, "AB12CD")
        XCTAssertNil(auth.pendingInviteNight)
    }
}
