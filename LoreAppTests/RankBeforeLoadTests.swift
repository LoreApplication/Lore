import XCTest
import LoreCore
@testable import LoreApp

/// BB-6: the add flow's rank step used to build its `RankSession` from whatever `AppModel.db`
/// held, which is empty until the launch load finishes (or for good, if it failed). The new
/// night was ranked "#1 of 1", saved at rank_index 0 and its stops at category_rank 0, on top of
/// the real #1. Now a new night's session is only made once the library has loaded.
/// Offline: the library is applied with `finishLoad`, never fetched.
final class RankBeforeLoadTests: XCTestCase {

    /// Two Loved nights, each with one Loved dinner stop: the "real" library.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        for (n, s, name) in [("n1", "d1", "Top Spot"), ("n2", "d2", "Second Spot")] {
            db.evenings[n] = Evening(id: n, title: n, person: "P", date: "2026-12-01", stopIds: [s])
            db.items[s] = Venue(id: s, name: name, category: .dinner, eveningId: n, bucket: .loved)
            db.eveningBucket[n] = .loved
        }
        db.eveningRank = ["n1", "n2"]
        db.catRanks[.dinner] = ["d1", "d2"]
        return db
    }

    private func newNight() -> FlowState {
        var flow = FlowState()
        flow.title = "Tacos"
        flow.phase = "rank"
        flow.stops = [StopDraft(tmpId: "t1", name: "HB Studio", category: .dinner)]
        return flow
    }

    @MainActor
    func testNoRankSessionBeforeTheLibraryLoads() {
        let model = AppModel()
        XCTAssertFalse(model.libraryLoaded)
        XCTAssertNotEqual(model.rankGate, .rank)
        XCTAssertNil(model.newNightRankSession(newNight()),
                     "a new night must not be ranked against the empty pre-load list")
        // Nothing reached the model's database, so nothing can be committed.
        XCTAssertTrue(model.db.evenings.isEmpty)
        XCTAssertTrue(model.db.eveningRank.isEmpty)
    }

    /// Even with nights already on the phone (e.g. set before the load lands), ranking still
    /// waits for the load: only the loaded library is the full list.
    @MainActor
    func testLocalNightsAloneDoNotOpenRanking() {
        let model = AppModel()
        model.db = library()
        XCTAssertNil(model.newNightRankSession(newNight()))
    }

    @MainActor
    func testOnceLoadedTheNewNightRanksAgainstTheRealList() throws {
        let model = AppModel()
        model.finishLoad(MyLibrary(db: library(), rankingColumnsAvailable: true), editsAtStart: 0)
        XCTAssertTrue(model.libraryLoaded)
        XCTAssertEqual(model.rankGate, .rank)

        let s = try XCTUnwrap(model.newNightRankSession(newNight()))
        // The stop: "Not great" with no other Not great dinner places it under the real ones.
        s.beginSearch(.meh)
        XCTAssertEqual(s.stage, "evening")
        // The night: same, under both real nights.
        s.beginSearch(.meh)
        XCTAssertTrue(s.finished)

        let newStop = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds.first)
        XCTAssertEqual(s.work.eveningRank, ["n1", "n2", s.eveningId])
        XCTAssertEqual(s.work.catRanks[.dinner], ["d1", "d2", newStop])
        XCTAssertEqual(s.result?.position, 3)
        XCTAssertEqual(s.result?.total, 3, "ranked against the real list, not \"#1 of 1\"")
    }

    /// A Loved night is compared with the real nights, not placed at #1 of an empty list.
    @MainActor
    func testOnceLoadedALovedNightIsComparedWithTheRealNights() throws {
        let model = AppModel()
        model.finishLoad(MyLibrary(db: library(), rankingColumnsAvailable: true), editsAtStart: 0)
        let s = try XCTUnwrap(model.newNightRankSession(newNight()))
        s.beginSearch(.loved)
        XCTAssertEqual(s.mode, "compare")
        let opponent = try XCTUnwrap(s.compareCards()?.oppCard.title)
        XCTAssertTrue(["Top Spot", "Second Spot"].contains(opponent))
    }
}
