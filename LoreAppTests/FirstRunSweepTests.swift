import XCTest
import LoreCore
@testable import LoreApp

/// First run and accounts: regressions from the sweep before launch.
@MainActor
final class FirstRunSweepTests: XCTestCase {
    private let uid = "71717171-7171-4171-8171-717171717171"

    // MARK: The name typed at sign-up

    /// Signing up with the email and password of an account that's already there logs in to it. The
    /// name step then wrote over that account's name and emptied its bio and tags.
    func testTheTypedNameNeverReplacesAnExistingProfile() async throws {
        let session = TestSession.signedIn(uid, also: ["lore.firstRunName.\(uid)", "lore.firstRunName.unsent.\(uid)"])
        defer { SignUpStub.stop(); session.end() }
        SignUpStub.start { _ in (204, "") }
        FirstRunName.keep("Maya")
        await FirstRunName.send()

        let write = try XCTUnwrap(SignUpStub.requests.first { $0.method == "PATCH" && $0.path == "/rest/v1/users" })
        XCTAssertTrue(write.query.contains("display_name=is.null"), "only an account with no name takes it")
        XCTAssertTrue(write.body.contains("Maya"))
        XCTAssertFalse(write.body.contains("bio"))
        XCTAssertFalse(write.body.contains("taste_tags"))
    }

    /// One try was all it got: offline just then, friends saw the username for good.
    func testANameThatDidNotSendIsSentLater() async {
        let session = TestSession.signedIn(uid, also: ["lore.firstRunName.\(uid)", "lore.firstRunName.unsent.\(uid)"])
        defer { session.end() }
        FirstRunName.keep("Maya")
        await FirstRunName.send { _ in throw URLError(.notConnectedToInternet) }
        var sent: [String] = []
        await FirstRunName.send { sent.append($0) }
        await FirstRunName.send { sent.append($0) }
        XCTAssertEqual(sent, ["Maya"], "sent once it can be, and only once")
    }

    // MARK: The username

    /// Nobody has "@al": it's too short to be one.
    func testATwoLetterNameIsNotCalledTaken() async {
        let m = FirstRunHandleModel(pause: 0) { _ in true }
        m.nameChanged("Al")
        await m.settle()
        XCTAssertEqual(m.handle, "al.nyc")
        XCTAssertEqual(m.state, .free(insteadOf: nil))
    }

    /// Someone took it between the two pages. Back on this one it still said "@maya is yours", and
    /// Continue led to the same no.
    func testGoingBackToChangeATakenUsernameAsksAgain() async {
        var taken: Set<String> = []
        let m = FirstRunHandleModel(pause: 0) { !taken.contains($0) }
        m.nameChanged("Maya")
        await m.settle()
        XCTAssertEqual(m.state, .free(insteadOf: nil))
        taken = ["maya"]
        m.recheck()
        XCTAssertFalse(m.state.canContinue)
        await m.settle()
        XCTAssertEqual(m.state, .taken)
        XCTAssertFalse(m.suggestions.isEmpty)
    }

    // MARK: Your nights

    private struct NoPhotos: ImportPhotoReading {
        let access = ImportAccess.allowed
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { [] }
    }

    func testNoWayBackOnceTheNightsAreAdded() async {
        let m = FirstRunNightsModel(photos: NoPhotos(), store: FoundNightsStore(userId: { nil }), tick: 0)
        XCTAssertTrue(m.canGoBack)
        await m.find()
        XCTAssertTrue(m.canGoBack)
        m.addAll()
        XCTAssertFalse(m.canGoBack, "step 4 is a moment away")
    }

    // MARK: Links that wait for first run

    /// iOS closed Lore partway through first run: the night came back without its share token, so
    /// "Ask Noah to add you" was gone, and a friend's plan didn't come back at all.
    func testANightsShareTokenAndAPlanSurviveLoreClosing() throws {
        let session = TestSession.begin(also: [HeldNight.key, HeldNight.planSlot])
        defer { session.end() }
        let night = "6b1f0000-0000-4000-8000-000000000001", token = "0123456789abcdef0123456789abcdef"
        let before = AuthModel()
        before.holdLink(try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(night)&code=NOAH9&s=\(token)")))
        before.pendingPlanToken = "plan-token"

        let after = AuthModel()
        after.restoreHeldNight()
        XCTAssertEqual(after.pendingNightId, night)
        XCTAssertEqual(after.shareToken(forNight: night), token)
        XCTAssertEqual(after.pendingPlanToken, "plan-token")
        XCTAssertEqual(HeldNight().shareToken(), token, "and it is kept again, for the next time")

        after.pendingNightId = nil
        after.pendingPlanToken = nil
        XCTAssertNil(HeldNight().current())
        XCTAssertNil(HeldNight(slot: HeldNight.planSlot).current())
    }

    // MARK: Delete account

    func testDeletingAnAccountDoesNotPlayTheIntro() throws {
        let suite = "FirstRunSweepTests.delete"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AuthModel.markNotANewInstall(defaults: defaults)
        XCTAssertFalse(FirstRunIntro.shows(hasHadAccount: AccountOnThisPhone(defaults: defaults).hasHadAccount,
                                           watched: defaults.bool(forKey: FirstRunIntroStore.key)))
        XCTAssertFalse(DeferredInvite(defaults: defaults).pasteboardCheckDue(signedIn: false))
    }

    // MARK: An invite link for someone who has an account

    func testAnInviteLetsYouGoToLogIn() {
        XCTAssertTrue(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: true, opened: false), "opened from the link")
        XCTAssertFalse(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: true, opened: true),
                       "Log in was tapped: its form coming up doesn't go back to Sign up")
        XCTAssertTrue(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: false, opened: true), "a link tapped since")
        XCTAssertFalse(AccountForm.inviteOpensSignUp(code: " ", appeared: true, opened: false))
    }
}
