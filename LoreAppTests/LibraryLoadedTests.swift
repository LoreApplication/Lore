import XCTest
import LoreCore
@testable import LoreApp

/// `AppModel.libraryLoaded` gates Profile's Get started card: it must only be true once `db`
/// holds the server's library, or the card counts from a nearly empty database.
@MainActor
final class LibraryLoadedTests: XCTestCase {

    /// The server's library: an existing user with 12 ranked nights.
    private func serverLibrary() -> MyLibrary {
        var db = emptyDatabase()
        for i in 1...12 {
            let id = "s\(i)"
            db.evenings[id] = Evening(id: id, title: id, person: "P", date: "2026-11-01", stopIds: [])
            db.eveningRank.append(id)
            db.eveningBucket[id] = .loved
        }
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    /// The phone's database after logging one night while the launch load was still running.
    private func oneLocalNight() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["local"] = Evening(id: "local", title: "Tonight", person: "P", date: "2026-12-10", stopIds: [])
        db.eveningRank = ["local"]
        db.eveningBucket = ["local": .loved]
        return db
    }

    private func cardVisible(_ model: AppModel) -> Bool {
        let steps = getStartedSteps(nights: model.db.evenings.count, rankedNights: rankedNightCount(model.db),
                                    following: 3, unlockAt: RankingConfig.standard.minRankedBeforeScores)
        return getStartedCardVisible(steps, following: 3, libraryLoaded: model.libraryLoaded, dismissed: false)
    }

    func testAppliedLoadMarksTheLibraryLoaded() {
        let model = AppModel()
        model.finishLoad(serverLibrary(), editsAtStart: 0)
        XCTAssertEqual(model.db.evenings.count, 12)
        XCTAssertTrue(model.libraryLoaded)
    }

    /// Regression: a night logged during the launch load keeps the local database, which holds
    /// only that night. `libraryLoaded` was still set, so an existing user's Get started card
    /// showed "Rank 10 nights: 1 of 10".
    func testLoadKeptOutAfterALocalChangeLeavesTheLibraryNotLoaded() {
        let model = AppModel()
        model.db = oneLocalNight()
        // One local edit since the load started (a fresh model's count is 0).
        model.finishLoad(serverLibrary(), editsAtStart: -1)
        XCTAssertEqual(model.db.evenings.count, 1, "the local night is kept")
        XCTAssertFalse(model.libraryLoaded)
        XCTAssertFalse(cardVisible(model), "Get started would count 1 of 10 from the local night")
    }

    /// The same, when the load came back during ranking and was held until the screen closed.
    func testHeldLoadKeptOutAfterRankingLeavesTheLibraryNotLoaded() {
        let model = AppModel()
        model.rankingSessionStarted()
        model.finishLoad(serverLibrary(), editsAtStart: -1)
        XCTAssertFalse(model.libraryLoaded, "held while ranking")
        model.db = oneLocalNight()
        model.rankingSessionEnded()
        XCTAssertEqual(model.db.evenings.count, 1)
        XCTAssertFalse(model.libraryLoaded)
    }

    /// A held load that is applied once ranking closes does mark the library loaded.
    func testHeldLoadAppliedAfterRankingMarksTheLibraryLoaded() {
        let model = AppModel()
        model.rankingSessionStarted()
        model.finishLoad(serverLibrary(), editsAtStart: 0)
        XCTAssertFalse(model.libraryLoaded)
        model.rankingSessionEnded()
        XCTAssertEqual(model.db.evenings.count, 12)
        XCTAssertTrue(model.libraryLoaded)
    }
}
