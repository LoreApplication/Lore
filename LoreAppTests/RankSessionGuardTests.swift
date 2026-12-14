import XCTest
import LoreCore
@testable import LoreApp

/// A stop session with no stop to rank (a re-rank opened on a stop that was deleted) must
/// never trap. Before the crash audit, `curId` indexed `newStops[0]` and `listFor` force-
/// unwrapped `curCategory`, so touching either on such a session crashed the app.
final class RankSessionGuardTests: XCTestCase {

    func testRerankOfMissingStopIsInvalidAndSafeToRead() {
        let s = RankSession(rerank: .stop("gone"), db: emptyDatabase())
        XCTAssertFalse(s.isValid)
        XCTAssertEqual(s.stage, "venue")
        XCTAssertEqual(s.curId, "")
        XCTAssertNil(s.curCategory)
        XCTAssertEqual(s.curName, "")
        XCTAssertNil(s.currentPositionText)
        XCTAssertNil(s.compareCards())
        XCTAssertEqual(s.progress.total, 1)
    }

    func testBeginSearchOnMissingStopChangesNothing() {
        let db = emptyDatabase()
        let s = RankSession(rerank: .stop("gone"), db: db)
        s.beginSearch(.loved)
        XCTAssertTrue(Category.allCases.allSatisfy { (s.work.catRanks[$0] ?? []).isEmpty },
                      "no category list gains an empty id")
        XCTAssertNil(s.work.items[""])
    }

    func testRerankOfExistingStopStillReadsItsCategory() {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Tacos", person: "Ben", date: "2026-12-08", stopIds: ["s1"])
        db.items["s1"] = Venue(id: "s1", name: "HB Studio", category: .dinner, eveningId: "n1",
                               bucket: .loved, subtype: nil, area: nil, price: nil, timeMinutes: 20 * 60,
                               latitude: nil, longitude: nil)
        db.catRanks[.dinner] = ["s1"]
        let s = RankSession(rerank: .stop("s1"), db: db)
        XCTAssertTrue(s.isValid)
        XCTAssertEqual(s.curId, "s1")
        XCTAssertEqual(s.curCategory, .dinner)
        XCTAssertEqual(s.curName, "HB Studio")
        XCTAssertEqual(s.currentPositionText, "#1 of 1 in \(Category.dinner.label)")
    }
}
