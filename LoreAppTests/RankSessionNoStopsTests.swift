import XCTest
import LoreCore
@testable import LoreApp

/// "Rank it too" copies a friend's night, which can have no stops (its stops never saved).
/// The session used to open on a blank "Stop 1 of 0" card for a stop that doesn't exist. Now
/// every session starts at the night, stops or not.
final class RankSessionNoStopsTests: XCTestCase {

    func testNightWithNoStopsStartsAtTheNight() {
        var flow = FlowState()
        flow.title = "Sam's Friday night"
        flow.phase = "rank"
        let s = RankSession(flow: flow, db: emptyDatabase())
        XCTAssertEqual(s.mode, "eveningTriage")
        XCTAssertTrue(s.isValid)
        XCTAssertFalse(s.finished)
    }

    func testNightWithNoStopsRanksInOneStep() {
        var flow = FlowState()
        flow.title = "Sam's Friday night"
        let s = RankSession(flow: flow, db: emptyDatabase())
        s.beginSearch(.loved)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.result?.position, 1)
        XCTAssertEqual(s.result?.total, 1)
        XCTAssertEqual(s.work.eveningRank, [s.eveningId])
        XCTAssertTrue(Category.allCases.allSatisfy { (s.work.catRanks[$0] ?? []).isEmpty })
    }

    /// Before, a night with stops opened on its first stop ("Stop 1 of 1 · Dinner").
    func testNightWithStopsAlsoStartsAtTheNight() {
        var flow = FlowState()
        flow.title = "Tacos"
        flow.stops = [StopDraft(tmpId: "d1", name: "HB Studio", category: .dinner)]
        let s = RankSession(flow: flow, db: emptyDatabase())
        XCTAssertEqual(s.mode, "eveningTriage")
        s.beginSearch(.loved)
        XCTAssertTrue(s.finished, "one gut take places the first night; no stop question")
    }
}
