import XCTest
@testable import LoreApp

/// BB-19: typing text that trims to the current query (a trailing space) used to turn the place
/// search spinner on with no new MapKit answer coming to turn it off.
@MainActor
final class VenueSearchSpinnerTests: XCTestCase {

    /// Stands in for `MKLocalSearchCompleter`: records each fragment it is asked for.
    private final class FakeCompleter: PlaceCompleting {
        var fragments: [String] = []
        var queryFragment: String = "" { didSet { fragments.append(queryFragment) } }
    }

    func testSameTrimmedQueryLeavesSpinnerOff() {
        let fake = FakeCompleter()
        let searcher = VenueSearcher(completer: fake)

        searcher.update(query: "Tartine")
        XCTAssertTrue(searcher.isSearching)
        searcher.showSuggestions([])          // MapKit answers
        XCTAssertFalse(searcher.isSearching)

        searcher.update(query: "Tartine ")    // trailing space: same trimmed text
        XCTAssertFalse(searcher.isSearching, "no new search, so no spinner")
        searcher.update(query: " Tartine")
        XCTAssertFalse(searcher.isSearching)
        XCTAssertEqual(fake.fragments, ["Tartine"], "the completer is not asked again")
    }

    func testNewTextStillSearches() {
        let fake = FakeCompleter()
        let searcher = VenueSearcher(completer: fake)

        searcher.update(query: "Tartine")
        searcher.showSuggestions([])
        searcher.update(query: "Tartine Bakery")
        XCTAssertTrue(searcher.isSearching)
        XCTAssertEqual(fake.fragments, ["Tartine", "Tartine Bakery"])
    }

    func testClearingThenRetypingSearchesAgain() {
        let fake = FakeCompleter()
        let searcher = VenueSearcher(completer: fake)

        searcher.update(query: "Tartine")
        searcher.showSuggestions([])
        searcher.update(query: "")
        XCTAssertFalse(searcher.isSearching)
        searcher.update(query: "Tartine")
        XCTAssertTrue(searcher.isSearching)
        XCTAssertEqual(fake.fragments, ["Tartine", "", "Tartine"])
    }
}
