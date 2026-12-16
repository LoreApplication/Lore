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

    func testOpensNearYouOnlyWhenLocationIsAllowed() {
        XCTAssertEqual(ExploreScope.start(locationAllowed: true), .nearMe)
        XCTAssertEqual(ExploreScope.start(locationAllowed: false), .friends)
        XCTAssertEqual(ExploreScope.nearMe.label, "Near me")
        XCTAssertEqual(ExploreScope.friends.label, "Friends' nights")
    }

    func testOrderKeepsListOrderAndDropsRepeats() {
        let a = route("a", at: ues), b = route("b", .crowd, at: soho), c = route("c", .mine, at: wburg)
        XCTAssertEqual(ExploreBrowse.order([[a], [b, a], [c]]).map(\.id), ["a", "b", "c"])
    }

    func testNearMePutsTheClosestNightFirstAndUnplacedLast() {
        let far = route("far", at: ues), near = route("near", at: soho), mid = route("mid", at: wburg)
        let none = route("none", at: nil)
        let me = ExploreCoordinate(latitude: 40.7210, longitude: -74.0000)
        XCTAssertEqual(ExploreBrowse.order([[none, far, mid, near]], near: me).map(\.id),
                       ["near", "mid", "far", "none"])
    }

    func testAnInvalidLocationKeepsListOrder() {
        let a = route("a", at: ues), b = route("b", at: soho)
        XCTAssertEqual(ExploreBrowse.order([[a, b]], near: ExploreCoordinate(latitude: 999, longitude: 0)).map(\.id),
                       ["a", "b"])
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

    func testTheMapMovesOnTheFirstFixAndOnABigJumpOnly() {
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: nil, new: soho), "first fix")
        // A cached fix from another city, then the real one here.
        let la = ExploreCoordinate(latitude: 34.0522, longitude: -118.2437)
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: la, new: soho))
        // Walking around the neighborhood only reorders the nights.
        XCTAssertFalse(ExploreBrowse.shouldReframe(previous: soho, new: ExploreCoordinate(latitude: 40.7260, longitude: -74.0010)))
        XCTAssertFalse(ExploreBrowse.shouldReframe(previous: soho, new: wburg), "about 4 km")
        XCTAssertTrue(ExploreBrowse.shouldReframe(previous: soho, new: ues), "about 6 km")
    }

    func testPositionLine() {
        XCTAssertEqual(ExploreBrowse.position(of: "b", in: ["a", "b", "c"]), "2 of 3")
        XCTAssertNil(ExploreBrowse.position(of: "a", in: ["a"]))
        XCTAssertNil(ExploreBrowse.position(of: "z", in: ["a", "b"]))
    }

    func testNearMeRegionIsTightAndHoldsYou() throws {
        let r = try XCTUnwrap(ExploreBrowse.nearMe(soho))
        XCTAssertLessThan(r.latitudeDelta, 0.06)
        XCTAssertLessThan(abs(r.center.latitude - soho.latitude), r.latitudeDelta / 2)
        XCTAssertEqual(r.center.longitude, soho.longitude, accuracy: 0.0001)
        XCTAssertNil(ExploreBrowse.nearMe(ExploreCoordinate(latitude: 999, longitude: 0)))
    }
}
