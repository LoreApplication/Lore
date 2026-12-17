import XCTest
@testable import LoreCore

/// Reading `own_people` (your own People tab) as the server sends it
/// (supabase/migrations/20261217151000_own_people.sql). Offline: JSON only.
final class OwnPeopleTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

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
