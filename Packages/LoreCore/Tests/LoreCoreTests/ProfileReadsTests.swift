import XCTest
@testable import LoreCore

/// Reading the three profile reads as the server sends them: `profile_mutuals`,
/// `friend_city_rank` and `own_people` (supabase/migrations/20261217150000_profile_reads.sql and
/// 20261217151000_own_people.sql). Offline: JSON only.
final class ProfileReadsTests: XCTestCase {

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

    // MARK: own_people

    static let ownFixture = """
    {"user_id": "0de00000-0000-4000-8000-0000000000c0",
     "lore": [
       {"user_id": "0de00000-0000-4000-8000-0000000000c1", "username": "dante.r", "display_name": "Dante",
        "avatar_url": null, "nights_together": 2, "last_night_at": "2026-12-12"}
     ],
     "not_on_lore": [
       {"name": "Maya", "nights_together": 2, "last_night_at": "2026-12-15", "can_resend": true,
        "invite_token": "0123456789abcdef0123456789abcdef", "invite_night_id": "0de00000-0000-4000-8000-0000000000d1"},
       {"name": "the crew", "nights_together": 1, "last_night_at": null, "can_resend": false,
        "invite_token": null, "invite_night_id": null}
     ]}
    """

    func testDecodesOwnPeople() throws {
        let p = try XCTUnwrap(ownPeople(fromRPCBody: data(Self.ownFixture)))
        XCTAssertEqual(p.userId, "0de00000-0000-4000-8000-0000000000c0")
        XCTAssertEqual(p.lore.count, 1)
        XCTAssertEqual(p.lore[0].shownName, "Dante")
        XCTAssertEqual(p.lore[0].nightsTogether, 2)
        XCTAssertEqual(p.lore[0].lastNightAt, "2026-12-12")
        XCTAssertEqual(p.notOnLore.map(\.name), ["Maya", "the crew"])
        XCTAssertTrue(p.notOnLore[0].canResend)
        XCTAssertEqual(p.notOnLore[0].inviteToken, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(p.notOnLore[0].inviteNightId, "0de00000-0000-4000-8000-0000000000d1")
        XCTAssertFalse(p.notOnLore[1].canResend)
        XCTAssertNil(p.notOnLore[1].lastNightAt)
        XCTAssertEqual(p.notOnLore[1].id, "the crew")
        XCTAssertFalse(p.isEmpty)
    }

    /// Someone else's id, or signed out: the server sends null.
    func testOwnPeopleNullIsNothing() {
        XCTAssertNil(ownPeople(fromRPCBody: data("null")))
        XCTAssertNil(ownPeople(fromRPCBody: data("[]")))
        XCTAssertNil(ownPeople(fromRPCBody: data(#"{"code": "PGRST202"}"#)))
    }

    func testOwnPeopleEmpty() throws {
        let p = try XCTUnwrap(ownPeople(fromRPCBody: data(#"{"user_id": "x", "lore": [], "not_on_lore": []}"#)))
        XCTAssertTrue(p.isEmpty)
    }

    /// A blank name or a person with no id is dropped; can_resend without a token is false; names
    /// are single-spaced.
    func testOwnPeopleTolerantDecoding() throws {
        let p = try XCTUnwrap(ownPeople(fromRPCBody: data(#"""
        {"lore": [{"username": "no_id"}, {"user_id": "0de00000-0000-4000-8000-0000000000c2"}],
         "not_on_lore": [{"name": "   "}, {"name": "  Theo   Lam ", "can_resend": true}, {"nights_together": 3}]}
        """#)))
        XCTAssertEqual(p.lore.map(\.userId), ["0de00000-0000-4000-8000-0000000000c2"])
        XCTAssertEqual(p.lore[0].nightsTogether, 0)
        XCTAssertEqual(p.notOnLore.map(\.name), ["Theo Lam"])
        XCTAssertFalse(p.notOnLore[0].canResend, "nothing to re-send without a token")
    }

    func testOwnPeopleNormalized() {
        let me = "0de00000-0000-4000-8000-0000000000c0"
        let p = OwnPeople(userId: me, lore: [
            OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000c1", username: "dante.r", nightsTogether: 2),
            OwnLorePerson(userId: me.uppercased(), username: "me", nightsTogether: 9),
            OwnLorePerson(userId: "0DE00000-0000-4000-8000-0000000000C1", username: "dante.r", nightsTogether: 2),
            OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000c4", username: "blocked", nightsTogether: 1),
        ], notOnLore: [
            OwnNamedPerson(name: "Maya", nightsTogether: 2),
            OwnNamedPerson(name: "maya", nightsTogether: 1),
            OwnNamedPerson(name: "Theo", nightsTogether: 1),
        ])
        let n = p.normalized(me: me, excluded: { $0.hasSuffix("c4") })
        XCTAssertEqual(n.lore.map(\.username), ["dante.r"])
        XCTAssertEqual(n.notOnLore.map(\.name), ["Maya", "Theo"])
    }
}
