import XCTest
import LoreCore
@testable import LoreApp

/// A new night's stops (the add flow's save, `syncNight`): each ranked stop goes through
/// `add_stop_with_rank` with its rank, in timeline order, with every other field it had as a row.
final class SyncNightStopWritesTests: XCTestCase {

    private let night = "dddddddd-dddd-dddd-dddd-dddddddddddd"
    private let first = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private let second = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    private let third = "cccccccc-cccc-cccc-cccc-cccccccccccc"

    private func stop(_ id: String, name: String, category: LoreCore.Category = .dinner,
                      bucket: Bucket? = .loved, rank: Int? = 0, highlight: Bool = false,
                      minutes: Int? = nil, lat: Double? = nil, lng: Double? = nil) -> SyncStop {
        SyncStop(id: id, name: name, category: category, subtype: "Ramen", area: "Mission",
                 highlight: highlight, bucket: bucket, categoryRank: rank,
                 timeMinutes: minutes, latitude: lat, longitude: lng)
    }

    /// The change: ranked stops are no longer posted as rows; each becomes one
    /// `add_stop_with_rank` call carrying the same id, place, time, coordinates and rank.
    func testRankedStopsGoThroughTheRPCWithEveryField() {
        let stops = [
            stop(first, name: "Ippudo", bucket: .loved, rank: 2, highlight: true,
                 minutes: 19 * 60, lat: 37.76, lng: -122.42),
            stop(second, name: "Zeitgeist", category: .drinks, bucket: .meh, rank: 0,
                 minutes: 23 * 60 + 30)
        ]
        let writes = newNightStopWrites(stops, nightId: night, rankingColumns: true)

        XCTAssertTrue(writes.rows.isEmpty, "no ranked stop is posted as a plain row")
        XCTAssertEqual(writes.ranked, [
            AddStopWithRankParams(nightId: night, stopId: first, name: "Ippudo", category: .dinner,
                                  subtype: "Ramen", area: "Mission", highlight: true,
                                  sortOrder: 0, timeMinutes: 19 * 60,
                                  latitude: 37.76, longitude: -122.42,
                                  bucket: .loved, categoryRank: 2),
            AddStopWithRankParams(nightId: night, stopId: second, name: "Zeitgeist", category: .drinks,
                                  subtype: "Ramen", area: "Mission", highlight: false,
                                  sortOrder: 1, timeMinutes: 23 * 60 + 30,
                                  latitude: nil, longitude: nil,
                                  bucket: .meh, categoryRank: 0)
        ])
    }

    /// The RPC body for a stop from a new night has its rank, its id and its sort_order.
    func testRPCBodyCarriesTheRankAndThePhonesStopId() {
        let writes = newNightStopWrites([stop(first, name: "Ippudo", bucket: .fine, rank: 4)],
                                        nightId: night, rankingColumns: true)
        let body = writes.ranked[0].rpcBody
        XCTAssertEqual(body["p_night_id"] as? String, night)
        XCTAssertEqual(body["p_stop_id"] as? String, first)
        XCTAssertEqual(body["p_bucket"] as? String, "fine")
        XCTAssertEqual(body["p_category_rank"] as? Int, 4)
        XCTAssertEqual(body["p_sort_order"] as? Int, 0)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
    }

    /// A stop's sort_order stays its place on the night, even when a stop before it
    /// is written another way (here, one with no rank).
    func testSortOrderIsThePlaceOnTheNightWhicheverWayAStopIsWritten() {
        let stops = [
            stop(first, name: "Ippudo"),
            stop(second, name: "No rank", bucket: nil, rank: nil),
            stop(third, name: "Zeitgeist", category: .drinks, bucket: .fine, rank: 1)
        ]
        let writes = newNightStopWrites(stops, nightId: night, rankingColumns: true)

        XCTAssertEqual(writes.ranked.map { $0.stopId }, [first, third])
        XCTAssertEqual(writes.ranked.map { $0.sortOrder }, [0, 2])
        XCTAssertEqual(writes.rows.count, 1)
        XCTAssertEqual(writes.rows[0]["id"] as? String, second)
        XCTAssertEqual(writes.rows[0]["sort_order"] as? Int, 1)
        XCTAssertNil(writes.rows[0]["bucket"])
    }

    /// A bucket without a category rank isn't a full rank, so it can't go through the RPC.
    func testBucketWithoutCategoryRankIsNotSentAsRanked() {
        let writes = newNightStopWrites([stop(first, name: "Ippudo", bucket: .loved, rank: nil)],
                                        nightId: night, rankingColumns: true)
        XCTAssertTrue(writes.ranked.isEmpty)
        XCTAssertEqual(writes.rows.count, 1)
    }

    /// When the night's insert found no rank columns, nothing goes through the RPC (it needs
    /// them) and the rows are sent without rank, as before.
    func testWithoutRankColumnsEveryStopIsARowWithoutRank() {
        let stops = [stop(first, name: "Ippudo"), stop(second, name: "Zeitgeist", bucket: .meh, rank: 3)]
        let writes = newNightStopWrites(stops, nightId: night, rankingColumns: false)

        XCTAssertTrue(writes.ranked.isEmpty)
        XCTAssertEqual(writes.rows.map { $0["id"] as? String }, [first, second])
        XCTAssertEqual(writes.rows.map { $0["sort_order"] as? Int }, [0, 1])
        for row in writes.rows {
            XCTAssertNil(row["bucket"])
            XCTAssertNil(row["category_rank"])
        }
    }

    func testNoStopsMeansNoWrites() {
        let writes = newNightStopWrites([], nightId: night, rankingColumns: true)
        XCTAssertTrue(writes.ranked.isEmpty)
        XCTAssertTrue(writes.rows.isEmpty)
    }

    /// The coordinates retry keeps the stop and its rank; only latitude and longitude go.
    func testWithoutCoordinatesKeepsEverythingElse() {
        let p = AddStopWithRankParams(nightId: night, stopId: first, name: "Ippudo", category: .dinner,
                                      subtype: "Ramen", area: "Mission", highlight: true,
                                      sortOrder: 3, timeMinutes: 20 * 60,
                                      latitude: 37.76, longitude: -122.42,
                                      bucket: .loved, categoryRank: 1)
        XCTAssertEqual(p.withoutCoordinates,
                       AddStopWithRankParams(nightId: night, stopId: first, name: "Ippudo", category: .dinner,
                                             subtype: "Ramen", area: "Mission", highlight: true,
                                             sortOrder: 3, timeMinutes: 20 * 60,
                                             latitude: nil, longitude: nil,
                                             bucket: .loved, categoryRank: 1))
        XCTAssertNil(p.withoutCoordinates.rpcBody["p_latitude"])
        XCTAssertEqual(p.withoutCoordinates.rpcBody["p_bucket"] as? String, "loved")
    }
}
