import XCTest
@testable import LoreCore

/// The request and reply of `add_stop_with_rank`, the one call that saves a stop with its rank.
final class AddStopWithRankTests: XCTestCase {

    private func full() -> AddStopWithRankParams {
        AddStopWithRankParams(
            nightId: "11111111-1111-1111-1111-111111111111",
            stopId: "22222222-2222-2222-2222-222222222222",
            name: "Blue Bottle", category: .coffee, subtype: "Cafe", area: "Mission",
            highlight: true, sortOrder: 3, timeMinutes: 23 * 60,
            latitude: 37.76, longitude: -122.42, bucket: .meh, categoryRank: 4)
    }

    func testBodyCarriesTheStopAndItsRank() {
        let b = full().rpcBody
        XCTAssertEqual(b["p_night_id"] as? String, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(b["p_stop_id"] as? String, "22222222-2222-2222-2222-222222222222")
        XCTAssertEqual(b["p_name"] as? String, "Blue Bottle")
        XCTAssertEqual(b["p_category"] as? String, "Coffee", "the same category text stops rows hold")
        XCTAssertEqual(b["p_subtype"] as? String, "Cafe")
        XCTAssertEqual(b["p_area"] as? String, "Mission")
        XCTAssertEqual(b["p_highlight"] as? Bool, true)
        XCTAssertEqual(b["p_sort_order"] as? Int, 3)
        XCTAssertEqual(b["p_time_minutes"] as? Int, 23 * 60)
        XCTAssertEqual(b["p_latitude"] as? Double, 37.76)
        XCTAssertEqual(b["p_longitude"] as? Double, -122.42)
        XCTAssertEqual(b["p_bucket"] as? String, "meh")
        XCTAssertEqual(b["p_category_rank"] as? Int, 4)
        XCTAssertEqual(b.count, 13)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(b))
    }

    func testOptionalInputsLeftOutWhenNilButTheRankAlwaysGoes() {
        let p = AddStopWithRankParams(nightId: "n", stopId: nil, name: "Bar", category: .drinks,
                                      bucket: .fine, categoryRank: 0)
        let b = p.rpcBody
        XCTAssertEqual(Set(b.keys), ["p_night_id", "p_name", "p_category", "p_highlight",
                                     "p_bucket", "p_category_rank"])
        XCTAssertEqual(b["p_bucket"] as? String, "fine")
        XCTAssertEqual(b["p_category_rank"] as? Int, 0)
        XCTAssertEqual(b["p_highlight"] as? Bool, false)
    }

    func testCoordinatesGoOnlyAsAFinitePair() {
        let half = AddStopWithRankParams(nightId: "n", stopId: nil, name: "Bar", category: .drinks,
                                         latitude: 37.7, longitude: nil, bucket: .fine, categoryRank: 0)
        XCTAssertNil(half.rpcBody["p_latitude"])
        let bad = AddStopWithRankParams(nightId: "n", stopId: nil, name: "Bar", category: .drinks,
                                        latitude: .nan, longitude: -122.4, bucket: .fine, categoryRank: 0)
        XCTAssertNil(bad.rpcBody["p_latitude"])
        XCTAssertNil(bad.rpcBody["p_longitude"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(bad.rpcBody))
    }

    // MARK: Reply

    private let row = """
    {"id":"22222222-2222-2222-2222-222222222222","night_id":"11111111-1111-1111-1111-111111111111",
     "bucket":"loved","category_rank":2,"sort_order":5}
    """

    func testReadsTheOneRowArrayPostgRESTSends() {
        let out = addedStopWithRank(fromRPCBody: Data("[\(row)]".utf8))
        XCTAssertEqual(out, AddedStopWithRank(id: "22222222-2222-2222-2222-222222222222",
                                              nightId: "11111111-1111-1111-1111-111111111111",
                                              bucket: .loved, categoryRank: 2, sortOrder: 5))
    }

    func testReadsASingleObjectToo() {
        XCTAssertEqual(addedStopWithRank(fromRPCBody: Data(row.utf8))?.categoryRank, 2)
    }

    func testNullSortOrderIsFine() {
        let body = #"[{"id":"s","night_id":"n","bucket":"meh","category_rank":0,"sort_order":null}]"#
        XCTAssertNil(addedStopWithRank(fromRPCBody: Data(body.utf8))?.sortOrder)
        XCTAssertEqual(addedStopWithRank(fromRPCBody: Data(body.utf8))?.bucket, .meh)
    }

    func testAnythingElseIsNil() {
        XCTAssertNil(addedStopWithRank(fromRPCBody: Data("[]".utf8)), "no row: nothing was saved")
        XCTAssertNil(addedStopWithRank(fromRPCBody: Data("[\(row),\(row)]".utf8)))
        XCTAssertNil(addedStopWithRank(fromRPCBody: Data(#"{"id":"s","night_id":"n","bucket":null,"category_rank":0}"#.utf8)),
                     "a reply without a rank is not a saved stop")
        XCTAssertNil(addedStopWithRank(fromRPCBody: Data("not json".utf8)))
    }
}
