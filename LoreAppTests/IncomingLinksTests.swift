import XCTest
import LoreCore
@testable import LoreApp

/// Universal Links and the deferred invite, app side (`IncomingLinks`). The parsing and the
/// once-only rules are tested in LoreCore (`UniversalInviteLinkTests`).
final class IncomingLinksTests: XCTestCase {

    func testOnlyTheInvitePageIsHandledAsAWebLink() throws {
        XCTAssertFalse(IncomingLinks.isUnhandledWebLink(try XCTUnwrap(URL(string: Invite.link(code: "ABC")))))
        XCTAssertFalse(IncomingLinks.isUnhandledWebLink(
            try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=0de00000-0000-4000-8000-000000000001"))))
        XCTAssertFalse(IncomingLinks.isUnhandledWebLink(try XCTUnwrap(URL(string: "lore://invite/ABC"))))
        XCTAssertFalse(IncomingLinks.isUnhandledWebLink(try XCTUnwrap(URL(string: "lore://night/x"))))
        for s in ["https://example.com/Lore/invite.html?code=ABC",
                  "https://loreapplication.github.io/Lore/privacy.html",
                  "http://loreapplication.github.io/Lore/invite.html?code=ABC"] {
            XCTAssertTrue(IncomingLinks.isUnhandledWebLink(try XCTUnwrap(URL(string: s))), s)
        }
    }

    /// The reset page is checked before this, so it never reaches the invite handling.
    func testTheResetPageIsStillAResetLink() throws {
        XCTAssertTrue(PasswordResetLink.isResetLink(try XCTUnwrap(URL(string: PasswordResetLink.webLink + "?code=abc"))))
    }

    func testTheSameLinkHandedOverTwiceIsHandledOnce() throws {
        let url = try XCTUnwrap(URL(string: Invite.link(code: "T" + UUID().uuidString.prefix(8))))
        XCTAssertTrue(IncomingLinks.isNew(url))
        XCTAssertFalse(IncomingLinks.isNew(url))
    }

    /// A paste prompt would sit over simulator tests and screenshots, so tests never get one, and
    /// the once-only check isn't used up by them either.
    func testTestsNeverLookAtThePasteboard() async throws {
        XCTAssertFalse(IncomingLinks.pasteboardCheckAllowed)
        let suite = "IncomingLinksTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let found = await IncomingLinks.deferredInvite(signedIn: false, store: DeferredInvite(defaults: defaults))
        XCTAssertNil(found)
        XCTAssertFalse(defaults.bool(forKey: DeferredInvite.checkedKey))
    }
}
