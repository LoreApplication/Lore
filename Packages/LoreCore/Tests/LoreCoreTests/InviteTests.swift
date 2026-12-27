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

    func testMessageWithCodePointsAtTheLinkAndEndsWithIt() {
        let message = Invite.message(code: "AB12CD")
        XCTAssertEqual(message, """
        Join me on Lore — log your nights out and see your friends' too.

        Tap my link to join:
        \(Invite.link(code: "AB12CD"))
        """)
    }

    func testMessageNeverAsksForAnInviteCodeButTheLinkCarriesIt() {
        let message = Invite.message(code: "AB12CD")
        XCTAssertFalse(message.lowercased().contains("invite code"))
        XCTAssertTrue(message.hasSuffix(Invite.baseURL + "?code=AB12CD"))
    }

    func testMessageWithoutCodeHasNoCodeLine() {
        for code in [nil, ""] as [String?] {
            let message = Invite.message(code: code)
            XCTAssertFalse(message.lowercased().contains("invite code"), String(describing: code))
            XCTAssertFalse(message.contains("Tap my link"), String(describing: code))
            XCTAssertEqual(message.components(separatedBy: "\n").last, Invite.baseURL)
            XCTAssertTrue(message.hasPrefix("Join me on Lore"))
        }
    }

    // MARK: A plain invite, opened by someone who has Lore

    func testThePlainLinkSaysWhoSentIt() throws {
        let link = Invite.link(code: "AB12CD", username: "noah_b.1")
        XCTAssertEqual(link, Invite.baseURL + "?code=AB12CD#user=noah_b.1")
        XCTAssertTrue(Invite.message(code: "AB12CD", username: "noah").hasSuffix("?code=AB12CD#user=noah"))
        XCTAssertEqual(PlainInvite.from(try XCTUnwrap(URL(string: link))), PlainInvite(code: "AB12CD", username: "noah_b.1"))
        XCTAssertEqual(InviteLink.parse(pasted: "Tap my link: \(link)")?.code, "AB12CD", "still an invite when pasted")
        for bad in ["", "no ah", "a&b", "<b>", String(repeating: "a", count: 41)] {
            XCTAssertEqual(Invite.link(code: "AB12CD", username: bad), Invite.link(code: "AB12CD"), bad)
        }
    }

    func testPlainInviteReadsOnlyInvitesWithNoNight() throws {
        func read(_ s: String) throws -> PlainInvite? { PlainInvite.from(try XCTUnwrap(URL(string: s))) }
        let base = Invite.baseURL
        XCTAssertEqual(try read("lore://invite/ab12cd"), PlainInvite(code: "AB12CD", username: nil))
        XCTAssertEqual(try read(base + "?code=AB12CD#user=a%20b"), PlainInvite(code: "AB12CD", username: nil))
        XCTAssertNil(try read(base))
        XCTAssertNil(try read(base + "?code=AB12CD&t=0123456789abcdef0123456789abcdef"))
        XCTAssertNil(try read(base + "?code=AB12CD&night=6b1f0000-0000-4000-8000-000000000001"))
    }

    func testYourOwnLinkIsYours() {
        let invite = PlainInvite(code: "AB12CD", username: "Noah")
        XCTAssertTrue(invite.isFrom(code: nil, username: "noah"))
        XCTAssertTrue(invite.isFrom(code: "ab12cd", username: "sam"))
        XCTAssertFalse(invite.isFrom(code: "ZZ99", username: "sam"))
        XCTAssertFalse(PlainInvite(code: "AB12CD", username: nil).isFrom(code: nil, username: nil))
    }

    func testTheClipSaysWhoAPlainInviteIsFrom() {
        XCTAssertEqual(ClipCopy.inviteTitle(from: "noah"), "@noah invited you to Lore")
        XCTAssertEqual(ClipCopy.inviteTitle(from: nil), "You're invited to Lore")
    }
}
