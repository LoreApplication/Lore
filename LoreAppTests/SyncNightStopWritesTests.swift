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
        let writes = newNightStopWrites(stops, nightId: night)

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
                                        nightId: night)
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
        let writes = newNightStopWrites(stops, nightId: night)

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
                                        nightId: night)
        XCTAssertTrue(writes.ranked.isEmpty)
        XCTAssertEqual(writes.rows.count, 1)
    }

    /// #128's rule, kept with #107: a ranked stop always goes through `add_stop_with_rank` (whatever
    /// the night's own insert found), and a row for a stop without a full rank keeps whatever rank
    /// column it has. Nothing is ever sent with its rank stripped.
    func testRowsForStopsWithoutAFullRankKeepTheirRankColumns() {
        let stops = [stop(first, name: "Ippudo", bucket: .loved, rank: nil),
                     stop(second, name: "Zeitgeist", bucket: .meh, rank: 3),
                     stop(third, name: "No rank", bucket: nil, rank: nil)]
        let writes = newNightStopWrites(stops, nightId: night)

        XCTAssertEqual(writes.ranked.map { $0.stopId }, [second])
        XCTAssertEqual(writes.rows.map { $0["id"] as? String }, [first, third])
        XCTAssertEqual(writes.rows.map { $0["sort_order"] as? Int }, [0, 2])
        XCTAssertEqual(writes.rows[0]["bucket"] as? String, "loved", "a bucket is never dropped")
        XCTAssertNil(writes.rows[1]["bucket"])
    }

    // MARK: Re-sending a half-saved night

    /// `add_stop_with_rank` refuses a stop id that is already saved (23505, the stops primary
    /// key). Re-sending a half-saved night treats that stop as saved instead of failing.
    func testDuplicateStopIdCountsAsAlreadySaved() {
        typealias Err = SupabaseAPI.Err
        XCTAssertTrue(isStopAlreadySaved(Err.http(status: 409, code: "23505",
                                                  message: "duplicate key value violates unique constraint \"stops_pkey\"")))
        XCTAssertFalse(isStopAlreadySaved(Err.http(status: 403, code: "42501", message: "not yours")))
        XCTAssertFalse(isStopAlreadySaved(Err.http(status: 500, code: nil, message: "boom")))
        XCTAssertFalse(isStopAlreadySaved(Err.api("offline")))
        XCTAssertFalse(isStopAlreadySaved(URLError(.notConnectedToInternet)))
    }

    // MARK: Staged photos after a partial stop failure

    private func photo(_ id: String, sortOrder: Int, name: String, stopId: String? = nil) -> PendingStopPhoto {
        PendingStopPhoto(id: id, nightId: night, localStopId: "local-\(sortOrder)", stopName: name,
                         sortOrder: sortOrder, stopId: stopId, url: nil, problem: nil)
    }

    /// Regression: when some of a new night's stops failed, `syncNight` marked every staged photo
    /// failed, even those of stops that saved (or were already saved, 23505). Now only the photos
    /// of stops that didn't save fail; the rest still upload.
    func testOnlyPhotosOfStopsThatDidntSaveFail() {
        let stops = [stop(first, name: "Ippudo"), stop(second, name: "Zeitgeist"), stop(third, name: "Dolores")]
        let staged = [photo("p1", sortOrder: 0, name: "Ippudo"),
                      photo("p2", sortOrder: 1, name: "Zeitgeist"),
                      photo("p3", sortOrder: 0, name: "Ippudo"),
                      photo("p4", sortOrder: 2, name: "Dolores")]
        // The first stop saved, the second hit 23505 (already saved), the third failed.
        let split = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: [first, second])

        XCTAssertEqual(split.saved.map { $0.id }, ["p1", "p2", "p3"])
        XCTAssertEqual(split.unsaved.map { $0.id }, ["p4"])
    }

    /// Nothing saved (the night or its first stop failed): every photo fails, as before.
    /// Everything saved: nothing fails.
    func testNoStopsSavedFailsEveryPhotoAndAllSavedFailsNone() {
        let stops = [stop(first, name: "Ippudo"), stop(second, name: "Zeitgeist")]
        let staged = [photo("p1", sortOrder: 0, name: "Ippudo"), photo("p2", sortOrder: 1, name: "Zeitgeist")]

        let none = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: [])
        XCTAssertTrue(none.saved.isEmpty)
        XCTAssertEqual(none.unsaved.map { $0.id }, ["p1", "p2"])

        let all = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: [first, second])
        XCTAssertEqual(all.saved.map { $0.id }, ["p1", "p2"])
        XCTAssertTrue(all.unsaved.isEmpty)
    }

    /// A photo that already has its `stops.id` goes by that id, in any letter case; a photo whose
    /// sort_order is past the night's stops has no stop to attach to.
    func testPhotoMatchesByItsStopIdOrItsPlaceOnTheNight() {
        let stops = [stop(first, name: "Ippudo"), stop(second, name: "Zeitgeist")]
        let staged = [photo("byId", sortOrder: 1, name: "Zeitgeist", stopId: first.uppercased()),
                      photo("bySort", sortOrder: 1, name: "Zeitgeist"),
                      photo("noStop", sortOrder: 5, name: "Gone")]
        let split = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: [first])

        XCTAssertEqual(split.saved.map { $0.id }, ["byId"])
        XCTAssertEqual(split.unsaved.map { $0.id }, ["bySort", "noStop"])
    }

    func testNoStopsMeansNoWrites() {
        let writes = newNightStopWrites([], nightId: night)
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
