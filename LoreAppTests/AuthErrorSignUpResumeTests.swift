import XCTest
@testable import LoreApp

/// BB-2 meets BB-1. BB-2 rewrites an Auth error's text into a plain sentence before it reaches
/// `Err`; BB-1's sign-up resume recognizes "already registered" by code, or by text for servers
/// that send no code. Regression: without the rewritten sentence in `isUserAlreadyRegistered`,
/// a codeless "User already registered" was no longer seen as an existing login.
final class AuthErrorSignUpResumeTests: XCTestCase {
    typealias Err = SupabaseAPI.Err

    func testRewrittenAlreadyRegisteredSentenceStillCountsAsAlreadyRegistered() {
        // An old server: no code, so BB-2's rewrite of "User already registered" is all there is.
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
