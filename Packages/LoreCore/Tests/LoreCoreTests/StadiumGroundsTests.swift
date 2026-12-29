import XCTest
@testable import LoreCore

/// In a stadium it's the stadium, never one of the food stands Apple Maps lists inside it
/// (StadiumGrounds.swift). A made-up ballpark.
final class StadiumGroundsTests: XCTestCase {
    private let pin = (lat: 40.8, lon: -73.9)

    private func at(north: Double = 0, east: Double = 0) -> (lat: Double, lon: Double) {
        (pin.lat + north / 111_320, pin.lon + east / (111_320 * cos(pin.lat * .pi / 180)))
    }
    private func place(_ name: String, _ category: LoreCore.Category, north: Double = 0, east: Double = 0,
                       subtype: String? = nil) -> ImportPlace {
        let p = at(north: north, east: east)
        return ImportPlace(name: name, category: category, subtype: subtype, area: "New York, NY",
                           latitude: p.lat, longitude: p.lon)
    }
    private var park: ImportPlace { place("Riverside Park", .activity, subtype: PlaceKind.stadiumSubtype) }
    private var stands: [ImportPlace] {
        [place("Slice Stand", .dinner, east: 98), place("Left Field Taproom", .drinks, east: 104),
         place("Hot Dog Counter", .dinner, north: 8, east: 100)]
    }

    private func guess(_ candidates: [ImportPlace], east: Double, accuracy: Double = 10,
                       history: PlaceHistory = .empty) -> MatchedStop? {
        let p = at(east: east)
        let stop = photoStops((0..<3).map {
            ImportPhoto(id: "p\($0)", takenAt: Date(timeIntervalSince1970: 1_781_744_400 + Double($0) * 300),
                        latitude: p.lat, longitude: p.lon, accuracy: accuracy)
        })[0]
        return matchStop(stop, candidates: candidates, history: history)
    }

    func testFromTheStandsItIsTheStadium() throws {
        let match = try XCTUnwrap(guess(stands + [park], east: 100))
        XCTAssertEqual(match.place.name, "Riverside Park")
        XCTAssertEqual(match.alternatives, [], "none of its stands is offered")
        XCTAssertEqual(match.topOptions.first?.distance, 0)
    }

    func testTheBarOutsideIsStillTheBar() throws {
        let bar = place("Corner Tap", .drinks, east: 180)
        XCTAssertEqual(try XCTUnwrap(guess(stands + [park, bar], east: 180)).place.name, "Corner Tap")
    }

    /// An arena fills one block: the bar across the street isn't inside it.
    func testAnArenaIsSmallerThanABallpark() throws {
        let arena = place("Harbor Arena", .activity, subtype: PlaceKind.stadiumSubtype)
        let bar = place("Corner Tap", .drinks, east: 100)
        XCTAssertEqual(try XCTUnwrap(guess([arena, bar], east: 100)).place.name, "Corner Tap")
        XCTAssertEqual(try XCTUnwrap(guess([arena, place("Slice Stand", .dinner, east: 50)], east: 50)).place.name, "Harbor Arena")
    }

    func testAPlaceYouLoggedThereIsKept() throws {
        let tap = stands[1]
        let known = PlaceHistory(logged: [KnownPlace(tap)], corrections: [])
        let match = try XCTUnwrap(guess(stands + [park], east: 104, history: known))
        XCTAssertTrue(([match.place] + match.alternatives).contains { $0.name == tap.name })
    }

    func testWithNoStadiumNothingChanges() {
        let p = at(east: 100)
        XCTAssertEqual(StadiumGrounds.withoutStands(stands, latitude: p.lat, longitude: p.lon), stands)
        XCTAssertEqual(StadiumGrounds.withoutStands(stands + [park], latitude: p.lat, longitude: p.lon), [park])
        // Only Apple's own kind: a park or a "stadium" sports bar isn't one.
        let bar = place("Stadium Bar", .drinks)
        XCTAssertEqual(StadiumGrounds.withoutStands(stands + [bar], latitude: p.lat, longitude: p.lon), stands + [bar])
    }
}
