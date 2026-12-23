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
        XCTAssertFalse(hs.contains(where: \.isYours), "your people's nights leave them dim")
        XCTAssertFalse(hs.contains(where: \.isLit))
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

    /// The glow means one thing: you've logged a night there. How busy a place is never brightens it.
    func testOnlyAreasYouveLoggedNightsInAreBright() {
        let hs = ExploreHighlights.make(
            routes: [night("f1", [pisellino]), night("f2", [pisellino]), night("mine", [veselka], kind: .mine)],
            heat: [.init(coordinate: lilia.coordinate, strength: 3)])
        XCTAssertEqual(Set(hs.map(\.name)), ["West Village", "East Village", "Williamsburg"])
        XCTAssertEqual(hs.filter(\.isYours).map(\.name), ["East Village"])
        XCTAssertEqual(hs.filter(\.isLit).map(\.name), ["East Village"])
        // A second neighborhood lights up with its first night.
        let more = ExploreHighlights.make(routes: [night("mine", [veselka], kind: .mine), night("new", [pisellino], kind: .mine)])
        XCTAssertTrue(more.allSatisfy(\.isYours))
    }

    func testAtMostFourLights() {
        var routes: [ExploreRoute] = []
        for (i, hood) in ExploreNeighbourhoods.newYork.prefix(6).enumerated() {
            for k in 0..<(6 - i) {
                routes.append(night("\(i)-\(k)", [ExploreStop(name: hood.name, coordinate: hood.center)], kind: .mine))
            }
        }
        let hs = ExploreHighlights.make(routes: routes)
        XCTAssertEqual(hs.count, 6)
        XCTAssertTrue(hs.allSatisfy(\.isYours))
        XCTAssertEqual(hs.map(\.isLit), [true, true, true, true, false, false], "the ones you go to most")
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
        XCTAssertEqual(ExploreHighlight(id: "grid:1,1", name: nil, center: c(1, 1), radiusMeters: 400, isYours: true,
                                        routeIds: [], isLit: false).title, "Around here")
    }

    // MARK: Place types

    func testPlaceTypesFromStopsMapKitAndRecommendations() {
        XCTAssertEqual(ExplorePlaceType.from(category: "Drinks"), .cocktailBar)
        XCTAssertEqual(ExplorePlaceType.from(category: "Drinks", subtype: "Wine bar"), .wineBar)
        XCTAssertEqual(ExplorePlaceType.from(category: "Drinks", subtype: "Dive bar"), .dive)
        XCTAssertEqual(ExplorePlaceType.from(category: "Drinks", subtype: "Rooftop bar"), .rooftop)
        XCTAssertEqual(ExplorePlaceType.from(category: "dinner"), .restaurant)
        XCTAssertEqual(ExplorePlaceType.from(category: "Club"), .club)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryNightlife"), .cocktailBar)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryBrewery"), .pub)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryRestaurant"), .restaurant)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryCafe"), .coffee)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryMusicVenue"), .club)
        XCTAssertEqual(ExplorePlaceType.from(category: "MKPOICategoryTheater"), .activity)
        XCTAssertEqual(ExplorePlaceType.from(category: "lateNight"), .lateNight, "a type's own raw value")
        XCTAssertEqual(ExplorePlaceType.from(category: nil), .other)
        XCTAssertEqual(ExplorePlaceType.from(category: "Somewhere"), .other)
        XCTAssertEqual(deathAndCo.placeType, .cocktailBar)
    }

    func testMapGlyphsMatchTheRecommendationShelves() {
        for rec in NightRecommendation.Category.allCases {
            let type = ExplorePlaceType(rec)
            XCTAssertNotEqual(type, .other, "\(rec) has a place type")
            XCTAssertEqual(type.symbolName, rec.symbolName)
            XCTAssertEqual(type.label, rec.label)
        }
        XCTAssertEqual(ExplorePlaceType.other.symbolName, "mappin")
    }

    func testStopsKeepTheirTypeThroughTheRouteBuilder() throws {
        let r = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "x", kind: .friend, nightId: "x", title: "WV Holiday Bar Crawl", score: nil, nightDate: "2026-12-12",
            stops: [ExploreStopInput(name: "Dante", sortOrder: 0, latitude: 40.7303, longitude: -74.0023, category: "Dinner"),
                    ExploreStopInput(name: "Bar Pisellino", sortOrder: 1, latitude: 40.7330, longitude: -74.0034,
                                     category: ExplorePlaceType.wineBar.rawValue)]))
        XCTAssertEqual(r.stops.map(\.placeType), [.restaurant, .wineBar])
    }

    func testPicksStopsCarryAGlyph() {
        let picks = ExplorePicks.picks(night: "2026-12-12", window: .tonight, near: nil)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.flatMap(\.stops).allSatisfy { $0.placeType != .other })
    }

    // MARK: Recommendation shelves

    private func rec(_ id: String, _ hood: String, _ collections: [NightRecommendation.Collection]) -> NightRecommendation {
        NightRecommendation(id: id, name: id, neighborhood: hood, address: "1 Main St", category: .cocktailBar,
                            collections: collections, blurb: "")
    }

    func testShelvesFollowTheCatalogueWithThinOnesLast() {
        var recs: [NightRecommendation] = []
        for i in 0..<9 { recs.append(rec("d\(i)", "West Village", [.dateNight])) }
        for i in 0..<3 { recs.append(rec("r\(i)", "Williamsburg", [.rooftops])) }
        for i in 0..<9 { recs.append(rec("l\(i)", "FiDi", [.lateNight])) }
        let catalog = NightRecommendationCatalog(city: "New York", recommendations: recs)
        let shelves = ExploreShelves.make(catalog: catalog, area: nil)
        XCTAssertEqual(shelves.map(\.title), ["Date night", "Late night", "Rooftops"], "Rooftops is thin: last")
        XCTAssertTrue(ExploreShelves.make(catalog: NightRecommendationCatalog(city: "", recommendations: []), area: "SoHo").isEmpty)
    }

    func testTheOpenNeighbourhoodsShelfLeads() {
        let catalog = NightRecommendationCatalog(city: "New York", recommendations: [
            rec("a", "West Village", [.dateNight]), rec("b", "FiDi", [.dateNight]), rec("c", "FiDi", [.lateNight])])
        let shelves = ExploreShelves.make(catalog: catalog, area: "Financial District")
        XCTAssertEqual(shelves.first?.title, "Best in FiDi", "the map's name for it finds the catalogue's")
        XCTAssertEqual(shelves.first?.places.map(\.id), ["b", "c"])
        XCTAssertFalse(ExploreShelves.make(catalog: catalog, area: "Around here").contains { $0.title.hasPrefix("Best in") })
    }

    /// Audit #335, issue 68: "Best in Lower East Side".
    func testASidesShelfTakesItsArticle() {
        func title(_ area: String) -> String { ExploreShelf(kind: .bestIn(area), places: []).title }
        XCTAssertEqual(title("Lower East Side"), "Best in the Lower East Side")
        XCTAssertEqual(title("Upper West Side"), "Best in the Upper West Side")
        XCTAssertEqual(title("Williamsburg"), "Best in Williamsburg")
    }

    /// Audit #335, issue 89: the label has to fit one line of a card and still say it's a suggestion.
    func testThePicksShortLabelIsShortAndStillSaysSuggested() {
        XCTAssertTrue(ExplorePeekCopy.pickShortLabel.contains("suggested"))
        XCTAssertTrue(ExplorePeekCopy.pickLabel.hasPrefix(ExplorePeekCopy.pickShortLabel))
        XCTAssertLessThanOrEqual(ExplorePeekCopy.pickShortLabel.count, 26)
    }

    func testTheBundledListFillsTheShelvesAndNeverSaysPopular() {
        let shelves = ExploreShelves.make(catalog: .newYork, area: "West Village")
        XCTAssertGreaterThanOrEqual(shelves.count, 5)
        XCTAssertEqual(shelves.first?.title, "Best in West Village")
        XCTAssertEqual(shelves.last?.title, "Rooftops")
        XCTAssertFalse(shelves.contains { $0.title.lowercased().contains("popular") },
                       "a bundled list never says people went")
        XCTAssertTrue(shelves.allSatisfy { $0.places.count <= ExploreShelves.perShelf })
    }

    func testEveryCatalogueNeighbourhoodIsOnTheMap() {
        // So tapping a glow can lead with that neighbourhood's shelf.
        for hood in NightRecommendationCatalog.newYork.neighborhoods {
            XCTAssertTrue(ExploreNeighbourhoods.newYork.contains { ExploreShelves.matches(hood, $0.name) }, hood)
        }
    }
}
