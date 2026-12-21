import XCTest
@testable import LoreCore

/// Explore's second Launch 1.1 audit (item 18). Each test is a bug it found.
final class ExploreRulesTests: XCTestCase {

    private let brooklyn = ExploreCoordinate(latitude: 40.6960, longitude: -73.9170)
    private let village = ExploreCoordinate(latitude: 40.7350, longitude: -74.0035)

    // MARK: The map after a load

    func testTheLoadNeverMovesTheMapUnderSomethingOpen() {
        XCTAssertTrue(ExploreFirstFrame.frames(focusOpen: false, atPlace: false))
        XCTAssertFalse(ExploreFirstFrame.frames(focusOpen: true, atPlace: false))
        XCTAssertFalse(ExploreFirstFrame.frames(focusOpen: false, atPlace: true))
    }

    func testComingBackLoadsOnlyWhatIsOld() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertTrue(ExploreRefreshRule.isDue(loadedAt: nil, now: now))
        XCTAssertFalse(ExploreRefreshRule.isDue(loadedAt: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(ExploreRefreshRule.isDue(loadedAt: now.addingTimeInterval(-ExploreRefreshRule.staleAfter), now: now))
        XCTAssertTrue(ExploreRefreshRule.isDue(loadedAt: now.addingTimeInterval(3600), now: now), "the clock went back")
    }

    func testAnAnswerForSomewhereTheMapLeftIsAskedForAgain() {
        var state = ExploreModulesState()
        XCTAssertFalse(state.isLeftBehind(window: .tonight, center: brooklyn), "nothing landed yet")
        state.land(.none, for: ExploreModulesKey(window: .tonight, center: village))
        XCTAssertTrue(state.isLeftBehind(window: .tonight, center: brooklyn))
        XCTAssertFalse(state.isLeftBehind(window: .tonight, center: village))
        XCTAssertFalse(state.isLeftBehind(window: .weekend, center: brooklyn), "the change of window asks for itself")
        XCTAssertFalse(state.isLeftBehind(window: .tonight, center: ExploreCoordinate(latitude: 0, longitude: 0)),
                       "not a real place")
    }

    // MARK: Following and unfollowing

    func testUnfollowingTakesTheirNightsOffTheMap() {
        XCTAssertEqual(ExploreFollowChange.make(userId: "u-sam", state: "none"), .remove(ownerId: "u-sam"))
        XCTAssertEqual(ExploreFollowChange.make(userId: "u-sam", state: "following"), .reload)
        XCTAssertEqual(ExploreFollowChange.make(userId: "u-sam", state: "requested"), .nothing, "a private account's nights stay off")
        XCTAssertEqual(ExploreFollowChange.make(userId: nil, state: "none"), .nothing)
        XCTAssertEqual(ExploreFollowChange.make(userId: "u-sam", state: nil), .nothing)
    }

    // MARK: The week's neighbourhoods and places

    func testANeighbourhoodThatIsntGlowingStillShowsOnTheMap() throws {
        XCTAssertEqual(ExploreAreaOpen.action(name: "East Village", highlightIds: ["hood:East Village"]), .area("hood:East Village"))
        guard case .region(let region) = ExploreAreaOpen.action(name: "East Village", highlightIds: []) else {
            return XCTFail("a pill with no glow did nothing")
        }
        XCTAssertEqual(ExploreNeighbourhoods.area(for: region.center).name, "East Village")
        XCTAssertEqual(ExploreAreaOpen.action(name: "Atlantis", highlightIds: []), .nothing)
    }

    func testTheCataloguesNamesForANeighbourhoodCount() {
        XCTAssertEqual(ExploreAreaOpen.action(name: "Financial District", highlightIds: ["hood:FiDi"]), .area("hood:FiDi"))
        XCTAssertEqual(ExploreAreaOpen.action(name: "west village", highlightIds: ["hood:West Village"]), .area("hood:West Village"))
    }

    func testAPlaceIsFoundInWhatExploreHolds() {
        let places = [WeekPlace(name: "Smalls", area: "West Village"),
                      WeekPlace(name: "Joe\u{2019}s Pub", area: "East Village", latitude: 40.7290, longitude: -73.9918),
                      WeekPlace(name: "Joe's Pub", area: "Astoria", latitude: 40.7645, longitude: -73.9235)]
        XCTAssertNil(ExplorePlaceFinder.coordinate(name: "Smalls", in: places), "a place with no spot isn't one")
        XCTAssertEqual(ExplorePlaceFinder.coordinate(name: "joe's pub", in: places)?.latitude, 40.7290)
        XCTAssertEqual(ExplorePlaceFinder.coordinate(name: "Joe's Pub", area: "Astoria", in: places)?.latitude, 40.7645)
        XCTAssertNil(ExplorePlaceFinder.coordinate(name: " ", in: places))
    }

    func testAPlaceWithNoSpotIsLookedUpAmongTheRecommendations() throws {
        let catalog = NightRecommendationCatalog.newYork.all
        let any = try XCTUnwrap(catalog.first)
        XCTAssertEqual(ExplorePlaceFinder.recommendation(name: any.name.uppercased(), in: catalog)?.name, any.name)
        XCTAssertNil(ExplorePlaceFinder.recommendation(name: "Nowhere at all", in: catalog))
    }

    func testStopsOnRoutesAreFindable() {
        let route = ExploreRoute(id: "friend:1", kind: .friend, title: "A night",
                                 stops: [ExploreStop(name: "Smalls", coordinate: village)])
        XCTAssertEqual(ExplorePlaceFinder.coordinate(name: "smalls", in: ExplorePlaceFinder.places(on: [route])), village)
    }

    // MARK: Crowd routes

    func testAnOpenCrowdRouteSurvivesANewOrder() {
        let lilia = ExploreStop(name: "Lilia", coordinate: ExploreCoordinate(latitude: 40.718, longitude: -73.952))
        let pool = ExploreStop(name: "Union Pool", coordinate: ExploreCoordinate(latitude: 40.715, longitude: -73.952))
        let smalls = ExploreStop(name: "Smalls", coordinate: village)
        let a = ExploreServerModules.CrowdRoute(stops: [lilia, pool], bucket: "3+", title: "Dinner, then a bar")
        let b = ExploreServerModules.CrowdRoute(stops: [pool, smalls], bucket: "3+", title: nil)
        let first = ExploreServerModules(crowdRoutes: [a, b]).crowdMapRoutes(window: .weekend)
        let next = ExploreServerModules(crowdRoutes: [b, a, a]).crowdMapRoutes(window: .weekend)
        XCTAssertEqual(first.map(\.id), next.map(\.id).reversed(), "the same places keep their id, each once")
        XCTAssertTrue(ExploreBrowse.keepsSelection(first[0].id, in: next))
    }

    // MARK: Pictures

    func testOnlyApplesOwnNoIsRemembered() {
        XCTAssertTrue(ExplorePictureRule.remembersMissing(gotPicture: false, requestFailed: false))
        XCTAssertFalse(ExplorePictureRule.remembersMissing(gotPicture: false, requestFailed: true), "offline: ask again")
        XCTAssertFalse(ExplorePictureRule.remembersMissing(gotPicture: true, requestFailed: false))
    }

    // MARK: Toasts tell the truth

    func testFailedSavesHaveTheirOwnWords() {
        for line in [WeekCopy.saveFailedToast, WeekCopy.removeFailedToast, WeekCopy.draftKeptToast] {
            XCTAssertTrue(line.hasSuffix("."))
            XCTAssertFalse(line.contains("Saved"))
        }
    }
}
