import XCTest
import LoreCore
@testable import LoreApp

/// The reveal's "Scores unlock at N nights" card reads its count from the finished session
/// (design/v3 First5Reveal): on the first night ever, and until night scores unlock.
final class RevealScoreUnlockTests: XCTestCase {

    private func firstNightFlow() -> FlowState {
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.date = "2026-12-08"
        flow.stops = [StopDraft(tmpId: "t1", name: "Los Tacos No. 1", category: .dinner)]
        return flow
    }

    /// Ranks the one stop and then the night, each into a bucket with nothing else in it,
    /// so no comparison is asked and the session finishes.
    private func rankStraightThrough(_ s: RankSession, night bucket: Bucket) {
        s.beginSearch(.loved)      // the stop
        s.beginSearch(bucket)      // the night
    }

    func testFirstNightEverShowsTheUnlockCardAtOneOfN() throws {
        let s = RankSession(flow: firstNightFlow(), db: emptyDatabase())
        rankStraightThrough(s, night: .loved)
        XCTAssertTrue(s.finished)
        let result = try XCTUnwrap(s.result)
        XCTAssertEqual(result.total, 1)
        XCTAssertEqual(result.rankedNights, 1)
        XCTAssertFalse(result.showNightScore)
        XCTAssertNil(result.climb, "the first night passes nobody")
        XCTAssertTrue(revealShowsScoreUnlock(total: result.total, scoresVisible: result.showNightScore))
        let progress = ScoreUnlockProgress(rankedCount: result.rankedNights)
        XCTAssertEqual(progress.countLabel, "1 of \(RankingConfig.standard.minRankedBeforeScores)")
    }

    func testTheNightThatUnlocksScoresHasNoCard() throws {
        let n = RankingConfig.standard.minRankedBeforeScores
        var db = emptyDatabase()
        for i in 0..<(n - 1) {
            let id = "old\(i)"
            db.evenings[id] = Evening(id: id, title: "Night \(i)", person: "", date: "2026-11-0\(i % 9 + 1)",
                                      stopIds: [])
            db.eveningRank.append(id)
            db.eveningBucket[id] = .loved
        }
        let s = RankSession(flow: firstNightFlow(), db: db)
        // "Not great" has no other nights in it, so the night is placed without a comparison.
        rankStraightThrough(s, night: .meh)
        XCTAssertTrue(s.finished)
        let result = try XCTUnwrap(s.result)
        XCTAssertEqual(result.rankedNights, n)
        XCTAssertTrue(result.showNightScore)
        XCTAssertFalse(revealShowsScoreUnlock(total: result.total, scoresVisible: result.showNightScore))
    }
}
