import XCTest
import LoreCore
@testable import LoreApp

/// Date labels, price strings and score bands: the small helpers every card uses.
final class DisplayHelpersTests: XCTestCase {

    // MARK: formatDateLabel

    func testISODateBecomesShortMonthDay() {
        XCTAssertEqual(formatDateLabel("2026-12-08"), "Dec 8")
        XCTAssertEqual(formatDateLabel("2026-01-31"), "Jan 31")
    }

    func testLeapDayFormats() {
        XCTAssertEqual(formatDateLabel("2024-02-29"), "Feb 29")
    }

    func testNonISODatesPassThroughUnchanged() {
        for s in ["May 3", "", "2026-1-5", "12/08/2026", "2026-12-08T21:00:00Z", "yesterday"] {
            XCTAssertEqual(formatDateLabel(s), s, s)
        }
    }

    // MARK: priceStr

    func testPriceStringClampsBetweenOneAndFour() {
        XCTAssertEqual(priceStr(nil), "")
        XCTAssertEqual(priceStr(0), "")
        XCTAssertEqual(priceStr(-2), "")
        XCTAssertEqual(priceStr(1), "$")
        XCTAssertEqual(priceStr(3), "$$$")
        XCTAssertEqual(priceStr(4), "$$$$")
        XCTAssertEqual(priceStr(9), "$$$$")
    }

    // MARK: bandForScore / displayBand

    func testBandBoundariesFollowTheConfig() {
        let c = RankingConfig.standard
        XCTAssertEqual(bandForScore(c.lovedHigh).key, .loved)
        XCTAssertEqual(bandForScore(c.lovedLow).key, .loved)
        XCTAssertEqual(bandForScore(c.lovedLow - 0.01).key, .fine)
        XCTAssertEqual(bandForScore(c.fineLow).key, .fine)
        XCTAssertEqual(bandForScore(c.fineLow - 0.01).key, .meh)
        XCTAssertEqual(bandForScore(0).key, .meh)
    }

    func testMissingScoreShowsAsFine() {
        XCTAssertEqual(bandForScore(nil).key, .fine)
    }

    func testBandLabelsMatchTheirBuckets() {
        XCTAssertEqual(band(for: .loved).label, "Loved it")
        XCTAssertEqual(band(for: .fine).label, "It was fine")
        XCTAssertEqual(band(for: .meh).label, "Not great")
    }

    func testHiddenScoresShowThePickedBucketNotTheNumber() {
        // A Meh night that happens to score high still reads Meh while numbers are hidden.
        XCTAssertEqual(displayBand(bucket: .meh, score: 9.5, scoresVisible: false).key, .meh)
        XCTAssertEqual(displayBand(bucket: .loved, score: 1.0, scoresVisible: false).key, .loved)
    }

    func testVisibleScoresFollowTheNumber() {
        XCTAssertEqual(displayBand(bucket: .meh, score: 9.5, scoresVisible: true).key, .loved)
    }

    func testNoBucketFallsBackToTheScore() {
        XCTAssertEqual(displayBand(bucket: nil, score: 2.0, scoresVisible: false).key, .meh)
        XCTAssertEqual(displayBand(bucket: nil, score: nil, scoresVisible: false).key, .fine)
    }
}
