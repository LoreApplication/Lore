import XCTest
@testable import LoreCore

/// First-open tips (`FirstTips`): which one shows where, once each, one at a time, and never for
/// someone who already logs nights.
final class FirstTipsTests: XCTestCase {

    private let new = FirstTipsRecord(nightCount: 0)

    private func showing(_ tab: MainTab, logging: Bool = false, covered: Bool = false, feedIsFree: Bool = true,
                         _ record: FirstTipsRecord?) -> FirstTip? {
        FirstTips.showing(tab: tab, isLogging: logging, covered: covered, feedIsFree: feedIsFree, record: record)
    }

    func testEachPlaceHasItsOwn() {
        XCTAssertEqual(showing(.feed, new), .feed)
        XCTAssertEqual(showing(.lists, new), .lists)
        XCTAssertEqual(showing(.explore, new), .explore)
        XCTAssertEqual(showing(.profile, new), .you)
        XCTAssertNil(showing(.activity, new))
        XCTAssertEqual(showing(.profile, logging: true, new), .log, "logging is over the tab")
    }

    func testEachShowsOnce() {
        var record = new
        for tip in FirstTip.allCases {
            XCTAssertTrue(record.isDue(tip))
            record.markSeen(tip)
            XCTAssertFalse(record.isDue(tip))
        }
        for tab in MainTab.allCases { XCTAssertNil(showing(tab, record)) }
        XCTAssertNil(showing(.feed, logging: true, record))
    }

    func testSeeingOneLeavesTheOthers() {
        var record = new
        record.markSeen(.you)
        XCTAssertNil(showing(.profile, record))
        XCTAssertEqual(showing(.lists, record), .lists)
    }

    func testNobodyWithANightGetsThem() {
        let updated = FirstTipsRecord(nightCount: 1)
        for tip in FirstTip.allCases { XCTAssertFalse(updated.isDue(tip)) }
        for tab in MainTab.allCases { XCTAssertNil(showing(tab, updated)) }
    }

    func testNothingBeforeTheirNightsAreKnown() {
        for tab in MainTab.allCases { XCTAssertNil(showing(tab, nil)) }
    }

    func testNeverUnderSomethingElse() {
        for tab in MainTab.allCases { XCTAssertNil(showing(tab, covered: true, new)) }
    }

    /// The feed loads behind first run, where nothing on it has been seen.
    func testTheFeedIsInSightOnlyWhenNothingIsOverIt() {
        XCTAssertTrue(FirstTips.feedIsInSight(tab: .feed, isLogging: false, covered: false))
        XCTAssertFalse(FirstTips.feedIsInSight(tab: .feed, isLogging: false, covered: true))
        XCTAssertFalse(FirstTips.feedIsInSight(tab: .feed, isLogging: true, covered: false))
        XCTAssertFalse(FirstTips.feedIsInSight(tab: .profile, isLogging: false, covered: false))
    }

    func testTheFeedWaitsForCardsAboutARealNight() {
        XCTAssertNil(showing(.feed, feedIsFree: false, new))
        XCTAssertEqual(showing(.lists, feedIsFree: false, new), .lists, "only the feed's own")

        for card in [FeedTopCard.newYears, .joined, .lastNight] {
            XCTAssertFalse(FirstTips.feedIsFree(isLoaded: true, topCard: card, logCard: nil))
        }
        XCTAssertFalse(FirstTips.feedIsFree(isLoaded: true, topCard: .logNight, logCard: .lastNight("2026-12-26")))
        XCTAssertTrue(FirstTips.feedIsFree(isLoaded: true, topCard: .logNight, logCard: .firstNight))
        XCTAssertTrue(FirstTips.feedIsFree(isLoaded: true, topCard: .guide, logCard: nil))
        XCTAssertTrue(FirstTips.feedIsFree(isLoaded: true, topCard: nil, logCard: nil))
        XCTAssertFalse(FirstTips.feedIsFree(isLoaded: false, topCard: nil, logCard: nil))
    }

    func testTheRecordIsKeptPerAccount() throws {
        XCTAssertNil(FirstTipsRecord.key(userId: nil))
        XCTAssertNil(FirstTipsRecord.key(userId: " "))
        XCTAssertNotEqual(FirstTipsRecord.key(userId: "a"), FirstTipsRecord.key(userId: "b"))
        var record = new
        record.markSeen(.explore)
        let back = try JSONDecoder().decode(FirstTipsRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(back, record)
    }

    /// Who sees a night is said while logging one, with the switch's own name. Not "friends you tag": on
    /// a private account they only see it if they follow you.
    func testTheLogTipSaysWhoSeesIt() {
        XCTAssertFalse(FirstTip.log.line.contains("tag"))
        for word in ["Your followers", OnlyMeCopy.title] {
            XCTAssertTrue(FirstTip.log.line.contains(word), word)
        }
    }

    /// Two very short sentences at most (Noah: "super concise").
    func testTheyStayShort() {
        for tip in FirstTip.allCases {
            XCTAssertLessThanOrEqual(tip.line.count, 110, tip.rawValue)
            XCTAssertLessThanOrEqual(tip.line.components(separatedBy: ". ").count, 2, tip.rawValue)
        }
    }
}
