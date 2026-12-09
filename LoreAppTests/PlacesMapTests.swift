import XCTest
import SwiftUI
@testable import LoreApp

/// Map helpers: how stops are grouped into pins, and how a pin is colored.
final class PlacesMapTests: XCTestCase {

    private func stop(_ name: String, _ lat: Double?, _ lng: Double?,
                      category: String = "Drinks") -> SBStopRow {
        SBStopRow(id: UUID().uuidString.lowercased(), name: name, category: category, subtype: nil,
                  area: nil, highlight: false, sortOrder: 0, timeMinutes: nil,
                  latitude: lat, longitude: lng)
    }

    private func night(_ id: String, score: Double?, stops: [SBStopRow]) -> SBNight {
        SBNight(id: id, userId: "owner", title: "Night \(id)", person: "P", date: "2026-12-01",
                score: score, createdAt: "2026-12-01T00:00:00Z", stops: stops)
    }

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

    // MARK: placePins

    func testStopsWithoutUsableCoordinatesAreSkipped() {
        let pins = placePins(from: [
            night("n1", score: 8, stops: [
                stop("No coords", nil, nil),
                stop("Lat only", 37.7, nil),
                stop("Off the globe", 200, 10),
                stop("Real", 37.7749, -122.4194)
            ])
        ])
        XCTAssertEqual(pins.map { $0.name }, ["Real"])
    }

    func testSamePlaceAcrossNightsIsOnePinCountingDistinctNights() {
        let pins = placePins(from: [
            night("n1", score: 6, stops: [stop("Trick Dog", 37.7593, -122.4115),
                                          stop("trick  dog", 37.75931, -122.41152)]),
            night("n2", score: 9, stops: [stop("Trick Dog", 37.7593, -122.4115)]),
            night("n3", score: 4, stops: [stop("Elsewhere", 40.0, -73.0)])
        ])
        XCTAssertEqual(pins.count, 2)
        let trickDog = pins[0]
        XCTAssertEqual(trickDog.name, "Trick Dog", "first sighting names the pin")
        XCTAssertEqual(trickDog.visits, 2, "two stops on n1 count as one night")
        XCTAssertEqual(trickDog.bestScore, 9)
        XCTAssertEqual(trickDog.bestNight.id, "n2")
        XCTAssertEqual(pins[1].name, "Elsewhere")
        XCTAssertEqual(pins[1].visits, 1)
    }

    func testPinsKeepFirstSeenOrder() {
        let pins = placePins(from: [
            night("n1", score: 5, stops: [stop("B", 1, 1), stop("A", 2, 2)]),
            night("n2", score: 5, stops: [stop("C", 3, 3), stop("B", 1, 1)])
        ])
        XCTAssertEqual(pins.map { $0.name }, ["B", "A", "C"])
    }

    func testScoredNightBeatsUnscoredAndTiesKeepTheEarlierNight() {
        let place = { self.stop("Spot", 10, 10) }
        var pins = placePins(from: [night("unscored", score: nil, stops: [place()]),
                                    night("scored", score: 2, stops: [place()])])
        XCTAssertEqual(pins.first?.bestNight.id, "scored")
        XCTAssertEqual(pins.first?.bestScore, 2)

        pins = placePins(from: [night("newer", score: 7, stops: [place()]),
                                night("older", score: 7, stops: [place()])])
        XCTAssertEqual(pins.first?.bestNight.id, "newer", "list is newest first; a tie keeps the newer night")

        pins = placePins(from: [night("a", score: nil, stops: [place()]),
                                night("b", score: nil, stops: [place()])])
        XCTAssertNil(pins.first?.bestScore)
        XCTAssertEqual(pins.first?.bestNight.id, "a")
        XCTAssertEqual(pins.first?.visits, 2)
    }

    func testUnknownCategoryFallsBackToOther() {
        let pins = placePins(from: [night("n1", score: 5, stops: [stop("X", 1, 1, category: "Bowling")])])
        XCTAssertEqual(pins.first?.category, .other)
    }

    func testNoNightsMeansNoPins() {
        XCTAssertTrue(placePins(from: []).isEmpty)
        XCTAssertTrue(placePins(from: [night("n1", score: 5, stops: [])]).isEmpty)
    }

    /// Stops come off the wire with nullable coordinates (pre-migration rows).
    func testStopCoordinatesDecodeAsOptional() throws {
        let json = """
        [{"id":"s1","name":"Old","category":"Dinner","highlight":false,"sort_order":0},
         {"id":"s2","name":"New","category":"Dinner","highlight":false,"sort_order":1,
          "latitude":37.5,"longitude":-122.25}]
        """
        let rows = try JSONDecoder().decode([SBStopRow].self, from: Data(json.utf8))
        XCTAssertNil(rows[0].latitude)
        XCTAssertNil(rows[0].longitude)
        XCTAssertEqual(rows[1].latitude, 37.5)
        XCTAssertEqual(rows[1].longitude, -122.25)
    }

    // MARK: Colors

    func testPinColorFollowsTheScoreBands() {
        let config = RankingConfig.standard
        XCTAssertEqual(pinColor(forScore: 10), pinColor(for: .loved))
        XCTAssertEqual(pinColor(forScore: config.lovedLow), pinColor(for: .loved))
        XCTAssertEqual(pinColor(forScore: config.lovedLow - 0.01), pinColor(for: .fine))
        XCTAssertEqual(pinColor(forScore: config.fineLow), pinColor(for: .fine))
        XCTAssertEqual(pinColor(forScore: config.fineLow - 0.01), pinColor(for: .meh))
        XCTAssertEqual(pinColor(forScore: 0), pinColor(for: .meh))
    }

    func testUnscoredPlaceIsNeverLoved() {
        XCTAssertEqual(pinColor(forScore: nil), pinColor(for: .fine))
        XCTAssertNotEqual(pinColor(forScore: nil), pinColor(for: .loved))
    }

    func testBandsHaveDistinctColors() {
        let colors = [pinColor(for: .loved), pinColor(for: .fine), pinColor(for: .meh)]
        XCTAssertNotEqual(colors[0], colors[1])
        XCTAssertNotEqual(colors[1], colors[2])
        XCTAssertNotEqual(colors[0], colors[2])
    }
}
