import XCTest
@testable import LoreCore

/// Ranking a suggested past night (Ben, Dec 13): one take for the night, at most two comparisons,
/// and stops that copy the take into the middle of their group.
final class ImportedNightRankingTests: XCTestCase {

    private func loved(_ n: Int) -> [RankedItem] { (0..<n).map { RankedItem(id: "n\($0)", bucket: .loved) } }

    /// Inserts "new" as Loved into `count` Loved nights, answering with `answers` in turn.
    private static let twoQuestions: RankingConfig = {
        var config = RankingConfig.standard
        config.maxComparisonsPerImportedNight = 2
        return config.forImportedNight
    }()
    private func insert(into count: Int, config: RankingConfig = ImportedNightRankingTests.twoQuestions,
                        _ answers: [(inout RankingEngine) -> RankStep]) -> (asked: Int, index: Int) {
        var engine = RankingEngine(items: loved(count), config: config)
        var step = engine.beginInsert(id: "new", bucket: .loved)
        var asked = 0
        while case .needsChoice = step {
            step = answers[asked % answers.count](&engine)
            asked += 1
            XCTAssertLessThan(asked, 50)
        }
        return (asked, engine.items.firstIndex { $0.id == "new" } ?? -1)
    }
    private let better: (inout RankingEngine) -> RankStep = { $0.newIsBetter() }
    private let worse: (inout RankingEngine) -> RankStep = { $0.opponentIsBetter() }
    private let skip: (inout RankingEngine) -> RankStep = { $0.skip() }

    // MARK: The cap

    func testTheCapIsFiveAndOnlyForPastNights() {
        let standard = RankingConfig.standard
        XCTAssertEqual(standard.maxComparisonsPerImportedNight, 5)
        XCTAssertEqual(standard.forImportedNight.maxComparisonsPerInsert, 5)
        XCTAssertEqual(standard.maxComparisonsPerInsert, 0, "nights you log yourself have no cap")
        XCTAssertEqual(standard.capPlacesInMiddle, 0)
        XCTAssertTrue(standard.isReasonable && standard.forImportedNight.isReasonable)
    }

    func testTheCapCanBeTuned() {
        var config = RankingConfig.standard
        config.maxComparisonsPerImportedNight = 3
        XCTAssertEqual(insert(into: 30, config: config.forImportedNight, [better]).asked, 3)
    }

    func testNeverMoreThanTwoAndFewerWithFewerNights() {
        for answers in [[better], [worse], [skip], [better, worse], [worse, better], [skip, better]] {
            XCTAssertEqual(insert(into: 0, answers).asked, 0, "nothing to compare with")
            XCTAssertEqual(insert(into: 1, answers).asked, 1)
            for count in 2...30 { XCTAssertLessThanOrEqual(insert(into: count, answers).asked, 2, "\(count) nights") }
            XCTAssertEqual(insert(into: 30, answers).asked, 2)
        }
    }

    /// A past night among 31 lands exactly where its answers put it, the best one at #1.
    func testFiveQuestionsPlaceItExactly() {
        let config = RankingConfig.standard.forImportedNight
        XCTAssertEqual(insert(into: 31, config: config, [better]).index, 0)
        XCTAssertEqual(insert(into: 31, config: config, [worse]).index, 31)
        XCTAssertLessThanOrEqual(insert(into: 200, config: config, [better]).asked, 5)
    }

    /// Its stops share eight questions, five at most for one.
    func testAPastNightsStopsShareTheirQuestions() {
        func most(_ left: Int, _ stops: Int) -> Int { RankingConfig.standard.forImportedStop(left: left, stops: stops).maxComparisonsPerInsert }
        XCTAssertEqual([most(8, 1), most(8, 2), most(8, 3), most(1, 4)], [5, 4, 3, 1])
    }

    // MARK: Where it lands

    /// Beating #6 and #3 of 10 doesn't make a night the best of them: it was never put up against
    /// #1 or #2. Every answer leaves it in the middle of the places still open.
    func testACappedNightLandsInTheMiddleOfWhatsLeft() {
        XCTAssertEqual(insert(into: 10, [better]).index, 1, "open: 0 to 2")
        XCTAssertEqual(insert(into: 10, [worse]).index, 10, "open: 9 to 10, and the night there stays ahead")
        XCTAssertEqual(insert(into: 20, [better]).index, 3, "open: 0 to 5")
        XCTAssertEqual(insert(into: 20, [worse]).index, 18, "open: 16 to 20")
        XCTAssertEqual(insert(into: 20, [skip]).index, 10, "two skips say nothing: the middle of the group")
    }

    func testAFewNightsAreStillPlacedExactly() {
        XCTAssertEqual(insert(into: 1, [better]).index, 0)
        XCTAssertEqual(insert(into: 1, [worse]).index, 1)
        XCTAssertEqual(insert(into: 3, [better]).index, 0)
        XCTAssertEqual(insert(into: 3, [worse]).index, 3)
        XCTAssertEqual(insert(into: 3, [better, worse]).index, 1)
        XCTAssertEqual(insert(into: 3, [worse, better]).index, 2)
    }

    // MARK: Stops

    private func database(_ rows: [(String, LoreCore.Category, Bucket?)]) -> AppDatabase {
        var db = emptyDatabase()
        for (id, category, bucket) in rows {
            db.items[id] = Venue(id: id, name: id, category: category, eveningId: "old", bucket: bucket)
            db.catRanks[category, default: []].append(id)
        }
        db.items["new"] = Venue(id: "new", name: "new", category: .drinks, eveningId: "night")
        return db
    }

    func testAStopLandsInTheMiddleOfItsGroupAndCategory() {
        let old = database([("l1", .drinks, .loved), ("l2", .drinks, .loved), ("l3", .drinks, .loved),
                            ("l4", .drinks, .loved), ("f1", .drinks, .fine), ("f2", .drinks, .fine),
                            ("d1", .dinner, .loved)])
        func placed(_ bucket: Bucket) -> AppDatabase {
            var db = old
            placeStopInMiddle("new", bucket: bucket, in: &db)
            XCTAssertEqual(db.items["new"]?.bucket, bucket)
            XCTAssertEqual(db.catRanks[.dinner], ["d1"], "only its own category changes")
            XCTAssertEqual(db.catRanks[.drinks]?.filter { $0 != "new" }, old.catRanks[.drinks], "the rest keep their order")
            return db
        }
        XCTAssertEqual(placed(.loved).catRanks[.drinks], ["l1", "l2", "new", "l3", "l4", "f1", "f2"])
        XCTAssertEqual(placed(.fine).catRanks[.drinks], ["l1", "l2", "l3", "l4", "f1", "new", "f2"])
        XCTAssertEqual(placed(.meh).catRanks[.drinks], ["l1", "l2", "l3", "l4", "f1", "f2", "new"], "an empty group")
    }

    func testAStopStaysBehindAnOnlyStopAndSkipsUnrankedOnes() {
        var db = database([("l1", .drinks, .loved), ("unranked", .drinks, nil)])
        placeStopInMiddle("new", bucket: .loved, in: &db)
        XCTAssertEqual(db.catRanks[.drinks], ["l1", "new", "unranked"])
        XCTAssertNil(db.items["unranked"]?.bucket)
    }

    func testTheFirstStopAndAMissingOne() {
        var db = database([])
        placeStopInMiddle("new", bucket: .meh, in: &db)
        XCTAssertEqual(db.catRanks[.drinks], ["new"])
        placeStopInMiddle("gone", bucket: .meh, in: &db)
        XCTAssertEqual(db.catRanks[.drinks], ["new"])
        XCTAssertNil(db.items["gone"])
    }

    // MARK: Another category (`moveStop`)

    /// "Change place" in Edit night: the take stays, and the rank is only kept against its own kind.
    func testAMovedStopKeepsItsTakeInTheMiddleOfTheNewCategory() {
        var db = emptyDatabase()
        func add(_ id: String, _ category: LoreCore.Category, _ bucket: Bucket?) {
            db.items[id] = Venue(id: id, name: id, category: category, eveningId: "n", bucket: bucket)
            db.catRanks[category, default: []].append(id)
        }
        add("a", .drinks, .loved); add("b", .drinks, .fine); add("c", .drinks, nil)
        add("x", .dinner, .loved); add("y", .dinner, .fine); add("z", .dinner, .fine); add("w", .dinner, .meh)
        moveStop("b", to: .dinner, in: &db)
        XCTAssertEqual(db.catRanks[.drinks], ["a", "c"])
        XCTAssertEqual(db.catRanks[.dinner], ["x", "y", "b", "z", "w"])
        XCTAssertEqual(db.items["b"]?.bucket, .fine)

        moveStop("c", to: .dinner, in: &db)
        XCTAssertEqual(db.catRanks[.dinner]?.last, "c", "never ranked: last, and still not ranked")
        XCTAssertNil(db.items["c"]?.bucket)

        let before = db.catRanks
        moveStop("a", to: .drinks, in: &db)
        XCTAssertEqual(db.catRanks, before, "the same category: nothing moves")
    }
}
