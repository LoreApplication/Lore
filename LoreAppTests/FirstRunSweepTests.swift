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
}
