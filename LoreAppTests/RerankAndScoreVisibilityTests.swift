import XCTest
@testable import LoreApp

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

    // MARK: RankSession re-rank (writes only into its own copy)

    private func nightsDB() -> AppDatabase {
        var db = emptyDatabase()
        for (id, title) in [("n1", "One"), ("n2", "Two"), ("n3", "Three")] {
            db.evenings[id] = Evening(id: id, title: title, person: "P", date: "2026-12-01", stopIds: [])
        }
        db.eveningRank = ["n1", "n2", "n3"]
        db.eveningBucket = ["n1": .loved, "n2": .loved, "n3": .loved]
        return db
    }

    func testSessionRerankNightToTop() {
        let db = nightsDB()
        let s = RankSession(rerank: .night("n3"), db: db)
        s.engineConfig = rerankConfig()
        XCTAssertEqual(s.originalBucket, .loved)
        XCTAssertEqual(s.mode, "eveningTriage")
        s.beginSearch(.loved)
        XCTAssertEqual(s.mode, "compare")
        for _ in 0..<10 where !s.finished { s.answerCompare(newIsBetter: true) }
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.eveningRank, ["n3", "n1", "n2"])
        XCTAssertEqual(s.work.eveningBucket["n3"], .loved)
        // The database it was handed is a value and is untouched until the caller saves.
        XCTAssertEqual(db.eveningRank, ["n1", "n2", "n3"])
    }

    /// Two Loved, three Fine, one Meh night, bucket-contiguous.
    private func mixedNightsDB() -> AppDatabase {
        var db = emptyDatabase()
        let rows: [(String, String, Bucket)] = [("n1", "One", .loved), ("n2", "Two", .loved),
                                                ("f1", "F1", .fine), ("f2", "F2", .fine), ("f3", "F3", .fine),
                                                ("m1", "M1", .meh)]
        for (id, title, b) in rows {
            db.evenings[id] = Evening(id: id, title: title, person: "P", date: "2026-12-01", stopIds: [])
            db.eveningBucket[id] = b
        }
        db.eveningRank = rows.map { $0.0 }
        return db
    }

    func testSessionRerankIntoEmptyBucketPlacesAtOnce() {
        let db = nightsDB()
        let s = RankSession(rerank: .night("n2"), db: db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.meh)  // no other Meh night: placed at once
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.eveningBucket["n2"], .meh)
        XCTAssertEqual(s.work.eveningRank, ["n1", "n3", "n2"])
    }

    func testSessionRerankNightLowerIntoNewBucket() {
        let db = mixedNightsDB()
        let s = RankSession(rerank: .night("n1"), db: db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.fine)
        var asked: [String] = []
        while !s.finished, let opp = s.compareCards()?.oppCard.title {
            asked.append(opp)
            XCTAssertLessThan(asked.count, 10)
            // Worse than F2, better than F3.
            s.answerCompare(newIsBetter: opp == "F3")
        }
        XCTAssertTrue(s.finished)
        XCTAssertFalse(asked.contains("One"), "never compared with itself")
        XCTAssertTrue(Set(asked).isSubset(of: ["F1", "F2", "F3"]), "only the other Fine nights")
        XCTAssertEqual(s.work.eveningRank, ["n2", "f1", "f2", "n1", "f3", "m1"])
        XCTAssertEqual(s.work.eveningBucket["n1"], .fine)
        let score = eveningScoresFor(s.work)["n1"]!
        XCTAssertTrue((RankingConfig.standard.fineLow...RankingConfig.standard.fineHigh).contains(score))
    }

    /// Cancel = back out before the item is placed. The working copy must match the snapshot
    /// exactly (order, buckets, scores) even after a bucket change and an answer.
    func testSessionCancelAfterBucketChangeRestoresOrderBucketsAndScores() {
        let db = mixedNightsDB()
        let s = RankSession(rerank: .night("n2"), db: db)
        s.engineConfig = rerankConfig()
        XCTAssertEqual(s.originalBucket, .loved)
        s.beginSearch(.fine)
        XCTAssertEqual(s.mode, "compare")
        XCTAssertEqual(s.work.eveningBucket["n2"], .fine, "bucket is moved while comparing")
        s.answerCompare(newIsBetter: true)
        XCTAssertFalse(s.finished)
        XCTAssertEqual(s.mode, "compare")

        s.undoCompare()  // back to the first question
        XCTAssertEqual(s.mode, "compare")
        s.undoCompare()  // back out to the bucket step
        XCTAssertEqual(s.mode, "eveningTriage")
        XCTAssertFalse(s.finished)
        XCTAssertFalse(s.canUndo)
        XCTAssertEqual(s.work.eveningRank, db.eveningRank)
        XCTAssertEqual(s.work.eveningBucket, db.eveningBucket)
        XCTAssertEqual(eveningScoresFor(s.work), eveningScoresFor(db))
    }

    func testSessionCancelStopRerankRestoresCategoryAndBucket() {
        var db = nightsDB()
        db.items["d1"] = Venue(id: "d1", name: "D1", category: .dinner, eveningId: "n1", bucket: .loved)
        db.items["d2"] = Venue(id: "d2", name: "D2", category: .dinner, eveningId: "n2", bucket: .loved)
        db.items["d3"] = Venue(id: "d3", name: "D3", category: .dinner, eveningId: "n3", bucket: .fine)
        db.catRanks[.dinner] = ["d1", "d2", "d3"]
        let s = RankSession(rerank: .stop("d1"), db: db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.fine)
        XCTAssertEqual(s.compareCards()?.oppCard.title, "D3")
        XCTAssertEqual(s.work.items["d1"]?.bucket, .fine)
        s.undoCompare()
        XCTAssertEqual(s.mode, "triage")
        XCTAssertFalse(s.finished)
        XCTAssertEqual(s.work.catRanks[.dinner], ["d1", "d2", "d3"])
        XCTAssertEqual(s.work.items["d1"]?.bucket, .loved)
        XCTAssertEqual(venueScoresFor(s.work), venueScoresFor(db))
    }

    /// Closing mid-compare must not reach the app's database: the session only ever edits its copy,
    /// and only `RerankView`'s `finished` handler calls `applyRerank`.
    func testClosingMidCompareLeavesModelUntouched() {
        let model = AppModel()
        model.db = mixedNightsDB()
        let s = RankSession(rerank: .night("n2"), db: model.db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.fine)
        s.answerCompare(newIsBetter: true)
        XCTAssertFalse(s.finished)
        XCTAssertEqual(model.db.eveningRank, mixedNightsDB().eveningRank)
        XCTAssertEqual(model.db.eveningBucket, mixedNightsDB().eveningBucket)
    }

    func testSessionStopRerankStaysInItsCategory() {
        var db = nightsDB()
        db.items["d1"] = Venue(id: "d1", name: "D1", category: .dinner, eveningId: "n1", bucket: .loved)
        db.items["d2"] = Venue(id: "d2", name: "D2", category: .dinner, eveningId: "n2", bucket: .loved)
        db.items["k1"] = Venue(id: "k1", name: "K1", category: .drinks, eveningId: "n1", bucket: .loved)
        db.catRanks[.dinner] = ["d1", "d2"]
        db.catRanks[.drinks] = ["k1"]
        let s = RankSession(rerank: .stop("d2"), db: db)
        s.engineConfig = rerankConfig()
        XCTAssertEqual(s.mode, "triage")
        s.beginSearch(.loved)
        XCTAssertEqual(s.compareCards()?.oppCard.title, "D1", "compared only with its own category")
        s.answerCompare(newIsBetter: true)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.catRanks[.dinner], ["d2", "d1"])
        XCTAssertEqual(s.work.catRanks[.drinks], ["k1"])
        XCTAssertEqual(s.work.eveningRank, db.eveningRank)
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

    /// Night numbers follow ranked nights only; stop numbers follow ranked stops only.
    func testModelUnlocksNightAndStopScoresSeparately() {
        let t = RankingConfig.standard.minRankedBeforeScores
        var db = emptyDatabase()
        for i in 0..<t {
            let id = "n\(i)"
            db.evenings[id] = Evening(id: id, title: id, person: "P", date: "2026-12-01", stopIds: [])
            db.eveningRank.append(id)
            db.eveningBucket[id] = .fine
        }
        for i in 0..<(t - 1) {
            let id = "s\(i)"
            db.items[id] = Venue(id: id, name: id, category: .drinks, eveningId: "n0", bucket: .fine)
            db.catRanks[.drinks, default: []].append(id)
        }
        let model = AppModel()

        // Nights at the threshold, stops one below.
        model.db = db
        XCTAssertTrue(model.nightScoresVisible)
        XCTAssertFalse(model.stopScoresVisible)
        XCTAssertEqual(model.stopsToUnlockScores, 1)

        // One more stop unlocks stops.
        db.items["sx"] = Venue(id: "sx", name: "sx", category: .drinks, eveningId: "n0", bucket: .fine)
        db.catRanks[.drinks, default: []].append("sx")
        // Drop one night's bucket: nights fall one below.
        db.eveningBucket["n0"] = nil
        model.db = db
        XCTAssertTrue(model.stopScoresVisible)
        XCTAssertFalse(model.nightScoresVisible)
        XCTAssertEqual(model.nightsToUnlockScores, 1)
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
