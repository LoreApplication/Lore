import XCTest
@testable import LoreApp

final class RankingEngineTests: XCTestCase {

    // MARK: Helpers

    private func loved(_ ids: [String]) -> [RankedItem] { ids.map { RankedItem(id: $0, bucket: .loved) } }

    /// The insert settings these tests assume, pinned so that moving a default in
    /// `RankingConfig` (e.g. a comparison cap) cannot change what they check.
    private func engineConfig() -> RankingConfig {
        var c = RankingConfig.standard
        c.maxComparisonsPerInsert = 0
        c.tiePutsNewItemAhead = 0
        c.allowRerank = 0
        return c
    }

    private func engine(_ items: [RankedItem]) -> RankingEngine {
        RankingEngine(items: items, config: engineConfig())
    }

    private func ids(_ e: RankingEngine) -> [String] { e.items.map { $0.id } }

    private func opponent(_ step: RankStep) -> String? {
        if case let .needsChoice(_, opp, _) = step { return opp }
        return nil
    }

    // MARK: Insertion

    func testInsertBetweenTwoLovedItems() {
        var e = engine(loved(["a", "b", "c"]))
        let first = e.beginInsert(id: "x", bucket: .loved)
        XCTAssertEqual(first, .needsChoice(newId: "x", opponentId: "b", comparisonIndex: 0))
        let second = e.newIsBetter()
        XCTAssertEqual(second, .needsChoice(newId: "x", opponentId: "a", comparisonIndex: 1))
        XCTAssertEqual(e.opponentIsBetter(), .placed(index: 1))
        XCTAssertEqual(ids(e), ["a", "x", "b", "c"])
    }

    func testAlwaysWorseUsesAtMostLog2PlusOneComparisons() {
        let list = (0..<16).map { "i\($0)" }
        var e = engine(loved(list))
        var step = e.beginInsert(id: "x", bucket: .loved)
        var comparisons = 0
        while case .needsChoice = step {
            comparisons += 1
            step = e.opponentIsBetter()
            XCTAssertLessThan(comparisons, 100)
        }
        XCTAssertLessThanOrEqual(comparisons, Int(ceil(log2(16.0))) + 1)
        XCTAssertEqual(step, .placed(index: 16))
        XCTAssertEqual(ids(e).last, "x")
    }

    func testSkipNeverRepeatsAnOpponent() {
        var e = engine(loved(["a", "b", "c", "d", "e"]))
        var step = e.beginInsert(id: "x", bucket: .loved)
        var asked: [String] = []
        while let opp = opponent(step) {
            XCTAssertFalse(asked.contains(opp), "asked \(opp) twice")
            asked.append(opp)
            step = e.skip()
        }
        XCTAssertEqual(Set(asked).count, asked.count)
        // All skips, no better/worse answer: bottom of the bucket.
        XCTAssertEqual(step, .placed(index: 5))
        XCTAssertEqual(ids(e).last, "x")
    }

    func testSkippingOnlyOpponentPlacesAtBottomOfBucket() {
        var e = engine([RankedItem(id: "a", bucket: .loved), RankedItem(id: "f", bucket: .fine)])
        XCTAssertEqual(opponent(e.beginInsert(id: "x", bucket: .loved)), "a")
        XCTAssertEqual(e.skip(), .placed(index: 1))
        XCTAssertEqual(ids(e), ["a", "x", "f"])
    }

    func testTooToughPlacesAfterOpponentByDefault() {
        var cfg = engineConfig()
        cfg.tiePutsNewItemAhead = 0
        var e = RankingEngine(items: loved(["a", "b", "c"]), config: cfg)
        XCTAssertEqual(opponent(e.beginInsert(id: "x", bucket: .loved)), "b")
        XCTAssertEqual(e.tooTough(), .placed(index: 2))
        XCTAssertEqual(ids(e), ["a", "b", "x", "c"])
    }

    func testTooToughPlacesBeforeOpponentWhenFlagIsOne() {
        var cfg = engineConfig()
        cfg.tiePutsNewItemAhead = 1
        var e = RankingEngine(items: loved(["a", "b", "c"]), config: cfg)
        XCTAssertEqual(opponent(e.beginInsert(id: "x", bucket: .loved)), "b")
        XCTAssertEqual(e.tooTough(), .placed(index: 1))
        XCTAssertEqual(ids(e), ["a", "x", "b", "c"])
    }

    func testUndoAfterOneAnswerShowsSameOpponent() {
        var e = engine(loved(["a", "b", "c"]))
        let first = e.beginInsert(id: "x", bucket: .loved)
        _ = e.newIsBetter()
        XCTAssertEqual(e.undo(), first)
        XCTAssertEqual(e.currentOpponentId, "b")
        XCTAssertFalse(ids(e).contains("x"))
        // Undo again backs out of the insert entirely.
        XCTAssertNil(e.undo())
        XCTAssertEqual(ids(e), ["a", "b", "c"])
        XCTAssertFalse(e.canUndo)
    }

    func testUndoAfterPlacementReturnsToComparison() {
        var e = engine(loved(["a"]))
        let q = e.beginInsert(id: "x", bucket: .loved)
        XCTAssertEqual(e.opponentIsBetter(), .placed(index: 1))
        XCTAssertEqual(ids(e), ["a", "x"])
        XCTAssertTrue(e.canUndo)
        XCTAssertEqual(e.undo(), q)
        XCTAssertEqual(ids(e), ["a"])
    }

    func testUndoOfImmediatePlacementRemovesItem() {
        var e = engine(loved(["a"]))
        XCTAssertEqual(e.beginInsert(id: "x", bucket: .meh), .placed(index: 1))
        XCTAssertNil(e.undo())
        XCTAssertEqual(ids(e), ["a"])
    }

    func testComparisonCapStopsAfterOneAnswer() {
        var cfg = engineConfig()
        cfg.maxComparisonsPerInsert = 1
        var e = RankingEngine(items: loved((0..<8).map { "i\($0)" }), config: cfg)
        XCTAssertNotNil(opponent(e.beginInsert(id: "x", bucket: .loved)))
        let step = e.newIsBetter()
        XCTAssertEqual(step, .placed(index: 0))
        XCTAssertTrue(ids(e).contains("x"))
    }

    func testAllowRerankZeroLeavesExistingItem() {
        var cfg = engineConfig()
        cfg.allowRerank = 0
        let start = [RankedItem(id: "a", bucket: .loved), RankedItem(id: "b", bucket: .fine)]
        var e = RankingEngine(items: start, config: cfg)
        XCTAssertEqual(e.beginInsert(id: "a", bucket: .meh), .placed(index: 0))
        XCTAssertEqual(e.items, start)
        XCTAssertFalse(e.canUndo)
    }

    func testAllowRerankOneMovesItemToNewBucket() {
        var cfg = engineConfig()
        cfg.allowRerank = 1
        var e = RankingEngine(items: [RankedItem(id: "a", bucket: .loved), RankedItem(id: "b", bucket: .fine)],
                              config: cfg)
        XCTAssertEqual(e.beginInsert(id: "a", bucket: .meh), .placed(index: 1))
        XCTAssertEqual(e.items, [RankedItem(id: "b", bucket: .fine), RankedItem(id: "a", bucket: .meh)])
    }

    func testAnswerWithoutQuestionIsNoOp() {
        var e = engine(loved(["a"]))
        XCTAssertEqual(e.newIsBetter(), .placed(index: 0))
        XCTAssertEqual(e.skip(), .placed(index: 0))
        XCTAssertEqual(ids(e), ["a"])
    }

    // MARK: Lists that are not bucket-contiguous

    /// A saved order such as Loved, Fine, Loved must not be regrouped by an insert.
    func testInsertIntoNonContiguousListKeepsOtherRowsInOrder() {
        let start = [RankedItem(id: "a", bucket: .loved), RankedItem(id: "f", bucket: .fine),
                     RankedItem(id: "b", bucket: .loved), RankedItem(id: "m", bucket: .meh)]
        var e = engine(start)
        var step = e.beginInsert(id: "x", bucket: .loved)
        var asked: [String] = []
        while let opp = opponent(step) {
            asked.append(opp)
            step = opp == "b" ? e.newIsBetter() : e.opponentIsBetter()
        }
        // Only Loved rows are ever offered as opponents.
        XCTAssertFalse(asked.contains("f"))
        XCTAssertFalse(asked.contains("m"))
        XCTAssertEqual(asked, ["b", "a"])
        // Every existing id keeps its relative order; x lands inside the Loved span (a...b).
        let order = ids(e)
        XCTAssertEqual(order.filter { $0 != "x" }, ["a", "f", "b", "m"])
        let xi = order.firstIndex(of: "x")!
        XCTAssertGreaterThan(xi, order.firstIndex(of: "a")!)
        XCTAssertLessThan(xi, order.firstIndex(of: "b")!)
    }

    func testAllSkipsInNonContiguousListPlacesAfterLastRowOfBucket() {
        var e = engine([RankedItem(id: "a", bucket: .loved), RankedItem(id: "f", bucket: .fine),
                        RankedItem(id: "b", bucket: .loved), RankedItem(id: "m", bucket: .meh)])
        var step = e.beginInsert(id: "x", bucket: .loved)
        while opponent(step) != nil { step = e.skip() }
        XCTAssertEqual(ids(e), ["a", "f", "b", "x", "m"])
    }

    func testMergeRankedKeepsUnrankedRowsInPlace() {
        // u1 and u2 have no bucket, so the engine never saw them.
        let full = ["a", "u1", "b", "u2"]
        XCTAssertEqual(RankingEngine.mergeRanked(into: full, ranked: ["a", "x", "b"], newId: "x"),
                       ["a", "u1", "x", "b", "u2"])
        XCTAssertEqual(RankingEngine.mergeRanked(into: full, ranked: ["a", "b", "x"], newId: "x"),
                       ["a", "u1", "b", "x", "u2"])
        XCTAssertEqual(RankingEngine.mergeRanked(into: ["u1"], ranked: ["x"], newId: "x"), ["x", "u1"])
        // Unchanged ranked order (allowRerank == 0 on an existing id): list untouched.
        XCTAssertEqual(RankingEngine.mergeRanked(into: full, ranked: ["a", "b"], newId: "a"), full)
    }

    // MARK: Scores

    private func reasonableConfigs() -> [RankingConfig] {
        var out: [RankingConfig] = [.standard]
        var a = RankingConfig.standard
        a.lovedHigh = 9.5; a.lovedLow = 7.5; a.fineHigh = 7.0; a.fineLow = 4.0; a.mehHigh = 3.5; a.mehLow = 1.0
        out.append(a)
        var b = RankingConfig.standard
        b.singleItemFractionFromLow = 0.5; b.scoreDecimalPlaces = 2
        out.append(b)
        var c = RankingConfig.standard
        c.scoreDecimalPlaces = 0; c.singleItemFractionFromLow = 0
        out.append(c)
        var d = RankingConfig.standard
        d.lovedHigh = 8; d.lovedLow = 8; d.fineHigh = 6; d.fineLow = 2; d.mehHigh = 1.5; d.mehLow = 0.5
        d.scoreDecimalPlaces = 3
        out.append(d)
        return out
    }

    func testScoresStayInBucketAndNonIncreasing() {
        let buckets: [Bucket] = [.loved, .fine, .meh]
        for cfg in reasonableConfigs() {
            XCTAssertTrue(cfg.isReasonable)
            for n in [1, 2, 3, 7] {
                var items: [RankedItem] = []
                for b in buckets { for i in 0..<n { items.append(RankedItem(id: "\(b.rawValue)\(i)", bucket: b)) } }
                let scores = RankingEngine.scores(items: items, config: cfg)
                for b in buckets {
                    let r = cfg.range(for: b)
                    let lo = RankingEngine.finalize(r.low, config: cfg)
                    let hi = RankingEngine.finalize(r.high, config: cfg)
                    var previous = Double.infinity
                    for i in 0..<n {
                        let s = scores["\(b.rawValue)\(i)"]!
                        XCTAssertGreaterThanOrEqual(s, lo, "\(b) \(i) cfg \(cfg)")
                        XCTAssertLessThanOrEqual(s, hi, "\(b) \(i) cfg \(cfg)")
                        XCTAssertLessThanOrEqual(s, previous)
                        previous = s
                    }
                    if n >= 2 {
                        XCTAssertEqual(scores["\(b.rawValue)0"], hi)
                        XCTAssertEqual(scores["\(b.rawValue)\(n - 1)"], lo)
                    }
                }
            }
        }
    }

    func testSingleItemFractionEndpoints() {
        for b in [Bucket.loved, .fine, .meh] {
            var top = RankingConfig.standard
            top.singleItemFractionFromLow = 1
            let r = top.range(for: b)
            let s1 = RankingEngine.scores(items: [RankedItem(id: "x", bucket: b)], config: top)["x"]
            XCTAssertEqual(s1, RankingEngine.finalize(r.high, config: top))

            var bottom = RankingConfig.standard
            bottom.singleItemFractionFromLow = 0
            let s0 = RankingEngine.scores(items: [RankedItem(id: "x", bucket: b)], config: bottom)["x"]
            XCTAssertEqual(s0, RankingEngine.finalize(bottom.range(for: b).low, config: bottom))
        }
    }

    func testRaisingLovedHighDoesNotLowerSingleLovedScore() {
        let base = RankingConfig.standard
        var raised = base
        raised.lovedHigh = base.lovedHigh + 1
        raised.scoreCeiling = max(base.scoreCeiling, raised.lovedHigh)
        let item = [RankedItem(id: "x", bucket: .loved)]
        let before = RankingEngine.scores(items: item, config: base)["x"]!
        let after = RankingEngine.scores(items: item, config: raised)["x"]!
        XCTAssertGreaterThanOrEqual(after, before)
    }

    func testNightScoreFromStopsWeight() {
        var cfg = RankingConfig.standard
        cfg.scoreFloor = 0; cfg.scoreCeiling = 10; cfg.scoreDecimalPlaces = 1
        cfg.nightScoreFromStopsWeight = 0
        XCTAssertEqual(RankingEngine.blendedNightScore(ranked: 8.0, stopAverage: 5.0, config: cfg), 8.0)
        cfg.nightScoreFromStopsWeight = 1
        XCTAssertEqual(RankingEngine.blendedNightScore(ranked: 8.0, stopAverage: 5.0, config: cfg), 5.0)
        cfg.nightScoreFromStopsWeight = 0.5
        XCTAssertEqual(RankingEngine.blendedNightScore(ranked: 8.0, stopAverage: 5.0, config: cfg), 6.5)
    }

    private func fineConfig() -> RankingConfig {
        var cfg = RankingConfig.standard
        cfg.fineLow = 3; cfg.fineHigh = 6
        cfg.scoreFloor = 0; cfg.scoreCeiling = 10
        cfg.scoreDecimalPlaces = 1
        cfg.singleItemFractionFromLow = 1
        cfg.recencyWeight = 0; cfg.friendWeight = 0
        return cfg
    }

    func testRecencyWeight() {
        let item = [RankedItem(id: "x", bucket: .fine)]
        var cfg = fineConfig()
        let base = RankingEngine.scores(items: item, config: cfg)["x"]!
        XCTAssertEqual(RankingEngine.scores(items: item, config: cfg, recencyFactor: ["x": 1])["x"], base)
        cfg.recencyWeight = 0.2
        let boosted = RankingEngine.scores(items: item, config: cfg, recencyFactor: ["x": 1])["x"]!
        XCTAssertGreaterThan(boosted, base)
    }

    func testFriendWeight() {
        let item = [RankedItem(id: "x", bucket: .fine)]
        var cfg = fineConfig()
        let base = RankingEngine.scores(items: item, config: cfg)["x"]!
        XCTAssertEqual(RankingEngine.scores(items: item, config: cfg, friendFactor: ["x": 1])["x"], base)
        cfg.friendWeight = 0.2
        let boosted = RankingEngine.scores(items: item, config: cfg, friendFactor: ["x": 1])["x"]!
        XCTAssertGreaterThan(boosted, base)
    }

    func testRecencyFactor() {
        var cfg = RankingConfig.standard
        cfg.recencyFadeDays = 10
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let now = f.date(from: "2026-12-11")!
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-12-11", now: now, config: cfg), 1, accuracy: 0.01)
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-12-06", now: now, config: cfg), 0.5, accuracy: 0.01)
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-01-01", now: now, config: cfg), 0)
        XCTAssertEqual(RankingEngine.recencyFactor(for: "May 3", now: now, config: cfg), 0)
        cfg.recencyFadeDays = 0
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-12-11", now: now, config: cfg), 0)
    }

    func testAggregateForUsesHighlightWeight() {
        var db = emptyDatabase()
        db.evenings["e"] = Evening(id: "e", title: "t", person: "p", date: "2026-12-01", stopIds: ["s1", "s2"])
        db.items["s1"] = Venue(id: "s1", name: "A", category: .dinner, eveningId: "e", bucket: .loved)
        db.items["s2"] = Venue(id: "s2", name: "B", category: .drinks, eveningId: "e", bucket: .meh)
        db.catRanks[.dinner] = ["s1"]
        db.catRanks[.drinks] = ["s2"]
        db.highlights = ["s1"]

        var cfg = RankingConfig.standard
        cfg.lovedLow = 7; cfg.lovedHigh = 10; cfg.mehLow = 0; cfg.mehHigh = 3
        cfg.singleItemFractionFromLow = 1
        cfg.scoreDecimalPlaces = 2; cfg.scoreFloor = 0; cfg.scoreCeiling = 10
        cfg.recencyWeight = 0; cfg.friendWeight = 0
        cfg.unhighlightedWeight = 1
        cfg.highlightWeight = 1
        let even = aggregateFor("e", db, config: cfg)
        cfg.highlightWeight = 3
        let heavy = aggregateFor("e", db, config: cfg)
        XCTAssertNotEqual(even, heavy)
        XCTAssertGreaterThan(heavy, even)
    }

    // MARK: Schema errors

    func testIsMissingRankingColumn() {
        XCTAssertTrue(isMissingRankingColumn("Could not find the 'bucket' column of 'nights' in the schema cache"))
        XCTAssertTrue(isMissingRankingColumn("PGRST204: Could not find the 'rank_index' column of 'nights' in the schema cache"))
        XCTAssertTrue(isMissingRankingColumn("column stops_1.category_rank does not exist"))
        XCTAssertFalse(isMissingRankingColumn("HTTP 401"))
        XCTAssertFalse(isMissingRankingColumn("Could not find the 'title' column of 'nights' in the schema cache"))
    }

    // MARK: Library load

    func testBuildLibraryHandlesNullStopIdAndSortsByRank() throws {
        let json = """
        [
          {"id":"n2","user_id":"u","title":"Second","person":"P","date":"2026-12-02","score":5.0,
           "created_at":"2026-12-02T00:00:00Z","bucket":"fine","rank_index":1,
           "stops":[{"id":null,"name":"Nameless","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"fine","category_rank":1}]},
          {"id":"n1","user_id":"u","title":"First","person":"P","date":"2026-12-01","score":9.0,
           "created_at":"2026-12-01T00:00:00Z","bucket":"loved","rank_index":0,
           "stops":[{"id":"s1","name":"Top","category":"Dinner","highlight":true,"sort_order":0,
                     "bucket":"loved","category_rank":0}]},
          {"id":"n3","user_id":"u","title":"Legacy","person":"P","date":"2026-11-01","score":4.2,
           "created_at":"2026-11-01T00:00:00Z","stops":[]}
        ]
        """
        let nights = try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
        let db = buildLibraryDatabase(nights)
        XCTAssertEqual(db.eveningRank, ["n1", "n2", "n3"])
        XCTAssertEqual(db.eveningBucket["n1"], .loved)
        XCTAssertNil(db.eveningBucket["n3"])
        XCTAssertEqual(db.evenings["n3"]?.serverScore, 4.2)
        XCTAssertNil(db.evenings["n1"]?.serverScore)
        let dinner = db.catRanks[.dinner] ?? []
        XCTAssertEqual(dinner.count, 2)
        XCTAssertEqual(dinner.first, "s1")
        XCTAssertFalse(dinner[1].isEmpty)
        XCTAssertEqual(eveningScoresFor(db)["n3"], 4.2)
    }

    /// Regression: load used to regroup by bucket, pushing a Fine night saved
    /// between two Loved nights below both of them. The saved rank order wins.
    func testBuildLibraryKeepsSavedRankOrderAcrossBuckets() throws {
        let json = """
        [
          {"id":"l2","user_id":"u","title":"L2","person":"P","date":"2026-12-03","score":7.0,
           "created_at":"2026-12-03T00:00:00Z","bucket":"loved","rank_index":2,
           "stops":[{"id":"s_l2","name":"C","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"loved","category_rank":2}]},
          {"id":"legacy","user_id":"u","title":"Old","person":"P","date":"2026-10-01","score":5.0,
           "created_at":"2026-10-01T00:00:00Z","stops":[]},
          {"id":"f1","user_id":"u","title":"F1","person":"P","date":"2026-12-02","score":6.0,
           "created_at":"2026-12-02T00:00:00Z","bucket":"fine","rank_index":1,
           "stops":[{"id":"s_f1","name":"B","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"fine","category_rank":1}]},
          {"id":"l1","user_id":"u","title":"L1","person":"P","date":"2026-12-01","score":9.0,
           "created_at":"2026-12-01T00:00:00Z","bucket":"loved","rank_index":0,
           "stops":[{"id":"s_l1","name":"A","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"loved","category_rank":0}]}
        ]
        """
        let nights = try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
        let db = buildLibraryDatabase(nights)
        XCTAssertEqual(db.eveningRank, ["l1", "f1", "l2", "legacy"])
        XCTAssertEqual(db.catRanks[.dinner], ["s_l1", "s_f1", "s_l2"])
        XCTAssertEqual(db.eveningBucket["f1"], .fine)
    }
}
