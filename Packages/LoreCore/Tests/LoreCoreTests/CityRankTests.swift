import XCTest
@testable import LoreCore

/// The "Top x% in NYC" rank: buckets only, nothing below the top half, never "bottom".
final class CityRankTests: XCTestCase {

    func testBucketsFromTopPercent() {
        XCTAssertEqual(CityRankBucket(topPercent: 0.4), .top1)
        XCTAssertEqual(CityRankBucket(topPercent: 1), .top1)
        XCTAssertEqual(CityRankBucket(topPercent: 1.01), .top5)
        XCTAssertEqual(CityRankBucket(topPercent: 9.9), .top10)
        XCTAssertEqual(CityRankBucket(topPercent: 25), .top25)
        XCTAssertEqual(CityRankBucket(topPercent: 50), .top50)
    }

    func testNothingBelowTheTopHalf() {
        XCTAssertNil(CityRankBucket(topPercent: 50.1))
        XCTAssertNil(CityRankBucket(topPercent: 99))
        XCTAssertNil(CityRankBucket(topPercent: -1))
        XCTAssertNil(CityRankBucket(topPercent: .nan))
    }

    func testLabels() {
        XCTAssertEqual(CityRankBucket.allCases.map(\.label), ["Top 1%", "Top 5%", "Top 10%", "Top 25%", "Top 50%"])
        XCTAssertEqual(cityRankLine(.top5), "Top 5% in NYC")
        for bucket in CityRankBucket.allCases {
            XCTAssertFalse(cityRankLine(bucket).lowercased().contains("bottom"))
        }
    }

    func testDecodesTheRPCReply() {
        XCTAssertEqual(cityRankBucket(fromRPCBody: Data(#"[{"bucket":5}]"#.utf8)), .top5)
        XCTAssertEqual(cityRankBucket(fromRPCBody: Data(#"{"bucket":25}"#.utf8)), .top25)
        XCTAssertNil(cityRankBucket(fromRPCBody: Data("[]".utf8)), "under the floor or below the top half")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":null}]"#.utf8)))
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":75}]"#.utf8)), "not a bucket")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data("not json".utf8)))
    }
}
