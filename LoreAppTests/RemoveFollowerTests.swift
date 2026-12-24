import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Who follows you, and removing one of them without blocking them. Network calls go to
/// `StubNetwork` or the fake server.
@MainActor
final class RemoveFollowerTests: XCTestCase {

    private var session: TestSession!
    private let me = "0de00000-0000-4000-8000-0000000000e0"
    private let sam = "0de00000-0000-4000-8000-0000000000e1"
    private let jess = "0de00000-0000-4000-8000-0000000000e2"
    private let theo = "0de00000-0000-4000-8000-0000000000e3"
    private let listPath = "/rest/v1/rpc/my_followers"
    private let removePath = "/rest/v1/rpc/remove_follower"

    override func setUp() async throws {
        session = .signedIn(me)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        FakeServer.uninstall()
        session.end()
    }

    private var threeFollowers: String {
        let rows = [(sam, "sam"), (jess, "jess"), (theo, "theo")].map {
            "{\"id\": \"\($0.0)\", \"username\": \"\($0.1)\", \"display_name\": null, \"avatar_url\": null, "
                + "\"followed_at\": \"2026-12-20T20:00:00Z\", \"i_follow_back\": true}"
        }
        return "[" + rows.joined(separator: ",") + "]"
    }

    private func serve(list: (Int, String), remove: (Int, String) = (200, "true")) {
        let listPath = self.listPath, removePath = self.removePath
        StubNetwork.start { rq in
            if rq.url?.path == listPath { return list }
            if rq.url?.path == removePath { return remove }
            if rq.url?.path == "/rest/v1/users" { return (200, "[{\"is_private\": true}]") }
            return (204, "")
        }
    }

    private func asked(_ path: String) -> Int { StubNetwork.requests.filter { $0.path == path }.count }

    func testTheListKeepsTheServersOrder() async {
        serve(list: (200, threeFollowers))
        let store = FollowersStore()
        XCTAssertFalse(store.isOffered, "nothing about followers before the server has answered")
        await store.load()
        XCTAssertTrue(store.isOffered)
        XCTAssertEqual(store.people?.map(\.id), [sam, jess, theo])
        XCTAssertEqual(store.isPrivate, true)
        XCTAssertNotNil(store.person(sam.uppercased()))
        XCTAssertNil(store.person(me))
    }

    /// Until the migration is applied there is no Followers list and no "Remove follower".
    func testNothingShowsWhileTheFunctionIsMissing() async {
        serve(list: (404, #"{"code":"PGRST202","message":"Could not find the function"}"#))
        let store = FollowersStore()
        await store.load()
        XCTAssertFalse(store.isOffered)
        XCTAssertFalse(store.failed)
        XCTAssertNil(store.person(sam))
    }

    func testAFailedLoadSaysSo() async {
        serve(list: (400, #"{"code":"XX000","message":"no"}"#))
        let store = FollowersStore()
        await store.load()
        XCTAssertTrue(store.isOffered)
        XCTAssertTrue(store.failed)
        XCTAssertNil(store.people)
    }

    func testRemovingSendsOnlyThem() async throws {
        serve(list: (200, threeFollowers))
        let store = FollowersStore()
        await store.load()
        let person = try XCTUnwrap(store.person(jess))
        let line = await store.remove(person)
        XCTAssertNil(line)
        XCTAssertEqual(store.people?.map(\.id), [sam, theo])
        XCTAssertNil(store.person(jess), "the menu item goes with the row")
        let sent = StubNetwork.requests.filter { $0.path == removePath }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual((sent.first?.json as? [String: Any])?["p_follower"] as? String, jess)
    }

    func testAFailurePutsTheRowBackWhereItWas() async throws {
        serve(list: (200, threeFollowers), remove: (400, #"{"code":"XX000","message":"no"}"#))
        let store = FollowersStore()
        await store.load()
        let person = try XCTUnwrap(store.person(jess))
        let line = await store.remove(person)
        XCTAssertEqual(line, FollowersCopy.failedMessage)
        XCTAssertEqual(store.people?.map(\.id), [sam, jess, theo])
    }

    /// Opening one profile after another reads the list once.
    func testProfilesShareOneRead() async {
        serve(list: (200, threeFollowers))
        let store = FollowersStore()
        await store.loadIfNeeded()
        await store.loadIfNeeded()
        XCTAssertEqual(asked(listPath), 1)
    }

    func testAnotherAccountNeverSeesThem() async {
        serve(list: (200, threeFollowers))
        let store = FollowersStore()
        await store.load()
        session.signIn(theo)
        XCTAssertNil(store.person(sam))
    }

    func testTheQuestionUsesTheirFirstName() {
        let named = SBFriend(id: sam, username: "samokafor", displayName: "Sam Okafor", avatarUrl: nil)
        let unnamed = SBFriend(id: sam, username: "samokafor", displayName: "", avatarUrl: nil)
        XCTAssertEqual(RemoveFollowerPrompt(person: named).firstName, "Sam")
        XCTAssertEqual(RemoveFollowerPrompt(person: unnamed).firstName, "samokafor")
    }

    /// Through the real API against the fake server: they stop following you, you still follow them.
    func testRemovedOnTheServer() async throws {
        let store = FakeServer.install(scenario: "power")
        session.end()
        session = TestSession.begin()
        store.applySession(to: .standard)
        let before = try await SupabaseAPI.shared.fetchFollowers()
        let first = try XCTUnwrap(before?.first)
        let followed = try await SupabaseAPI.shared.fetchFollowedIds()
        try await SupabaseAPI.shared.removeFollower(first.id)
        try await SupabaseAPI.shared.removeFollower(first.id)   // again: no error
        let after = try await SupabaseAPI.shared.fetchFollowers()
        XCTAssertEqual(after?.count, (before?.count ?? 0) - 1)
        XCTAssertFalse(after?.contains { $0.id == first.id } ?? true)
        let still = try await SupabaseAPI.shared.fetchFollowedIds()
        XCTAssertEqual(still, followed)
    }
}
