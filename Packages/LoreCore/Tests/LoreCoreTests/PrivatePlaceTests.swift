import XCTest
@testable import LoreCore

final class PrivatePlaceTests: XCTestCase {
    func testNameIsWhatWasTypedElseSomeonesPlace() {
        XCTAssertEqual(PrivatePlace.name(typed: "  Sam's place "), "Sam's place")
        XCTAssertEqual(PrivatePlace.name(typed: "Sam's\nplace"), "Sam's place")
        XCTAssertEqual(PrivatePlace.name(typed: ""), DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(PrivatePlace.name(typed: nil), DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(PrivatePlace.name(typed: String(repeating: "a", count: 90)).count, 60)
    }

    func testSomeonesPlaceNeverKeepsAMapSpot() {
        let kept = PrivatePlace.coordinates(subtype: PrivatePlace.subtype, latitude: 40.72, longitude: -73.99)
        XCTAssertNil(kept.latitude)
        XCTAssertNil(kept.longitude)
        let venue = PrivatePlace.coordinates(subtype: "Cocktail bar", latitude: 40.72, longitude: -73.99)
        XCTAssertEqual(venue.latitude, 40.72)
        XCTAssertEqual(venue.longitude, -73.99)
    }

    func testOnlyItsSubtypeMarksIt() {
        XCTAssertTrue(PrivatePlace.isPrivate(subtype: "Someone's place"))
        XCTAssertFalse(PrivatePlace.isPrivate(subtype: nil))
        XCTAssertFalse(PrivatePlace.isPrivate(subtype: "Bar"))
    }

    func testTheLabelSaysSomeonesPlace() {
        XCTAssertEqual(PrivatePlace.defaultName, "Someone's place")
        XCTAssertEqual(PrivatePlace.actionTitle, "Someone's place")
        XCTAssertEqual(DeepvisionHouseParty.place().name, "Someone's place")
    }
}
