import XCTest
@testable import LoreApp

final class FriendProfilesTests: XCTestCase {

    // MARK: request_follow's answer

    func testFollowingAndRequestedAreRead() {
        XCTAssertEqual(followState(fromRPCBody: Data("\"following\"".utf8)), .following)
        XCTAssertEqual(followState(fromRPCBody: Data("\"requested\"".utf8)), .requested)
    }

    func testAnythingElseIsNotGuessed() {
        for raw in ["", "null", "true", "\"none\"", "\"Following\"", "{}", "[\"following\"]"] {
            XCTAssertNil(followState(fromRPCBody: Data(raw.utf8)), raw)
        }
    }

    // MARK: Telling "not applied yet" from a real failure

    func testMissingFunctionCodes() {
        typealias Err = SupabaseAPI.Err
        XCTAssertTrue(Err.http(status: 404, code: "PGRST202", message: "").isMissingFunction)
        XCTAssertTrue(Err.http(status: 404, code: "42883", message: "").isMissingFunction)
        // A private account refusing a direct follow is not "the function is missing".
        XCTAssertFalse(Err.http(status: 403, code: "42501", message: "").isMissingFunction)
        XCTAssertFalse(Err.http(status: 400, code: "LORE2", message: "").isMissingFunction)
        XCTAssertFalse(Err.http(status: 500, code: nil, message: "").isMissingFunction)
        XCTAssertFalse(Err.api("PGRST202").isMissingFunction)
    }

    // MARK: friend_profile rows

    private func profile(_ json: String) throws -> SBFriendProfile {
        try JSONDecoder().decode(SBFriendProfile.self, from: Data(json.utf8))
    }

    func testFullRowDecodes() throws {
        let p = try profile("""
        {"id":"A","username":"ada","display_name":"Ada","avatar_url":null,"bio":"Out late",
         "taste_tags":["dive bars","tacos"],"is_private":true,
         "i_follow":false,"i_requested":true,"requested_me":true}
        """)
        XCTAssertEqual(p.username, "ada")
        XCTAssertEqual(p.displayName, "Ada")
        XCTAssertNil(p.avatarUrl)
        XCTAssertEqual(p.bio, "Out late")
        XCTAssertEqual(p.tasteTags, ["dive bars", "tacos"])
        XCTAssertTrue(p.isPrivate)
        XCTAssertTrue(p.requestedMe)
        XCTAssertEqual(p.state, .requested)
    }

    func testMissingOrOddFieldsDoNotLoseTheProfile() throws {
        let bare = try profile(#"{"id":"A","username":"ada"}"#)
        XCTAssertEqual(bare.tasteTags, [])
        XCTAssertFalse(bare.isPrivate)
        XCTAssertEqual(bare.state, .none)

        let odd = try profile(#"{"id":"A","username":"ada","taste_tags":{"a":1},"is_private":null}"#)
        XCTAssertEqual(odd.tasteTags, [])
        XCTAssertFalse(odd.isPrivate)
    }

    func testFollowingWinsOverAStaleRequest() throws {
        let p = try profile(#"{"id":"A","username":"ada","i_follow":true,"i_requested":true}"#)
        XCTAssertEqual(p.state, .following)
    }

    func testARowWithoutAUsernameIsRejected() {
        XCTAssertThrowsError(try profile(#"{"id":"A"}"#))
    }
}
