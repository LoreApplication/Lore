import XCTest
@testable import LoreCore

/// Direct tests of `computeScores` and the stop and night score helpers built on it
/// (`venueScoresFor`, `eveningScoresFor`).
final class ScoreTests: XCTestCase {

    // MARK: Helpers

    /// Round bucket ranges so expected scores are easy to read, pinned so that
    /// moving a default in `RankingConfig` cannot change what these tests check.
    private func pinned() -> RankingConfig {
        var c = RankingConfig.standard
        c.lovedLow = 7; c.lovedHigh = 10
        c.fineLow = 4; c.fineHigh = 6
        c.mehLow = 0; c.mehHigh = 3
        c.scoreDecimalPlaces = 1
        c.singleItemFractionFromLow = 1
        c.scoreFloor = 0; c.scoreCeiling = 10
        c.recencyWeight = 0; c.friendWeight = 0
        c.nightScoreFromStopsWeight = 0
        c.highlightWeight = 2; c.unhighlightedWeight = 1
        return c
    }

    private func scores(_ list: [(String, Bucket)], config: RankingConfig? = nil,
                        recency: [String: Double] = [:]) -> [String: Double] {
        computeScores(list.map { (id: $0.0, bucket: $0.1) }, config: config ?? pinned(), recencyFactor: recency)
    }

    private func night(_ id: String, stops: [String] = [], serverScore: Double? = nil) -> Evening {
        Evening(id: id, title: id, person: "p", date: "2026-12-01", stopIds: stops, serverScore: serverScore)
    }

    private func stop(_ id: String, _ category: LoreCore.Category, _ bucket: Bucket?, night: String = "n") -> Venue {
        Venue(id: id, name: id, category: category, eveningId: night, bucket: bucket)
    }

    // MARK: computeScores

    func testEmptyListHasNoScores() {
        XCTAssertEqual(scores([]), [:])
    }

    func testSingleItemGetsTheTopOfItsBucket() {
        XCTAssertEqual(scores([("a", .loved)]), ["a": 10])
        XCTAssertEqual(scores([("a", .fine)]), ["a": 6])
        XCTAssertEqual(scores([("a", .meh)]), ["a": 3])
    }

    func testSingleItemFollowsSingleItemFraction() {
        var c = pinned()
        c.singleItemFractionFromLow = 0.5
        XCTAssertEqual(scores([("a", .loved)], config: c), ["a": 8.5])
    }

    func testItemsSpreadEvenlyFromHighToLow() {
        XCTAssertEqual(scores([("a", .loved), ("b", .loved)]), ["a": 10, "b": 7])
        XCTAssertEqual(scores([("a", .loved), ("b", .loved), ("c", .loved)]),
                       ["a": 10, "b": 8.5, "c": 7])
    }

    func testScoresAreRoundedToTheConfiguredPlaces() {
        // 6, 5.333…, 4.666…, 4
        XCTAssertEqual(scores([("a", .fine), ("b", .fine), ("c", .fine), ("d", .fine)]),
                       ["a": 6, "b": 5.3, "c": 4.7, "d": 4])
        var whole = pinned()
        whole.scoreDecimalPlaces = 0
        XCTAssertEqual(scores([("a", .fine), ("b", .fine), ("c", .fine), ("d", .fine)], config: whole),
                       ["a": 6, "b": 5, "c": 5, "d": 4])
    }

    func testEachBucketIsScoredOnItsOwn() {
        let s = scores([("l1", .loved), ("l2", .loved),
                        ("f1", .fine),
                        ("m1", .meh), ("m2", .meh), ("m3", .meh)])
        XCTAssertEqual(s, ["l1": 10, "l2": 7, "f1": 6, "m1": 3, "m2": 1.5, "m3": 0])
    }

    func testEveryBucketRanksAboveTheNextOne() {
        let s = scores([("l1", .loved), ("l2", .loved), ("l3", .loved),
                        ("f1", .fine), ("f2", .fine), ("f3", .fine),
                        ("m1", .meh), ("m2", .meh), ("m3", .meh)])
        XCTAssertGreaterThan(s["l3"]!, s["f1"]!)
        XCTAssertGreaterThan(s["f3"]!, s["m1"]!)
    }

    func testPositionCountsOnlyWithinTheBucket() {
        // Not bucket-contiguous: the fine row between two loved rows does not shift them.
        XCTAssertEqual(scores([("l1", .loved), ("f1", .fine), ("l2", .loved)]),
                       ["l1": 10, "f1": 6, "l2": 7])
    }

    func testFlatBucketRangeTiesEveryItem() {
        var c = pinned()
        c.lovedLow = 8; c.lovedHigh = 8
        XCTAssertEqual(scores([("a", .loved), ("b", .loved), ("c", .loved)], config: c),
                       ["a": 8, "b": 8, "c": 8])
    }

    func testCloseItemsCanTieAfterRounding() {
        // 61 Loved rows over 7…10 step by 0.05, but only 31 tenths exist in that range,
        // so some neighbors must share a score. Order is still never reversed.
        let n = 61
        let s = scores((0..<n).map { ("n\($0)", Bucket.loved) })
        XCTAssertEqual(s.count, n)
        XCTAssertEqual(s["n0"], 10)
        XCTAssertEqual(s["n\(n - 1)"], 7)
        var previous = Double.infinity
        for i in 0..<n {
            XCTAssertLessThanOrEqual(s["n\(i)"]!, previous)
            previous = s["n\(i)"]!
        }
        XCTAssertLessThan(Set(s.values).count, n, "expected rounded ties")
    }

    func testDuplicateIdKeepsTheScoreOfItsLastRow() {
        // Lists should never repeat an id. If one does, both rows take a slot and the
        // later (lower) row's score is the one kept. Documents current behavior.
        XCTAssertEqual(scores([("a", .loved), ("a", .loved)]), ["a": 7])
    }

    func testRecencyIsIgnoredWhileItsWeightIsZero() {
        XCTAssertEqual(scores([("a", .fine), ("b", .fine)], recency: ["a": 1, "b": 1]),
                       ["a": 6, "b": 4])
    }

    func testBoostedScoreIsClampedToTheCeiling() {
        var c = pinned()
        c.recencyWeight = 0.5
        let s = scores([("a", .loved), ("f", .fine)], config: c, recency: ["a": 1, "f": 1])
        XCTAssertEqual(s["a"], 10)   // 15 before the ceiling
        XCTAssertEqual(s["f"], 9)    // 6 * 1.5
    }

    // MARK: Stop scores (venueScoresFor)

    func testNoStopsMeansNoStopScores() {
        XCTAssertEqual(venueScoresFor(emptyDatabase(), config: pinned()), [:])
    }

    func testEachCategoryIsRankedSeparately() {
        var db = emptyDatabase()
        db.items["d1"] = stop("d1", .dinner, .loved)
        db.items["d2"] = stop("d2", .dinner, .loved)
        db.items["k1"] = stop("k1", .drinks, .loved)
        db.catRanks[.dinner] = ["d1", "d2"]
        db.catRanks[.drinks] = ["k1"]
        XCTAssertEqual(venueScoresFor(db, config: pinned()), ["d1": 10, "d2": 7, "k1": 10])
    }

    func testUnrankedAndMissingStopsAreSkippedAndTakeNoSlot() {
        var db = emptyDatabase()
        db.items["d1"] = stop("d1", .dinner, .loved)
        db.items["u"] = stop("u", .dinner, nil)
        db.items["d2"] = stop("d2", .dinner, .loved)
        db.catRanks[.dinner] = ["d1", "u", "gone", "d2"]
        XCTAssertEqual(venueScoresFor(db, config: pinned()), ["d1": 10, "d2": 7])
    }

    func testSingleRankedStopGetsTheTopOfItsBucket() {
        var db = emptyDatabase()
        db.items["c"] = stop("c", .coffee, .meh)
        db.catRanks[.coffee] = ["c"]
        XCTAssertEqual(venueScoresFor(db, config: pinned()), ["c": 3])
    }

    // MARK: Night scores (eveningScoresFor)

    func testNoNightsMeansNoNightScores() {
        XCTAssertEqual(eveningScoresFor(emptyDatabase(), config: pinned()), [:])
    }

    func testRankedNightsAreScoredByBucketAndOrder() {
        var db = emptyDatabase()
        for id in ["a", "b", "c"] { db.evenings[id] = night(id) }
        db.eveningRank = ["a", "b", "c"]
        db.eveningBucket = ["a": .loved, "b": .loved, "c": .fine]
        XCTAssertEqual(eveningScoresFor(db, config: pinned()), ["a": 10, "b": 7, "c": 6])
    }

    func testSingleRankedNightGetsTheTopOfItsBucket() {
        var db = emptyDatabase()
        db.evenings["a"] = night("a")
        db.eveningRank = ["a"]
        db.eveningBucket = ["a": .fine]
        XCTAssertEqual(eveningScoresFor(db, config: pinned()), ["a": 6])
    }

    func testUnbucketedNightTakesNoSlotAndKeepsItsServerScore() {
        var db = emptyDatabase()
        db.evenings["a"] = night("a")
        db.evenings["legacy"] = night("legacy", serverScore: 4.2)
        db.evenings["blank"] = night("blank")
        db.evenings["b"] = night("b")
        db.eveningRank = ["a", "legacy", "blank", "b"]
        db.eveningBucket = ["a": .loved, "b": .loved]
        XCTAssertEqual(eveningScoresFor(db, config: pinned()), ["a": 10, "b": 7, "legacy": 4.2])
    }

    func testBucketedNightIgnoresItsServerScore() {
        var db = emptyDatabase()
        db.evenings["a"] = night("a", serverScore: 1.0)
        db.eveningRank = ["a"]
        db.eveningBucket = ["a": .loved]
        XCTAssertEqual(eveningScoresFor(db, config: pinned()), ["a": 10])
    }

    func testStopsDoNotMoveTheNightScoreWhileTheirWeightIsZero() {
        var db = nightWithTwoStops()
        db.highlights = ["s1"]
        XCTAssertEqual(eveningScoresFor(db, config: pinned()), ["n": 6])
    }

    func testNightScoreBlendsWithItsStopAverage() {
        // Night: single Fine -> 6. Stops: single Loved dinner -> 10, single Fine drinks -> 6.
        let db = nightWithTwoStops()
        var c = pinned()
        c.nightScoreFromStopsWeight = 1
        XCTAssertEqual(eveningScoresFor(db, config: c), ["n": 8])     // (10 + 6) / 2
        c.nightScoreFromStopsWeight = 0.5
        XCTAssertEqual(eveningScoresFor(db, config: c), ["n": 7])     // (6 + 8) / 2
    }

    func testStarredStopCountsMoreInTheBlend() {
        var db = nightWithTwoStops()
        db.highlights = ["s2"]
        var c = pinned()
        c.nightScoreFromStopsWeight = 1
        // (10 * 1 + 6 * 2) / 3 = 7.33…
        XCTAssertEqual(eveningScoresFor(db, config: c), ["n": 7.3])
    }

    private func nightWithTwoStops() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["n"] = night("n", stops: ["s1", "s2"])
        db.eveningRank = ["n"]
        db.eveningBucket = ["n": .fine]
        db.items["s1"] = stop("s1", .dinner, .loved)
        db.items["s2"] = stop("s2", .drinks, .fine)
        db.catRanks[.dinner] = ["s1"]
        db.catRanks[.drinks] = ["s2"]
        return db
    }
}
