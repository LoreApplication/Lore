import XCTest
@testable import LoreCore

/// The first five minutes: when each empty state shows, the reveal's unlock card, and the
/// example content (design/v3 First5Nights, First5Feed, First5Spots, First5Reveal).
final class FirstRunTests: XCTestCase {

    // MARK: Empty states

    func testNightsFirstRunOnlyWithNoNights() {
        XCTAssertTrue(nightsShowsFirstRun(nightCount: 0))
        XCTAssertFalse(nightsShowsFirstRun(nightCount: 1))
        XCTAssertFalse(nightsShowsFirstRun(nightCount: 12))
    }

    func testSpotsFirstRunUntilAnyCategoryHasASpot() {
        XCTAssertTrue(spotsShowsFirstRun(catRanks: [:]))
        XCTAssertTrue(spotsShowsFirstRun(catRanks: [.drinks: [], .dinner: []]))
        XCTAssertFalse(spotsShowsFirstRun(catRanks: [.drinks: [], .coffee: ["v1"]]))
    }

    func testFeedFirstRunOnlyAfterALoadThatFoundNoFollows() {
        XCTAssertTrue(feedShowsFirstRun(isLoading: false, loadFailed: false, followingCount: 0))
        XCTAssertFalse(feedShowsFirstRun(isLoading: true, loadFailed: false, followingCount: 0),
                       "not while the first load is running")
        XCTAssertFalse(feedShowsFirstRun(isLoading: false, loadFailed: true, followingCount: 0),
                       "a failed load doesn't mean the user follows nobody")
        XCTAssertFalse(feedShowsFirstRun(isLoading: false, loadFailed: false, followingCount: 1))
    }

    // MARK: Reveal unlock card

    func testUnlockCardShowsOnTheFirstNightAndUntilScoresUnlock() {
        XCTAssertTrue(revealShowsScoreUnlock(total: 1, scoresVisible: false))
        XCTAssertTrue(revealShowsScoreUnlock(total: 4, scoresVisible: false))
        XCTAssertFalse(revealShowsScoreUnlock(total: 10, scoresVisible: true))
        XCTAssertFalse(revealShowsScoreUnlock(total: 25, scoresVisible: true))
    }

    func testUnlockCardFollowsTheConfigThreshold() {
        var cfg = RankingConfig.standard
        cfg.minRankedBeforeScores = 1
        // Scores are already on with one night: nothing to unlock.
        XCTAssertFalse(revealShowsScoreUnlock(total: 1, scoresVisible: true, config: cfg))
        cfg.minRankedBeforeScores = 3
        XCTAssertTrue(revealShowsScoreUnlock(total: 2, scoresVisible: scoresAreVisible(rankedCount: 2, config: cfg),
                                             config: cfg))
        XCTAssertFalse(revealShowsScoreUnlock(total: 3, scoresVisible: scoresAreVisible(rankedCount: 3, config: cfg),
                                              config: cfg))
    }

    func testUnlockProgressUsesMinRankedBeforeScores() {
        let n = RankingConfig.standard.minRankedBeforeScores
        let p = ScoreUnlockProgress(rankedCount: 1)
        XCTAssertEqual(p.threshold, n)
        XCTAssertEqual(p.done, 1)
        XCTAssertEqual(p.countLabel, "1 of \(n)")
        XCTAssertEqual(p.title, "Scores unlock at \(n) nights")
        XCTAssertEqual(p.explanation,
                       "Each night you log is compared with the ones before. At \(n) nights, Lore turns your rankings into scores.")
        XCTAssertEqual(p.fraction, 1.0 / Double(n), accuracy: 1e-9)
    }

    func testUnlockProgressFollowsAChangedThreshold() {
        var cfg = RankingConfig.standard
        cfg.minRankedBeforeScores = 5
        let p = ScoreUnlockProgress(rankedCount: 4, config: cfg)
        XCTAssertEqual(p.countLabel, "4 of 5")
        XCTAssertEqual(p.title, "Scores unlock at 5 nights")
        XCTAssertTrue(p.explanation.contains("At 5 nights,"))
        XCTAssertEqual(p.fraction, 0.8, accuracy: 1e-9)
    }

    func testUnlockProgressClampsAndHandlesEdges() {
        XCTAssertEqual(ScoreUnlockProgress(rankedCount: -2).done, 0)
        let over = ScoreUnlockProgress(rankedCount: 40)
        XCTAssertEqual(over.done, over.threshold)
        XCTAssertEqual(over.fraction, 1, accuracy: 1e-9)

        var one = RankingConfig.standard
        one.minRankedBeforeScores = 1
        XCTAssertEqual(ScoreUnlockProgress(rankedCount: 0, config: one).title, "Scores unlock at 1 night")

        var zero = RankingConfig.standard
        zero.minRankedBeforeScores = 0
        XCTAssertEqual(ScoreUnlockProgress(rankedCount: 0, config: zero).fraction, 1, accuracy: 1e-9)
    }

    // MARK: Example content

    private var allExampleStops: [ExampleStop] {
        FirstRunExamples.nightStops + FirstRunExamples.spots + FirstRunExamples.feedPost.stops
    }

    func testExamplesUseNewYorkNeighborhoodsOnly() {
        for stop in allExampleStops {
            XCTAssertTrue(FirstRunExamples.neighborhoods.contains(stop.area), "\(stop.name) is in \(stop.area)")
        }
        let sanFrancisco = ["La Taqueria", "El Techo", "Trick Dog", "Mission", "SF"]
        for stop in allExampleStops {
            for sf in sanFrancisco {
                XCTAssertFalse(stop.name.contains(sf) || stop.area.contains(sf), "\(stop.name) / \(stop.area)")
            }
        }
    }

    func testExampleLabel() {
        XCTAssertEqual(FirstRunExamples.label, "Example")
    }

    func testSpotsExampleIsTwoRowsOfOneCategoryBestFirst() {
        let spots = FirstRunExamples.spots
        XCTAssertEqual(spots.count, 2)
        XCTAssertTrue(spots.allSatisfy { $0.category == FirstRunExamples.spotsCategory })
        XCTAssertEqual(FirstRunExamples.spotsCategory, .drinks)
        XCTAssertLessThanOrEqual(spots[0].bucket.rank, spots[1].bucket.rank)
    }

    func testExampleNightDatabaseIsOneConsistentNight() throws {
        let db = FirstRunExamples.nightDatabase
        XCTAssertEqual(db.evenings.count, 1)
        XCTAssertEqual(db.eveningRank.count, 1)
        let night = try XCTUnwrap(db.evenings[db.eveningRank[0]])
        XCTAssertEqual(night.title, FirstRunExamples.nightTitle)
        XCTAssertEqual(night.stopIds.compactMap { db.items[$0]?.name },
                       FirstRunExamples.nightStops.map(\.name))
        XCTAssertTrue(db.highlights.isSubset(of: Set(night.stopIds)))
        XCTAssertEqual(db.highlights.count, FirstRunExamples.nightStops.filter(\.highlight).count)
        XCTAssertNotNil(db.eveningBucket[night.id])
        // The date is a display label, shown as is.
        XCTAssertEqual(formatDateLabel(night.date), FirstRunExamples.nightDateLabel)
    }

    func testExampleFeedPostHasAHighlightAndMatchesItsStopCount() {
        let post = FirstRunExamples.feedPost
        XCTAssertEqual(post.stops.filter(\.highlight).count, 1)
        XCTAssertTrue(post.dateLine.contains("\(post.stops.count) stops"))
        XCTAssertFalse(post.rankContext.contains(" her ") || post.rankContext.contains(" his "),
                       "Lore doesn't know anyone's pronouns")
    }

    func testExampleStopAsVenueKeepsItsDetails() {
        let v = FirstRunExamples.dante.venue(id: "x", eveningId: "n")
        XCTAssertEqual(v.name, "Dante")
        XCTAssertEqual(v.category, .drinks)
        XCTAssertEqual(v.area, "West Village")
        XCTAssertEqual(v.bucket, .loved)
        XCTAssertEqual(v.eveningId, "n")
    }

    /// The example night is named a bar crawl, so every stop is a West Village bar (#247).
    func testExampleNightStopsAreWestVillageBarsThatFitTheName() {
        XCTAssertTrue(FirstRunExamples.nightTitle.contains("Bar Crawl"))
        for stop in FirstRunExamples.nightStops + FirstRunExamples.feedPost.stops {
            XCTAssertEqual(stop.category, .drinks, "\(stop.name) is a bar")
            XCTAssertEqual(stop.area, "West Village", "\(stop.name) is in the West Village")
        }
        XCTAssertEqual(FirstRunExamples.nightStops.filter(\.highlight).count, 1)
    }
}
