import XCTest
import LoreCore
@testable import LoreApp

/// "Rank it too" data: copy links load from the server (`nights.tagged_from_night_id`), and a
/// friend's stops keep their coordinates when copied. The link and merge rules themselves are
/// tested in LoreCore (RankedCopyLinksTests).
final class RankItTooDataTests: XCTestCase {
    private var savedCopies: [String: String] = [:]

    override func setUp() {
        super.setUp()
        savedCopies = RankedCopies.all
    }

    override func tearDown() {
        RankedCopies.all = savedCopies
        super.tearDown()
    }

    // MARK: Copy links from the library select

    func testLibraryRowsDecodeTheCopyLink() throws {
        let json = """
        [
          {"id":"n1","user_id":"u","title":"Mine","person":"P","date":"2026-12-01","score":7.0,
           "created_at":"2026-12-01T00:00:00Z","tagged_from_night_id":null,"stops":[]},
          {"id":"n2","user_id":"u","title":"Sam's night","person":"Sam","date":"2026-12-06","score":8.0,
           "created_at":"2026-12-07T00:00:00Z","tagged_from_night_id":"6F1C2A3B-4D5E-4F60-8A7B-9C0D1E2F3A4B",
           "stops":[]},
          {"id":"n3","user_id":"u","title":"Old select","person":"P","date":"2026-11-01","score":5.0,
           "created_at":"2026-11-01T00:00:00Z","stops":[]}
        ]
        """
        let nights = try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
        XCTAssertNil(nights[0].taggedFromNightId, "old rows have null")
        XCTAssertEqual(nights[1].taggedFromNightId, "6F1C2A3B-4D5E-4F60-8A7B-9C0D1E2F3A4B")
        XCTAssertNil(nights[2].taggedFromNightId, "a select without the column still decodes")
        XCTAssertEqual(libraryCopyLinks(nights), [
            RankedCopyLink(nightId: "n1", taggedFromNightId: nil),
            RankedCopyLink(nightId: "n2", taggedFromNightId: "6F1C2A3B-4D5E-4F60-8A7B-9C0D1E2F3A4B"),
            RankedCopyLink(nightId: "n3", taggedFromNightId: nil),
        ])
    }

    /// Regression: on a new device or after a reinstall the cache was empty, so your copy's
    /// recap had no "Compare with friends" and the feed card offered "Rank it too" again.
    func testRefreshSeedsAnEmptyCacheFromTheServer() {
        RankedCopies.all = [:]
        RankedCopies.refresh(serverNights: [RankedCopyLink(nightId: "Copy-1", taggedFromNightId: "Source-1"),
                                            RankedCopyLink(nightId: "own", taggedFromNightId: nil)],
                             keepCopies: [])
        XCTAssertEqual(RankedCopies.copy(of: "source-1"), "copy-1")
        XCTAssertEqual(RankedCopies.source(of: "COPY-1"), "source-1")
        XCTAssertNil(RankedCopies.source(of: "own"))
    }

    func testRefreshKeepsACopyStillSaving() {
        RankedCopies.all = ["source-2": "copy-2", "source-3": "gone"]
        RankedCopies.refresh(serverNights: [], keepCopies: ["copy-2"])
        XCTAssertEqual(RankedCopies.all, ["source-2": "copy-2"])
    }

    // MARK: Stop coordinates from the feed

    /// The feed selects `stops(*)`, so coordinates and area are on each stop row.
    private let feedJSON = """
    [{"id":"6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b","user_id":"a1b2c3d4-0000-4000-8000-000000000001",
      "title":"Tacos, then the rooftop","person":"","date":"2026-12-06","score":8.2,
      "created_at":"2026-12-07T01:00:00Z","bucket":"loved","rank_index":0,"tagged_from_night_id":null,
      "stops":[
        {"id":"s2","night_id":"6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b","name":"El Techo","category":"Drinks",
         "subtype":null,"area":"Mission","highlight":true,"sort_order":1,"time_minutes":1320,
         "bucket":"loved","category_rank":0,"latitude":37.7599,"longitude":-122.4148},
        {"id":"s1","night_id":"6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b","name":"La Taqueria","category":"Dinner",
         "subtype":"Tacos","area":null,"highlight":false,"sort_order":0,"time_minutes":1140,
         "bucket":"fine","category_rank":2,"latitude":null,"longitude":null}
      ],
      "night_photos":[],"night_tags":[]}]
    """

    func testFeedStopsDecodeCoordinates() throws {
        let night = try XCTUnwrap(JSONDecoder().decode([SBNight].self, from: Data(feedJSON.utf8)).first)
        let stops = night.toFeedPost().stops
        XCTAssertEqual(stops.map(\.name), ["La Taqueria", "El Techo"])
        XCTAssertNil(stops[0].latitude)
        XCTAssertNil(stops[0].longitude)
        XCTAssertNil(stops[0].area)
        XCTAssertEqual(stops[1].latitude, 37.7599)
        XCTAssertEqual(stops[1].longitude, -122.4148)
        XCTAssertEqual(stops[1].area, "Mission")
    }

    /// Regression: copied stops lost their coordinates, so your copy's stops never showed on your map.
    func testRankingAFriendsNightKeepsStopCoordinates() throws {
        let night = try XCTUnwrap(JSONDecoder().decode([SBNight].self, from: Data(feedJSON.utf8)).first)
        let flow = FlowState(rankingTaggedNight: night.toFeedPost())
        XCTAssertEqual(flow.taggedFromNightId, "6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b")
        XCTAssertEqual(flow.stops.map(\.name), ["La Taqueria", "El Techo"])
        XCTAssertNil(flow.stops[0].latitude)
        XCTAssertEqual(flow.stops[0].timeMinutes, 1140)
        XCTAssertEqual(flow.stops[1].latitude, 37.7599)
        XCTAssertEqual(flow.stops[1].longitude, -122.4148)
        XCTAssertEqual(flow.stops[1].area, "Mission")
    }
}
