import XCTest
@testable import LoreCore

/// Explore v1's map logic: routes from a night's stops, the time control, the sheet's copy,
/// the plan "Try this night" makes, and the empty v2 seam.
final class ExploreMapTests: XCTestCase {
    private var nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = nyc.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    // Karaoke for Kemi: Noodle Bar → Song Room → Insa.
    private let noodle = ExploreStopInput(name: "Noodle Bar", sortOrder: 0, timeMinutes: 19 * 60,
                                          latitude: 40.7290, longitude: -73.9846)
    private let song = ExploreStopInput(name: "Song Room", sortOrder: 1, timeMinutes: 22 * 60,
                                        latitude: 40.7262, longitude: -73.9897)
    private let insa = ExploreStopInput(name: "Insa", sortOrder: 2, timeMinutes: 60,
                                        latitude: 40.6779, longitude: -73.9835)

    // MARK: Coordinates

    func testCoordinateValidity() {
        XCTAssertTrue(ExploreCoordinate(latitude: 40.7, longitude: -73.9).isValid)
        XCTAssertFalse(ExploreCoordinate(latitude: 0, longitude: 0).isValid, "zeros are an unresolved place")
        XCTAssertFalse(ExploreCoordinate(latitude: 91, longitude: 0).isValid)
        XCTAssertFalse(ExploreCoordinate(latitude: .nan, longitude: 1).isValid)
        XCTAssertFalse(ExploreCoordinate(latitude: 10, longitude: .infinity).isValid)
    }

    func testDistanceIsRoughlyRight() {
        // Smalls to Village Vanguard: about 170 m.
        let a = ExploreCoordinate(latitude: 40.7346, longitude: -74.0027)
        let b = ExploreCoordinate(latitude: 40.7360, longitude: -74.0017)
        XCTAssertEqual(a.distance(to: b), 177, accuracy: 20)
        XCTAssertEqual(a.distance(to: a), 0, accuracy: 0.001)
    }

    func testRegionFitsEveryStopWithPadding() throws {
        let region = try XCTUnwrap(ExploreRegion.fitting([noodle.coordinate!, insa.coordinate!]))
        XCTAssertEqual(region.center.latitude, (40.7290 + 40.6779) / 2, accuracy: 1e-9)
        XCTAssertEqual(region.latitudeDelta, (40.7290 - 40.6779) * 1.5, accuracy: 1e-9)
        XCTAssertEqual(region.longitudeDelta, 0.012, accuracy: 1e-9, "never tighter than the minimum")
        XCTAssertNil(ExploreRegion.fitting([]))
        XCTAssertNil(ExploreRegion.fitting([ExploreCoordinate(latitude: 0, longitude: 0)]))
    }

    // MARK: Routes

    func testRouteFollowsSortOrder() throws {
        let route = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "n1", kind: .friend, nightId: "n1", ownerId: "sam", ownerUsername: "samokafor",
            ownerDisplayName: "Sam Okafor", title: "Karaoke for Kemi", score: 9.2, nightDate: "2026-12-12",
            withLine: "Kemi", stops: [insa, noodle, song]))
        XCTAssertEqual(route.stops.map(\.name), ["Noodle Bar", "Song Room", "Insa"])
        XCTAssertEqual(route.start, noodle.coordinate)
        XCTAssertEqual(route.stopsLine, "Noodle Bar → Song Room → Insa")
        XCTAssertEqual(route.ownerShortName, "Sam")
    }

    func testWithoutSortOrderTheTimelineOrdersStopsAfterMidnightLast() {
        let late = ExploreStopInput(name: "Late", timeMinutes: 90, latitude: 40.71, longitude: -73.95)
        let early = ExploreStopInput(name: "Early", timeMinutes: 20 * 60, latitude: 40.72, longitude: -73.96)
        let untimed = ExploreStopInput(name: "Untimed", latitude: 40.73, longitude: -73.97)
        XCTAssertEqual(ExploreRouteBuilder.ordered([late, untimed, early]).map(\.name), ["Untimed", "Early", "Late"],
                       "an untimed stop counts as 8 PM and ties keep the given order; 1:30 AM is last")
    }

    func testStopsWithoutAPlaceAreNotDrawnButStayOnTheCard() throws {
        let walk = ExploreStopInput(name: "A long walk", sortOrder: 1)
        let route = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "n", kind: .mine, nightId: "n", title: "Wrong bar, best night", score: nil, nightDate: "2026-12-12",
            stops: [noodle, walk, insa]))
        XCTAssertEqual(route.stops.map(\.name), ["Noodle Bar", "Insa"])
        XCTAssertEqual(route.stopNames, ["Noodle Bar", "A long walk", "Insa"])
    }

    func testTheSamePlaceTwiceInARowIsOneDot() {
        let again = ExploreStopInput(name: "Noodle Bar (again)", sortOrder: 1, latitude: 40.72901, longitude: -73.98461)
        XCTAssertEqual(ExploreRouteBuilder.points([noodle, again, song]).map(\.name), ["Noodle Bar", "Song Room"])
    }

    func testANightWithNoPlacesIsNoRoute() {
        XCTAssertNil(ExploreRouteBuilder.route(id: "n", kind: .friend, nightId: "n", title: "x", score: nil,
                                               nightDate: nil, stops: [ExploreStopInput(name: "Somewhere")]))
    }

    func testRevealDrawsOneLegAtATimeUnlessReduceMotion() {
        XCTAssertEqual(ExploreRouteBuilder.revealSteps(stopCount: 3, reduceMotion: false), [1, 2, 3])
        XCTAssertEqual(ExploreRouteBuilder.revealSteps(stopCount: 3, reduceMotion: true), [3])
        XCTAssertEqual(ExploreRouteBuilder.revealSteps(stopCount: 0, reduceMotion: false), [])
    }

    func testWithLineAndNamesTrim() {
        let r = ExploreRoute(id: "x", kind: .friend, ownerUsername: "kemi", ownerDisplayName: "  ",
                             title: "t", stops: [], withLine: "  ")
        XCTAssertNil(r.withLine)
        XCTAssertEqual(r.ownerShortName, "kemi")
    }

    // MARK: The night

    func testTheNightRunsToSevenAM() {
        XCTAssertEqual(storedDayString(ExploreTimeWindow.currentNight(now: date("2026-12-13 02:30"), calendar: nyc),
                                       timeZone: nyc.timeZone), "2026-12-12")
        XCTAssertEqual(storedDayString(ExploreTimeWindow.currentNight(now: date("2026-12-13 07:00"), calendar: nyc),
                                       timeZone: nyc.timeZone), "2026-12-13")
    }

    // MARK: Copy

    func testCardByline() {
        let route = ExploreRoute(id: "n", kind: .friend, ownerUsername: "samokafor", ownerDisplayName: "Sam Okafor",
                                 title: "Karaoke for Kemi", nightDate: "2026-12-10", stops: [], withLine: "Kemi")
        let sunday = date("2026-12-13 21:00")
        XCTAssertEqual(exploreCardByline(route: route, now: sunday, calendar: nyc), "Sam · Thu · with Kemi")
        let mine = ExploreRoute(id: "m", kind: .mine, title: "Wrong bar, best night", nightDate: "2026-12-12", stops: [])
        XCTAssertEqual(exploreCardByline(route: mine, now: sunday, calendar: nyc), "You · Last night",
                       "a posted night says when it happened")
        let posted = ExploreRoute(id: "p", kind: .friend, ownerUsername: "jessr", title: "Jazz at midnight, pizza at 3",
                                  nightDate: "2026-12-13", stops: [])
        XCTAssertEqual(exploreCardByline(route: posted, now: sunday, calendar: nyc), "jessr · Sun",
                       "never \"tonight\" or \"now\": a weekday, even for tonight's posted night")
        XCTAssertEqual(exploreCardByline(route: mine, now: date("2026-12-13 03:00"), calendar: nyc), "You · Sat",
                       "at 3 AM Saturday is still tonight, so it gets its weekday")
    }

    /// The plan Try this night makes: the night's places in order, never the person, their title or
    /// who they were with. A stop with no spot on the map comes by name.
    func testTryThisNightIsThePlacesNeverThePerson() throws {
        let route = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "n1", kind: .friend, nightId: "n1", ownerId: "sam", ownerUsername: "samokafor",
            ownerDisplayName: "Sam Okafor", title: "Karaoke for Kemi", score: 9.2, nightDate: "2026-12-12",
            withLine: "Kemi", stops: [noodle, song, insa]))
        let plan = try XCTUnwrap(NightPlan.copy(of: route))
        XCTAssertEqual(plan.stops.map(\.name), ["Noodle Bar", "Song Room", "Insa"])
        XCTAssertEqual(plan.start.coordinate, noodle.coordinate)
        let text = plan.shareText(title: plan.title(weekday: "Saturday"), dateLabel: "Sat, Dec 19", hour: 21, link: nil)
        XCTAssertFalse(text.contains("Sam") || text.contains("Kemi") || text.contains("Karaoke"), text)
    }

    func testExploreIsOnInEveryBuild() {
        // Explore ships at launch: on in Debug and Release alike.
        XCTAssertTrue(LaunchFlags.exploreTab)
    }
}
