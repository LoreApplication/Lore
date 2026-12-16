import XCTest
import LoreCore
@testable import LoreApp

/// `compare_night` rows. With #129 it also returns tagged friends who haven't ranked yet:
/// null night_id, bucket and rank_index, is_owner false. One such row must not fail the decode.
final class CompareNightRowTests: XCTestCase {

    private let json = """
    [{"user_id":"OWNER","username":"mollie","display_name":"Mollie","avatar_url":null,
      "night_id":"5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01","bucket":"loved","rank_index":0,"is_owner":true},
     {"user_id":"sam","username":"sam","display_name":null,"avatar_url":null,
      "night_id":null,"bucket":null,"rank_index":null,"is_owner":false},
     {"user_id":"me","username":"noah","display_name":"","avatar_url":"https://example.com/a.png",
      "night_id":"22222222-2222-4222-8222-222222222222","bucket":"fine","rank_index":3,"is_owner":false}]
    """

    private func decoded() throws -> [SBCompareRow] {
        try JSONDecoder().decode([SBCompareRow].self, from: Data(json.utf8))
    }

    func testRowWithNullNightBucketAndRankDecodes() throws {
        let rows = try decoded()
        XCTAssertEqual(rows.count, 3)
        let sam = rows[1]
        XCTAssertNil(sam.nightId)
        XCTAssertNil(sam.bucket)
        XCTAssertNil(sam.rankIndex)
        XCTAssertFalse(sam.isOwner)
        XCTAssertFalse(sam.hasRanked)
        XCTAssertEqual(sam.shownName, "sam")
        XCTAssertTrue(rows[0].hasRanked)
        XCTAssertEqual(rows[2].nightId, "22222222-2222-4222-8222-222222222222")
    }

    /// Without #129's migration every row has a night; those still decode the same.
    func testRowsBeforeTheMigrationStillDecode() throws {
        let rows = try decoded().filter(\.hasRanked)
        XCTAssertEqual(rows.map(\.nightId), ["5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01",
                                            "22222222-2222-4222-8222-222222222222"])
    }

    /// A row that hasn't ranked yet becomes a side with no place and no bucket.
    func testNotRankedRowHasNoPlaceOrBucket() throws {
        let all = try decoded()
        let sides = compareSides(rows: compareSideRows(all), myId: "ME")
        XCTAssertEqual(sides, [
            CompareSide(name: "noah", position: 4, bucket: .fine, isMe: true),
            CompareSide(name: "Mollie", position: 1, bucket: .loved, isMe: false),
            CompareSide(name: "sam", position: nil, bucket: nil, isMe: false)
        ])
        XCTAssertFalse(sides[2].hasRanked)
    }

    /// If the server ever sends a stray bucket or rank on a row with no night, it is ignored.
    func testNotRankedRowIgnoresAStrayRank() throws {
        let row = try JSONDecoder().decode(SBCompareRow.self, from: Data("""
        {"user_id":"sam","username":"sam","display_name":null,"avatar_url":null,
         "night_id":null,"bucket":"meh","rank_index":2,"is_owner":false}
        """.utf8))
        let sides = compareSides(rows: compareSideRows([row]), myId: "me")
        XCTAssertEqual(sides, [CompareSide(name: "sam", position: nil, bucket: nil, isMe: false)])
    }

    /// One person with a ranked row and a not-yet-ranked row shows as ranked, whatever the order.
    func testRankedRowWinsOverANotRankedRowForTheSamePerson() throws {
        let all = try decoded()
        let notRankedMe = try JSONDecoder().decode(SBCompareRow.self, from: Data("""
        {"user_id":"ME","username":"noah","display_name":null,"avatar_url":null,
         "night_id":null,"bucket":null,"rank_index":null,"is_owner":false}
        """.utf8))
        let sides = compareSides(rows: compareSideRows([notRankedMe] + all), myId: "me")
        XCTAssertEqual(sides.first, CompareSide(name: "noah", position: 4, bucket: .fine, isMe: true))
        XCTAssertEqual(sides.count, 3)
    }

    /// "Rank it too": a row for you with no night means you haven't ranked it, so it is not a copy.
    func testMyRankedCopyIgnoresANotRankedRow() throws {
        let notRankedMe = try JSONDecoder().decode(SBCompareRow.self, from: Data("""
        {"user_id":"me","username":"noah","display_name":null,"avatar_url":null,
         "night_id":null,"bucket":null,"rank_index":null,"is_owner":false}
        """.utf8))
        let all = try decoded()
        XCTAssertNil(myRankedCopyId(in: [notRankedMe], me: "ME"))
        XCTAssertEqual(myRankedCopyId(in: [notRankedMe] + all, me: "ME"),
                       "22222222-2222-4222-8222-222222222222")
        XCTAssertNil(myRankedCopyId(in: all, me: nil))
        XCTAssertNil(myRankedCopyId(in: all, me: "owner"), "the owner's row is never a copy")
    }
}
