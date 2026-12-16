import XCTest
import LoreCore
@testable import LoreApp

/// `SupabaseAPI.fetchRankedFeed`, `fetchSuggestedFollows`, `dismissSuggestedFollow` and
/// `fetchWhoWasThereSuggestions` (supabase/migrations/20261212200000_engagement_core.sql).
/// Offline: every request is answered from memory by this stub, never by Supabase. Every reply
/// is a 200, so nothing queues an error report. (Telling "function missing" apart is
/// `Err.isMissingFunction`, covered in FriendProfilesTests.)
final class EngagementCoreStub: URLProtocol {
    final class Server: @unchecked Sendable {
        /// Method, path, query and JSON body of each request, in order.
        var requests: [(method: String, path: String, query: String, body: Any?)] = []
        /// Reply body by path; anything else gets "[]".
        var replies: [String: String] = [:]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        URLProtocol.registerClass(EngagementCoreStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(EngagementCoreStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var reply = "[]"
        let body = Self.bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let path = request.url?.path ?? ""
        Self.lock.withLock {
            guard let s = Self.server else { return }
            s.requests.append((request.httpMethod ?? "GET", path, request.url?.query ?? "", body))
            reply = s.replies[path] ?? "[]"
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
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
final class EngagementCoreAPITests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "51515151-5151-4151-8151-515151515151"
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let ben = "53535353-5353-4353-8353-535353535353"
    private let blocked = "54545454-5454-4454-8454-545454545454"
    private let api = SupabaseAPI.shared
    private var server = EngagementCoreStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.set([blocked], forKey: "sb.blocked")
        server = EngagementCoreStub.Server()
        EngagementCoreStub.start(server)
    }

    override func tearDown() async throws {
        EngagementCoreStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func night(_ id: String, by author: String, title: String, score: Double, tagged: [String] = []) -> String {
        let tags = tagged.map { #"{"tagged_user_id":"\#($0)"}"# }.joined(separator: ",")
        return #"""
        {"id":"\#(id)","user_id":"\#(author)","title":"\#(title)","person":"","date":"2026-12-11","score":8.1,
         "bucket":"loved","created_at":"2026-12-11T23:10:00+00:00","card_url":null,"rank_index":2,
         "tagged_from_night_id":null,"visibility":"public",
         "stops":[{"id":"s-\#(id)","night_id":"\#(id)","name":"Nom Wah","category":"dinner","subtype":null,
                   "area":"Chinatown, NY","highlight":true,"sort_order":0,"time_minutes":1200,"bucket":"loved",
                   "category_rank":0,"latitude":40.7144,"longitude":-73.9982}],
         "night_photos":[{"url":"\#(author)/\#(id)/1.jpg","stop_id":null}],
         "night_tags":[\#(tags)],
         "feed_score":\#(score)}
        """#
    }

    // MARK: ranked_feed

    func testRankedFeedCallsTheRPCAndKeepsItsOrder() async throws {
        let n1 = "61616161-6161-4161-8161-616161616161", n2 = "62626262-6262-4262-8262-626262626262"
        server.replies["/rest/v1/rpc/ranked_feed"] =
            "[" + night(n1, by: sam, title: "Karaoke for Kemi", score: 0.5575, tagged: [ben, blocked]) + ","
            + night(n2, by: ben, title: "Dumplings", score: 0.2719) + "]"
        server.replies["/rest/v1/public_profiles"] =
            #"[{"id":"\#(sam)","username":"sam","display_name":"Sam","avatar_url":null},"#
            + #"{"id":"\#(ben)","username":"ben","display_name":"Ben","avatar_url":null}]"#

        let page = try await api.fetchRankedFeed(offset: 20)

        let rpc = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(rpc.method, "POST")
        XCTAssertEqual(rpc.path, "/rest/v1/rpc/ranked_feed")
        let body = try XCTUnwrap(rpc.body as? [String: Any])
        XCTAssertEqual(body["p_offset"] as? Int, 20)
        XCTAssertEqual(body["p_limit"] as? Int, SupabaseAPI.feedPageSize)
        XCTAssertEqual(body.count, 2, "the caller comes from the token")

        XCTAssertTrue(page.isRanked)
        XCTAssertEqual(page.nights.map(\.id), [n1, n2], "the server's order is kept")
        XCTAssertEqual(page.nights.first?.title, "Karaoke for Kemi")
        XCTAssertEqual(page.nights.first?.score, 8.1, "score is still the night's own rating")
        XCTAssertEqual(page.nights.first?.stops?.first?.name, "Nom Wah")
        XCTAssertEqual(page.nights.first?.nightPhotos?.count, 1)
        XCTAssertEqual(page.nights.first?.users?.username, "sam", "author names come from public_profiles")
        XCTAssertEqual(page.nights.first?.nightTags?.compactMap(\.taggedUserId), [ben],
                       "a blocked person's tag is dropped")
        XCTAssertEqual(try XCTUnwrap(page.scores[n1]), 0.5575, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(page.scores[n2]), 0.2719, accuracy: 1e-9)
    }

    func testRankedFeedDropsBlockedAuthors() async throws {
        let n1 = "63636363-6363-4363-8363-636363636363", n2 = "64646464-6464-4464-8464-646464646464"
        server.replies["/rest/v1/rpc/ranked_feed"] =
            "[" + night(n1, by: blocked, title: "Hidden", score: 0.9) + "," + night(n2, by: sam, title: "Shown", score: 0.4) + "]"
        let page = try await api.fetchRankedFeed(offset: 0)
        XCTAssertEqual(page.nights.map(\.id), [n2])
    }

    func testRankedFeedEmptyPage() async throws {
        server.replies["/rest/v1/rpc/ranked_feed"] = "[]"
        let page = try await api.fetchRankedFeed(offset: 300)
        XCTAssertTrue(page.isRanked)
        XCTAssertTrue(page.nights.isEmpty)
        XCTAssertTrue(page.scores.isEmpty)
    }

    // MARK: suggested_follows

    func testSuggestedFollowsRequestAndDecode() async throws {
        server.replies["/rest/v1/rpc/suggested_follows"] = #"""
        [{"user_id":"\#(sam)","username":"kemi","display_name":"Kemi","avatar_url":null,"tier":1,
          "reason":"Tagged you on Halloween","mutual_count":0,"score":328.9},
         {"user_id":"\#(blocked)","username":"bo","display_name":"Bo","avatar_url":null,"tier":3,
          "reason":"2 mutual friends","mutual_count":2,"score":108}]
        """#
        let rows = try await api.fetchSuggestedFollows()
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertEqual(server.requests.first?.path, "/rest/v1/rpc/suggested_follows")
        XCTAssertEqual((server.requests.first?.body as? [String: Any])?["p_limit"] as? Int, 30)
        XCTAssertEqual(rows.map(\.reason), ["Tagged you on Halloween"], "blocked accounts are dropped on the phone too")
        XCTAssertEqual(rows.first?.tier, 1)
    }

    func testSuggestedFollowsLimitIsClamped() async throws {
        _ = try await api.fetchSuggestedFollows(limit: 500)
        XCTAssertEqual((server.requests.first?.body as? [String: Any])?["p_limit"] as? Int, 50)
    }

    func testDismissDeletesThenInserts() async throws {
        let ok = try await api.dismissSuggestedFollow(sam)
        XCTAssertTrue(ok)
        XCTAssertEqual(server.requests.map(\.method), ["DELETE", "POST"])
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/follow_suggestion_dismissals",
                                                      "/rest/v1/follow_suggestion_dismissals"])
        XCTAssertTrue(server.requests[0].query.contains("candidate_id=eq.\(sam)"))
        XCTAssertEqual(server.requests[1].body as? [String: String], ["candidate_id": sam],
                       "the owner comes from the token (column default), never the body")
    }

    func testDismissSampleIdMakesNoRequest() async throws {
        let ok = try await api.dismissSuggestedFollow("sample-friend")
        XCTAssertFalse(ok)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: who_was_there_suggestions

    func testWhoWasThereSendsServerIdsOnceAndDropsThemFromTheReply() async throws {
        server.replies["/rest/v1/rpc/who_was_there_suggestions"] = #"""
        [{"user_id":"\#(ben)","username":"ben","display_name":"Ben Lee","avatar_url":null,"reason":"with Sam","score":2002},
         {"user_id":"\#(sam)","username":"sam","display_name":"Sam","avatar_url":null,"reason":"Out 2×","score":3182},
         {"user_id":"\#(blocked)","username":"bo","display_name":"Bo","avatar_url":null,"reason":"Mutual","score":1000}]
        """#
        let rows = try await api.fetchWhoWasThereSuggestions(with: ["Typed Name", sam, sam.uppercased()])
        let body = try XCTUnwrap(server.requests.first?.body as? [String: Any])
        XCTAssertEqual(server.requests.first?.path, "/rest/v1/rpc/who_was_there_suggestions")
        XCTAssertEqual(body["p_with"] as? [String], [sam], "typed names aren't sent; each id once")
        XCTAssertEqual(body["p_limit"] as? Int, 12)
        XCTAssertEqual(rows.map(\.reason), ["with Sam"], "already-tagged and blocked people are dropped")
    }

    func testWhoWasThereWithNobodyTaggedSendsAnEmptyList() async throws {
        _ = try await api.fetchWhoWasThereSuggestions(with: [])
        XCTAssertEqual((server.requests.first?.body as? [String: Any])?["p_with"] as? [String], [])
    }

    // MARK: Signed out

    func testSignedOutMakesNoRequests() async throws {
        UserDefaults.standard.removeObject(forKey: "sb.access")
        UserDefaults.standard.removeObject(forKey: "sb.uid")
        let page = try await api.fetchRankedFeed(offset: 0)
        XCTAssertFalse(page.isRanked)
        XCTAssertTrue(page.nights.isEmpty)
        let follows = try await api.fetchSuggestedFollows()
        XCTAssertTrue(follows.isEmpty)
        let who = try await api.fetchWhoWasThereSuggestions(with: [sam])
        XCTAssertTrue(who.isEmpty)
        let dismissed = try await api.dismissSuggestedFollow(sam)
        XCTAssertFalse(dismissed)
        XCTAssertTrue(server.requests.isEmpty)
    }
}
