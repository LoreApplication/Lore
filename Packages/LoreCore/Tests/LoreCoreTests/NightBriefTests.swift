import XCTest
@testable import LoreCore

/// The short night card (Dec 23 2026): what leads it, what it says, what it never shows, and where
/// its pins go. Offline: made-up nights and fixed dates only.
final class NightBriefTests: XCTestCase {
    private let dante = NightBriefStop(name: "Dante", minutes: 20 * 60, area: "Greenwich Village",
                                       latitude: 40.7290, longitude: -74.0006)
    private let smalls = NightBriefStop(name: "Smalls", minutes: 80, area: "West Village",
                                        latitude: 40.7344, longitude: -74.0027)
    private let unplaced = NightBriefStop(name: "The after-party")

    private func night(who: String = "maya", person: String = "", date: String? = "2026-12-19", label: String? = nil,
                       posted: String? = nil, stops: [NightBriefStop] = [], photos: [String] = []) -> NightBrief {
        NightBrief(id: "n", title: "WV Holiday Bar Crawl", who: who, person: person, nightDate: date, dateLabel: label,
                   posted: posted, stops: stops, photos: photos,
                   now: ISO8601DateFormatter().date(from: "2026-12-23T18:00:00Z")!, locale: Locale(identifier: "en_US"),
                   timeZone: TimeZone(identifier: "America/New_York")!)
    }

    // MARK: What leads the card

    func testThePhotoLeadsWithTheMapBesideIt() {
        XCTAssertEqual(night(stops: [dante, smalls], photos: ["a", "b"]).tiles, [.photo("a"), .map])
        XCTAssertEqual(night(stops: [dante], photos: ["a"]).tiles, [.photo("a"), .map], "one stop is a pin")
    }

    func testWithNoPlacesThereIsNoMap() {
        XCTAssertEqual(night(stops: [unplaced], photos: ["a", "b", "c"]).tiles, [.photo("a"), .photo("b")])
        XCTAssertEqual(night(stops: [unplaced], photos: ["a"]).tiles, [.photo("a")])
        // Across the whole card nothing sits beside the cover, so the second photo has its turn too.
        XCTAssertTrue(night(stops: [unplaced], photos: ["a", "b", "c"]).allTurns.contains("b"))
        XCTAssertFalse(night(stops: [unplaced], photos: ["a", "b", "c"]).turns.contains("b"))
        XCTAssertEqual(night(photos: ["a", "a"]).tiles, [.photo("a")], "the cover never sits beside itself")
    }

    func testThePhotosThatTakeTurnsAreNeverTheOneBesideThem() {
        XCTAssertEqual(night(stops: [dante, smalls], photos: ["a", "b", "c", "d"]).turns, ["a", "b", "c"])
        XCTAssertEqual(night(stops: [unplaced], photos: ["a", "b", "c", "d"]).turns, ["a", "c", "d"], "b is beside it")
        XCTAssertEqual(night(stops: [unplaced], photos: ["a", "b"]).turns, ["a"])
        XCTAssertEqual(night().turns, [])
    }

    func testWithNoPhotoTheMapOrTheSkyLeads() {
        XCTAssertEqual(night(stops: [dante, smalls]).tiles, [.map])
        XCTAssertEqual(night(stops: [unplaced]).tiles, [.sky])
        XCTAssertEqual(night(photos: [""]).tiles, [.sky])
        XCTAssertEqual(night(date: nil).tiles, [], "no date, so no sky to leave room for")
    }

    func testTheCountShowsOnlyWhenThereAreMorePhotos() {
        XCTAssertNil(night().photoCount)
        XCTAssertNil(night(photos: ["a"]).photoCount)
        XCTAssertEqual(night(photos: ["a", "b", "c"]).photoCount, 3)
    }

    // MARK: Private places

    func testSomeonesPlaceIsNeverOnTheMap() {
        let home = NightBriefStop(name: "Sam's place", subtype: PrivatePlace.subtype, minutes: 60, area: "Bushwick",
                                  latitude: 40.70, longitude: -73.92)
        XCTAssertNil(home.latitude)
        XCTAssertNil(home.longitude)
        let n = night(stops: [dante, home, smalls])
        XCTAssertEqual(n.pins.map(\.number), [1, 3], "its number is skipped, as on the night page")
        XCTAssertEqual(n.stops.map(\.name), ["Dante", "Sam's place", "Smalls"], "the page names it too")
        let only = night(stops: [home])
        XCTAssertEqual(only.tiles, [.sky])
        XCTAssertNil(only.area)
        XCTAssertEqual(only.moment?.place, NightSkyPlace.newYork, "the sky doesn't give its place away")
    }

    func testAMissingSpotIsNotAPlace() {
        XCTAssertTrue(night(stops: [NightBriefStop(name: "Dante", latitude: 0, longitude: 0)]).pins.isEmpty)
        XCTAssertTrue(night(stops: [NightBriefStop(name: "Dante", latitude: 40.7)]).pins.isEmpty)
    }

    // MARK: The words

    func testTheDate() {
        XCTAssertEqual(night().date, "Sat, Dec 19")
        XCTAssertEqual(night(date: "2025-12-19", label: "Dec 19, 2025").date, "Dec 19, 2025", "another year says so")
        XCTAssertEqual(night(date: nil, label: "Dec 18", posted: "10h").date, "Dec 18")
        XCTAssertEqual(night(date: nil, posted: "10h").date, "10h")
        XCTAssertNil(night(date: nil).moment, "no date, no stars")
        XCTAssertEqual(night(stops: [dante, smalls]).moment?.stopName, "Smalls")
    }

    func testWhoWasThere() {
        XCTAssertEqual(night(person: "Sam and Ava").company, "with Sam and Ava")
        XCTAssertEqual(night(who: "", person: "Sam and Ava").company, "With Sam and Ava", "your own night has no name")
        XCTAssertNil(night(person: " ").company)
    }

    func testTheRouteReadsInOrder() {
        XCTAssertEqual(night(stops: [dante, NightBriefStop(name: " "), smalls]).routeSpoken, "Dante, then Smalls")
        XCTAssertNil(night().routeSpoken)
    }

    // MARK: The map

    private let width = NightBriefLayout.sideWidth, height = NightBriefLayout.photoHeight

    func testTheRouteFillsItsTileAndKeepsNorthUp() {
        let points = NightBriefMap.points(night(stops: [dante, smalls]).pins, width: width, height: height)
        XCTAssertEqual(points.count, 2)
        XCTAssertLessThan(points[1].y, points[0].y, "Smalls is north of Dante")
        XCTAssertLessThan(points[1].x, points[0].x, "and west of it")
        for p in points {
            XCTAssertGreaterThanOrEqual(p.x, NightBriefMap.margin - 0.01)
            XCTAssertLessThanOrEqual(p.x, width - NightBriefMap.margin + 0.01)
            XCTAssertGreaterThanOrEqual(p.y, NightBriefMap.margin - 0.01)
            XCTAssertLessThanOrEqual(p.y, height - NightBriefMap.foot + 0.01)
        }
        XCTAssertEqual(points[0].y - points[1].y, height - NightBriefMap.margin - NightBriefMap.foot, accuracy: 0.01)
    }

    func testOneStopSitsInTheMiddle() {
        let points = NightBriefMap.points(night(stops: [dante]).pins, width: width, height: height)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].x, width / 2, accuracy: 0.01)
        XCTAssertEqual(points[0].y, NightBriefMap.margin + (height - NightBriefMap.margin - NightBriefMap.foot) / 2,
                       accuracy: 0.01)
        XCTAssertTrue(NightBriefMap.points([], width: width, height: height).isEmpty)
    }

    /// The map leading alone keeps its pins under the stars.
    func testTheRouteStaysUnderTheStars() {
        for foot in [NightBriefMap.margin, NightBriefMap.foot] {
            for p in NightBriefMap.points(night(stops: [dante, smalls]).pins, width: 341, height: NightBriefLayout.mapHeight,
                                          head: Constellation.cardHeight, foot: foot) {
                XCTAssertGreaterThanOrEqual(p.y, Constellation.cardHeight - 0.01)
                XCTAssertLessThanOrEqual(p.y, NightBriefLayout.mapHeight - foot + 0.01)
            }
        }
    }

    /// Next door stays next door: about 11 m apart is a few points, not the tile's whole height.
    func testNeighboursAreNotBlownUp() {
        let pins = [NightBriefPin(number: 1, latitude: 40.7330, longitude: -74.0033),
                    NightBriefPin(number: 2, latitude: 40.7331, longitude: -74.0033)]
        let points = NightBriefMap.points(pins, width: width, height: height)
        XCTAssertGreaterThan(points[0].y - points[1].y, 1)
        XCTAssertLessThan(points[0].y - points[1].y, 8)
    }

    /// The real map is asked for as `ground`: each stop's place on it is where its pin is drawn.
    func testTheMapLiesExactlyUnderThePins() throws {
        for stops in [[dante], [dante, smalls]] {
            let pins = night(stops: stops).pins
            let ground = try XCTUnwrap(NightBriefMap.ground(pins, width: width, height: height))
            XCTAssertEqual(ground.width / ground.height, width / height, accuracy: 0.0001, "the tile's own shape")
            for (pin, point) in zip(pins, NightBriefMap.points(pins, width: width, height: height)) {
                let at = NightBriefMap.mercator(latitude: pin.latitude, longitude: pin.longitude)
                XCTAssertEqual((at.x - ground.x) / ground.width * width, point.x, accuracy: 0.01)
                XCTAssertEqual((at.y - ground.y) / ground.height * height, point.y, accuracy: 0.01)
            }
        }
        XCTAssertNil(NightBriefMap.ground([], width: width, height: height))
    }

    func testALongCrawlNumbersOnlyItsEnds() {
        XCTAssertTrue((0..<6).allSatisfy { NightBriefMap.isNumbered($0, of: 6) })
        XCTAssertEqual((0..<8).filter { NightBriefMap.isNumbered($0, of: 8) }, [0, 7])
    }
}
