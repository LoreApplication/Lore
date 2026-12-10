import XCTest
import LoreCore
@testable import LoreApp

/// Invite links and password-reset links that open the app.
final class DeepLinkParsingTests: XCTestCase {

    // MARK: Invite.code(from:)

    func testWebInviteLinkCarriesTheCodeUppercased() {
        let url = URL(string: "https://loreapplication.github.io/Lore/invite.html?code=ab12cd")!
        XCTAssertEqual(Invite.code(from: url), "AB12CD")
    }

    func testAppSchemeInviteLinkCarriesTheCode() {
        XCTAssertEqual(Invite.code(from: URL(string: "lore://invite/xyz789")!), "XYZ789")
    }

    func testQueryNameIsCaseInsensitive() {
        XCTAssertEqual(Invite.code(from: URL(string: "https://example.com/i?CODE=abc")!), "ABC")
    }

    func testRoundTripThroughInviteLink() {
        let url = URL(string: Invite.link(code: "LORE2026ABCDEFGHIJKL"))!
        XCTAssertEqual(Invite.code(from: url), "LORE2026ABCDEFGHIJKL")
    }

    func testLinksWithoutACodeGiveNil() {
        for s in ["lore://invite", "https://loreapplication.github.io/Lore/invite.html",
                  "https://loreapplication.github.io/Lore/invite.html?code=", "lore://reset-password"] {
            XCTAssertNil(Invite.code(from: URL(string: s)!), s)
        }
    }

    /// Regression: `lore://invite/` used to set the invite code to "/".
    func testTrailingSlashIsNotACode() {
        XCTAssertNil(Invite.code(from: URL(string: "lore://invite/")!))
    }

    // MARK: PasswordResetLink

    func testRecognizesOnlyTheResetLink() {
        XCTAssertTrue(PasswordResetLink.isResetLink(URL(string: "lore://reset-password#x=1")!))
        XCTAssertTrue(PasswordResetLink.isResetLink(URL(string: "LORE://Reset-Password")!))
        XCTAssertFalse(PasswordResetLink.isResetLink(URL(string: "lore://invite/ABC")!))
        XCTAssertFalse(PasswordResetLink.isResetLink(URL(string: "https://reset-password.example.com")!))
    }

    func testTokensComeFromTheFragment() {
        let url = URL(string: "lore://reset-password#access_token=aaa.bbb.ccc&expires_in=3600&refresh_token=rrr&type=recovery")!
        XCTAssertEqual(PasswordResetLink.parse(url), .tokens(access: "aaa.bbb.ccc", refresh: "rrr"))
    }

    func testPercentEncodedTokensAreDecoded() {
        let url = URL(string: "lore://reset-password#access_token=a%2Bb%3D&refresh_token=r%2Fs")!
        XCTAssertEqual(PasswordResetLink.parse(url), .tokens(access: "a+b=", refresh: "r/s"))
    }

    func testExpiredLinkErrorIsReadable() {
        let url = URL(string: "lore://reset-password?error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired")!
        XCTAssertEqual(PasswordResetLink.parse(url), .error("Email link is invalid or has expired"))
    }

    func testErrorWinsOverTokens() {
        let url = URL(string: "lore://reset-password#access_token=a&refresh_token=r&error_description=nope")!
        XCTAssertEqual(PasswordResetLink.parse(url), .error("nope"))
    }

    func testMissingRefreshTokenIsIgnored() {
        XCTAssertEqual(PasswordResetLink.parse(URL(string: "lore://reset-password#access_token=a")!), .ignore)
        XCTAssertEqual(PasswordResetLink.parse(URL(string: "lore://reset-password")!), .ignore)
    }
}
