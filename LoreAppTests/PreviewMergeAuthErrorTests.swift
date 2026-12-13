import XCTest
@testable import LoreApp

/// The #146 + #147 overlap, as the UI preview (#141) merges them. #146 rewrites an Auth error's
/// text into a plain sentence before it reaches `Err`; #147 recognizes "already registered" by
/// code, or by text for servers that send no code. Both must still hold together.
final class PreviewMergeAuthErrorTests: XCTestCase {
    typealias Err = SupabaseAPI.Err

    func testRewrittenAlreadyRegisteredSentenceStillCountsAsAlreadyRegistered() {
        // An old server: no code, so #146's rewrite of "User already registered" is all there is.
        let body = Data(#"{"msg":"User already registered"}"#.utf8)
        let message = SupabaseAPI.errorMessage(path: "/auth/v1/signup", status: 400, body: body)
        XCTAssertEqual(message, "There's already an account with that email. Try logging in.")
        XCTAssertTrue(Err.http(status: 400, code: nil, message: message).isUserAlreadyRegistered)
    }

    func testOtherAuthSentencesAreNotAlreadyRegistered() {
        XCTAssertFalse(Err.http(status: 400, code: nil, message: "That email and password don't match.")
            .isUserAlreadyRegistered)
        XCTAssertFalse(Err.http(status: 400, code: nil, message: accountAlreadyExistsMessage).isUserAlreadyRegistered)
    }
}
