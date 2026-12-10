import XCTest
@testable import LoreCore

final class RerankAndScoreVisibilityTests: XCTestCase {

    // MARK: Helpers

    /// Re-rank on, other insert settings pinned so a default change cannot move these results.
    private func rerankConfig() -> RankingConfig {
        var c = RankingConfig.standard
        c.maxComparisonsPerInsert = 0
        c.tiePutsNewItemAhead = 0
        c.allowRerank = 1
        return c
    }

    private func loved(_ ids: [String]) -> [RankedItem] { ids.map { RankedItem(id: $0, bucket: .loved) } }
    private func ids(_ e: RankingEngine) -> [String] { e.items.map { $0.id } }
    private func opponent(_ step: RankStep) -> String? {
        if case let .needsChoice(_, opp, _) = step { return opp }
        return nil
    }

    // MARK: Engine re-rank (allowRerank = 1)

    func testRerankMovesExistingItemHigher() {
        var e = RankingEngine(items: loved(["a", "b", "c", "d"]), config: rerankConfig())
        var step = e.beginInsert(id: "d", bucket: .loved)
        var asked: [String] = []
        while let opp = opponent(step) {
            asked.append(opp)
            step = e.newIsBetter()
        }
        XCTAssertFalse(asked.contains("d"), "an item is never compared with itself")
        XCTAssertEqual(asked, ["b", "a"])
        XCTAssertEqual(step, .placed(index: 0))
        XCTAssertEqual(ids(e), ["d", "a", "b", "c"])
    }

    func testRerankMovesExistingItemLower() {
        var e = RankingEngine(items: loved(["a", "b", "c", "d"]), config: rerankConfig())
        var step = e.beginInsert(id: "a", bucket: .loved)
        var asked: [String] = []
        while let opp = opponent(step) {
            asked.append(opp)
            step = e.opponentIsBetter()
        }
        XCTAssertFalse(asked.contains("a"))
        XCTAssertEqual(asked, ["c", "d"])
        XCTAssertEqual(step, .placed(index: 3))
        XCTAssertEqual(ids(e), ["b", "c", "d", "a"])
    }

    func testRerankChangesBucket() {
        let start = [RankedItem(id: "a", bucket: .loved), RankedItem(id: "b", bucket: .loved),
                     RankedItem(id: "f", bucket: .fine), RankedItem(id: "g", bucket: .fine)]
        var e = RankingEngine(items: start, config: rerankConfig())
        var step = e.beginInsert(id: "a", bucket: .fine)
        var asked: [String] = []
        while let opp = opponent(step) {
            asked.append(opp)
            // Better than g, worse than f.
            step = opp == "g" ? e.newIsBetter() : e.opponentIsBetter()
        }
        // Only the other Fine items are asked about.
        XCTAssertEqual(Set(asked), ["f", "g"])
        XCTAssertEqual(e.items, [RankedItem(id: "b", bucket: .loved), RankedItem(id: "f", bucket: .fine),
                                 RankedItem(id: "a", bucket: .fine), RankedItem(id: "g", bucket: .fine)])
    }

    func testCancelRerankRestoresOriginalItemsExactly() {
        let start = [RankedItem(id: "a", bucket: .loved), RankedItem(id: "b", bucket: .loved),
                     RankedItem(id: "c", bucket: .fine), RankedItem(id: "d", bucket: .meh)]
        var e = RankingEngine(items: start, config: rerankConfig())

        // Pull "b" out, move it to Fine, answer until it is placed.
        var step = e.beginInsert(id: "b", bucket: .fine)
        XCTAssertNotNil(opponent(step))
        while opponent(step) != nil { step = e.newIsBetter() }
        XCTAssertNotEqual(e.items, start)

        // Undo every answer, then back out of the insert.
        var undos = 0
        while e.undo() != nil { undos += 1; XCTAssertLessThan(undos, 50) }
        XCTAssertEqual(e.items, start, "ids and buckets are back exactly as they were")
        XCTAssertFalse(e.canUndo)
        XCTAssertEqual(RankingEngine.scores(items: e.items, config: rerankConfig()),
                       RankingEngine.scores(items: start, config: rerankConfig()))
    }

    func testCancelRerankBeforeAnyAnswerRestoresOriginal() {
        let start = loved(["a", "b", "c"])
        var e = RankingEngine(items: start, config: rerankConfig())
        XCTAssertNotNil(opponent(e.beginInsert(id: "b", bucket: .loved)))
        XCTAssertFalse(ids(e).contains("b"), "pulled out while comparing")
        XCTAssertNil(e.undo())
        XCTAssertEqual(e.items, start)
    }

    // RankSession re-rank tests (RankSession and AppModel stay in the app) are in
    // LoreAppTests/RankSessionRerankTests.swift.

    /// Three Loved nights (same fixture as RankSessionRerankTests in LoreAppTests).
    private func nightsDB() -> AppDatabase {
        var db = emptyDatabase()
        for (id, title) in [("n1", "One"), ("n2", "Two"), ("n3", "Three")] {
            db.evenings[id] = Evening(id: id, title: title, person: "P", date: "2026-12-01", stopIds: [])
        }
        db.eveningRank = ["n1", "n2", "n3"]
        db.eveningBucket = ["n1": .loved, "n2": .loved, "n3": .loved]
        return db
    }

    // MARK: Score visibility

    func testStandardThresholdIsTen() {
        XCTAssertEqual(RankingConfig.standard.minRankedBeforeScores, 10)
    }

    func testScoresHiddenOneBelowThresholdAndVisibleAtIt() {
        for threshold in [RankingConfig.standard.minRankedBeforeScores, 1, 3, 25] {
            var cfg = RankingConfig.standard
            cfg.minRankedBeforeScores = threshold
            if threshold >= 1 {
                XCTAssertFalse(scoresAreVisible(rankedCount: threshold - 1, config: cfg), "threshold \(threshold)")
            }
            XCTAssertTrue(scoresAreVisible(rankedCount: threshold, config: cfg), "threshold \(threshold)")
            XCTAssertEqual(rankedNeededForScores(rankedCount: threshold - 1, config: cfg), threshold >= 1 ? 1 : 0)
            XCTAssertEqual(rankedNeededForScores(rankedCount: threshold, config: cfg), 0)
        }
    }

    /// The app's default path (no config argument) uses the configured threshold.
    func testDefaultConfigHidesOneBelowAndShowsAtThreshold() {
        let t = RankingConfig.standard.minRankedBeforeScores
        XCTAssertFalse(scoresAreVisible(rankedCount: t - 1))
        XCTAssertTrue(scoresAreVisible(rankedCount: t))
    }

    func testZeroThresholdShowsScoresImmediately() {
        var cfg = RankingConfig.standard
        cfg.minRankedBeforeScores = 0
        XCTAssertTrue(scoresAreVisible(rankedCount: 0, config: cfg))
    }

    func testNightsAndStopsAreCountedSeparately() {
        var db = nightsDB()
        db.evenings["n4"] = Evening(id: "n4", title: "Legacy", person: "P", date: "2026-11-01", stopIds: [])
        db.eveningRank.append("n4")  // no bucket: not ranked
        db.items["s1"] = Venue(id: "s1", name: "A", category: .dinner, eveningId: "n1", bucket: .fine)
        db.items["s2"] = Venue(id: "s2", name: "B", category: .dinner, eveningId: "n1", bucket: nil)
        XCTAssertEqual(rankedNightCount(db), 3)
        XCTAssertEqual(rankedStopCount(db), 1)
    }
}
