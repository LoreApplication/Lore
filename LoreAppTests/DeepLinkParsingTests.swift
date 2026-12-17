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

    private let web = PasswordResetLink.webLink

    func testTheUniversalLinkIsAResetLink() {
        XCTAssertTrue(PasswordResetLink.isResetLink(URL(string: web)!))
        XCTAssertTrue(PasswordResetLink.isResetLink(URL(string: web + "?code=abc")!))
        for s in ["http://loreapplication.github.io/Lore/reset-password.html?code=a",
                  "https://loreapplication.github.io/Lore/invite.html?code=a",
                  "https://loreapplication.github.io.evil.example/Lore/reset-password.html?code=a",
                  "https://evil.example/Lore/reset-password.html?code=a"] {
            XCTAssertFalse(PasswordResetLink.isResetLink(URL(string: s)!), s)
            XCTAssertEqual(PasswordResetLink.parse(URL(string: s)!), .ignore, s)
        }
    }

    func testTheCodeComesFromTheQuery() {
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + "?code=1c2d-3e")!), .code("1c2d-3e"))
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + "?x=1&code=a%2Bb")!), .code("a+b"))
        // The web page's "Open Lore" button.
        XCTAssertEqual(PasswordResetLink.parse(URL(string: "lore://reset-password?code=abc")!), .code("abc"))
    }

    /// M3: a live session in a link is never used, wherever it comes from.
    func testLinksWithTokensAreRejected() {
        for s in ["lore://reset-password#access_token=a&expires_in=3600&refresh_token=r&type=recovery",
                  "lore://reset-password?access_token=a&refresh_token=r",
                  "lore://reset-password#access_token=a",
                  "lore://reset-password?code=abc#access_token=a&refresh_token=r",
                  web + "#access_token=a&refresh_token=r&type=recovery"] {
            XCTAssertEqual(PasswordResetLink.parse(URL(string: s)!), .rejected, s)
        }
    }

    func testErrorsKeepNoTextFromTheLink() {
        let expired = "?error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired"
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + expired)!), .expired)
        XCTAssertEqual(PasswordResetLink.parse(URL(string: "lore://reset-password" + expired)!), .expired)
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + "#error_code=otp_expired")!), .expired)
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + "?error_description=Call+555+0100")!), .rejected)
        XCTAssertEqual(PasswordResetLink.parse(URL(string: web + "?code=abc&error=server_error")!), .rejected)
    }

    func testLinksWithNothingInThemAreIgnored() {
        for s in [web, web + "?code=", web + "?code", web + "#code=abc", "lore://reset-password"] {
            XCTAssertEqual(PasswordResetLink.parse(URL(string: s)!), .ignore, s)
        }
    }

    /// What Supabase is asked to redirect to is what the app recognises. The same address is in
    /// the dashboard and the site file (docs/password-reset.md).
    func testTheRedirectIsTheLinkTheAppOpens() throws {
        XCTAssertEqual(SupabaseAPI.passwordResetRedirect, "https://loreapplication.github.io/Lore/reset-password.html")
        XCTAssertTrue(PasswordResetLink.isResetLink(try XCTUnwrap(URL(string: SupabaseAPI.passwordResetRedirect))))
    }
}
