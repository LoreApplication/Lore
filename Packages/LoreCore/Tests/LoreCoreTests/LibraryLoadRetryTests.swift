import XCTest
@testable import LoreCore

/// `shouldRetryLibraryLoad` decides whether launch, the foreground, a reconnect or a held night
/// tries the history load again. Regression: after an offline launch nothing retried, so
/// Profile's Get started card stayed hidden for the whole session.
final class LibraryLoadRetryTests: XCTestCase {

    func testRetriesAfterAFailedLoad() {
        XCTAssertTrue(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false))
    }

    func testNoRetryOnceLoaded() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: true))
    }

    func testNoRetryWhenSignedOut() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: false, libraryLoaded: false))
    }

    // A load already in flight is no longer this function's call: `RetryLoop` never runs two
    // loads at once (`OfflineSyncTests.testKickDuringATryRunsOneMoreWithoutWaiting`).

    // Changed by the offline-sync rebuild (replaces #119): this used to say "no retry after a
    // local change", because a load replaced the whole database and a night logged offline
    // vanished. A load now merges with the nights waiting to be sent, so the retry is safe and
    // is what brings the history back. The original regression (offline launch, log a night,
    // come back online, the night vanishes) is covered end to end in
    // `OfflineSyncAppTests.testHistoryLoadMergesThePendingNightInsteadOfReplacing`.
}

/// `libraryLoadOutcome` decides what a finished library load does to the local database.
final class LibraryLoadOutcomeTests: XCTestCase {

    func testMergesWhenNothingChanged() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: false, rankingInProgress: false), .merge)
    }

    /// Used to keep the local database and call the history loaded, which after an offline
    /// launch meant ranking against an empty list. Now the result is dropped and loaded again.
    func testLoadsAgainAfterAnEditDuringTheLoad() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: true, rankingInProgress: false), .loadAgain)
    }

    /// Regression: offline launch, open the add flow, come back online. The retry landed while
    /// the night was being ranked, then Save wrote the ranking screen's copy (taken before the
    /// load, so empty) over it, and the library vanished from the screen until relaunch.
    func testWaitsWhileRankingIsOpen() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: false, rankingInProgress: true), .waitForRanking)
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: true, rankingInProgress: true), .waitForRanking)
    }
}
