import XCTest
import LoreCore
@testable import LoreApp

/// The app's call for your own People tab (no view uses it yet): `own_people`
/// (supabase/migrations/20261217151000_own_people.sql). Network calls go to `StubNetwork`
/// (SessionExpiryTests.swift); nothing leaves the test.
@MainActor
final class OwnPeopleAPITests: XCTestCase {

    private var session: TestSession!
    private let me = "0de00000-0000-4000-8000-0000000000e0"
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
        XCTAssertTrue(StubNetwork.requests.isEmpty)
    }
}
