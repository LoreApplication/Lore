import XCTest
import LoreCore
@testable import LoreApp

/// Launch bug bash: an invite's code, night card and claim notice belong to the person who
/// opened the link. Log out used to keep them, so the login screen opened on a filled-in Sign up
/// with the last person's invite code, and a claim notice could reach the next account.
@MainActor
final class InviteStateSignOutTests: XCTestCase {
    private var session: TestSession!
    private let uid = "51515151-5151-4151-8151-515151515151"
    private let token = "0123456789abcdef0123456789abcdef"

    override func setUp() async throws {
        session = TestSession.begin()
    }

    override func tearDown() async throws {
        session.end()
    }

    private func inviteURL() throws -> URL {
        try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)"
                                  + "#from=Noah&title=Friday%20out"))
    }

    func testSignedOutALinkFillsSignUp() throws {
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)
        auth.holdLink(try inviteURL())
        XCTAssertEqual(auth.pendingInviteCode, "AB12CD")
        XCTAssertEqual(auth.pendingInviteNight?.title, "Friday out")
    }

    func testSignedInAnInviteLinkDoesNotWaitOnTheLoginScreen() async throws {
        session.signIn(uid)
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)
        auth.holdLink(try inviteURL())
        XCTAssertEqual(auth.pendingInviteCode, "")
        XCTAssertNil(auth.pendingInviteNight)
    }

    func testLogOutForgetsTheInviteAndTheClaimNotice() async throws {
        session.signIn(uid)
        let auth = AuthModel()
        auth.pendingInviteCode = "AB12CD"
        auth.claimedNightNotice = "You were added to Friday out"
        auth.claimedNightId = "44444444-4444-4444-8444-444444444444"
        auth.pendingNightId = "44444444-4444-4444-8444-444444444444"
        await auth.logOut()
        XCTAssertEqual(auth.pendingInviteCode, "")
        XCTAssertNil(auth.pendingInviteNight)
        XCTAssertNil(auth.claimedNightNotice)
        XCTAssertNil(auth.claimedNightId)
        XCTAssertNil(auth.pendingNightId)
    }

    /// What was tapped but hadn't opened yet belongs to the person who tapped it: a push or an
    /// "on this day" night must not open in the next account.
    func testLogOutForgetsWhatWasAboutToOpen() async throws {
        session.signIn(uid)
        let auth = AuthModel()
        PushManager.shared.pendingRoute = .feedNight(nightId: "44444444-4444-4444-8444-444444444444")
        OnThisDayRouter.shared.nightId = "44444444-4444-4444-8444-444444444444"
        EngagementRouter.shared.logNight = "2026-12-18"
        await auth.logOut()
        XCTAssertNil(PushManager.shared.pendingRoute)
        XCTAssertNil(OnThisDayRouter.shared.nightId)
        XCTAssertNil(EngagementRouter.shared.logNight)
    }

    func testANewerInviteWithNoTitleReplacesTheLastCard() throws {
        let auth = AuthModel()
        auth.holdLink(try inviteURL())
        XCTAssertNotNil(auth.pendingInviteNight)
        // A second invite, for a private night: no title after the `#`.
        auth.holdLink(try XCTUnwrap(URL(string: "lore://invite/ZZ99?t=fedcba9876543210fedcba9876543210")))
        XCTAssertNil(auth.pendingInviteNight, "the card never names a night sign-up won't claim")
        XCTAssertEqual(auth.pendingInviteCode, "ZZ99")
    }
}
