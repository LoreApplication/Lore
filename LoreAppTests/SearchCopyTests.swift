import XCTest
@testable import LoreApp

final class SearchCopyTests: XCTestCase {
    /// The field and the empty-state title once disagreed ("people" vs "your nights and places").
    func testFieldAndHintNameTheSameThings() {
        for word in ["nights", "people", "places"] {
            XCTAssertTrue(SearchCopy.placeholder.contains(word), SearchCopy.placeholder)
            XCTAssertTrue(SearchCopy.hintTitle.contains(word), SearchCopy.hintTitle)
        }
    }

    /// They then still read differently ("Search nights, people, places…" vs "Search nights,
    /// people and places"). Both must be the exact same string.
    func testFieldAndHintAreTheSameString() {
        XCTAssertEqual(SearchCopy.placeholder, "Search nights, people and places")
        XCTAssertEqual(SearchCopy.hintTitle, SearchCopy.placeholder)
    }
}
