import XCTest
@testable import LoreCore

/// The "Top x% in NYC" rank: buckets only, nothing below the top half, never "bottom".
final class CityRankTests: XCTestCase {

    /// The ten tiers, smallest first (Ben's call, Dec 16).
    private let tiers = [1, 2, 5, 10, 15, 20, 25, 30, 40, 50]

    func testTheTenTiers() {
        XCTAssertEqual(CityRankBucket.allCases.map(\.rawValue), tiers)
        XCTAssertEqual(CityRankBucket.allCases.count, 10)
    }

    func testBucketsFromTopPercent() {
        XCTAssertEqual(CityRankBucket(topPercent: 0), .top1)
        XCTAssertEqual(CityRankBucket(topPercent: 0.4), .top1)
        XCTAssertEqual(CityRankBucket(topPercent: 1.5), .top2)
        XCTAssertEqual(CityRankBucket(topPercent: 3.3), .top5)
        XCTAssertEqual(CityRankBucket(topPercent: 9.9), .top10)
        XCTAssertEqual(CityRankBucket(topPercent: 13.3), .top15)
        XCTAssertEqual(CityRankBucket(topPercent: 16.7), .top20)
        XCTAssertEqual(CityRankBucket(topPercent: 23.3), .top25)
        XCTAssertEqual(CityRankBucket(topPercent: 26.7), .top30)
        XCTAssertEqual(CityRankBucket(topPercent: 33.3), .top40)
        XCTAssertEqual(CityRankBucket(topPercent: 43.3), .top50)
    }

    /// Exactly on a tier is that tier; just past it is the next one up.
    func testEveryTierBoundary() {
        for (i, tier) in tiers.enumerated() {
            let edge = Double(tier)
            XCTAssertEqual(CityRankBucket(topPercent: edge)?.rawValue, tier, "exactly \(tier)%")
            XCTAssertEqual(CityRankBucket(topPercent: edge - 0.01)?.rawValue, tier, "just under \(tier)%")
            let next = i + 1 < tiers.count ? tiers[i + 1] : nil
            XCTAssertEqual(CityRankBucket(topPercent: edge + 0.01)?.rawValue, next, "just over \(tier)%")
        }
    }

    func testNothingBelowTheTopHalf() {
        XCTAssertNil(CityRankBucket(topPercent: 50.01))
        XCTAssertNil(CityRankBucket(topPercent: 50.1))
        XCTAssertNil(CityRankBucket(topPercent: 60))
        XCTAssertNil(CityRankBucket(topPercent: 99))
        XCTAssertNil(CityRankBucket(topPercent: 100))
        XCTAssertNil(CityRankBucket(topPercent: -1))
        XCTAssertNil(CityRankBucket(topPercent: .nan))
        XCTAssertNil(CityRankBucket(topPercent: .infinity))
    }

    func testLabels() {
        XCTAssertEqual(CityRankBucket.allCases.map(\.label),
                       ["Top 1%", "Top 2%", "Top 5%", "Top 10%", "Top 15%",
                        "Top 20%", "Top 25%", "Top 30%", "Top 40%", "Top 50%"])
        XCTAssertEqual(cityRankLine(.top5), "Top 5% in NYC")
        XCTAssertEqual(cityRankLine(.top2), "Top 2% in NYC")
        XCTAssertEqual(cityRankLine(.top40), "Top 40% in NYC")
        for bucket in CityRankBucket.allCases {
            XCTAssertFalse(cityRankLine(bucket).lowercased().contains("bottom"))
        }
    }

    func testDecodesTheRPCReply() {
        XCTAssertEqual(cityRankBucket(fromRPCBody: Data(#"[{"bucket":5}]"#.utf8)), .top5)
        XCTAssertEqual(cityRankBucket(fromRPCBody: Data(#"{"bucket":25}"#.utf8)), .top25)
        for tier in tiers {
            XCTAssertEqual(cityRankBucket(fromRPCBody: Data(#"[{"bucket":\#(tier)}]"#.utf8))?.rawValue, tier)
        }
        XCTAssertNil(cityRankBucket(fromRPCBody: Data("[]".utf8)), "under the floor or below the top half")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":null}]"#.utf8)))
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":75}]"#.utf8)), "not a bucket")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":3}]"#.utf8)), "not a bucket")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data(#"[{"bucket":35}]"#.utf8)), "not a bucket")
        XCTAssertNil(cityRankBucket(fromRPCBody: Data("not json".utf8)))
    }

    func testOwnRankExplainerSaysHowItWorksAndWhyItHides() {
        XCTAssertEqual(OwnCityRankCopy.title(.top5), "Top 5% in NYC")
        XCTAssertTrue(OwnCityRankCopy.explainer.contains("NYC only"))
        XCTAssertTrue(OwnCityRankCopy.explainer.contains("at least 20 people"))
        XCTAssertTrue(OwnCityRankCopy.explainer.contains("Below the top half it stays hidden"))
        XCTAssertTrue(OwnCityRankCopy.explainer.contains("never a bottom rank"))
        XCTAssertTrue(OwnCityRankCopy.explainer.contains("Anonymous trends"))
    }
}
