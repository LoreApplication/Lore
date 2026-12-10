import XCTest
@testable import LoreCore

/// `shouldRetryLibraryLoad` decides whether returning to the foreground retries the library
/// load. Regression: after an offline launch nothing retried, so Profile's Get started card
/// stayed hidden for the whole session.
final class LibraryLoadRetryTests: XCTestCase {

    func testRetriesAfterAFailedLoad() {
        XCTAssertTrue(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false, loadInFlight: false,
                                             hasLocalEdits: false))
    }

    func testNoRetryOnceLoaded() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: true, loadInFlight: false,
                                              hasLocalEdits: false))
    }

    func testNoSecondLoadWhileOneIsRunning() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false, loadInFlight: true,
                                              hasLocalEdits: false))
    }

    func testNoRetryWhenSignedOut() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: false, libraryLoaded: false, loadInFlight: false,
                                              hasLocalEdits: false))
    }

    /// Regression: offline launch, log a night (its save fails too), come back online. The retry
    /// replaced the local database with the server's, and the night vanished from the phone.
    func testNoRetryAfterALocalChange() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false, loadInFlight: false,
                                              hasLocalEdits: true))
    }
}

/// `libraryLoadOutcome` decides what a finished library load does to the local database.
final class LibraryLoadOutcomeTests: XCTestCase {

    func testAppliesWhenNothingChanged() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: false, rankingInProgress: false), .apply)
    }

    func testKeepsLocalAfterAnEditDuringTheLoad() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: true, rankingInProgress: false), .keepLocal)
    }

    /// Regression: offline launch, open the add flow, come back online. The retry landed while
    /// the night was being ranked, then Save wrote the ranking screen's copy (taken before the
    /// load, so empty) over it, and the library vanished from the screen until relaunch.
    func testWaitsWhileRankingIsOpen() {
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: false, rankingInProgress: true), .waitForRanking)
        XCTAssertEqual(libraryLoadOutcome(editedSinceLoadStarted: true, rankingInProgress: true), .waitForRanking)
    }
}
