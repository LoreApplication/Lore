import XCTest
@testable import LoreCore

/// A pick opens Explore on that place, not on Explore as it was (Noah, Dec 23).
final class ExploreOpenPlaceTests: XCTestCase {
    private let home = ExploreHome.manhattan.region
    private let spot = ExploreCoordinate(latitude: 40.7334, longitude: -74.0061)

    func testAKnownPlaceIsFramedAtStreetLevel() {
        let open = ExploreOpenPlace(place: WeekPlace(name: "Employees Only", area: "West Village"), known: spot)
        let region = open.region(home: home)
        XCTAssertEqual(region.center, spot)
        XCTAssertLessThan(region.latitudeDelta, 0.01, "a few blocks")
        XCTAssertEqual(open.area, "West Village")
    }

    func testWhileItsLookedUpTheNeighborhoodShows() {
        var open = ExploreOpenPlace(place: WeekPlace(name: "Little Branch", area: "West Village"), known: nil)
        XCTAssertEqual(open.spot, .looking)
        let hood = ExploreNeighbourhoods.newYork.first { $0.name == "West Village" }
        XCTAssertEqual(open.region(home: home).center, hood?.center)
        // It couldn't be found, or there's no signal: the same view, and it says so.
        open.spot = .missing
        XCTAssertEqual(open.region(home: home).center, hood?.center)
        XCTAssertEqual(open.missingLine, "Couldn't find its exact spot, so this is the West Village. Try again.")
        open.spot = .found(spot)
        XCTAssertEqual(open.region(home: home).center, spot)
    }

    func testWithNoNeighborhoodItStaysHome() {
        let open = ExploreOpenPlace(place: WeekPlace(name: "Somewhere"), known: nil)
        XCTAssertEqual(open.region(home: home), home)
        XCTAssertEqual(open.missingLine, "Couldn't find its spot on the map. Try again.")
        XCTAssertNil(open.area)
    }

    func testZerosAreAPlaceThatWasNeverFound() {
        let zero = ExploreCoordinate(latitude: 0, longitude: 0)
        XCTAssertEqual(ExploreOpenPlace(place: WeekPlace(name: "Smalls"), known: zero).spot, .looking)
        XCTAssertNil(WeekPlace(name: "Smalls", latitude: 0, longitude: 0).coordinate)
        XCTAssertNil(WeekPlace(name: "Smalls", latitude: 40.7).coordinate)
    }

    func testAnotherBranchIsNotThePlace() {
        let williamsburg = ExploreCoordinate(latitude: 40.7143, longitude: -73.9614)
        XCTAssertEqual(ExploreOpenPlace(place: WeekPlace(name: "Joe's Pizza", area: "West Village"), known: williamsburg).spot,
                       .looking)
    }

    func testOnlyThePlaceItselfCounts() {
        let open = ExploreOpenPlace(place: WeekPlace(name: "Dante", area: "West Village"), known: nil)
        func found(_ name: String) -> ImportPlace {
            ImportPlace(name: name, category: .drinks, latitude: 40.7296, longitude: -74.0006)
        }
        XCTAssertNil(open.match(in: []))
        XCTAssertNil(open.match(in: [found("Corner Bistro")]), "another place's spot is worse than none")
        XCTAssertEqual(open.match(in: [found("Corner Bistro"), found("Dante")])?.latitude, 40.7296)
        XCTAssertEqual(open.searchCity, "West Village, New York, NY")
    }

    /// Opened offline, the best-known picks still have their spot.
    func testBundledPicksHaveASpot() {
        XCTAssertNotNil(ExplorePlaceFinder.coordinate(name: "Employees Only", in: ExploreOpenPlace.bundled))
        XCTAssertNotNil(ExplorePlaceFinder.coordinate(name: "bar pisellino", in: ExploreOpenPlace.bundled))
    }

    /// Explore's nights landing afterwards, or a fix, leave the map on the place.
    func testALateLoadLeavesTheMapOnThePlace() {
        XCTAssertFalse(ExploreFirstFrame.frames(focusOpen: true, atPlace: true))
        XCTAssertFalse(ExploreFirstFrame.framesBeforeLoad(knowsWhere: true, opensOnNight: false, focusOpen: true,
                                                          atPlace: true, movedByHand: false))
        XCTAssertFalse(ExploreScope.opening.followsFix(awaited: false, inUse: true))
    }
}
