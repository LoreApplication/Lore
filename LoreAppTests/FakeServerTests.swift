import XCTest
import LoreCore
@testable import LoreApp

/// The simulator tests' fake Supabase (FakeServer.swift). Above all: while it is on, nothing the
/// app sends can reach the live project. These drive the real `SupabaseAPI` against it, so they
/// also check the fake answers the way the app expects.
@MainActor
final class FakeServerTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite"]
    private var saved: [String: Any] = [:]

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
    }

    override func tearDown() async throws {
        FakeServer.uninstall()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    @discardableResult
    private func start(_ scenario: String) -> FakeStore {
        let store = FakeServer.install(scenario: scenario)
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
        store.applySession(to: .standard)
        return store
    }

    // MARK: Never live

    /// Fails if fake mode can reach the real base URL: the API must point at the fake host, and a
    /// request aimed at the live project must be refused on the phone, not sent.
    func testFakeModeCannotReachLiveSupabase() async throws {
        XCTAssertNotEqual(URL(string: FakeServer.baseURL)?.host, FakeServer.liveHost)
        XCTAssertEqual(URL(string: SupabaseAPI.liveBase)?.host, FakeServer.liveHost,
                       "FakeServer.liveHost must name the project SupabaseAPI really uses")

        start("regular")
        let apiHost = SupabaseAPI.shared.makeURL("/rest/v1/nights").host
        XCTAssertEqual(apiHost, FakeServer.host)
        XCTAssertNotEqual(apiHost, FakeServer.liveHost)

        // Straight at the live project, as a stray hard-coded URL would be.
        let live = try XCTUnwrap(URL(string: SupabaseAPI.liveBase + "/rest/v1/nights?select=id"))
        do {
            _ = try await URLSession.shared.data(from: live)
            XCTFail("A request to the live project got an answer while the fake server was on")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cannotConnectToHost)
        }
        XCTAssertTrue(FakeServer.refusedHosts.contains(FakeServer.liveHost))

        // A real API call goes to the fake and nowhere else.
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(library.db.evenings.count, 8)
        XCTAssertEqual(FakeServer.refusedHosts.filter { $0 == FakeServer.liveHost }.count, 1,
                       "Only the probe above went for the live project")

        FakeServer.uninstall()
        XCTAssertEqual(SupabaseAPI.shared.makeURL("/rest/v1/nights").host, FakeServer.liveHost,
                       "Off again, the app talks to the real project as before")
    }

    // MARK: Scenarios

    func testScenariosHaveTheirNightsPeopleAndRequests() throws {
        XCTAssertNil(FakeSeed.make("new").signedInUserId)
        let expected = ["empty": 0, "regular": 8, "power": 60, "private": 8]
        for (scenario, nights) in expected {
            let seed = FakeSeed.make(scenario)
            let me = try XCTUnwrap(seed.signedInUserId, scenario)
            let mine = (seed.tables["nights"] ?? []).filter { fakeText($0["user_id"]) == me }
            XCTAssertEqual(mine.count, nights, scenario)
        }
        let priv = FakeSeed.make("private")
        let robin = try XCTUnwrap((priv.tables["users"] ?? []).first { fakeText($0["id"]) == priv.signedInUserId })
        XCTAssertEqual(robin["is_private"] as? Bool, true)
        let incoming = (priv.tables["follow_requests"] ?? []).filter { fakeText($0["target_id"]) == priv.signedInUserId }
        XCTAssertEqual(incoming.count, 2)
        // Photos are in every signed-in scenario.
        XCTAssertFalse((FakeSeed.make("regular").tables["night_photos"] ?? []).isEmpty)
        // Same rows on every run.
        let a = FakeSeed.make("power").tables["nights"]?.compactMap { fakeText($0["id"]) }
        let b = FakeSeed.make("power").tables["nights"]?.compactMap { fakeText($0["id"]) }
        XCTAssertEqual(a, b)
    }

    // MARK: Reads and writes through the real API

    func testFeedLikesCommentsAndFollowsKeepState() async throws {
        let store = start("regular")
        let followed = try await SupabaseAPI.shared.fetchFollowedIds()
        XCTAssertEqual(followed.count, 6)
        let feed = try await SupabaseAPI.shared.fetchFeed(followedIds: followed, offset: 0)
        let headline = try XCTUnwrap(feed.first)
        XCTAssertEqual(headline.title, FakeSeed.headlineTitle, "Newest first")
        XCTAssertEqual(headline.users?.username, "maya", "Author names come from public_profiles")
        XCTAssertEqual(headline.nightPhotos?.count, 2)

        let before = try await SupabaseAPI.shared.fetchNightSocial(nightIds: [headline.id]).first
        XCTAssertEqual(before?.likeCount, 4)
        XCTAssertEqual(before?.likedByMe, false)
        try await SupabaseAPI.shared.likeNight(headline.id)
        try await SupabaseAPI.shared.likeNight(headline.id)   // a second tap is ignored, not an error
        let after = try await SupabaseAPI.shared.fetchNightSocial(nightIds: [headline.id]).first
        XCTAssertEqual(after?.likeCount, 5)
        XCTAssertEqual(after?.likedByMe, true)

        let comment = try await SupabaseAPI.shared.addComment(nightId: headline.id, body: "Saving this spot")
        let thread = try await SupabaseAPI.shared.fetchComments(nightId: headline.id)
        XCTAssertEqual(thread.last?.id, comment.id)
        XCTAssertEqual(thread.count, 3)

        // Theo is private: a request, not a follow.
        let theo = try XCTUnwrap(store.rows("users").first { fakeText($0["username"]) == "theo" }.flatMap { fakeText($0["id"]) })
        let state = try await SupabaseAPI.shared.follow(theo)
        XCTAssertEqual(state, .requested)
        XCTAssertEqual(store.count("follow_requests"), 2)
    }

    func testLoggedNightIsSavedAndLoadsBack() async throws {
        start("regular")
        let id = UUID().uuidString.lowercased()
        let stop = SyncStop(id: UUID().uuidString.lowercased(), name: "Corner Bar", category: .drinks,
                            subtype: "Bar", area: "Lower East Side, NY", highlight: true, bucket: .loved,
                            categoryRank: 0, timeMinutes: 21 * 60, latitude: 40.72, longitude: -73.98)
        try await SupabaseAPI.shared.syncNight(id: id, title: "Fake test night", person: "Maya",
                                               date: "2026-12-01", score: 8.1, bucket: .loved, rankIndex: 0,
                                               stops: [stop])
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(library.db.evenings.count, 9)
        XCTAssertEqual(library.db.evenings[id]?.title, "Fake test night")
        XCTAssertEqual(library.db.evenings[id]?.stopIds.count, 1)
        XCTAssertTrue(library.rankingColumnsAvailable)
    }

    func testOfflineFailsLikeNoConnection() async throws {
        start("regular")
        FakeServer.setOffline(true)
        do {
            _ = try await SupabaseAPI.shared.fetchMyLibrary()
            XCTFail("Offline should fail")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        FakeServer.setOffline(false)
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(library.db.evenings.count, 8)
    }

    // MARK: PostgREST behaviour

    func testUnknownColumnsAndTablesFailLikePostgREST() throws {
        let store = FakeServer.install(scenario: "regular")
        let uid = try XCTUnwrap(FakeSeed.make("regular").signedInUserId)
        let headers = ["Authorization": "Bearer \(FakeStore.accessToken(uid))"]
        func get(_ path: String) -> FakeReply {
            store.handle(method: "GET", url: URL(string: FakeServer.baseURL + path)!, headers: headers, body: Data())
        }
        XCTAssertEqual(get("/rest/v1/nights?select=id,nope").status, 400)
        XCTAssertEqual(get("/rest/v1/no_such_table?select=*").status, 404)
        XCTAssertEqual(get("/rest/v1/nights?user_id=eq.\(uid)&select=id").status, 200)
        // users only answers for your own row (RLS); public_profiles for everyone.
        let users = try JSONSerialization.jsonObject(with: get("/rest/v1/users?select=id").body) as? [Any]
        XCTAssertEqual(users?.count, 1)
        let profiles = try JSONSerialization.jsonObject(with: get("/rest/v1/public_profiles?select=id,username").body) as? [Any]
        XCTAssertEqual(profiles?.count, FakeSeed.cast.count + 1)
        // ilike with an escaped wildcard, and an or= group.
        let search = try JSONSerialization.jsonObject(
            with: get("/rest/v1/public_profiles?username=ilike.*MAY*&select=username").body) as? [[String: Any]]
        XCTAssertEqual(search?.compactMap { $0["username"] as? String }, ["maya"])
        let requests = try JSONSerialization.jsonObject(
            with: get("/rest/v1/follow_requests?or=(requester_id.eq.\(uid),target_id.eq.\(uid))&select=requester_id").body) as? [Any]
        XCTAssertEqual(requests?.count, 1)
    }
}
