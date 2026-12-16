import XCTest
import LoreCore
@testable import LoreApp

/// `syncNight` never saves a stop without its rank. The rows it sends always carry the rank
/// columns, the only retry it makes (missing coordinates) keeps them, and a missing rank column
/// is not retried at all, so the insert fails with `NightSavedStopsFailedError` instead.
final class SyncNightStopRankTests: XCTestCase {

    private typealias Err = SupabaseAPI.Err

    private let nightId = "dddddddd-dddd-dddd-dddd-dddddddddddd"

    private func stop(_ id: String, bucket: Bucket?, rank: Int?,
                      latitude: Double? = nil, longitude: Double? = nil) -> SyncStop {
        SyncStop(id: id, name: "Tartine", category: .dinner, subtype: nil, area: "Mission",
                 highlight: false, bucket: bucket, categoryRank: rank, timeMinutes: 21 * 60,
                 latitude: latitude, longitude: longitude)
    }

    func testRankedStopRowsAlwaysCarryTheirRank() {
        let rows = syncNightStopRows([
            stop("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", bucket: .loved, rank: 0),
            stop("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", bucket: .meh, rank: 3, latitude: 37.76, longitude: -122.42)
        ], nightId: nightId)

        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["bucket"] as? String, Bucket.loved.rawValue)
        XCTAssertEqual(rows[0]["category_rank"] as? Int, 0)
        XCTAssertEqual(rows[0]["sort_order"] as? Int, 0)
        XCTAssertEqual(rows[1]["bucket"] as? String, Bucket.meh.rawValue)
        XCTAssertEqual(rows[1]["category_rank"] as? Int, 3)
        XCTAssertEqual(rows[1]["sort_order"] as? Int, 1)
        XCTAssertEqual(rows[1]["night_id"] as? String, nightId)
    }

    func testMissingRankColumnIsNotRetried() {
        let rows = syncNightStopRows([
            stop("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", bucket: .fine, rank: 1, latitude: 37.76, longitude: -122.42)
        ], nightId: nightId)
        let rankMissing = Err.http(status: 400, code: "PGRST204",
                                   message: "Could not find the 'category_rank' column of 'stops' in the schema cache")
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(rankMissing, rows: rows),
                       "a missing rank column must fail the insert, not retry it")
        let bucketMissing = Err.http(status: 400, code: "PGRST204",
                                     message: "Could not find the 'bucket' column of 'stops' in the schema cache")
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(bucketMissing, rows: rows))
    }

    func testOtherFailuresAreNotRetried() {
        let rows = syncNightStopRows([
            stop("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", bucket: .fine, rank: 1, latitude: 37.76, longitude: -122.42)
        ], nightId: nightId)
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(
            Err.http(status: 500, code: "XX000", message: "boom"), rows: rows))
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(
            Err.http(status: 403, code: "42501", message: "new row violates row-level security policy"), rows: rows))
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(Err.api("offline"), rows: rows))
    }

    func testMissingCoordinatesRetryKeepsTheRank() {
        let rows = syncNightStopRows([
            stop("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", bucket: .loved, rank: 2, latitude: 37.76, longitude: -122.42)
        ], nightId: nightId)
        let coordsMissing = Err.http(status: 400, code: "PGRST204",
                                     message: "Could not find the 'latitude' column of 'stops' in the schema cache")
        XCTAssertTrue(retriesSyncStopsWithoutCoordinates(coordsMissing, rows: rows))

        let retried = stopRowsWithoutCoordinates(rows)
        XCTAssertNil(retried[0]["latitude"])
        XCTAssertNil(retried[0]["longitude"])
        XCTAssertEqual(retried[0]["bucket"] as? String, Bucket.loved.rawValue)
        XCTAssertEqual(retried[0]["category_rank"] as? Int, 2)
        XCTAssertEqual(retried[0]["name"] as? String, "Tartine")
    }

    func testRowsWithoutCoordinatesAreNotRetried() {
        let rows = syncNightStopRows([
            stop("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", bucket: .loved, rank: 0)
        ], nightId: nightId)
        let coordsMissing = Err.http(status: 400, code: "PGRST204",
                                     message: "Could not find the 'latitude' column of 'stops' in the schema cache")
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(coordsMissing, rows: rows))
    }
}
