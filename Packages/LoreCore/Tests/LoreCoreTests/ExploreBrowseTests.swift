import XCTest
@testable import LoreCore

final class ExploreBrowseTests: XCTestCase {
    private let soho = ExploreCoordinate(latitude: 40.7233, longitude: -74.0030)
    private let wburg = ExploreCoordinate(latitude: 40.7081, longitude: -73.9571)
    private let ues = ExploreCoordinate(latitude: 40.7736, longitude: -73.9566)

    private func route(_ id: String, _ kind: ExploreRouteKind = .friend, at c: ExploreCoordinate?) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, title: id,
                     stops: c.map { [ExploreStop(name: "Dante", coordinate: $0)] } ?? [])
    }

    func testAlwaysOpensOnYourNeighborhoods() {
        XCTAssertEqual(ExploreScope.opening, .home)
        XCTAssertEqual(ExploreScope.nearMe.label, "Near me")
    }

    func testOrderKeepsListOrderAndDropsRepeats() {
        let a = route("a", at: ues), b = route("b", .crowd, at: soho), c = route("c", .mine, at: wburg)
        XCTAssertEqual(ExploreBrowse.order([[a], [b, a], [c]]).map(\.id), ["a", "b", "c"])
    }

    func testNeighborsStopAtTheEnds() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(ExploreBrowse.neighbor(of: "b", in: ids, step: 1), "c")
        XCTAssertEqual(ExploreBrowse.neighbor(of: "b", in: ids, step: -1), "a")
        XCTAssertNil(ExploreBrowse.neighbor(of: "c", in: ids, step: 1))
        XCTAssertNil(ExploreBrowse.neighbor(of: "a", in: ids, step: -1))
        XCTAssertNil(ExploreBrowse.neighbor(of: "z", in: ids, step: 1))
        XCTAssertNil(ExploreBrowse.neighbor(of: nil, in: ids, step: 1))
    }

    /// Your nights landing after Explore opened: only a home area somewhere else moves the map.
    func testTheMapFollowsYourHomeAreaOnABigJumpOnly() {
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: nil, new: soho))
        let la = ExploreCoordinate(latitude: 34.0522, longitude: -118.2437)
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: la, new: soho))
        // One more night only nudges it.
        XCTAssertFalse(ExploreBrowse.shouldReframe(previous: soho, new: ExploreCoordinate(latitude: 40.7260, longitude: -74.0010)))
        XCTAssertFalse(ExploreBrowse.shouldReframe(previous: soho, new: wburg), "about 4 km")
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: soho, new: ues), "about 6 km")
    }

    func testPositionLine() {
        XCTAssertEqual(ExploreBrowse.position(of: "b", in: ["a", "b", "c"]), "2 of 3")
        XCTAssertNil(ExploreBrowse.position(of: "a", in: ["a"]))
        XCTAssertNil(ExploreBrowse.position(of: "z", in: ["a", "b"]))
    }

    /// An open night that isn't one of the open area's is drawn too.
    func testTheOpenNightFromAnotherAreaIsOnTheMap() {
        let tonight = [route("a", at: nil)]
        let listed = [route("a", at: nil), route("lastWeek", at: nil)]
        XCTAssertEqual(ExploreBrowse.withSelected(tonight, from: listed, selectedId: "lastWeek").map(\.id),
                       ["a", "lastWeek"])
        XCTAssertEqual(ExploreBrowse.withSelected(tonight, from: listed, selectedId: "a").map(\.id), ["a"],
                       "a night already in the area isn't drawn twice")
        XCTAssertEqual(ExploreBrowse.withSelected(tonight, from: listed, selectedId: nil).map(\.id), ["a"])
        XCTAssertEqual(ExploreBrowse.withSelected([], from: listed, selectedId: "nope").map(\.id), [])
    }

    func testNearMeRegionIsTightAndHoldsYou() throws {
        let r = try XCTUnwrap(ExploreBrowse.nearMe(soho))
        XCTAssertLessThan(r.latitudeDelta, 0.06)
        XCTAssertLessThan(abs(r.center.latitude - soho.latitude), r.latitudeDelta / 2)
        XCTAssertEqual(r.center.longitude, soho.longitude, accuracy: 0.0001)
        XCTAssertNil(ExploreBrowse.nearMe(ExploreCoordinate(latitude: 999, longitude: 0)))
    }

    // MARK: The row after a refresh

    /// A refresh that put a night in front left the row on one card and the map on another's route.
    func testTheRowKeepsTheCardYouSwipedToWhenItsNightsChange() {
        XCTAssertEqual(ExploreBrowse.rowCard(stopped: "b", in: ["new", "a", "b"]), "b")
        XCTAssertEqual(ExploreBrowse.rowCard(stopped: "b", in: ["a", "c"]), "a", "its person was blocked: from the start")
        XCTAssertNil(ExploreBrowse.rowCard(stopped: nil, in: ["new", "a"]), "you never swiped")
        XCTAssertNil(ExploreBrowse.rowCard(stopped: "b", in: []))
    }
}

/// Explore's list, pulled up (Noah, Dec 23: "now there's not enough to do").
final class ExploreSectionTests: XCTestCase {
    func testFriendsLeadAndWithoutThemThereIsStillPlentyFirst() {
        XCTAssertEqual(ExploreSection.order(hasFriends: true), [.people, .friendPlaces, .nearby, .places, .yours])
        XCTAssertEqual(ExploreSection.order(hasFriends: false), [.nearby, .people, .places, .yours])
    }

    /// Popular places are the last month's, and picks are nobody's night: no title says tonight.
    func testNoTitleSaysWhen() {
        for title in ExploreSection.allCases.map(\.title) + [ExplorePeekCopy.picksTitle, ExplorePeekCopy.picksShelfTitle] {
            XCTAssertNil(title.range(of: "tonight|today|now|week|month", options: [.regularExpression, .caseInsensitive]), title)
        }
    }

    /// The feed's trending night opens on Explore even when Explore's own lists don't have it.
    func testANightInHandIsDrawnWhileItIsOpen() {
        let stops = [ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027))]
        let crowd = ExploreRoute(id: "crowd:x", kind: .crowd, title: "A bar", stops: stops)
        XCTAssertTrue(crowd.isSuggested)
        XCTAssertFalse(ExploreRoute(id: "friend:x", kind: .friend, title: "A bar", stops: stops).isSuggested)
        XCTAssertEqual(ExploreBrowse.withSelected([], from: [crowd], selectedId: "crowd:x").map(\.id), ["crowd:x"])
        XCTAssertTrue(ExploreBrowse.withSelected([], from: [crowd], selectedId: nil).isEmpty)
    }
}
