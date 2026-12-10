import XCTest
@testable import LoreCore

/// `Invite` builds every invite text the app sends (share sheet and Messages).
/// Expected links are built from `Invite.baseURL` rather than spelled out, so these
/// tests check how the link and message are put together, not which domain hosts the page.
final class InviteTests: XCTestCase {

    func testLinkWithoutCodeIsTheBareInvitePage() {
        XCTAssertEqual(Invite.link(code: nil), Invite.baseURL)
        XCTAssertEqual(Invite.link(code: ""), Invite.baseURL)
        XCTAssertFalse(Invite.baseURL.contains("?"), "the bare page carries no query")
    }

    func testLinkCarriesTheCode() {
        XCTAssertEqual(Invite.link(code: "AB12CD"), Invite.baseURL + "?code=AB12CD")
    }

    /// `LoreApp.handleInvite` reads the `code` query item back out of the link.
    func testCodeRoundTripsThroughTheLink() throws {
        let url = try XCTUnwrap(URL(string: Invite.link(code: "AB12CD")))
        let base = try XCTUnwrap(URL(string: Invite.baseURL))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, base.host)
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(comps.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value, "AB12CD")
    }

    func testMessageWithCodeSpellsItOutAndEndsWithTheLink() {
        let message = Invite.message(code: "AB12CD")
        XCTAssertEqual(message, """
        Join me on Lore — log your nights out and see your friends' too.

        Sign up with my invite code: AB12CD
        \(Invite.link(code: "AB12CD"))
        """)
    }

    func testMessageWithoutCodeHasNoCodeLine() {
        for code in [nil, ""] as [String?] {
            let message = Invite.message(code: code)
            XCTAssertFalse(message.contains("invite code"), String(describing: code))
            XCTAssertEqual(message.components(separatedBy: "\n").last, Invite.baseURL)
            XCTAssertTrue(message.hasPrefix("Join me on Lore"))
        }
    }
}
