import XCTest
@testable import LoreCore

final class PrivatePlaceTests: XCTestCase {
    func testNameIsWhatWasTypedElseHouseParty() {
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

    /// Between two bars a house party was part of the night. On its own it may be an evening at home.
    func testANightOfOnlyHousePartiesIsntSuggested() {
        func stop(_ id: String, _ place: ImportPlace) -> MatchedStop {
            MatchedStop(id: id, place: place, alternatives: [], arrivedAt: Date(timeIntervalSince1970: 1_797_000_000),
                        photoCount: 2, eventTitle: nil)
        }
        let home = stop("1", DeepvisionHouseParty.place(latitude: 40.72, longitude: -74.01))
        let bar = stop("2", ImportPlace(name: "Corner Bar", category: .drinks, latitude: 40.73, longitude: -74))
        XCTAssertEqual(DeepvisionHouseParty.nightWorthShowing([home, bar]), [home, bar])
        XCTAssertEqual(DeepvisionHouseParty.nightWorthShowing([home]), [])
        XCTAssertEqual(DeepvisionHouseParty.nightWorthShowing([]), [])
    }
}
