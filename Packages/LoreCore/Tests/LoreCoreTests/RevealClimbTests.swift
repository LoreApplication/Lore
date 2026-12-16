import XCTest
@testable import LoreCore

final class RevealClimbTests: XCTestCase {

    func testNewBestNightPassesTheOldNumberOne() {
        let climb = revealClimb(eveningRank: ["new", "roof", "bar"], newId: "new",
                                titles: ["new": "Tacos", "roof": "Rooftop Fridays", "bar": "Dive bar"])
        XCTAssertEqual(climb, RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2))
    }

    func testMiddleInsertNamesTheNightJustBelow() {
        let climb = revealClimb(eveningRank: ["a", "b", "new", "c"], newId: "new",
                                titles: ["c": "Karaoke"])
        XCTAssertEqual(climb, RevealClimb(title: "Karaoke", wasPosition: 3, nowPosition: 4))
    }

    func testLastPlacePassesNobody() {
        XCTAssertNil(revealClimb(eveningRank: ["a", "b", "new"], newId: "new", titles: [:]))
    }

    func testOnlyNightPassesNobody() {
        XCTAssertNil(revealClimb(eveningRank: ["new"], newId: "new", titles: [:]))
    }

    func testMissingNightReturnsNil() {
        XCTAssertNil(revealClimb(eveningRank: ["a", "b"], newId: "new", titles: [:]))
    }

    func testBlankOrMissingTitleFallsBack() {
        XCTAssertEqual(revealClimb(eveningRank: ["new", "x"], newId: "new", titles: ["x": "  "])?.title, "Untitled night")
        XCTAssertEqual(revealClimb(eveningRank: ["new", "x"], newId: "new", titles: [:])?.title, "Untitled night")
    }

    func testHeadline() {
        XCTAssertEqual(revealHeadline(position: 1, total: 1), "Your first ranked night")
        XCTAssertEqual(revealHeadline(position: 1, total: 12), "Your new best night, out of 12")
        XCTAssertEqual(revealHeadline(position: 4, total: 12), "#4 of your 12 nights")
    }

    func testSubtitleSkipsEmptyParts() {
        XCTAssertEqual(revealSubtitle(dateLabel: "Dec 6", person: "Sam"), "Dec 6 · with Sam")
        XCTAssertEqual(revealSubtitle(dateLabel: "Dec 6", person: "  "), "Dec 6")
        XCTAssertEqual(revealSubtitle(dateLabel: "", person: "Sam"), "with Sam")
    }
}
