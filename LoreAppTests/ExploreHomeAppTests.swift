import XCTest
import LoreCore
@testable import LoreApp

/// Explore's home area on the app side (Noah, Dec 23). The rule itself is in LoreCore's
/// ExploreHomeTests. Offline: fixtures only.
@MainActor
final class ExploreHomeAppTests: XCTestCase {
    private let boston = ExploreCoordinate(latitude: 42.3505, longitude: -71.0765)
    private let westVillage = ExploreCoordinate(latitude: 40.7346, longitude: -74.0027)

    private func night(_ id: String, _ at: ExploreCoordinate) -> ExploreRoute {
        ExploreRoute(id: id, kind: .friend, nightId: id, ownerId: "ben-\(id)", ownerDisplayName: "Ben", title: "Night \(id)",
                     nightDate: storedDayString(ExploreTimeWindow.currentNight(now: Date())),
                     stops: [ExploreStop(name: "Smalls", coordinate: at)])
    }

    private func lists(_ explore: ExploreModel, _ cache: ExploreListsCache, _ model: AppModel) -> ExploreRouteLists {
        cache.lists(ExploreListsCache.key(model: model, explore: explore, center: explore.reach?.center, near: nil),
                    model: model, explore: explore)
    }

    func testAFriendInBostonIsNotOnExploreUntilYouLookThere() {
        let model = AppModel()
        model.db = AppDatabase()
        let explore = ExploreModel(friendRoutes: [night("boston", boston), night("village", westVillage)])
        let cache = ExploreListsCache()
        let home = cache.home(model: model, now: Date())
        XCTAssertEqual(home, .manhattan)

        explore.look(at: ExploreScope.opening.reach(home: home, you: boston))
        XCTAssertEqual(lists(explore, cache, model).peopleListed.map(\.id), ["village"])
        XCTAssertFalse(lists(explore, cache, model).all.contains { $0.id == "boston" })
        XCTAssertEqual(lists(explore, cache, model).postingFriends, 1, "nearby people only")

        // The location button, in Boston.
        explore.look(at: ExploreScope.nearMe.reach(home: home, you: boston))
        XCTAssertEqual(lists(explore, cache, model).peopleListed.map(\.id), ["boston"])
        // Nothing was thrown away: the nights are all still loaded.
        XCTAssertEqual(explore.friendRoutes.count, 2)
    }

    func testTheHomeAreaIsWhereYouLogNights() {
        let model = AppModel()
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Maison Premiere", person: "", date: "2026-11-02", stopIds: ["v1"])
        db.items["v1"] = Venue(id: "v1", name: "Maison Premiere", category: .drinks, eveningId: "e1",
                               latitude: 40.7143, longitude: -73.9614)
        model.db = db
        let cache = ExploreListsCache()
        XCTAssertEqual(cache.home(model: model, now: Date()).reach.boroughs, [.brooklyn])
    }

    func testWithNobodyNearbyThePicksAreFromYourArea() async {
        let explore = ExploreModel()
        explore.server = FixedExploreServer(value: .none)
        explore.look(at: ExploreHome.manhattan.reach)
        explore.nightsSource = { _ in ExploreNightsPage(nights: [], owners: [:]) }
        await explore.load()
        XCTAssertEqual(explore.window, .tonight)
        XCTAssertFalse(explore.picks(near: ExploreHome.manhattan.center).isEmpty, "never an empty page")
        for stop in explore.picks(near: nil).flatMap(\.stops) {
            XCTAssertTrue(ExploreHome.manhattan.reach.includes(stop.coordinate), stop.name)
        }
    }

    // MARK: A place from the feed

    func testAPlaceAskedForWaitsForExploreAndOpensOnce() async {
        let explore = ExploreModel()
        explore.server = FixedExploreServer(value: .none)
        explore.nightsSource = { _ in ExploreNightsPage(nights: [], owners: [:]) }
        explore.open(WeekPlace(name: "Little Branch", area: "West Village"))
        // Explore's screen isn't built yet; its load landing doesn't lose the place.
        await explore.load()
        XCTAssertEqual(explore.takeRequestedPlace()?.name, "Little Branch")
        XCTAssertNil(explore.takeRequestedPlace(), "coming back later doesn't open it again")
    }

    func testOfflineThePlaceIsNotFoundRatherThanWrong() async {
        struct Offline: ImportPlaceSearching {
            func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
                throw URLError(.notConnectedToInternet)
            }
            func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
                throw URLError(.notConnectedToInternet)
            }
        }
        struct Answers: ImportPlaceSearching {
            func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { [] }
            func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
                [ImportPlace(name: "Somewhere Else", category: .drinks, latitude: 1, longitude: 1),
                 ImportPlace(name: name, category: .drinks, latitude: 40.73, longitude: -74.0)]
            }
        }
        // A place only you saved: not one of Lore's picks, so it's searched by name.
        let open = ExploreOpenPlace(place: WeekPlace(name: "Sunday Social Club", area: "West Village"), known: nil)
        let offline = await ExplorePlaceLookup.spot(of: open, near: ExploreHome.manhattan.center, search: Offline())
        XCTAssertNil(offline)
        let found = await ExplorePlaceLookup.spot(of: open, near: ExploreHome.manhattan.center, search: Answers())
        XCTAssertEqual(found?.latitude, 40.73)
    }
}
