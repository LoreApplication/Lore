import XCTest
import LoreCore
@testable import LoreApp

/// The screenshot harness's pages (`people-list@2`) and its recap, Year in Review and ranking
/// screens, which the #335 audit found missing. Offline: made-up data only.
@MainActor
final class ScreenshotHarnessTests: XCTestCase {

    func testAPageIsReadOffTheEndOfAScreensName() {
        XCTAssertEqual(ShotPage("people-list").screen, "people-list")
        XCTAssertEqual(ShotPage("people-list").page, 1)
        XCTAssertEqual(ShotPage("people-list@2").screen, "people-list")
        XCTAssertEqual(ShotPage("people-list@2").page, 2)
        XCTAssertEqual(ShotPage("share-end-dark@3").screen, "share-end-dark")
        XCTAssertEqual(ShotPage("who@0").page, 1)
        XCTAssertEqual(ShotPage("who@x").screen, "who@x")
        // RankShotScreen reads its own page.
        XCTAssertEqual(ShotPage("rank-year@3").screen, "rank-year@3")
        XCTAssertEqual(RankShotScreen.Shot("rank-year@3")?.page, 3)
    }

    /// The recap shots' account went out last week on a run of weeks, so the card, the sheet and the
    /// shared image all show the streak line (Ben, Dec 17 2026).
    func testTheRecapShotsHaveAStreakToShow() throws {
        let model = AppModel()
        model.db = RankShotScreen.demoDatabase()
        let recap = try XCTUnwrap(model.lastWeekRecap())
        let streak = model.recapStreak(for: recap, nightsInDates: [])
        XCTAssertGreaterThanOrEqual(streak, 2)
        XCTAssertNotNil(WeeklyRecapCard.streakLine(streak))
        XCTAssertNotNil(WeeklyRecapView.shareImage(recap: recap, streak: streak, colorScheme: .light, scale: 1))
    }

    func testEachRankingShotOpensOnItsOwnStep() throws {
        let db = RankShotScreen.demoDatabase()
        let gut = try XCTUnwrap(RankShotScreen.demoRanking(view: "gut", db: db)?.ranker?.step)
        guard case .gut = gut else { return XCTFail("gut opens on \(gut)") }
        let showdown = try XCTUnwrap(RankShotScreen.demoRanking(view: "showdown", db: db)?.ranker?.step)
        guard case .showdown = showdown else { return XCTFail("showdown opens on \(showdown)") }
        let compare = try XCTUnwrap(RankShotScreen.demoRanking(view: "compare", db: db)?.ranker?.step)
        guard case .compare = compare else { return XCTFail("compare opens on \(compare)") }
        let night = try XCTUnwrap(RankShotScreen.demoRanking(view: "night", db: db))
        let nightStep = try XCTUnwrap(night.ranker?.step)
        guard case .night = nightStep else { return XCTFail("night opens on \(nightStep)") }
        XCTAssertTrue(night.climbs.isEmpty, "a climb covers the night's question")
        XCTAssertNil(RankShotScreen.demoRanking(view: "recap", db: db))
    }
}
