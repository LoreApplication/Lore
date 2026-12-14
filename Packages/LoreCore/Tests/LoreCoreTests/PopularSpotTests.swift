import XCTest
@testable import LoreCore

/// The places in the first-run "Been to any of these?" grid.
final class PopularSpotTests: XCTestCase {
    private func spot(_ name: String, category: String? = "Drinks", area: String? = "Brooklyn, NY",
                      latitude: Double = 40.7223, longitude: Double = -73.9577) -> PopularSpot? {
        PopularSpot(name: name, category: category, area: area, latitude: latitude, longitude: longitude)
    }

    func testKeepsThePlaceAndItsCategory() throws {
        let s = try XCTUnwrap(spot(" Westlight "))
        XCTAssertEqual(s.name, "Westlight")
        XCTAssertEqual(s.category, .drinks)
        XCTAssertEqual(s.area, "Brooklyn, NY")
    }

    func testUnknownOrMissingCategoryIsOther() {
        XCTAssertEqual(spot("Westlight", category: "Karaoke")?.category, .other)
        XCTAssertEqual(spot("Westlight", category: nil)?.category, .other)
    }

    func testBlankNameIsDroppedAndBlankAreaIsNil() throws {
        XCTAssertNil(spot("  \n"))
        XCTAssertNil(try XCTUnwrap(spot("Westlight", area: "  ")).area)
        XCTAssertNil(try XCTUnwrap(spot("Westlight", area: nil)).area)
    }

    func testIdMatchesTheKeyALoggedStopGets() {
        XCTAssertEqual(spot("Westlight")?.id,
                       placeKey(name: "westlight", latitude: 40.72231, longitude: -73.95768))
    }

    func testOneCardPerPlaceInServerOrder() {
        let spots = [spot("Café Rose"), spot("Westlight"), spot("Cafe Rose"),
                     spot("Café Rose", latitude: 40.7300)].compactMap { $0 }
        let unique = uniquePopularSpots(spots)
        XCTAssertEqual(unique.map(\.name), ["Café Rose", "Westlight", "Café Rose"])
        XCTAssertEqual(unique.map(\.latitude), [40.7223, 40.7223, 40.7300])
    }

    func testCoarseCoordinateKeepsTwoDecimals() {
        XCTAssertEqual(coarseCoordinate(40.722345), 40.72, accuracy: 1e-9)
        XCTAssertEqual(coarseCoordinate(-73.957712), -73.96, accuracy: 1e-9)
    }
}
