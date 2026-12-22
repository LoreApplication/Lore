import XCTest
@testable import LoreCore

/// Explore v1's map logic: routes from a night's stops, the time control, the sheet's copy,
/// "Try this night", and the empty v2 seam.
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

    // MARK: Time control

    func testTheNightRunsToSevenAM() {
        XCTAssertEqual(storedDayString(ExploreTimeWindow.currentNight(now: date("2026-12-13 02:30"), calendar: nyc),
                                       timeZone: nyc.timeZone), "2026-12-12")
        XCTAssertEqual(storedDayString(ExploreTimeWindow.currentNight(now: date("2026-12-13 07:00"), calendar: nyc),
                                       timeZone: nyc.timeZone), "2026-12-13")
    }

    func testTonightIsTonightAndLastNight() {
        // Sunday Dec 13, 2026, 9 PM.
        XCTAssertEqual(ExploreTimeWindow.tonight.nightDates(now: date("2026-12-13 21:00"), calendar: nyc),
                       ["2026-12-13", "2026-12-12"])
        // 1 AM Monday still belongs to Sunday night.
        XCTAssertEqual(ExploreTimeWindow.tonight.nightDates(now: date("2026-12-14 01:00"), calendar: nyc),
                       ["2026-12-13", "2026-12-12"])
    }

    func testThisWeekendDuringTheWeekendStopsAtTonight() {
        // Saturday Dec 12: Friday and Saturday, never Sunday yet.
        XCTAssertEqual(ExploreTimeWindow.weekend.nightDates(now: date("2026-12-12 22:00"), calendar: nyc),
                       ["2026-12-11", "2026-12-12"])
        // Sunday: the whole weekend.
        XCTAssertEqual(ExploreTimeWindow.weekend.nightDates(now: date("2026-12-13 20:00"), calendar: nyc),
                       ["2026-12-11", "2026-12-12", "2026-12-13"])
        // Friday: just Friday.
        XCTAssertEqual(ExploreTimeWindow.weekend.nightDates(now: date("2026-12-11 20:00"), calendar: nyc),
                       ["2026-12-11"])
    }

    func testThisWeekendOnAWeekdayIsTheWeekendJustGone() {
        let fri12 = Set(["2026-12-11", "2026-12-12", "2026-12-13"])
        for day in ["2026-12-14 12:00", "2026-12-15 12:00", "2026-12-16 12:00", "2026-12-17 23:00"] {
            XCTAssertEqual(ExploreTimeWindow.weekend.nightDates(now: date(day), calendar: nyc), fri12, day)
        }
        // 3 AM Friday is still Thursday night.
        XCTAssertEqual(ExploreTimeWindow.weekend.nightDates(now: date("2026-12-18 03:00"), calendar: nyc), fri12)
    }

    func testThisMonthIsTheLastThirtyNights() {
        let nights = ExploreTimeWindow.month.nightDates(now: date("2026-12-13 21:00"), calendar: nyc)
        XCTAssertEqual(nights.count, 30)
        XCTAssertTrue(nights.contains("2026-12-13"))
        XCTAssertTrue(nights.contains("2026-11-14"))
        XCTAssertFalse(nights.contains("2026-11-13"))
        XCTAssertEqual(ExploreTimeWindow.month.earliestNightDate(now: date("2026-12-13 21:00"), calendar: nyc), "2026-11-14")
    }

    func testRoutesFilterByWindowNewestFirstAndPicksPassThrough() {
        func r(_ id: String, _ d: String?, _ kind: ExploreRouteKind = .friend, score: Double? = nil) -> ExploreRoute {
            ExploreRoute(id: id, kind: kind, title: id, score: score, nightDate: d, stops: [])
        }
        let routes = [r("old", "2026-11-01"), r("fri", "2026-12-11", score: 7), r("sat", "2026-12-12"),
                      r("fri2", "2026-12-11", score: 9), r("pick", nil, .pick), r("undated", nil)]
        let weekend = exploreRoutes(routes, in: .weekend, now: date("2026-12-13 12:00"), calendar: nyc)
        XCTAssertEqual(weekend.map(\.id), ["sat", "fri2", "fri", "pick"])
        XCTAssertEqual(ExploreTimeWindow.allCases.map(\.label), ["Tonight", "This weekend", "This month"])
    }

    // MARK: Copy

    func testPeekCopyNeverCountsPeopleOrSaysQuiet() {
        for window in ExploreTimeWindow.allCases {
            for friends in [0, 1, 4] {
                for own in [0, 3] {
                    for picks in [0, 3] {
                        let c = ExplorePeekCopy.make(window: window, friendRoutes: friends, ownRoutes: own, picks: picks)
                        let all = (c.title + " " + c.subtitle).lowercased()
                        XCTAssertFalse(all.contains("quiet"), all)
                        XCTAssertFalse(all.contains("right now"), all)
                        XCTAssertFalse(all.contains("out tonight"), all)
                        XCTAssertFalse(all.contains("tonight"), "posted nights, never live: \(all)")
                        XCTAssertFalse(all.contains(" now"), all)
                        XCTAssertNil(all.range(of: #"\d"#, options: .regularExpression), "no counts: \(all)")
                        XCTAssertFalse(c.title.isEmpty)
                    }
                }
            }
        }
        XCTAssertEqual(ExplorePeekCopy.make(window: .weekend, friendRoutes: 2, ownRoutes: 0, picks: 3),
                       ExplorePeekCopy(title: "Your people's weekend", subtitle: "Posted nights · tap a glow to see them"))
        XCTAssertEqual(ExplorePeekCopy.make(window: .tonight, friendRoutes: 2, ownRoutes: 0, picks: 3).title,
                       "Your people's latest nights")
        XCTAssertEqual(ExplorePeekCopy.make(window: .tonight, friendRoutes: 0, ownRoutes: 2, picks: 3),
                       ExplorePeekCopy(title: "Picks to start",
                                       subtitle: "Suggested from well-known spots, plus your own nights"))
    }

    func testTheTagRowShowsOnlyWithoutYourPeoplesNights() {
        XCTAssertTrue(ExplorePeekCopy.showsTagRow(friendRoutes: 0))
        XCTAssertFalse(ExplorePeekCopy.showsTagRow(friendRoutes: 1))
        XCTAssertEqual(ExplorePeekCopy.tagRow, "Tag your friends in your next night. They'll show up here.")
        XCTAssertEqual(ExplorePeekCopy.firstRunNote, "Only posted nights. Never where anyone is right now.")
    }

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

    func testTryThisNightNamesPlacesNeverThePerson() throws {
        let route = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "n1", kind: .friend, nightId: "n1", ownerId: "sam", ownerUsername: "samokafor",
            ownerDisplayName: "Sam Okafor", title: "Karaoke for Kemi", score: 9.2, nightDate: "2026-12-12",
            withLine: "Kemi", stops: [noodle, song, insa]))
        let text = exploreTryThisNightText(route: route, shouldDo: false)
        XCTAssertEqual(text, "Try this night: Noodle Bar → Song Room → Insa\nFound on Lore")
        XCTAssertFalse(text.contains("Sam"))
        XCTAssertFalse(text.contains("Kemi"), "the title and company line stay in Lore")
        let pick = ExploreRoute(id: "p", kind: .pick, title: "Jazz, then a late plate",
                                stops: [ExploreStop(name: "Smalls", coordinate: noodle.coordinate!)],
                                note: "Music around 9, a late plate after 11")
        XCTAssertEqual(exploreTryThisNightText(route: pick, shouldDo: false),
                       "Try this night: Smalls\nMusic around 9, a late plate after 11\nFound on Lore")
    }

    /// Regression: with Explore v2 on, a night's ••• shared "…We should do this 🙌" but Explore's
    /// own Try this night button still sent the v1 "Try this night: … Found on Lore" text.
    func testTryThisNightFollowsExploreV2() throws {
        let route = try XCTUnwrap(ExploreRouteBuilder.route(
            id: "n1", kind: .friend, nightId: "n1", ownerId: "sam", ownerUsername: "samokafor",
            ownerDisplayName: "Sam Okafor", title: "Karaoke for Kemi", score: 9.2, nightDate: "2026-12-12",
            withLine: "Kemi", stops: [noodle, song, insa]))
        XCTAssertEqual(exploreTryThisNightText(route: route, shouldDo: true),
                       "Noodle Bar → Song Room → Insa. We should do this 🙌")
        XCTAssertEqual(exploreTryThisNightText(route: route),
                       exploreTryThisNightText(route: route, shouldDo: LaunchFlags.exploreV2))
        let text = exploreTryThisNightText(route: route, shouldDo: true)
        XCTAssertFalse(text.contains("Sam") || text.contains("Kemi") || text.contains("Karaoke"),
                       "still names the places, never the person or their title")
        let pick = ExploreRoute(id: "p", kind: .pick, title: "Jazz, then a late plate",
                                stops: [ExploreStop(name: "Smalls", coordinate: noodle.coordinate!)],
                                note: "Music around 9, a late plate after 11")
        XCTAssertEqual(exploreTryThisNightText(route: pick, shouldDo: true),
                       "Smalls. We should do this 🙌\nMusic around 9, a late plate after 11")
    }

    // MARK: v2 seam

    func testServerModulesAreEmptyInV1() async {
        XCTAssertTrue(ExploreServerModules.none.isEmpty)
        let modules = await NoExploreServerModules().modules(window: .weekend, near: .newYork)
        XCTAssertTrue(modules.isEmpty)
        var lit = ExploreServerModules.none
        lit.trends = ["Rooftops are up this week"]
        XCTAssertFalse(lit.isEmpty, "a module with data lights up")
        XCTAssertFalse(lit.replacesPicks, "a trend line alone doesn't fill the map")
        lit.heat = [.init(coordinate: ExploreCoordinate(latitude: 40.72, longitude: -73.96), strength: 9)]
        XCTAssertTrue(lit.replacesPicks)
        XCTAssertEqual(lit.heat[0].strength, 3, "strength is a bucket, 1...3")
    }

    func testExploreIsOnInEveryBuild() {
        // Explore ships at launch: on in Debug and Release alike.
        XCTAssertTrue(LaunchFlags.exploreTab)
    }
}
