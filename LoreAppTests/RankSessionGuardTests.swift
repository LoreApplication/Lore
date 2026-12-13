import XCTest
import LoreCore
@testable import LoreApp

/// A re-rank opened on a night that is gone (deleted while the sheet was opening) must never
/// trap or write anything. (Before stops stopped being ranked, the same guard covered a re-rank
/// of a deleted stop.)
final class RankSessionGuardTests: XCTestCase {

    func testRerankOfMissingNightIsInvalidAndSafeToRead() {
        let s = RankSession(rerank: .night("gone"), db: emptyDatabase())
        XCTAssertFalse(s.isValid)
        XCTAssertEqual(s.mode, "eveningTriage")
        XCTAssertEqual(s.flowTitle, "")
        XCTAssertNil(s.currentPositionText)
        XCTAssertNil(s.compareCards())
    }

    func testBeginSearchOnMissingNightChangesNothing() {
        let db = emptyDatabase()
        let s = RankSession(rerank: .night("gone"), db: db)
        s.beginSearch(.loved)
        XCTAssertFalse(s.finished)
        XCTAssertTrue(s.work.eveningRank.isEmpty, "no night list gains a missing id")
        XCTAssertNil(s.work.eveningBucket["gone"])
    }

    func testRerankOfExistingNightReadsItsPlace() {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Tacos", person: "Ben", date: "2026-12-08", stopIds: [])
        db.eveningRank = ["n1"]
        db.eveningBucket["n1"] = .loved
        let s = RankSession(rerank: .night("n1"), db: db)
        XCTAssertTrue(s.isValid)
        XCTAssertEqual(s.flowTitle, "Tacos")
        XCTAssertEqual(s.originalBucket, .loved)
        XCTAssertEqual(s.currentPositionText, "#1 of 1")
    }
}
