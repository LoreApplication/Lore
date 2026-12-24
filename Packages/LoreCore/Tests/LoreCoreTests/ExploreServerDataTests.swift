import XCTest
@testable import LoreCore

/// Explore's v2 layers from #240's RPCs: reading rows and crowd routes.
final class ExploreServerDataTests: XCTestCase {

    func testRequestRoundsTheCoordinateAndAsksForTheMonth() {
        let c = ExploreServerRequest.coordinate(ExploreCoordinate(latitude: 40.72349, longitude: -73.98651))
        XCTAssertEqual(c.lat, 40.72, accuracy: 1e-9)
        XCTAssertEqual(c.lng, -73.99, accuracy: 1e-9)
        XCTAssertEqual(ExploreServerRequest.window, "month", "one of the names the server knows")
    }

    func testReadsTheContractsRows() {
        let spots = ExploreServerData.rows(PopularSpotRow.self, from: Data(#"""
        [{"name":"Westlight","area":"Brooklyn, NY","category":"Drinks","latitude":40.722,"longitude":-73.957},
         {"name":"No place","area":null,"category":null,"latitude":null,"longitude":null},
         {"bad":true}]
        """#.utf8))
        XCTAssertEqual(spots.map(\.name), ["Westlight", "No place"], "an unreadable row is skipped")
        let heat = ExploreServerData.rows(HeatCellRow.self, from: Data(#"[{"latitude":40.718,"longitude":-73.957,"strength":2}]"#.utf8))
        XCTAssertEqual(heat.first?.strength, 2)
        let routes = ExploreServerData.rows(HotRouteRow.self, from: Data(#"""
        [{"stops":[{"name":"Lilia","area":"Brooklyn, NY","category":"Dinner","latitude":40.718,"longitude":-73.952},
                   {"name":"Union Pool","area":"Brooklyn, NY","category":"Drinks","latitude":40.715,"longitude":-73.952}],
          "people_bucket":"3+"}]
        """#.utf8))
        XCTAssertEqual(routes.first?.peopleBucket, "3+")
        XCTAssertEqual(routes.first?.stops.count, 2)
        XCTAssertTrue(ExploreServerData.rows(HeatCellRow.self, from: Data("nope".utf8)).isEmpty)
    }

    func testEmptyAnswersAreEmptyLayers() {
        XCTAssertTrue(ExploreServerData.modules(spots: [], heat: [], routes: []).isEmpty)
        XCTAssertTrue(ExploreServerModules.none.isEmpty)
        XCTAssertEqual(ExploreServerModules.HeatCell(coordinate: ExploreCoordinate(latitude: 40.72, longitude: -73.96),
                                                     strength: 9).strength, 3, "a bucket, 1...3")
    }

    func testLayersFromRows() throws {
        let m = ExploreServerData.modules(
            spots: [PopularSpotRow(name: "Westlight", area: "Brooklyn, NY", category: "Drinks", latitude: 40.722, longitude: -73.957),
                    PopularSpotRow(name: "Somewhere", area: nil)],
            heat: [HeatCellRow(latitude: 40.718, longitude: -73.957, strength: 2),
                   HeatCellRow(latitude: 0, longitude: 0, strength: 3)],
            routes: [HotRouteRow(stops: [PopularSpotRow(name: "Lilia", category: "Dinner", latitude: 40.718, longitude: -73.952),
                                         PopularSpotRow(name: "Union Pool", category: "Drinks", latitude: 40.715, longitude: -73.952)],
                                 peopleBucket: "10+"),
                     HotRouteRow(stops: [PopularSpotRow(name: "Lonely", latitude: 40.7, longitude: -73.9)], peopleBucket: "3+")])
        XCTAssertEqual(m.hotPlaces.map(\.name), ["Westlight", "Somewhere"])
        XCTAssertEqual(m.hotPlaces[0].area, "Brooklyn")
        XCTAssertNil(m.hotPlaces[1].coordinate, "a place without a coordinate stays off the map")
        XCTAssertEqual(m.heat.count, 1, "an invalid square is dropped")
        XCTAssertEqual(m.crowdRoutes.count, 1, "a route needs two drawable stops")

        let crowd = try XCTUnwrap(m.crowdMapRoutes().first)
        XCTAssertEqual(crowd.kind, .crowd)
        XCTAssertNil(crowd.ownerId, "never a person")
        XCTAssertNil(crowd.score)
        XCTAssertEqual(crowd.title, "Dinner, then a bar")
        XCTAssertEqual(crowd.note, "10+ people did this one this month")
    }

    func testCrowdTitles() {
        XCTAssertEqual(ExploreServerData.crowdTitle(["Dinner", "Drinks", "Club"]), "Dinner, a bar, then a club")
        XCTAssertEqual(ExploreServerData.crowdTitle(["Dinner", "Drinks", "Drinks"]), "Dinner, a bar, then another bar")
        XCTAssertNil(ExploreServerData.crowdTitle(["Dinner", nil]))
        XCTAssertNil(ExploreServerData.crowdTitle(["Drinks"]))
    }

    func testPicksStepBackOnlyWhereTheLayersAre() {
        let all = ExplorePicks.picks(night: "2026-12-13", near: nil, limit: 10)
        let first = all[0].stops[0].coordinate
        let m = ExploreServerModules(heat: [.init(coordinate: first, strength: 1)])
        let stepped = ExplorePicks.picks(night: "2026-12-13", near: nil,
                                         avoiding: m.coveredCoordinates, limit: 10)
        XCTAssertFalse(stepped.isEmpty, "Picks stay everywhere else")
        for p in stepped {
            for s in p.stops { XCTAssertGreaterThanOrEqual(s.coordinate.distance(to: first), ExplorePicks.stepBackMeters) }
        }
    }
}
