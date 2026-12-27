import XCTest
@testable import LoreCore

/// Explore opens on the neighborhoods you go out in and shows nights from there (Noah, Dec 23): a
/// friend in Boston doesn't move the map or fill the list, and it never flies to you by itself.
final class ExploreHomeTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/New_York")!
    private var now: Date { storedDayDate("2026-12-23", timeZone: zone)!.addingTimeInterval(20 * 3600) }

    private let westVillage = ExploreCoordinate(latitude: 40.7346, longitude: -74.0027)
    private let eastVillage = ExploreCoordinate(latitude: 40.7259, longitude: -73.9846)
    private let williamsburg = ExploreCoordinate(latitude: 40.7143, longitude: -73.9614)
    private let bushwick = ExploreCoordinate(latitude: 40.6960, longitude: -73.9170)
    private let harlem = ExploreCoordinate(latitude: 40.8115, longitude: -73.9465)
    private let astoria = ExploreCoordinate(latitude: 40.7645, longitude: -73.9235)
    private let boston = ExploreCoordinate(latitude: 42.3505, longitude: -71.0765)
    private let miami = ExploreCoordinate(latitude: 25.7907, longitude: -80.1300)

    private func night(_ id: String, _ kind: ExploreRouteKind, _ date: String?, _ places: ExploreCoordinate...) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, ownerId: kind == .friend ? "ben" : nil, title: id, nightDate: date,
                     stops: places.map { ExploreStop(name: "Smalls", coordinate: $0) })
    }

    private func home(_ nights: [ExploreRoute]) -> ExploreHome { .make(nights: nights, now: now, timeZone: zone) }

    // MARK: Where it opens

    func testWithNoNightsItOpensOnManhattan() {
        XCTAssertEqual(home([]), .manhattan)
        let m = ExploreHome.manhattan
        XCTAssertTrue(m.reach.includes(westVillage))
        XCTAssertTrue(m.reach.includes(harlem), "all of it, not one neighborhood")
        XCTAssertFalse(m.reach.includes(williamsburg))
        XCTAssertFalse(m.reach.includes(boston))
        // Neighborhood to borough: tighter than the city, wider than a block.
        XCTAssertLessThan(m.region.latitudeDelta, 0.12)
        XCTAssertGreaterThan(m.region.latitudeDelta, 0.02)
    }

    func testAFriendsNightsNeverSetIt() {
        XCTAssertEqual(home([night("ben", .friend, "2026-12-22", boston), night("crowd", .crowd, nil, williamsburg)]), .manhattan)
    }

    // MARK: No nights of your own

    private func home(friends: [ExploreRoute], own: [ExploreRoute] = [], you: ExploreCoordinate? = nil,
                      in clock: String) -> ExploreHome {
        .make(own: own, friends: friends, you: you, now: now, timeZone: TimeZone(identifier: clock)!)
    }

    private let sanFrancisco = ExploreCoordinate(latitude: 37.7599, longitude: -122.4148)
    private var sfNights: [ExploreRoute] {
        [night("a", .friend, "2026-12-19", sanFrancisco), night("b", .friend, "2026-12-12", sanFrancisco)]
    }

    func testOutsideNewYorkWithNoNightsItOpensOnYourFriends() {
        let h = home(friends: sfNights + [night("ny", .friend, "2026-12-20", westVillage)], in: "America/Los_Angeles")
        XCTAssertLessThan(h.center.distance(to: sanFrancisco), 200)
        XCTAssertTrue(h.reach.includes(sanFrancisco))
        XCTAssertFalse(h.reach.includes(westVillage))
        XCTAssertEqual(home(friends: [], in: "America/Los_Angeles"), .manhattan, "nobody to go by")
    }

    /// The rule that stands: a far friend's nights never show on a New Yorker's Explore.
    func testANewYorkerNeverGetsFarFriendsNights() {
        XCTAssertEqual(home(friends: sfNights, in: "America/New_York"), .manhattan)
        XCTAssertEqual(home(friends: sfNights, you: westVillage, in: "America/Los_Angeles"), .manhattan,
                       "the phone is in New York, whatever its clock says")
        let own = [night("mine", .mine, "2026-11-01", williamsburg)]
        XCTAssertEqual(home(friends: sfNights, own: own, in: "America/Los_Angeles").reach.boroughs, [.brooklyn])
    }

    func testAPhoneKnownToBeElsewhereGoesByFriendsToo() {
        let h = home(friends: [night("a", .friend, "2026-12-19", boston)], you: boston, in: "America/New_York")
        XCTAssertLessThan(h.center.distance(to: boston), 200)
    }

    func testFriendsMostlyInNewYorkIsStillManhattan() {
        XCTAssertEqual(home(friends: [night("a", .friend, "2026-12-19", bushwick)], in: "Europe/London"), .manhattan)
    }

    func testLoggingInBrooklynOpensOnBrooklyn() {
        let h = home([night("a", .mine, "2026-12-19", bushwick), night("b", .mine, "2026-12-05", bushwick)])
        XCTAssertLessThan(h.center.distance(to: bushwick), 100)
        XCTAssertEqual(h.reach.boroughs, [.brooklyn])
        XCTAssertTrue(h.reach.includes(williamsburg))
        XCTAssertFalse(h.reach.includes(westVillage))
    }

    func testGoingOutInBothBoroughsShowsBoth() {
        let h = home([night("a", .mine, "2026-12-19", westVillage), night("b", .mine, "2026-12-12", westVillage),
                      night("c", .mine, "2026-12-05", williamsburg)])
        XCTAssertLessThan(h.center.distance(to: westVillage), 200, "opens where you go most")
        XCTAssertEqual(h.reach.boroughs, [.manhattan, .brooklyn])
        XCTAssertFalse(h.reach.includes(astoria))
    }

    /// Five nights in one week in Miami, the latest you logged, against three weekends at home.
    func testOneTripDoesntMoveIt() {
        let trip = (14...18).map { night("m\($0)", .mine, "2026-12-\($0)", miami) }
        let usual = [night("a", .mine, "2026-10-03", eastVillage), night("b", .mine, "2026-10-24", eastVillage),
                     night("c", .mine, "2026-11-14", eastVillage)]
        let h = home(trip + usual)
        XCTAssertLessThan(h.center.distance(to: eastVillage), 100)
        XCTAssertFalse(h.reach.includes(miami))
    }

    func testMovingCityMovesItInTime() {
        let before = ["2025-10-04", "2025-11-08", "2025-12-06", "2026-01-10"].map { night($0, .mine, $0, eastVillage) }
        let after = ["2026-11-07", "2026-11-21", "2026-12-05", "2026-12-19"].map { night($0, .mine, $0, boston) }
        let h = home(before + after)
        XCTAssertLessThan(h.center.distance(to: boston), 100)
        XCTAssertTrue(h.reach.boroughs.isEmpty)
        XCTAssertTrue(h.reach.includes(boston))
        XCTAssertFalse(h.reach.includes(eastVillage))
    }

    func testPlacesWithNoRealSpotAndUnreadableDatesAreSafe() {
        let zero = ExploreCoordinate(latitude: 0, longitude: 0)
        let broken = ExploreCoordinate(latitude: .nan, longitude: 999)
        XCTAssertEqual(home([night("z", .mine, "2026-12-19", zero), night("n", .mine, "2026-12-18", broken),
                             night("none", .mine, "2026-12-18")]), .manhattan)
        XCTAssertFalse(ExploreHome.manhattan.reach.includes(zero))
        XCTAssertFalse(ExploreHome.manhattan.reach.includes(broken))
        for date in [nil, "someday", "1970-01-01", "2030-01-01"] {
            let h = home([night("a", .mine, date, zero, bushwick)])
            XCTAssertTrue(h.center.isValid)
            XCTAssertLessThan(h.center.distance(to: bushwick), 100, date ?? "no date")
        }
    }

    // MARK: Location

    func testOnlyTheLocationButtonMovesItToYou() {
        let h = ExploreHome.manhattan
        // Location allowed and a fix from Boston, on opening: still Manhattan.
        XCTAssertEqual(ExploreScope.opening.region(home: h, you: boston), h.region)
        XCTAssertEqual(ExploreScope.opening.reach(home: h, you: boston), h.reach)
        // The first fix arriving late, or a big move.
        XCTAssertFalse(ExploreScope.opening.followsFix(awaited: false, inUse: false))
        XCTAssertFalse(ExploreScope.opening.followsFix(awaited: true, inUse: false))
        XCTAssertFalse(ExploreScope.nearMe.followsFix(awaited: false, inUse: false), "you've only moved")
        // The button.
        XCTAssertEqual(ExploreScope.nearMe.region(home: h, you: boston), ExploreBrowse.nearMe(boston))
        XCTAssertTrue(ExploreScope.nearMe.reach(home: h, you: boston).includes(boston))
        XCTAssertFalse(ExploreScope.nearMe.reach(home: h, you: boston).includes(westVillage))
        // Tapped before there's a fix: home until it comes, then there once.
        XCTAssertEqual(ExploreScope.nearMe.region(home: h, you: nil), h.region)
        XCTAssertEqual(ExploreScope.nearMe.reach(home: h, you: nil), h.reach)
        XCTAssertTrue(ExploreScope.nearMe.followsFix(awaited: true, inUse: false))
        XCTAssertFalse(ExploreScope.nearMe.followsFix(awaited: true, inUse: true), "you've opened something since")
    }

    // MARK: What's in it

    func testTheFeedsNightsAreReadByPlaceThenByNeighborhood() {
        func week(_ stops: [WeekStop]) -> WeekNight {
            WeekNight(id: "n", ownerId: "ben", ownerName: "Ben", isMine: false, title: "n", nightDate: "2026-12-19", stops: stops)
        }
        let reach = ExploreHome.manhattan.reach
        XCTAssertTrue(reach.includes(week([WeekStop(name: "Smalls", latitude: 40.7346, longitude: -74.0027)])))
        XCTAssertFalse(reach.includes(week([WeekStop(name: "Drink", area: "West Village", latitude: 42.35, longitude: -71.05)])))
        XCTAssertTrue(reach.includes(week([WeekStop(name: "Smalls", area: "West Village")])))
        XCTAssertFalse(reach.includes(week([WeekStop(name: "Drink", area: "Back Bay")])))
        XCTAssertFalse(reach.includes(week([WeekStop(name: "Somewhere")])))
    }
    func testYourOwnTripIsOnTheMapButNeverInTheRow() {
        let trip = night("trip", .mine, "2026-12-15", miami)
        let l = ExploreRouteLists(friends: [], own: [trip], modules: .none, now: now, reach: ExploreHome.manhattan.reach)
        XCTAssertEqual(l.all.map(\.id), ["trip"])
        XCTAssertTrue(l.browse.isEmpty)
        XCTAssertEqual(l.yours.map(\.id), ["trip"], "it's under Your nights")
        XCTAssertTrue(l.places.isEmpty)
    }

    func testTheCitysLayersAndPlacesFollowTheArea() {
        let all = ExploreServerModules(
            hotPlaces: [.init(name: "Smalls", coordinate: westVillage), .init(name: "Maison Premiere", coordinate: williamsburg)],
            heat: [.init(coordinate: eastVillage, strength: 2), .init(coordinate: bushwick, strength: 3)],
            crowdRoutes: [.init(stops: [ExploreStop(name: "Union Pool", coordinate: williamsburg)])])
        let seen = ExploreHome.manhattan.reach.layers(all)
        XCTAssertEqual(seen.hotPlaces.map(\.name), ["Smalls"])
        XCTAssertEqual(seen.heat.map(\.strength), [2])
        XCTAssertTrue(seen.crowdRoutes.isEmpty)

        let places = ExploreHome.manhattan.reach.places(.newYork)
        XCTAssertFalse(places.all.isEmpty)
        XCTAssertFalse(places.neighborhoods.contains("Williamsburg"))
        XCTAssertTrue(places.neighborhoods.contains("West Village"))
        let away = ExploreReach(center: boston, spots: [boston])
        XCTAssertEqual(away.places(.newYork), .newYork, "never an empty page")
    }

    func testEveryNeighborhoodIsInItsOwnBorough() {
        for hood in ExploreNeighbourhoods.newYork {
            XCTAssertEqual(ExploreBorough.of(hood.center), ExploreBorough.of(hood: hood.name), hood.name)
        }
        XCTAssertEqual(ExploreBorough.of(hood: "Bed-Stuy"), .brooklyn)
        XCTAssertEqual(ExploreBorough.of(hood: "Harlem"), .manhattan)
        XCTAssertNil(ExploreBorough.of(boston))
    }
}
