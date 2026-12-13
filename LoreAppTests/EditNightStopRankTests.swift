import XCTest
import LoreCore
@testable import LoreApp

/// An Edit Night save (`saveEditedStops`) never drops a rank a stop has. Rows for ranked stops
/// carry `bucket` and `category_rank`, the only retry it makes (missing coordinates) keeps them,
/// and a missing rank column is not retried at all, so the insert fails with
/// `EditedStopsFailedError` ("Your stop changes didn't save. …") instead. The same rules as
/// `syncNight` (SyncNightStopRankTests).
/// Since "rank the night only", a stop just added in Edit Night has no rank and is inserted
/// at Save without rank columns.
final class EditNightStopRankTests: XCTestCase {

    private typealias Err = SupabaseAPI.Err

    private let nightId = "dddddddd-dddd-dddd-dddd-dddddddddddd"
    private let kept = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private let added = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    private let alsoAdded = "cccccccc-cccc-cccc-cccc-cccccccccccc"
    private let unranked = "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"

    private func stop(_ id: String, name: String = "Tartine", bucket: Bucket?, rank: Int?,
                      latitude: Double? = nil, longitude: Double? = nil) -> SyncStop {
        SyncStop(id: id, name: name, category: .dinner, subtype: nil, area: "Mission",
                 highlight: false, bucket: bucket, categoryRank: rank, timeMinutes: 21 * 60,
                 latitude: latitude, longitude: longitude)
    }

    /// The rows a save would insert for this edit, built the way `saveEditedStops` builds them.
    private func insertRows(_ ordered: [SyncStop], serverStopIds: [String] = []) -> [[String: Any]] {
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: serverStopIds)
        return editedStopInsertRows(plan.insert, nightId: nightId)
    }

    private func missingColumn(_ column: String) -> Err {
        Err.http(status: 400, code: "PGRST204",
                 message: "Could not find the '\(column)' column of 'stops' in the schema cache")
    }

    func testNewStopRowsKeepTheRankTheyHaveAndUnrankedOnesGoWithout() {
        let rows = insertRows([
            stop(kept, name: "Ippudo", bucket: .loved, rank: 0),
            stop(added, bucket: .meh, rank: 3, latitude: 37.76, longitude: -122.42),
            stop(unranked, name: "Just added", bucket: nil, rank: nil),
            stop(alsoAdded, name: "Bar", bucket: .fine, rank: 1)
        ], serverStopIds: [kept])

        XCTAssertEqual(rows.map { $0["id"] as? String }, [added, unranked, alsoAdded],
                       "every stop with no row yet is inserted, ranked or not")
        for row in rows {
            XCTAssertEqual(row["night_id"] as? String, nightId)
            XCTAssertTrue(JSONSerialization.isValidJSONObject(row))
        }
        XCTAssertEqual(rows[0]["bucket"] as? String, Bucket.meh.rawValue)
        XCTAssertEqual(rows[0]["category_rank"] as? Int, 3)
        XCTAssertEqual(rows[0]["sort_order"] as? Int, 1)
        XCTAssertEqual(rows[0]["latitude"] as? Double, 37.76)
        // The stop just added: its place on the night, no rank columns at all.
        XCTAssertEqual(rows[1]["name"] as? String, "Just added")
        XCTAssertEqual(rows[1]["sort_order"] as? Int, 2)
        XCTAssertNil(rows[1]["bucket"])
        XCTAssertNil(rows[1]["category_rank"])
        XCTAssertEqual(rows[2]["bucket"] as? String, Bucket.fine.rawValue)
        XCTAssertEqual(rows[2]["category_rank"] as? Int, 1)
        XCTAssertEqual(rows[2]["sort_order"] as? Int, 3)
    }

    /// A stop with only half a rank (a bucket but no category_rank, or the reverse) is inserted
    /// with the half it has; nothing invents the other half.
    func testStopWithHalfARankIsInsertedWithWhatItHas() {
        let rows = insertRows([
            stop(added, bucket: .loved, rank: nil),
            stop(alsoAdded, bucket: nil, rank: 2)
        ])
        XCTAssertEqual(rows.map { $0["id"] as? String }, [added, alsoAdded])
        XCTAssertEqual(rows[0]["bucket"] as? String, Bucket.loved.rawValue)
        XCTAssertNil(rows[0]["category_rank"])
        XCTAssertNil(rows[1]["bucket"])
        XCTAssertEqual(rows[1]["category_rank"] as? Int, 2)
    }

    func testMissingRankColumnIsNotRetried() {
        let rows = insertRows([stop(added, bucket: .fine, rank: 1, latitude: 37.76, longitude: -122.42)])
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(missingColumn("category_rank"), rows: rows),
                       "a missing rank column must fail the save, not retry it")
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(missingColumn("bucket"), rows: rows))
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(
            Err.http(status: 400, code: "42703", message: "column stops.category_rank does not exist"),
            rows: rows))
    }

    /// A save that fails is shown with the existing Edit Night message. The server's raw reason
    /// (a PostgREST schema-cache message) is not shown (BB-17 follow-up).
    func testFailedInsertSurfacesAsTheStopChangesError() {
        let error = EditedStopsFailedError(reason: missingColumn("bucket").localizedDescription)
        XCTAssertEqual(error.localizedDescription, "Your stop changes didn't save. Try again.")
    }

    func testOtherFailuresAreNotRetried() {
        let rows = insertRows([stop(added, bucket: .fine, rank: 1, latitude: 37.76, longitude: -122.42)])
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(
            Err.http(status: 500, code: "XX000", message: "boom"), rows: rows))
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(
            Err.http(status: 403, code: "42501", message: "new row violates row-level security policy"), rows: rows))
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(Err.api("offline"), rows: rows))
    }

    func testMissingCoordinatesRetryKeepsTheRank() {
        let rows = insertRows([stop(added, bucket: .loved, rank: 2, latitude: 37.76, longitude: -122.42)])
        XCTAssertTrue(retriesSyncStopsWithoutCoordinates(missingColumn("latitude"), rows: rows))

        let retried = stopRowsWithoutCoordinates(rows)
        XCTAssertEqual(retried.count, 1)
        XCTAssertNil(retried[0]["latitude"])
        XCTAssertNil(retried[0]["longitude"])
        XCTAssertEqual(retried[0]["bucket"] as? String, Bucket.loved.rawValue)
        XCTAssertEqual(retried[0]["category_rank"] as? Int, 2)
        XCTAssertEqual(retried[0]["id"] as? String, added)
        XCTAssertEqual(retried[0]["name"] as? String, "Tartine")
    }

    func testRowsWithoutCoordinatesAreNotRetried() {
        let rows = insertRows([stop(added, bucket: .loved, rank: 0)])
        XCTAssertFalse(retriesSyncStopsWithoutCoordinates(missingColumn("latitude"), rows: rows))
    }
}

/// `saveEditedStops` end to end, against `StubNetwork` (SessionExpiryTests.swift): nothing leaves
/// the test. The stub plays a server that is missing a column, and the tests check what the save
/// actually posts to `stops`.
@MainActor
final class EditNightSaveStopRankTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "55555555-5555-4555-8555-555555555555"
    private let nightId = "66666666-6666-4666-8666-666666666666"
    private let added = "77777777-7777-4777-8777-777777777777"

    /// The stops inserts the save sent, each as its decoded JSON rows.
    private final class Posts: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [[[String: Any]]] = []
        func add(_ rows: [[String: Any]]) { lock.withLock { list.append(rows) } }
        var all: [[[String: Any]]] { lock.withLock { list } }
    }

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// A URLProtocol usually sees the body as a stream, not `httpBody`.
    nonisolated private static func body(of rq: URLRequest) -> Data? {
        if let data = rq.httpBody { return data }
        guard let stream = rq.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    nonisolated private static func pgrst204(_ column: String) -> String {
        #"{"code":"PGRST204","message":"Could not find the '\#(column)' column of 'stops' in the schema cache"}"#
    }

    /// The night has no stop rows yet. Each stops insert is recorded and answered by `insert`.
    /// Everything else (want-to-try, error reports) gets an empty success.
    private func stub(posts: Posts, insert: @escaping @Sendable ([[String: Any]]) -> (Int, String)) {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            let method = rq.httpMethod ?? "GET"
            if path == "/rest/v1/stops", method == "GET" { return (200, "[]") }
            if path == "/rest/v1/stops", method == "POST" {
                let rows = Self.body(of: rq)
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
                posts.add(rows)
                return insert(rows)
            }
            return (200, "[]")
        }
    }

    private func newStop(latitude: Double? = nil, longitude: Double? = nil) -> SyncStop {
        SyncStop(id: added, name: "Tartine", category: .dinner, subtype: nil, area: "Mission",
                 highlight: false, bucket: .loved, categoryRank: 2, timeMinutes: 21 * 60,
                 latitude: latitude, longitude: longitude)
    }

    /// The regression. A server without the rank columns used to get the new stop a second time
    /// with bucket and category_rank stripped, and the save "worked". Now the one insert goes with
    /// the rank, fails, and Save reports it.
    func testServerWithoutRankColumnsFailsTheSaveInsteadOfStrippingTheRank() async {
        let posts = Posts()
        let bucketMissing = Self.pgrst204("bucket")
        stub(posts: posts) { rows in
            rows.contains { $0["bucket"] != nil } ? (400, bucketMissing) : (201, "")
        }

        do {
            try await SupabaseAPI.shared.saveEditedStops(nightId: nightId, ordered: [newStop()])
            XCTFail("The save must fail, not land the stop without its rank.")
        } catch let error as EditedStopsFailedError {
            XCTAssertEqual(error.localizedDescription, "Your stop changes didn't save. Try again.")
        } catch {
            XCTFail("Expected EditedStopsFailedError, got \(error)")
        }

        XCTAssertEqual(posts.all.count, 1, "the insert is not retried")
        for rows in posts.all {
            for row in rows {
                XCTAssertEqual(row["bucket"] as? String, Bucket.loved.rawValue)
                XCTAssertEqual(row["category_rank"] as? Int, 2)
            }
        }
    }

    /// Before the stop_coordinates migration: the insert is sent once more without latitude and
    /// longitude, and that retry still carries the rank.
    func testServerWithoutCoordinatesGetsTheStopWithItsRank() async throws {
        let posts = Posts()
        let latitudeMissing = Self.pgrst204("latitude")
        stub(posts: posts) { rows in
            rows.contains { $0["latitude"] != nil } ? (400, latitudeMissing) : (201, "")
        }

        try await SupabaseAPI.shared.saveEditedStops(
            nightId: nightId, ordered: [newStop(latitude: 37.76, longitude: -122.42)])

        let sent = posts.all
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.first?.first?["latitude"] as? Double, 37.76)
        let retried = try XCTUnwrap(sent.last?.first)
        XCTAssertNil(retried["latitude"])
        XCTAssertNil(retried["longitude"])
        XCTAssertEqual(retried["id"] as? String, added)
        XCTAssertEqual(retried["bucket"] as? String, Bucket.loved.rawValue)
        XCTAssertEqual(retried["category_rank"] as? Int, 2)
    }

    func testOtherInsertFailureIsReportedAndNotRetried() async {
        let posts = Posts()
        stub(posts: posts) { _ in (500, #"{"code":"XX000","message":"boom"}"#) }

        do {
            try await SupabaseAPI.shared.saveEditedStops(
                nightId: nightId, ordered: [newStop(latitude: 37.76, longitude: -122.42)])
            XCTFail("The save must fail.")
        } catch let error as EditedStopsFailedError {
            XCTAssertEqual(error.localizedDescription, "Your stop changes didn't save. Try again.")
        } catch {
            XCTFail("Expected EditedStopsFailedError, got \(error)")
        }
        XCTAssertEqual(posts.all.count, 1)
    }
}
