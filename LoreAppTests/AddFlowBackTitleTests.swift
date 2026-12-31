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

    /// Ranking an Only me night takes everyone off it. Back on its page they were gone for good, even
    /// with Only me turned off again.
    func testPeopleOnAnOnlyMeNightComeBackWithIt() {
        var memory = LogNightMemory()
        var flow = FlowState()
        flow.person = "Leo"
        flow.tagged = [SBFriend(id: "a", username: "sam", displayName: nil, avatarUrl: nil)]
        memory.keepPeople(of: flow)
        flow.person = ""
        flow.tagged = []
        // Rank it again with nobody on it: they're still the ones to put back.
        memory.keepPeople(of: flow)
        memory.putBackPeople(on: &flow)
        // The typed person names everyone once somebody isn't on Lore (`WhoPeople.person`).
        XCTAssertEqual(flow.person, "sam and Leo")
        XCTAssertEqual(WhoPeople(person: flow.person, tagged: flow.tagged).pending, ["Leo"], "and Leo only once")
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
        XCTAssertEqual(AddFlowView.titleBackOnDetails("Ben's Friday night", date: "2026-12-11", username: "ben",
                                                      askedAboutNewYearsEve: false), "Ben's Friday night",
                       "an existing generated name is left as stored")
    }
}
