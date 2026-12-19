import XCTest
@testable import LoreCore

/// Reading a friend's profile reads as the server sends them: `profile_mutuals` and
/// `friend_city_rank` (supabase/migrations/20261217231500_profile_mutuals_friend_city_rank.sql).
/// Offline: JSON only.
final class ProfileMutualsReadsTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

    // MARK: profile_mutuals

    static let mutualsFixture = """
    {"user_id": "0de00000-0000-4000-8000-0000000000b0",
     "people": [
       {"user_id": "0de00000-0000-4000-8000-0000000000b1", "username": "dante.r", "display_name": "Dante Russo",
        "avatar_url": null, "nights_with_you": 1, "nights_with_them": 3},
       {"user_id": "0de00000-0000-4000-8000-0000000000b2", "username": "pisellino_fan", "display_name": " ",
        "avatar_url": "https://example.invalid/b2.jpg", "nights_with_you": 2, "nights_with_them": 1}
     ],
     "total": 5}
    """

    func testDecodesMutuals() throws {
        let m = try XCTUnwrap(profileMutuals(fromRPCBody: data(Self.mutualsFixture)))
        XCTAssertEqual(m.userId, "0de00000-0000-4000-8000-0000000000b0")
        XCTAssertEqual(m.people.map(\.username), ["dante.r", "pisellino_fan"])
        XCTAssertEqual(m.people[0].shownName, "Dante Russo")
        XCTAssertEqual(m.people[0].nightsWithYou, 1)
        XCTAssertEqual(m.people[0].nightsWithThem, 3)
        XCTAssertNil(m.people[0].avatarUrl)
        XCTAssertEqual(m.people[1].shownName, "pisellino_fan", "a blank display name falls back to the username")
        XCTAssertEqual(m.people[1].avatarUrl, "https://example.invalid/b2.jpg")
        XCTAssertEqual(m.total, 5)
        XCTAssertFalse(m.isEmpty)
    }

    /// SQL null: the caller can't see that profile (or it's their own). Nothing to show.
    func testMutualsNullIsNothing() {
        XCTAssertNil(profileMutuals(fromRPCBody: data("null")))
        XCTAssertNil(profileMutuals(fromRPCBody: data("<html>captive portal</html>")))
        XCTAssertNil(profileMutuals(fromRPCBody: data(#"{"message": "function not found"}"#)))
    }

    func testMutualsEmptyAndWrapped() throws {
        let empty = try XCTUnwrap(profileMutuals(fromRPCBody: data(#"{"user_id": "x", "people": [], "total": 0}"#)))
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.total, 0)
        let wrapped = try XCTUnwrap(profileMutuals(fromRPCBody: data("[" + Self.mutualsFixture + "]")))
        XCTAssertEqual(wrapped.people.count, 2)
    }

    /// One bad person is dropped; a total under the people shown is raised to match them.
    func testMutualsTolerantDecoding() throws {
        let m = try XCTUnwrap(profileMutuals(fromRPCBody: data(#"""
        {"people": [{"username": "no_id"},
                    {"user_id": "0de00000-0000-4000-8000-0000000000b3", "nights_with_you": -2, "new_field": 1}]}
        """#)))
        XCTAssertEqual(m.people.count, 1)
        XCTAssertEqual(m.people[0].username, "")
        XCTAssertEqual(m.people[0].nightsWithYou, 0)
        XCTAssertEqual(m.people[0].nightsWithThem, 0)
        XCTAssertEqual(m.total, 1)
        XCTAssertNil(m.userId)
    }

    /// Never you, never the owner, nobody blocked on this phone, each once; total follows.
    func testMutualsShown() throws {
        let me = "0DE00000-0000-4000-8000-0000000000B9"
        let owner = "0de00000-0000-4000-8000-0000000000b0"
        let m = ProfileMutuals(userId: owner, people: [
            MutualPerson(userId: "0de00000-0000-4000-8000-0000000000b1", username: "dante.r", nightsWithYou: 1, nightsWithThem: 3),
            MutualPerson(userId: me.lowercased(), username: "me", nightsWithYou: 9, nightsWithThem: 9),
            MutualPerson(userId: owner, username: "owner", nightsWithYou: 9, nightsWithThem: 9),
            MutualPerson(userId: "0de00000-0000-4000-8000-0000000000b1", username: "dante.r", nightsWithYou: 1, nightsWithThem: 3),
            MutualPerson(userId: "0de00000-0000-4000-8000-0000000000b4", username: "blocked", nightsWithYou: 1, nightsWithThem: 1),
        ], total: 7)
        let shown = m.shown(me: me, owner: owner, excluded: { $0.hasSuffix("b4") })
        XCTAssertEqual(shown.people.map(\.username), ["dante.r"])
        XCTAssertEqual(shown.total, 3)
    }

    // MARK: friend_city_rank (the same reply as my_city_rank)

    func testFriendCityRankReadsLikeMyCityRank() {
        XCTAssertEqual(cityRankFetch(fromRPCBody: data(#"[{"bucket": 30}]"#)), .answered(.top30))
        XCTAssertEqual(cityRankFetch(fromRPCBody: data("[]")), .answered(nil), "no row: no tier to show")
        XCTAssertEqual(cityRankFetch(fromRPCBody: data("<html></html>")), .failed)
    }
}
