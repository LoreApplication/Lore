import XCTest
@testable import LoreCore

/// Ben's review of #278: the "Top x% in NYC" row went away after a Profile visit offline,
/// because a failed `my_city_rank()` load read as "no bucket". A failed load now keeps the
/// last known rank; only the server's own answer changes it.
final class CityRankOfflineTests: XCTestCase {

    func testAFailedLoadKeepsTheLastKnownRank() {
        XCTAssertEqual(cityRankAfterLoad(.failed, current: .top5), .top5)
        for bucket in CityRankBucket.allCases {
            XCTAssertEqual(cityRankAfterLoad(.failed, current: bucket), bucket)
        }
    }

    func testAFailedLoadBeforeAnyAnswerShowsNothing() {
        XCTAssertNil(cityRankAfterLoad(.failed, current: nil))
    }

    func testTheServersAnswerReplacesTheRank() {
        XCTAssertEqual(cityRankAfterLoad(.answered(.top10), current: nil), .top10)
        XCTAssertEqual(cityRankAfterLoad(.answered(.top2), current: .top10), .top2)
    }

    /// The server saying "no bucket" (under its floor, or below the top half) still hides it.
    func testTheServerSayingNoBucketHidesTheRow() {
        XCTAssertNil(cityRankAfterLoad(.answered(nil), current: .top5))
        XCTAssertNil(cityRankAfterLoad(.answered(nil), current: nil))
    }

    /// Online, offline, offline again, then online: the row stays up while offline.
    func testASequenceOfVisits() {
        var shown: CityRankBucket? = nil
        shown = cityRankAfterLoad(.answered(.top15), current: shown)
        XCTAssertEqual(shown, .top15)
        shown = cityRankAfterLoad(.failed, current: shown)
        shown = cityRankAfterLoad(.failed, current: shown)
        XCTAssertEqual(shown, .top15)
        shown = cityRankAfterLoad(.answered(.top10), current: shown)
        XCTAssertEqual(shown, .top10)
    }
}
