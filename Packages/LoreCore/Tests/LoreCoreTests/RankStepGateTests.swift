import XCTest
@testable import LoreCore

/// `rankStepGate` decides whether the add flow may rank a new night yet.
/// Regression (BB-6): ranking started before the library loaded, against an empty list, so the
/// new night was saved at rank 0 ("#1 of 1") on top of the real #1.
final class RankStepGateTests: XCTestCase {

    func testRanksOnceTheLibraryHasLoaded() {
        XCTAssertEqual(rankStepGate(libraryLoaded: true, loadInFlight: false, lastLoadFailed: false), .rank)
    }

    /// A load that finished after an earlier failure still counts as loaded.
    func testLoadedWinsOverAnEarlierFailure() {
        XCTAssertEqual(rankStepGate(libraryLoaded: true, loadInFlight: false, lastLoadFailed: true), .rank)
    }

    func testWaitsWhileTheLaunchLoadIsRunning() {
        XCTAssertEqual(rankStepGate(libraryLoaded: false, loadInFlight: true, lastLoadFailed: false), .loading)
    }

    /// Before any load has started there is nothing to retry yet: wait (the rank step starts one).
    func testWaitsBeforeAnyLoadHasStarted() {
        XCTAssertEqual(rankStepGate(libraryLoaded: false, loadInFlight: false, lastLoadFailed: false), .loading)
    }

    func testOffersARetryAfterAFailedLoad() {
        XCTAssertEqual(rankStepGate(libraryLoaded: false, loadInFlight: false, lastLoadFailed: true), .failed)
    }

    /// Tapping Try again starts a new load: the screen goes back to waiting, not to the error.
    func testRetryInFlightShowsLoadingNotTheError() {
        XCTAssertEqual(rankStepGate(libraryLoaded: false, loadInFlight: true, lastLoadFailed: true), .loading)
    }

    /// Never ranks while the library is not loaded, whatever the load is doing.
    func testNeverRanksBeforeTheLibraryLoads() {
        for inFlight in [false, true] {
            for failed in [false, true] {
                XCTAssertNotEqual(rankStepGate(libraryLoaded: false, loadInFlight: inFlight,
                                               lastLoadFailed: failed), .rank)
            }
        }
    }
}
