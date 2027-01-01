import XCTest
@testable import LoreCore

/// The places' names on the feed card's map: all of them whole and clear of everything, or none. Made-up nights.
final class NightBriefMapNamesTests: XCTestCase {
    private typealias Spot = (name: String, lat: Double, lon: Double)
    private let village: [Spot] = [("Dante", 40.7290, -74.0006), ("Bar Pisellino", 40.7330, -74.0033),
                                   ("Smalls", 40.7344, -74.0027), ("Employees Only", 40.7335, -74.0061)]
    /// Up and down one avenue, and across town.
    private let uptown: [Spot] = [("Dante", 40.7290, -74.0006), ("Smalls", 40.7644, -73.9990), ("Bar Pisellino", 40.7900, -73.9970)]
    private let across: [Spot] = [("Dante", 40.7290, -74.0100), ("Bar Pisellino", 40.7300, -73.9900), ("Smalls", 40.7280, -73.9600)]
    private let widths = [303.0, 343, 349, 361]

    private func night(_ spots: [Spot], unplaced: [String] = []) -> NightBrief {
        NightBrief(id: "n", title: "WV Holiday Bar Crawl", nightDate: "2026-12-19",
                   stops: spots.map { NightBriefStop(name: $0.name, latitude: $0.lat, longitude: $0.lon) }
                       + unplaced.map { NightBriefStop(name: $0) }, photos: ["a"])
    }

    /// About what the app measures at the standard size; `big` is the most a name grows before the largest sizes.
    private func names(_ night: NightBrief, big: Double = 1) -> NightBriefMapNames {
        NightBriefMapNames(night) { (width: Double($0.count) * 7.2 * big + 11, height: 17 * big) }
    }

    func testAnOrdinaryNightIsNamedOnItsMap() throws {
        for spots in [Array(village.prefix(1)), Array(village.prefix(2)), Array(village.prefix(3)), uptown, across] {
            for width in widths {
                let labels = try XCTUnwrap(names(night(spots)).labels(width: width), "\(spots.map(\.name)) \(width)")
                XCTAssertEqual(labels.map(\.name), spots.map(\.name), "in the night's order")
            }
        }
    }

    /// Whatever the night, what's drawn is whole, inside the map, and touches no other name and no other pin.
    func testNamesNeverTouchAnything() {
        var random = SystemRandomNumberGenerator()
        var drawn = 0
        for round in 0..<1500 {
            let count = 1 + round % 4, spread = [0.0005, 0.004, 0.03][round % 3]
            let spots: [Spot] = (0..<count).map { _ in
                (name: String(repeating: "m", count: Int.random(in: 3...26, using: &random)),
                 lat: 40.73 + .random(in: -spread...spread, using: &random), lon: -74 + .random(in: -spread...spread, using: &random))
            }
            let night = night(spots), width = widths[round % widths.count], height = NightBriefLayout.stripHeight
            guard let labels = names(night, big: round % 2 == 0 ? 1 : 1.6).labels(width: width) else { continue }
            drawn += 1
            let pins = NightBriefMap.points(night.pins, width: width, height: height)
            for (i, a) in labels.enumerated() {
                XCTAssertGreaterThanOrEqual(a.left, 5)
                XCTAssertLessThanOrEqual(a.right, width - 5)
                XCTAssertGreaterThanOrEqual(a.top, 2)
                XCTAssertLessThanOrEqual(a.bottom, height - 2)
                XCTAssertFalse(a.left < 64 && a.bottom > height - 22, "on Apple's mark")
                for (j, pin) in pins.enumerated() where j != i {
                    XCTAssertFalse(pin.x > a.left - 13 && pin.x < a.right + 13 && pin.y > a.top - 13 && pin.y < a.bottom + 13)
                }
                for b in labels.dropFirst(i + 1) { XCTAssertFalse(a.meets(b)) }
            }
        }
        XCTAssertGreaterThan(drawn, 300)
    }

    /// All or none: else the words under the card name every stop.
    func testOneThatCannotBeNamedTakesThemAllOff() {
        let long: Spot = ("The Honorary Consulate of the Republic of Bar Crawls", 40.7335, -74.0061)
        XCTAssertNil(names(night(Array(village.prefix(2)) + [long])).labels(width: 361))
        XCTAssertNil(names(night(Array(village.prefix(2)), unplaced: ["Sam's place"])).labels(width: 361), "one isn't on the map")
        XCTAssertNil(names(night(village + [("Joe's Pizza", 40.7305, -74.0021)])).labels(width: 361), "five")
        XCTAssertNil(names(night([])).labels(width: 361))
        XCTAssertNil(NightBriefMapNames(night(Array(village.prefix(2))), measure: nil).labels(width: 361), "the largest text")
    }

    /// The card asks with its words' width and the map with its own: a hair apart is the same answer.
    func testAHairOfWidthChangesNothing() {
        let named = names(night(Array(village.prefix(3))))
        XCTAssertEqual(named.labels(width: 343.0000001), named.labels(width: 342.9999999))
        XCTAssertNil(named.labels(width: .infinity))
        XCTAssertNil(named.labels(width: 0))
    }

    func testNamesKeepOffTheRouteWhenTheyCan() throws {
        // Due north: under Dante is clear, and over Smalls.
        let labels = try XCTUnwrap(names(night([("Dante", 40.729, -74.0006), ("Smalls", 40.7344, -74.0006)])).labels(width: 343))
        let middle = 343 / 2.0
        for label in labels where label.top > 25 && label.bottom < 80 {
            XCTAssertFalse(label.left < middle && label.right > middle, "\(label)")
        }
    }
}
