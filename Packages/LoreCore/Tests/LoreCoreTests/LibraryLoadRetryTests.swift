import XCTest
@testable import LoreCore

/// `shouldRetryLibraryLoad` decides whether returning to the foreground retries the library
/// load. Regression: after an offline launch nothing retried, so Profile's Get started card
/// stayed hidden for the whole session.
final class LibraryLoadRetryTests: XCTestCase {

    func testRetriesAfterAFailedLoad() {
        XCTAssertTrue(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false, loadInFlight: false))
    }

    func testNoRetryOnceLoaded() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: true, loadInFlight: false))
    }

    func testNoSecondLoadWhileOneIsRunning() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: true, libraryLoaded: false, loadInFlight: true))
    }

    func testNoRetryWhenSignedOut() {
        XCTAssertFalse(shouldRetryLibraryLoad(signedIn: false, libraryLoaded: false, loadInFlight: false))
    }
}
