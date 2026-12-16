import XCTest
@testable import LoreCore

/// How the map groups stops into one pin. Moved from PlacesMapTests (LoreAppTests); the
/// pin building and colors (`placePins`, `pinColor`) stay in the app and are tested there.
final class PlaceKeyTests: XCTestCase {

    // MARK: placeKey

    func testKeyIgnoresCaseAccentsAndExtraSpaces() {
        let a = placeKey(name: "Café  Rosé", latitude: 37.7749, longitude: -122.4194)
        let b = placeKey(name: " cafe rose ", latitude: 37.7749, longitude: -122.4194)
        let c = placeKey(name: "CAFE\tROSE", latitude: 37.7749, longitude: -122.4194)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, c)
        XCTAssertNotEqual(a, placeKey(name: "Cafe Rosa", latitude: 37.7749, longitude: -122.4194))
    }

    func testKeyRoundsCoordinatesToFourPlaces() {
        // About 11 m: points a few metres apart share a pin.
        let base = placeKey(name: "Bar", latitude: 37.77491, longitude: -122.41941)
        XCTAssertEqual(base, placeKey(name: "Bar", latitude: 37.77494, longitude: -122.41938))
        // A block away is a different pin.
        XCTAssertNotEqual(base, placeKey(name: "Bar", latitude: 37.7760, longitude: -122.41941))
        XCTAssertNotEqual(base, placeKey(name: "Bar", latitude: 37.77491, longitude: -122.4210))
        // Southern latitudes round the same way.
        XCTAssertEqual(placeKey(name: "Bar", latitude: -33.86882, longitude: 151.20929),
                       placeKey(name: "Bar", latitude: -33.86878, longitude: 151.20932))
    }
}
