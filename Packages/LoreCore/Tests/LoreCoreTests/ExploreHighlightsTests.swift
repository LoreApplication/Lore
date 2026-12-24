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

    func testAreasYouveLoggedNightsInAreAlwaysTheBrighterOnes() {
        let hs = ExploreHighlights.make(
            routes: [night("f1", [pisellino]), night("f2", [pisellino]), night("mine", [veselka], kind: .mine)],
            heat: [.init(coordinate: lilia.coordinate, strength: 3)])
        XCTAssertEqual(Set(hs.map(\.name)), ["West Village", "East Village", "Williamsburg"])
        XCTAssertEqual(hs.filter(\.isYours).map(\.name), ["East Village"])
        XCTAssertEqual(hs.filter(\.isLit).map(\.name), ["East Village"])
        for h in hs where !h.isYours { XCTAssertLessThan(h.glow, hs.first(where: \.isYours)?.glow ?? 0) }
        // A second neighborhood lights up with its first night.
        let more = ExploreHighlights.make(routes: [night("mine", [veselka], kind: .mine), night("new", [pisellino], kind: .mine)])
        XCTAssertTrue(more.allSatisfy(\.isYours))
    }

    /// Noah, Dec 24: "the more nights logged in the neighborhood, the brighter it gets".
    func testMoreNightsGlowABitBrighterInFixedSteps() {
        for mine in [true, false] {
            let steps = [1, 2, 4, 8].map { ExploreGlow.strength(nights: $0, isYours: mine) }
            XCTAssertEqual(steps, steps.sorted())
            XCTAssertEqual(Set(steps).count, 4)
            XCTAssertEqual(ExploreGlow.strength(nights: 0, isYours: mine), steps[0], "a floor")
            XCTAssertEqual(ExploreGlow.strength(nights: 500, isYours: mine), steps[3], "and a cap")
            XCTAssertLessThan(steps[3], 0.6, "street names stay readable")
        }
        XCTAssertGreaterThan(ExploreGlow.strength(nights: 1, isYours: true), ExploreGlow.strength(nights: 500, isYours: false))
        func village(_ nights: Int, others: Int) -> Double? {
            let routes = (0..<nights).map { night("w\($0)", [pisellino]) } + (0..<others).map { night("e\($0)", [veselka]) }
            return ExploreHighlights.make(routes: routes).first { $0.name == "West Village" }?.glow
        }
        XCTAssertEqual(village(1, others: 0), village(1, others: 30), "never measured against the busiest")
        XCTAssertGreaterThan(village(4, others: 0) ?? 0, village(1, others: 0) ?? 1)
    }

    /// Noah and Ben, Dec 24: thinner lines, and a night with more people a little thicker and brighter.
    func testALineStepsGentlyWithThePeopleOnTheNight() {
        let lines = (1...12).map { ExploreLine.night(people: $0) }
        XCTAssertEqual(lines.first?.width, 2)
        XCTAssertEqual(lines.last?.width, 3.25)
        for (a, b) in zip(lines, lines.dropFirst()) {
            XCTAssertLessThanOrEqual(a.width, b.width)
            XCTAssertLessThanOrEqual(b.width - a.width, 0.4)
            XCTAssertLessThanOrEqual(a.glowOpacity, b.glowOpacity)
            XCTAssertEqual(b.glowWidth / b.width, 3.5, accuracy: 0.001, "the light stays in proportion")
        }
        XCTAssertEqual(ExploreLine.night(people: 0), ExploreLine.night(people: 1))
        XCTAssertEqual(ExploreLine.night(people: 400).width, ExploreLine.thickest)
        XCTAssertGreaterThanOrEqual(ExploreLine.night(people: 1).glowOpacity, 0.4, "a night alone is still easy to see")
        XCTAssertLessThan(ExploreLine.suggested.width, 4)
        let route = ExploreRoute(id: "x", kind: .friend, title: "", stops: [veselka], peopleCount: 0)
        XCTAssertEqual(route.peopleCount, 1)
        let more = ExploreRoute(id: "x", kind: .friend, title: "", stops: [veselka], peopleCount: 5)
        XCTAssertNotEqual(ExploreMapSignature.focus(selected: route, revealCount: 1, dark: true, venues: []),
                          ExploreMapSignature.focus(selected: more, revealCount: 1, dark: true, venues: []), "it's drawn again")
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

    func testAnAreaKeepsItsIdAsNightsComeSoItsGlowCrossFades() {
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

    /// The night sky that stands in for a photo shows the kind of place.
    func testEveryPlaceTypeHasAKindForItsPicture() {
        for type in ExplorePlaceType.allCases where type != .other { XCTAssertNotEqual(type.category, .other, "\(type)") }
        XCTAssertEqual(ExplorePlaceType.wineBar.category, .drinks)
        XCTAssertEqual(ExplorePlaceType.lateNight.category, .dinner)
        XCTAssertEqual(ExplorePlaceType.other.category, .other)
    }

    func testMapGlyphsMatchTheRecommendations() {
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
        let picks = ExplorePicks.picks(night: "2026-12-12", near: nil)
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
        // So an open glow finds its own spots.
        for hood in NightRecommendationCatalog.newYork.neighborhoods {
            XCTAssertTrue(ExploreNeighbourhoods.newYork.contains { ExploreNeighbourhoods.matches(hood, $0.name) }, hood)
        }
    }
}
