import XCTest
import LoreCore
@testable import LoreApp

/// Launch bug bash: the made-up night name written in when ranking began stayed in the field
/// after going back to the details, so changing the date saved a Saturday as "Ben's Friday night".
final class AddFlowBackTitleTests: XCTestCase {
    func testTheMadeUpNameGoesBackToBeingThePlaceholder() {
        let friday = "2026-12-11"
        let made = autoTitle(date: friday, username: "ben")
        XCTAssertEqual(AddFlowView.titleBackOnDetails(made, date: friday, username: "ben",
                                                      askedAboutNewYearsEve: false), "")
        XCTAssertEqual(AddFlowView.titleBackOnDetails(LogNightView.newYearsEveName, date: "2026-12-31",
                                                      username: "ben", askedAboutNewYearsEve: true), "")
    }

    /// Ranking an Only me night takes everyone off it. Back on its page they were gone for good, even
    /// with Only me turned off again.
    func testPeopleOnAnOnlyMeNightComeBackWithIt() {
        var memory = LogNightMemory()
        var flow = FlowState()
        flow.person = "Leo"
        flow.tagged = [SBFriend(id: "a", username: "sam")]
        memory.keepPeople(of: flow)
        flow.person = ""
        flow.tagged = []
        // Rank it again with nobody on it: they're still the ones to put back.
        memory.keepPeople(of: flow)
        memory.putBackPeople(on: &flow)
        XCTAssertEqual(flow.person, "Leo")
        XCTAssertEqual(flow.tagged.map(\.id), ["a"])

        // Once: whoever is taken off on the page after that stays off.
        flow.person = ""
        flow.tagged = []
        memory.putBackPeople(on: &flow)
        XCTAssertTrue(flow.tagged.isEmpty)
    }

    func testATypedNameIsKept() {
        XCTAssertEqual(AddFlowView.titleBackOnDetails("Holiday crawl", date: "2026-12-11", username: "ben",
                                                      askedAboutNewYearsEve: false), "Holiday crawl")
        XCTAssertEqual(AddFlowView.titleBackOnDetails("New Year's Eve", date: "2026-12-31", username: "ben",
                                                      askedAboutNewYearsEve: false), "New Year's Eve")
    }
}
