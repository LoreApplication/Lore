import XCTest
import LoreCore
@testable import LoreApp

/// Ranking no longer writes a made-up night name in, so going back to the details keeps
/// whatever the person typed, including a blank field.
final class AddFlowBackTitleTests: XCTestCase {
    func testABlankNameStaysBlank() {
        XCTAssertEqual(AddFlowView.titleBackOnDetails("", date: "2026-12-11", username: "ben",
                                                      askedAboutNewYearsEve: false), "")
        XCTAssertEqual(AddFlowView.titleBackOnDetails("   ", date: "2026-12-31",
                                                      username: "ben", askedAboutNewYearsEve: true), "   ")
    }

    func testATypedNameIsKept() {
        XCTAssertEqual(AddFlowView.titleBackOnDetails("Holiday crawl", date: "2026-12-11", username: "ben",
                                                      askedAboutNewYearsEve: false), "Holiday crawl")
        XCTAssertEqual(AddFlowView.titleBackOnDetails("New Year's Eve", date: "2026-12-31", username: "ben",
                                                      askedAboutNewYearsEve: false), "New Year's Eve")
        XCTAssertEqual(AddFlowView.titleBackOnDetails("Ben's Friday night", date: "2026-12-11", username: "ben",
                                                      askedAboutNewYearsEve: false), "Ben's Friday night",
                       "an existing generated name is left as stored")
    }
}
