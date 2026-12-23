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

    // MARK: An invite link for someone who has an account

    func testAnInviteLetsYouGoToLogIn() {
        XCTAssertTrue(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: true, opened: false), "opened from the link")
        XCTAssertFalse(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: true, opened: true),
                       "Log in was tapped: its form coming up doesn't go back to Sign up")
        XCTAssertTrue(AccountForm.inviteOpensSignUp(code: "AB12CD", appeared: false, opened: true), "a link tapped since")
        XCTAssertFalse(AccountForm.inviteOpensSignUp(code: " ", appeared: true, opened: false))
    }
}
