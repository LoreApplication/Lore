import XCTest
@testable import LoreCore

/// BB-20: the Feed's Invite opened the share sheet even when the invite code hadn't loaded, so
/// the text carried a bare link with no code, which can't connect the friend. Every Invite button
/// now goes through `inviteShareAction`, as Find Friends already guarded.
final class InviteShareActionTests: XCTestCase {

    func testNoCodeSaysSoAndSharesNothing() {
        XCTAssertEqual(inviteShareAction(code: nil), .failed("Couldn't load your invite code. Try again."))
        XCTAssertEqual(inviteShareAction(code: nil), .failed(inviteCodeMissingMessage))
    }

    func testEmptyOrBlankCodeCountsAsNoCode() {
        XCTAssertEqual(inviteShareAction(code: ""), .failed(inviteCodeMissingMessage))
        XCTAssertEqual(inviteShareAction(code: "  \n"), .failed(inviteCodeMissingMessage))
    }

    func testACodeSharesTheMessageWithTheCodeInItsLink() {
        let action = inviteShareAction(code: "AB12CD")
        XCTAssertEqual(action, .share(message: Invite.message(code: "AB12CD")))
        guard case .share(let message) = action else { return XCTFail("expected a share") }
        XCTAssertTrue(message.contains("Tap my link to join:"))
        XCTAssertFalse(message.lowercased().contains("invite code"))
        XCTAssertTrue(message.contains(Invite.link(code: "AB12CD")))
    }

    func testTheSharedLinkIsNeverTheBarePage() {
        for code in [nil, "", " ", "AB12CD"] as [String?] {
            if case .share(let message) = inviteShareAction(code: code) {
                XCTAssertFalse(message.hasSuffix(Invite.baseURL), "a link with no code: \(String(describing: code))")
            }
        }
    }

    func testSurroundingSpaceIsTrimmed() {
        XCTAssertEqual(inviteShareAction(code: " AB12CD "), .share(message: Invite.message(code: "AB12CD")))
    }
}
