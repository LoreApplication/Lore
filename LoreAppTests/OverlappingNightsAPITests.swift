import XCTest
import LoreCore
@testable import LoreApp

/// The overlapping-nights wrappers on `SupabaseAPI`: `fetchSharedNight`, `addStopToMyNight`,
/// `setStopPeople` and `linkMyNight`. Offline: every request is answered from memory by this
/// stub, never by Supabase. "Function missing" (PGRST202) must read as nil (or 0), so the app
/// keeps today's behaviour until the migration is applied.
final class OverlapStub: URLProtocol {
    final class Server: @unchecked Sendable {
        /// Path and JSON body of each request, in order.
        var requests: [(path: String, body: [String: Any])] = []
        var status = 200
        var reply = "null"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        URLProtocol.registerClass(OverlapStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(OverlapStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var reply = "null"
        var status = 200
        let path = request.url?.path ?? ""
        let body = Self.bodyData(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        Self.lock.withLock {
            guard let s = Self.server else { return }
            // Only the RPCs under test are recorded and answered with the scripted reply.
            if path.hasPrefix("/rest/v1/rpc/") {
                s.requests.append((path, body))
                reply = s.reply
                status = s.status
            } else {
                reply = "[]"
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

@MainActor
final class OverlappingNightsAPITests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "51515151-5151-4151-8151-515151515151"
    private let night = "52525252-5252-4252-8252-525252525252"
    private let stop = "53535353-5353-4353-8353-535353535353"
    private let friend = "54545454-5454-4454-8454-545454545454"
    private let api = SupabaseAPI.shared
    private var server = OverlapStub.Server()

    private let missing = #"{"code":"PGRST202","details":null,"hint":null,"message":"Could not find the function"}"#

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        server = OverlapStub.Server()
        OverlapStub.start(server)
    }

    override func tearDown() async throws {
        OverlapStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: fetchSharedNight

    func testFetchSharedNightCallsTheRPCAndDecodes() async throws {
        server.reply = #"""
        {"night_id":"\#(night)","date":"2026-12-12","owner_id":"\#(uid)","title":"Saturday","partial":false,
         "people":[{"user_id":"\#(uid)","name":"Me","username":"tester","avatar_url":null,"is_me":true,
                    "night_id":"\#(night)","has_own_night":true,"rank_position":2,"ranked":true,"ranked_count":24,"is_private":false},
                   {"user_id":null,"name":null,"username":null,"avatar_url":null,"is_me":false,
                    "night_id":null,"has_own_night":false,"rank_position":null,"ranked":false,"ranked_count":null,"is_private":true}],
         "stops":[{"id":"\#(stop)","stop_id":"\#(stop)","name":null,"area":"Bed-Stuy","category":"Other",
                   "subtype":null,"time_minutes":1260,"latitude":null,"longitude":null,"place_kind":"private",
                   "people":["\#(uid)"],"mine":true,"add_source_stop_id":null,"added_by":"\#(uid)"}],
         "lanes":[{"user_id":"\#(uid)","stops":["\#(stop)"]}],"more_people":0,"more_stops":0}
        """#
        let shared = try await api.fetchSharedNight(nightId: night)
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/rpc/shared_night"])
        XCTAssertEqual(server.requests.first?.body["p_night"] as? String, night)
        XCTAssertEqual(server.requests.first?.body.count, 1, "only the night; the viewer comes from the token")
        let n = try XCTUnwrap(shared)
        XCTAssertEqual(n.people.count, 2)
        XCTAssertEqual(n.people[0].rankedCount, 24)
        XCTAssertEqual(n.anonymousCount, 1)
        XCTAssertEqual(n.stops.first?.placeLabel, "A private place in Bed-Stuy")
        XCTAssertEqual(SharedRank(person: n.people[0]).label, "#2")
    }

    func testFetchSharedNightNullIsNil() async throws {
        server.reply = "null"
        let shared = try await api.fetchSharedNight(nightId: night)
        XCTAssertNil(shared, "a missing or unreadable night comes back null")
    }

    func testFetchSharedNightMissingFunctionIsNil() async throws {
        server.status = 404
        server.reply = missing
        let shared = try await api.fetchSharedNight(nightId: night)
        XCTAssertNil(shared)
    }

    func testFetchSharedNightOtherErrorsThrow() async {
        server.status = 500
        server.reply = #"{"code":"XX000","message":"boom"}"#
        do {
            _ = try await api.fetchSharedNight(nightId: night)
            XCTFail("a server error must not read as 'no shared night'")
        } catch {}
    }

    func testFetchSharedNightLocalIdMakesNoRequest() async throws {
        let shared = try await api.fetchSharedNight(nightId: "id1001")
        XCTAssertNil(shared)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: addStopToMyNight

    func testAddStopToMyNightSendsTheStopAndReadsTheRow() async throws {
        server.reply = #"{"night_id":"\#(night)","stop_id":"\#(stop)","date":"2026-12-12","night_created":true,"stop_created":true}"#
        let added = try await api.addStopToMyNight(sourceStopId: friend)
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/rpc/add_stop_to_my_night"])
        XCTAssertEqual(server.requests.first?.body["p_source_stop"] as? String, friend)
        XCTAssertNil(server.requests.first?.body["p_my_night"], "no night given: the server picks or makes one")
        XCTAssertEqual(added, AddedToMyNight(nightId: night, stopId: stop, date: "2026-12-12",
                                             nightCreated: true, stopCreated: true))
    }

    func testAddStopToMyNightPassesTheChosenNight() async throws {
        server.reply = #"{"night_id":"\#(night)","stop_id":"\#(stop)","date":"2026-12-12","night_created":false,"stop_created":false}"#
        let added = try await api.addStopToMyNight(sourceStopId: friend, myNightId: night)
        XCTAssertEqual(server.requests.first?.body["p_my_night"] as? String, night)
        XCTAssertEqual(added?.stopCreated, false)
    }

    func testAddStopToMyNightMissingFunctionIsNil() async throws {
        server.status = 404
        server.reply = missing
        let added = try await api.addStopToMyNight(sourceStopId: friend)
        XCTAssertNil(added)
    }

    func testAddStopToMyNightRefusedThrows() async {
        server.status = 403
        server.reply = #"{"code":"42501","message":"add_stop_to_my_night: you can't add this stop"}"#
        do {
            _ = try await api.addStopToMyNight(sourceStopId: friend)
            XCTFail("a refusal must throw")
        } catch let error as SupabaseAPI.Err {
            XCTAssertTrue(error.isRefused)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testAddStopToMyNightUnreadableReplyThrows() async {
        server.reply = "[]"
        do {
            _ = try await api.addStopToMyNight(sourceStopId: friend)
            XCTFail("no row back must not read as added")
        } catch {}
    }

    // MARK: setStopPeople

    func testSetStopPeopleSendsTheWholeList() async throws {
        server.reply = #"["\#(friend)"]"#
        let people = try await api.setStopPeople(stopId: stop, people: [friend, "not-a-uuid"])
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/rpc/set_stop_people"])
        XCTAssertEqual(server.requests.first?.body["p_stop"] as? String, stop)
        XCTAssertEqual(server.requests.first?.body["p_people"] as? [String], [friend], "ids that aren't uuids are dropped")
        XCTAssertEqual(people, [friend])
    }

    func testSetStopPeopleEmptyListClearsTheStop() async throws {
        server.reply = "[]"
        let people = try await api.setStopPeople(stopId: stop, people: [])
        XCTAssertEqual(server.requests.first?.body["p_people"] as? [String], [])
        XCTAssertEqual(people, [])
    }

    func testSetStopPeopleMissingFunctionIsNil() async throws {
        server.status = 404
        server.reply = missing
        let people = try await api.setStopPeople(stopId: stop, people: [friend])
        XCTAssertNil(people, "nil: the caller keeps writing night_tags as before")
    }

    // MARK: linkMyNight

    func testLinkMyNightReturnsTheCount() async {
        server.reply = "2"
        let linked = await api.linkMyNight(nightId: night)
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/rpc/link_my_night"])
        XCTAssertEqual(server.requests.first?.body["p_night"] as? String, night)
        XCTAssertEqual(linked, 2)
    }

    func testLinkMyNightIsBestEffort() async {
        server.status = 404
        server.reply = missing
        let missingLinked = await api.linkMyNight(nightId: night)
        XCTAssertEqual(missingLinked, 0)
        server.status = 500
        server.reply = #"{"message":"boom"}"#
        let failedLinked = await api.linkMyNight(nightId: night)
        XCTAssertEqual(failedLinked, 0)
    }
}
