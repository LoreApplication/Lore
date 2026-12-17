import XCTest
import LoreCore
@testable import LoreApp

/// `LiveEngagementService` on #201's wrappers: the relevance feed comes from `ranked_feed` and the
/// suggestions from `suggested_follows`. Offline: every request is answered by
/// `EngagementCoreStub` (EngagementCoreAPITests.swift), never by Supabase.
@MainActor
final class EngagementLiveServiceTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "71717171-7171-4171-8171-717171717171"
    private let sam = "72727272-7272-4272-8272-727272727272"
    private let nia = "73737373-7373-4373-8373-737373737373"
    private let blocked = "74747474-7474-4474-8474-747474747474"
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

    private func night(_ id: String, by author: String, title: String, score: Double) -> String {
        #"""
        {"id":"\#(id)","user_id":"\#(author)","title":"\#(title)","person":"","date":"2026-12-12","score":8.4,
         "bucket":"loved","created_at":"2026-12-13T01:10:00+00:00","card_url":null,"rank_index":1,
         "tagged_from_night_id":null,"visibility":"public",
         "stops":[{"id":"s-\#(id)","night_id":"\#(id)","name":"Bar Pisellino","category":"drinks","subtype":null,
                   "area":"West Village, NY","highlight":true,"sort_order":0,"time_minutes":1260,"bucket":"loved",
                   "category_rank":0,"latitude":40.7335,"longitude":-74.0027}],
         "night_photos":[],"night_tags":[],"feed_score":\#(score)}
        """#
    }

    func testRankedFeedComesFromTheServerWithScoresAndTheServersRowCount() async throws {
        let n1 = "81818181-8181-4181-8181-818181818181"
        let n2 = "82828282-8282-4282-8282-828282828282"
        let n3 = "83838383-8383-4383-8383-838383838383"
        server.replies["/rest/v1/rpc/ranked_feed"] = "["
            + night(n1, by: sam, title: "WV Holiday Bar Crawl", score: 0.81) + ","
            + night(n2, by: blocked, title: "Hidden", score: 0.7) + ","
            + night(n3, by: nia, title: "Jazz downstairs", score: 0.42) + "]"

        let batch = try await LiveEngagementService().fetchRankedFeedBatch(offset: 20)

        let rpc = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(rpc.path, "/rest/v1/rpc/ranked_feed")
        XCTAssertEqual((rpc.body as? [String: Any])?["p_offset"] as? Int, 20)
        XCTAssertEqual(batch.nights.map(\.night.id), [n1, n3], "server order, blocked night dropped")
        XCTAssertEqual(batch.nights.first?.night.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(try XCTUnwrap(batch.nights.first?.score), 0.81, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(batch.nights.last?.score), 0.42, accuracy: 1e-9)
        XCTAssertEqual(batch.serverCount, 3, "paging counts the blocked row the server sent")
    }

    func testAnEmptyRankedPageEndsTheRankedFeed() async throws {
        server.replies["/rest/v1/rpc/ranked_feed"] = "[]"
        let batch = try await LiveEngagementService().fetchRankedFeedBatch(offset: 300)
        XCTAssertTrue(batch.nights.isEmpty)
        XCTAssertEqual(batch.serverCount, 0)
    }

    func testAPageThatIsNotRankedIsAMissingFunction() {
        // `SupabaseAPI.fetchRankedFeed` returns today's chronological page when `ranked_feed`
        // isn't on the server. The engagement feed treats that as missing and hands over to
        // main's pager for good, instead of mixing the two orders.
        let page = RankedFeedPage(nights: [], scores: [:], isRanked: false)
        XCTAssertThrowsError(try RankedFeedBatch(page)) { error in
            XCTAssertTrue(isMissingEngagementFunction(error))
        }
        let ranked = RankedFeedPage(nights: [], scores: [:], isRanked: true)
        XCTAssertEqual(try RankedFeedBatch(ranked).serverCount, 0, "no server count: the page's own")
    }

    func testSuggestedFollowsComeFromTheServerWithoutBlockedPeople() async throws {
        server.replies["/rest/v1/rpc/suggested_follows"] = #"""
        [{"user_id":"\#(sam)","username":"sam","display_name":"Sam","avatar_url":null,"tier":1,
          "reason":"You were out together 3×","mutual_count":4,"score":360},
         {"user_id":"\#(blocked)","username":"bo","display_name":"Bo","avatar_url":null,"tier":3,
          "reason":"","mutual_count":9,"score":109},
         {"user_id":"\#(nia)","username":"nia","display_name":"Nia","avatar_url":null,"tier":3,
          "reason":"","mutual_count":6,"score":106}]
        """#
        let rows = try await LiveEngagementService().fetchSuggestedFollows()
        XCTAssertEqual(server.requests.first?.path, "/rest/v1/rpc/suggested_follows")
        XCTAssertEqual(rows.map(\.userId), [sam, nia])

        // Through the feed's merge: the server's tiers and reason lines, contacts after.
        let merged = await EngagementSuggestions.load(service: LiveEngagementService(), contacts: [], blocked: [])
        XCTAssertEqual(merged.people.map(\.id), [sam, nia])
        XCTAssertEqual(merged.reasons[sam], "You were out together 3×")
        XCTAssertEqual(merged.reasons[nia], "6 mutual friends")
    }
}
