import XCTest
@testable import LoreCore

final class InviteLinkTests: XCTestCase {

    func testLinkCarriesTheCode() {
        XCTAssertEqual(Invite.link(code: "ABC"),
                       "https://loreapplication.github.io/Lore/invite.html?code=ABC")
    }

    func testMissingCodeFallsBackToTheInvitePage() {
        XCTAssertEqual(Invite.link(code: nil), Invite.baseURL)
        XCTAssertEqual(Invite.link(code: ""), Invite.baseURL)
        XCTAssertEqual(Invite.baseURL, "https://loreapplication.github.io/Lore/invite.html")
    }

    func testMessageSpellsOutTheCodeAndLinksIt() {
        let message = Invite.message(code: "ABC")
        XCTAssertTrue(message.contains("ABC"))
        XCTAssertTrue(message.contains(Invite.link(code: "ABC")))
    }

    func testLinkIsNotTheOldDomain() {
        XCTAssertFalse(Invite.link(code: "ABC").contains("lore.app/"))
    }
}
