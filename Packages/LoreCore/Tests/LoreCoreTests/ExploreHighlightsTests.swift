import XCTest
@testable import LoreCore

/// Explore v3's city view: glowing areas from posted nights, lights at the liveliest, tapping one,
/// place-type glyphs, and the recommendation shelves.
final class ExploreHighlightsTests: XCTestCase {
    private func c(_ lat: Double, _ lng: Double) -> ExploreCoordinate { ExploreCoordinate(latitude: lat, longitude: lng) }

    // East Village, West Village and Williamsburg places.
    private lazy var deathAndCo = ExploreStop(name: "Death & Co", coordinate: c(40.7259, -73.9846), category: "Drinks")
    private lazy var veselka = ExploreStop(name: "Veselka", coordinate: c(40.7290, -73.9871), category: "Dinner")
    private lazy var pisellino = ExploreStop(name: "Bar Pisellino", coordinate: c(40.7330, -74.0034), category: "Drinks")
    private lazy var employeesOnly = ExploreStop(name: "Employees Only", coordinate: c(40.7334, -74.0061), category: "Drinks")
    private lazy var lilia = ExploreStop(name: "Lilia", coordinate: c(40.7176, -73.9524), category: "Dinner")

    private func night(_ id: String, _ stops: [ExploreStop], kind: ExploreRouteKind = .friend) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, title: id, nightDate: kind == .pick ? nil : "2026-12-12", stops: stops)
    }

    func testStopsFallInTheirNamedNeighbourhoodElseASquare() {
        XCTAssertEqual(ExploreNeighbourhoods.area(for: deathAndCo.coordinate).name, "East Village")
        XCTAssertEqual(ExploreNeighbourhoods.area(for: pisellino.coordinate).name, "West Village")
        XCTAssertEqual(ExploreNeighbourhoods.area(for: lilia.coordinate).name, "Williamsburg")
        let farAway = ExploreNeighbourhoods.area(for: c(40.60, -74.20))
        XCTAssertNil(farAway.name)
        XCTAssertTrue(farAway.id.hasPrefix("grid:"))
        XCTAssertEqual(ExploreNeighbourhoods.area(for: c(40.6001, -74.2001)).id, farAway.id, "same square, same area")
    }

    func testANightsAreaIsWhereMostOfItsStopsAre() {
        let r = night("a", [pisellino, deathAndCo, veselka])
        XCTAssertEqual(ExploreNeighbourhoods.area(of: r)?.name, "East Village")
        let tie = night("b", [pisellino, deathAndCo])
        XCTAssertEqual(ExploreNeighbourhoods.area(of: tie)?.name, "West Village", "a tie goes to the first stop")
        XCTAssertNil(ExploreNeighbourhoods.area(of: night("c", [])))
    }

    func testHighlightsRankAreasByNightsAndNeverCountPicks() {
        let routes = [
            night("n1", [deathAndCo, veselka]),           // one night, one area: counts once
            night("n2", [veselka]),
            night("n3", [pisellino, employeesOnly]),
            night("pick", [lilia], kind: .pick),
        ]
        let hs = ExploreHighlights.make(routes: routes)
        XCTAssertEqual(hs.map(\.name), ["East Village", "West Village"], "Picks never light an area")
        XCTAssertEqual(hs[0].routeIds, ["n1", "n2"])
        XCTAssertEqual(hs[0].level, 3)
        XCTAssertEqual(hs[1].level, 2, "half as lively")
        XCTAssertTrue(hs.allSatisfy(\.isLit), "at least two lights when there are two areas")
        XCTAssertGreaterThanOrEqual(hs[0].radiusMeters, ExploreHighlights.minRadius)
        XCTAssertLessThanOrEqual(hs[0].radiusMeters, ExploreHighlights.maxRadius)
    }

    func testServerHeatLightsAnAreaWithNoNights() {
        let hs = ExploreHighlights.make(routes: [night("n1", [pisellino])],
                                        heat: [.init(coordinate: lilia.coordinate, strength: 3)])
        XCTAssertEqual(hs.first?.name, "Williamsburg")
        XCTAssertEqual(hs.first?.routeIds, [], "heat has no nights to show")
        XCTAssertEqual(hs.map(\.id).count, 2)
    }

    func testAtMostFourLightsAndOnlyTheLiveliest() {
        // Six areas; one far livelier than the rest.
        let hoods = ExploreNeighbourhoods.newYork.prefix(6)
        var routes: [ExploreRoute] = []
        for (i, hood) in hoods.enumerated() {
            let n = i == 0 ? 10 : 1
            for k in 0..<n {
                routes.append(night("\(i)-\(k)", [ExploreStop(name: hood.name, coordinate: hood.center)]))
            }
        }
        let hs = ExploreHighlights.make(routes: routes)
        XCTAssertEqual(hs.count, 6)
        XCTAssertEqual(hs.filter(\.isLit).count, ExploreHighlights.minLights,
                       "the rest are under half as lively: only the two liveliest get lights")
        XCTAssertEqual(hs.first?.name, hoods.first?.name)
        XCTAssertEqual(hs.last?.level, 1)

        var even: [ExploreRoute] = []
        for (i, hood) in hoods.enumerated() { even.append(night("e\(i)", [ExploreStop(name: hood.name, coordinate: hood.center)])) }
        XCTAssertEqual(ExploreHighlights.make(routes: even).filter(\.isLit).count, ExploreHighlights.maxLights)
    }

    func testNoNightsNoHighlights() {
        XCTAssertTrue(ExploreHighlights.make(routes: []).isEmpty)
        XCTAssertTrue(ExploreHighlights.make(routes: [night("p", [lilia], kind: .pick)]).isEmpty)
    }

    func testAnAreaKeepsItsIdAcrossWindowsSoItsGlowCrossFades() {
        let tonight = ExploreHighlights.make(routes: [night("n1", [deathAndCo])])
        let month = ExploreHighlights.make(routes: [night("n1", [deathAndCo]), night("n2", [veselka, pisellino])])
        XCTAssertEqual(Set(tonight.map(\.id)).subtracting(month.map(\.id)), [])
    }

    func testTappingFindsTheNearestGlowUnderTheFinger() {
        let hs = ExploreHighlights.make(routes: [night("n1", [deathAndCo]), night("n2", [pisellino])])
        XCTAssertEqual(ExploreHighlights.hit(c(40.7262, -73.9850), in: hs)?.name, "East Village")
        XCTAssertNil(ExploreHighlights.hit(c(40.70, -73.90), in: hs))
        XCTAssertEqual(ExploreHighlights.hit(c(40.7259, -73.9846 + 0.006), in: hs, slackMeters: 300)?.name,
                       "East Village", "a fingertip's slack")
    }

    func testFocusFramesTheAreaAndTheNight() throws {
        let hs = ExploreHighlights.make(routes: [night("n1", [deathAndCo, veselka])])
        let region = try XCTUnwrap(ExploreHighlights.focusRegion(hs.first, route: night("n1", [deathAndCo, veselka])))
        XCTAssertLessThan(region.center.distance(to: deathAndCo.coordinate), 1_000)
        XCTAssertGreaterThanOrEqual(region.latitudeDelta, 0.012)
        XCTAssertNil(ExploreHighlights.focusRegion(nil, route: nil))
    }

    func testAHighlightsNightsFollowTheSheetsOrder() throws {
        let a = night("a", [deathAndCo]), b = night("b", [veselka]), w = night("w", [pisellino])
        let h = try XCTUnwrap(ExploreHighlights.make(routes: [a, b, w]).first { $0.name == "East Village" })
        XCTAssertEqual(ExploreHighlights.routes(in: h, from: [w, b, a]).map(\.id), ["b", "a"])
    }

    func testLightsTwinkleInsteadOfBeatingTogether() {
        let d = ExploreHighlights.lightDelays(count: 4)
        XCTAssertEqual(d.count, 4)
        XCTAssertEqual(Set(d).count, 4, "no two in step")
        XCTAssertEqual(d.first, 0)
        XCTAssertTrue(d.allSatisfy { $0 >= 0 && $0 < 2.4 })
        XCTAssertTrue(ExploreHighlights.lightDelays(count: 0).isEmpty)
    }

    func testHighlightWordsNeverCountPeople() {
        let hs = ExploreHighlights.make(routes: [night("n1", [deathAndCo]), night("n2", [veselka])])
        for h in hs {
            XCTAssertNil(h.accessibilityLabel.rangeOfCharacter(from: .decimalDigits), h.accessibilityLabel)
            XCTAssertFalse(h.accessibilityLabel.lowercased().contains("people"))
            XCTAssertFalse(h.accessibilityLabel.lowercased().contains("now"))
        }
        XCTAssertEqual(ExploreHighlight(id: "grid:1,1", name: nil, center: c(1, 1), radiusMeters: 400, level: 9,
                                        routeIds: [], isLit: false).title, "Around here")
    }

    // MARK: Place types

    func testPlaceKindsFromStoredCategoriesAndMapKit() {
        XCTAssertEqual(ExplorePlaceKind.category("Drinks"), .drinks)
        XCTAssertEqual(ExplorePlaceKind.category("dinner"), .dinner)
        XCTAssertEqual(ExplorePlaceKind.category("MKPOICategoryNightlife"), .drinks)
        XCTAssertEqual(ExplorePlaceKind.category("MKPOICategoryRestaurant"), .dinner)
        XCTAssertEqual(ExplorePlaceKind.category("MKPOICategoryCafe"), .coffee)
        XCTAssertEqual(ExplorePlaceKind.category("MKPOICategoryMusicVenue"), .club)
        XCTAssertEqual(ExplorePlaceKind.category("MKPOICategoryTheater"), .activity)
        XCTAssertEqual(ExplorePlaceKind.category(nil), .other)
        XCTAssertEqual(ExplorePlaceKind.category("Somewhere"), .other)
        XCTAssertEqual(deathAndCo.placeKind, .drinks)
    }

    func testStopsKeepTheirCategoryThroughTheRouteBuilder() throws {
        let r = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "x", kind: .friend, nightId: "x", title: "WV Holiday Bar Crawl", score: nil, nightDate: "2026-12-12",
            stops: [ExploreStopInput(name: "Dante", sortOrder: 0, latitude: 40.7303, longitude: -74.0023, category: "Dinner"),
                    ExploreStopInput(name: "Bar Pisellino", sortOrder: 1, latitude: 40.7330, longitude: -74.0034,
                                     category: "Drinks")]))
        XCTAssertEqual(r.stops.map(\.placeKind), [.dinner, .drinks])
    }

    func testPicksStopsCarryAGlyph() {
        let picks = ExplorePicks.picks(night: "2026-12-12", window: .tonight, near: nil)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.flatMap(\.stops).allSatisfy { $0.placeKind != .other })
    }

    // MARK: Recommendation shelves

    func testShelvesComeInOrderAndEmptyOnesArentShown() {
        let s = ExploreRecsLayout.sections(source: PickVenueRecs(), popular: [], window: .tonight, near: nil, area: nil)
        XCTAssertEqual(s.map(\.shelf.title), ["Date night", "Cheap and cheerful", "Late night", "Classic NYC bars"])
        XCTAssertTrue(s.allSatisfy { $0.places.count <= ExploreRecsLayout.perShelf })
        XCTAssertTrue(ExploreRecsLayout.sections(source: NoExploreRecs(), popular: [], window: .tonight,
                                                 near: nil, area: "SoHo").isEmpty)
    }

    func testPopularTonightIsOnlyTheServersPopularPlaces() {
        let popular = [ExploreServerModules.HotPlace(name: "Corner Bar", coordinate: nil, area: "East Village")]
        let s = ExploreRecsLayout.sections(source: PickVenueRecs(), popular: popular, window: .tonight, near: nil, area: nil)
        XCTAssertEqual(s.first?.shelf, .popularTonight)
        XCTAssertEqual(s.first?.places.map(\.name), ["Corner Bar"])
        XCTAssertTrue(PickVenueRecs().places(for: .popularTonight, window: .tonight, near: nil).isEmpty,
                      "a bundled list never says people went")
    }

    func testTheOpenNeighbourhoodsShelfLeads() {
        let s = ExploreRecsLayout.sections(source: PickVenueRecs(), popular: [], window: .tonight, near: nil,
                                           area: "Williamsburg")
        XCTAssertEqual(s.first?.shelf.title, "Best in Williamsburg")
        XCTAssertTrue(s.first?.places.allSatisfy { $0.area == "Williamsburg" } ?? false)
        let unknown = ExploreRecsLayout.sections(source: PickVenueRecs(), popular: [], window: .tonight, near: nil,
                                                 area: "Around here")
        XCTAssertFalse(unknown.contains { $0.shelf == .bestIn("Around here") })
    }

    func testShelvesSortNearestFirstWhenTheMapHasACenter() {
        let near = lilia.coordinate
        let places = PickVenueRecs().places(for: .dateNight, window: .tonight, near: near)
        XCTAssertEqual(places.first?.name, "Lilia")
    }
}
