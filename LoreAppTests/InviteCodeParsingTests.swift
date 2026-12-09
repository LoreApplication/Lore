import XCTest
@testable import LoreApp

/// `Invite.code(from:)` reads the invite code out of every kind of link that opens Lore.
final class InviteCodeParsingTests: XCTestCase {
    private func code(_ s: String) -> String? { Invite.code(from: URL(string: s)!) }

    func testAppLinkPath() {
        XCTAssertEqual(code("lore://invite/ABCDEFGHJKLMNPQRSTUV"), "ABCDEFGHJKLMNPQRSTUV")
    }

    func testAppLinkIsCaseInsensitive() {
        XCTAssertEqual(code("lore://INVITE/abcdef"), "ABCDEF")
    }

    func testAppLinkQuery() {
        XCTAssertEqual(code("lore://invite?code=abc234"), "ABC234")
    }

    func testWebInvitePage() {
        XCTAssertEqual(code("https://loreapplication.github.io/Lore/invite.html?code=xyz789"), "XYZ789")
    }

    func testBareInviteLinkHasNoCode() {
        // Regression: "/" was taken as the code and prefilled into signup.
        XCTAssertNil(code("lore://invite/"))
        XCTAssertNil(code("lore://invite"))
    }

    func testTrailingSlashFallsBackToTheQuery() {
        // Regression: "/" won over a real ?code=.
        XCTAssertEqual(code("lore://invite/?code=abc234"), "ABC234")
    }

    func testEmptyAndBlankQueryHaveNoCode() {
        XCTAssertNil(code("https://loreapplication.github.io/Lore/invite.html?code="))
        XCTAssertNil(code("https://loreapplication.github.io/Lore/invite.html?code=%20%20"))
    }

    func testLinkWithoutACodeHasNone() {
        XCTAssertNil(code("https://loreapplication.github.io/Lore/"))
        XCTAssertNil(code("lore://somewhere/else"))
    }

    func testRoundTripsWhatInviteLinkBuilds() {
        let link = Invite.link(code: "ABCDEFGHJKLMNPQRSTUV")
        XCTAssertEqual(Invite.code(from: URL(string: link)!), "ABCDEFGHJKLMNPQRSTUV")
    }
}
