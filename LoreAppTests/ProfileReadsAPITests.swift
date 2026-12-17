import XCTest
import LoreCore
@testable import LoreApp

/// The app's calls for the three profile reads (no view uses them yet): `profile_mutuals`,
/// `friend_city_rank` and `own_people` (supabase/migrations/20261217150000_profile_reads.sql and
/// 20261217151000_own_people.sql). Network calls go to `StubNetwork` (SessionExpiryTests.swift);
/// nothing leaves the test.
@MainActor
final class ProfileReadsAPITests: XCTestCase {

    private var session: TestSession!
    private let me = "0de00000-0000-4000-8000-0000000000e0"
    private let ben = "0de00000-0000-4000-8000-0000000000e1"
    private let dante = "0de00000-0000-4000-8000-0000000000e2"
    private let blocked = "0de00000-0000-4000-8000-0000000000e3"

    override func setUp() async throws {
        session = .signedIn(me)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private func serve(_ path: String, status: Int = 200, body: String) {
        StubNetwork.start { rq in
            if rq.url?.path == path { return (status, body) }
            return (204, "")
        }
    }

    private func sent(_ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.path == path }
    }

    // MARK: profile_mutuals

    private var mutualsReply: String {
        """
        {"user_id": "\(ben)", "people": [
          {"user_id": "\(dante)", "username": "dante.r", "display_name": "Dante Russo", "avatar_url": null,
           "nights_with_you": 2, "nights_with_them": 1},
          {"user_id": "\(blocked)", "username": "gone", "display_name": null, "avatar_url": null,
           "nights_with_you": 1, "nights_with_them": 1}
        ], "total": 4}
        """
    }

    func testMutualsAsksForThatProfileAndReadsTheAnswer() async throws {
        serve("/rest/v1/rpc/profile_mutuals", body: mutualsReply)
        let answer = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben, limit: 2)
        let m = try XCTUnwrap(answer)
        XCTAssertEqual(m.people.map(\.shownName), ["Dante Russo", "gone"])
        XCTAssertEqual(m.total, 4)
        let rq = try XCTUnwrap(sent("/rest/v1/rpc/profile_mutuals").first)
        XCTAssertEqual(rq.method, "POST")
        let body = try XCTUnwrap(rq.json as? [String: Any])
        XCTAssertEqual(body["p_user"] as? String, ben)
        XCTAssertEqual(body["p_limit"] as? Int, 2)
    }

    /// Someone blocked on this phone (not yet in the server's answer) doesn't show.
    func testMutualsLeaveOutSomeoneBlockedOnThisPhone() async throws {
        UserDefaults.standard.set([blocked], forKey: "sb.blocked")
        serve("/rest/v1/rpc/profile_mutuals", body: mutualsReply)
        let answer = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben)
        let m = try XCTUnwrap(answer)
        XCTAssertEqual(m.people.map(\.userId), [dante])
        XCTAssertEqual(m.total, 3)
    }

    func testMutualsLimitIsClamped() async throws {
        serve("/rest/v1/rpc/profile_mutuals", body: mutualsReply)
        _ = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben, limit: 50)
        let body = try XCTUnwrap(sent("/rest/v1/rpc/profile_mutuals").first?.json as? [String: Any])
        XCTAssertEqual(body["p_limit"] as? Int, 10)
    }

    /// Null (a profile you can't see): nothing to show, not an error.
    func testMutualsNullIsNil() async throws {
        serve("/rest/v1/rpc/profile_mutuals", body: "null")
        let answer = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben)
        XCTAssertNil(answer)
    }

    /// Your own profile has no mutuals line: no request at all.
    func testMutualsOnYourOwnProfileSendNothing() async throws {
        serve("/rest/v1/rpc/profile_mutuals", body: mutualsReply)
        let answer = try await SupabaseAPI.shared.fetchProfileMutuals(userId: me.uppercased())
        XCTAssertNil(answer)
        XCTAssertTrue(sent("/rest/v1/rpc/profile_mutuals").isEmpty)
    }

    /// The function isn't on the server yet: the caller sees an error (and shows no line).
    func testMutualsMissingFunctionThrows() async {
        serve("/rest/v1/rpc/profile_mutuals", status: 404,
              body: #"{"code":"PGRST202","message":"Could not find the function"}"#)
        do {
            _ = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben)
            XCTFail("expected an error")
        } catch {}
    }

    // MARK: friend_city_rank

    func testFriendCityRankReadsTheBucket() async throws {
        serve("/rest/v1/rpc/friend_city_rank", body: #"[{"bucket":30}]"#)
        let rank = await SupabaseAPI.shared.fetchFriendCityRank(userId: ben)
        XCTAssertEqual(rank, .answered(.top30))
        let body = try XCTUnwrap(sent("/rest/v1/rpc/friend_city_rank").first?.json as? [String: Any])
        XCTAssertEqual(body["p_user"] as? String, ben)
    }

    func testFriendCityRankNoRowHidesIt() async {
        serve("/rest/v1/rpc/friend_city_rank", body: "[]")
        let rank = await SupabaseAPI.shared.fetchFriendCityRank(userId: ben)
        XCTAssertEqual(rank, .answered(nil))
    }

    func testFriendCityRankErrorIsNoNews() async {
        serve("/rest/v1/rpc/friend_city_rank", status: 503, body: #"{"message":"upstream unavailable"}"#)
        let failed = await SupabaseAPI.shared.fetchFriendCityRank(userId: ben)
        XCTAssertEqual(failed, .failed)
        StubNetwork.stop()
        serve("/rest/v1/rpc/friend_city_rank", body: "<html>Sign in to Wi-Fi</html>")
        let portal = await SupabaseAPI.shared.fetchFriendCityRank(userId: ben)
        XCTAssertEqual(portal, .failed)
    }

    func testFriendCityRankBadIdSendsNothing() async {
        serve("/rest/v1/rpc/friend_city_rank", body: #"[{"bucket":30}]"#)
        let rank = await SupabaseAPI.shared.fetchFriendCityRank(userId: "not-a-uuid")
        XCTAssertEqual(rank, .answered(nil))
        XCTAssertTrue(sent("/rest/v1/rpc/friend_city_rank").isEmpty)
    }

    // MARK: own_people

    private var ownReply: String {
        """
        {"user_id": "\(me)",
         "lore": [{"user_id": "\(dante)", "username": "dante.r", "display_name": "Dante", "avatar_url": null,
                   "nights_together": 2, "last_night_at": "2026-12-12"},
                  {"user_id": "\(blocked)", "username": "gone", "nights_together": 1, "last_night_at": "2026-12-01"}],
         "not_on_lore": [{"name": "Maya", "nights_together": 2, "last_night_at": "2026-12-15", "can_resend": true,
                          "invite_token": "0123456789abcdef0123456789abcdef",
                          "invite_night_id": "0de00000-0000-4000-8000-0000000000f1"},
                         {"name": "Theo", "nights_together": 1, "last_night_at": "2026-12-10", "can_resend": false,
                          "invite_token": null, "invite_night_id": null}]}
        """
    }

    func testOwnPeopleAsksForYourselfAndReadsBothLists() async throws {
        UserDefaults.standard.set([blocked], forKey: "sb.blocked")
        serve("/rest/v1/rpc/own_people", body: ownReply)
        let answer = try await SupabaseAPI.shared.fetchOwnPeople()
        let p = try XCTUnwrap(answer)
        XCTAssertEqual(p.lore.map(\.shownName), ["Dante"], "someone blocked on this phone is left out")
        XCTAssertEqual(p.notOnLore.map(\.name), ["Maya", "Theo"])
        XCTAssertTrue(p.notOnLore[0].canResend)
        XCTAssertFalse(p.notOnLore[1].canResend)
        let body = try XCTUnwrap(sent("/rest/v1/rpc/own_people").first?.json as? [String: Any])
        XCTAssertEqual(body["p_user"] as? String, me, "always your own id")
    }

    func testOwnPeopleNullIsNil() async throws {
        serve("/rest/v1/rpc/own_people", body: "null")
        let answer = try await SupabaseAPI.shared.fetchOwnPeople()
        XCTAssertNil(answer)
    }

    func testOwnPeopleMissingFunctionThrows() async {
        serve("/rest/v1/rpc/own_people", status: 404,
              body: #"{"code":"PGRST202","message":"Could not find the function"}"#)
        do {
            _ = try await SupabaseAPI.shared.fetchOwnPeople()
            XCTFail("expected an error")
        } catch {}
    }

    func testSignedOutSendsNothing() async throws {
        session.end()
        session = .begin()
        serve("/rest/v1/rpc/own_people", body: ownReply)
        let own = try await SupabaseAPI.shared.fetchOwnPeople()
        XCTAssertNil(own)
        let mutuals = try await SupabaseAPI.shared.fetchProfileMutuals(userId: ben)
        XCTAssertNil(mutuals)
        let rank = await SupabaseAPI.shared.fetchFriendCityRank(userId: ben)
        XCTAssertEqual(rank, .answered(nil))
        XCTAssertTrue(StubNetwork.requests.isEmpty)
    }
}
