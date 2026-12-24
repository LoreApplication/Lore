import XCTest
@testable import LoreCore

/// The bundled spots a place opens on offline.
final class ExplorePicksTests: XCTestCase {
    func testTheSpotsAreWellFormed() {
        XCTAssertEqual(Set(ExplorePicks.newYork.map(\.name)).count, ExplorePicks.newYork.count, "no duplicate venues")
        for v in ExplorePicks.newYork {
            XCTAssertTrue(v.coordinate.isValid, v.name)
            XCTAssertLessThan(v.coordinate.distance(to: ExplorePicks.newYorkCenter), 15_000, v.name)
        }
    }
}
