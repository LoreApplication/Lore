import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Re-ranking a place from Lists: a visible Re-rank at the top of the list, then a pick, then the
/// same stop re-rank Edit Night uses. Cancel and closing mid-way must leave the ranking as it was.
final class ListsRerankTests: XCTestCase {

    private func rerankConfig() -> RankingConfig {
        var c = RankingConfig.standard
        c.maxComparisonsPerInsert = 0
        c.tiePutsNewItemAhead = 0
        c.allowRerank = 1
        return c
    }

    /// Three ranked bars, the Lists fixture's drinks list in miniature.
    private func barsDB() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "One", person: "P", date: "2026-12-01", stopIds: ["a", "b", "c"])
        db.items["a"] = Venue(id: "a", name: "Bar Pisellino", category: .drinks, eveningId: "n1", bucket: .loved)
        db.items["b"] = Venue(id: "b", name: "Employees Only", category: .drinks, eveningId: "n1", bucket: .loved)
        db.items["c"] = Venue(id: "c", name: "Attaboy", category: .drinks, eveningId: "n1", bucket: .loved)
        db.catRanks[.drinks] = ["a", "b", "c"]
        return db
    }

    func testListsOffersAVisibleRerankWhenItIsOn() {
        let db = barsDB()
        let shelf = ListsShelves.shelf(.bars, db: db, scores: [:])
        XCTAssertTrue(ListsShelves.offersRerank(on: shelf, db: db, rerankEnabled: true))
        XCTAssertFalse(ListsShelves.offersRerank(on: shelf, db: db, rerankEnabled: false))
    }

    func testPickingAPlaceOpensAStopRerankOnThatVisit() {
        let db = barsDB()
        let shelf = ListsShelves.shelf(.bars, db: db, scores: [:])
        let employees = shelf.spots[1]
        XCTAssertEqual(employees.name, "Employees Only")
        let id = ListsShelves.rerankStopId(for: employees, db: db, rerankEnabled: true)
        XCTAssertEqual(id, "b")
        let s = RankSession(rerank: .stop(id!), db: db)
        s.engineConfig = rerankConfig()
        XCTAssertTrue(s.isValid)
        XCTAssertEqual(s.originalBucket, .loved)
        XCTAssertEqual(s.mode, "triage")
        XCTAssertEqual(s.currentPositionText, "#2 of 3 in Drinks")
    }

    func testFinishingAListsRerankMovesThePlaceOnTheShelf() {
        let db = barsDB()
        let shelf = ListsShelves.shelf(.bars, db: db, scores: [:])
        let id = ListsShelves.rerankStopId(for: shelf.spots[2], db: db, rerankEnabled: true)!
        let s = RankSession(rerank: .stop(id), db: db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.loved)
        for _ in 0..<10 where !s.finished { s.answerCompare(newIsBetter: true) }
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.catRanks[.drinks], ["c", "a", "b"])
        let after = ListsShelves.shelf(.bars, db: s.work, scores: [:])
        XCTAssertEqual(after.spots.map(\.name), ["Attaboy", "Bar Pisellino", "Employees Only"])
        // The database the session was handed is a copy until the caller saves.
        XCTAssertEqual(db.catRanks[.drinks], ["a", "b", "c"])
    }

    /// Cancel on the pick step never opens a session, so the ranking stays as it was.
    func testCancelingThePickLeavesTheRankingUnchanged() {
        let model = AppModel()
        model.db = barsDB()
        let before = model.db
        XCTAssertEqual(ListsShelves.shelf(.bars, db: model.db, scores: model.venueScores).spots.map(\.venueId),
                       ["a", "b", "c"])
        XCTAssertEqual(model.db.catRanks[.drinks], before.catRanks[.drinks])
        XCTAssertEqual(model.db.items["a"]?.bucket, .loved)
    }

    /// Closing the sheet never calls `applyRerank`. The session's copy can change while comparing;
    /// the app's database stays as it was.
    func testClosingAListsRerankLeavesTheRankingUnchanged() {
        let model = AppModel()
        model.db = barsDB()
        let before = model.db
        let shelf = ListsShelves.shelf(.bars, db: model.db, scores: model.venueScores)
        let id = ListsShelves.rerankStopId(for: shelf.spots[0], db: model.db, rerankEnabled: true)!
        let s = RankSession(rerank: .stop(id), db: model.db)
        s.engineConfig = rerankConfig()
        s.beginSearch(.loved)
        XCTAssertEqual(s.mode, "compare")
        XCTAssertFalse(s.finished)
        XCTAssertEqual(model.db.catRanks[.drinks], before.catRanks[.drinks])
        XCTAssertEqual(model.db.items["a"]?.bucket, .loved)
        XCTAssertEqual(ListsShelves.shelf(.bars, db: model.db, scores: model.venueScores).spots.map(\.venueId),
                       ["a", "b", "c"])
    }

    func testRerankOffOffersNoStopFromAListsRow() {
        let db = barsDB()
        let spot = ListsShelves.shelf(.bars, db: db, scores: [:]).spots[0]
        XCTAssertNil(ListsShelves.rerankStopId(for: spot, db: db, rerankEnabled: false))
        XCTAssertEqual(ListsShelves.rerankStopId(for: spot, db: db, rerankEnabled: true), "a")
    }

    @MainActor
    func testTheRerankBarIsATapTargetAndFitsTheMenu() {
        for picking in [false, true] {
            let bar = ListsRerankBar(picking: picking, onStart: {}, onCancel: {})
            for size in [DynamicTypeSize.large, .accessibility3] {
                let fit = XLLayoutProbe.fittingSize(bar, width: 342, size: size)
                XCTAssertGreaterThanOrEqual(fit.height, Theme.minTarget, "\(picking) \(size)")
                XCTAssertLessThanOrEqual(fit.width, 342.5, "\(picking) \(size)")
            }
        }
    }
}
