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

    /// A night the list filled in from another window (Tonight empty) is drawn when it is opened.
    func testTheOpenNightFromAnotherWindowIsOnTheMap() {
        let tonight = [route("a", at: nil)]
        let listed = [route("a", at: nil), route("lastWeek", at: nil)]
        XCTAssertEqual(ExploreBrowse.withSelected(tonight, from: listed, selectedId: "lastWeek").map(\.id),
                       ["a", "lastWeek"])
        XCTAssertEqual(ExploreBrowse.withSelected(tonight, from: listed, selectedId: "a").map(\.id), ["a"],
                       "a night already in the window isn't drawn twice")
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
}

/// Explore's list is four sections in one order, whoever you follow (Noah, Dec 23). Empty city
/// layers are filled with your nights and your people's latest, never a "not enough" line.
final class ExploreListOrderTests: XCTestCase {
    private func friend(_ id: String, owner: String, date: String = "2026-12-12") -> ExploreRoute {
        ExploreRoute(id: id, kind: .friend, ownerId: owner, title: id, nightDate: date,
                     stops: [ExploreStop(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.73, longitude: -74.0))])
    }

    func testFourSectionsAlwaysInTheSameOrder() {
        XCTAssertEqual(ExploreSection.allCases, [.nearby, .people, .places, .yours])
        XCTAssertEqual(ExploreSection.allCases.map { $0.title(.weekend) },
                       ["This weekend near you", "Your people", "Places to try", "Your nights"])
        XCTAssertEqual(ExploreSection.nearby.title(.tonight), "Tonight near you", "it follows the time tab")
        XCTAssertEqual(ExploreSection.nearby.title(.month), "This month near you")
    }

    func testEmptyCityLayersFillWithTheLatestNights() {
        let window = [friend("w", owner: "ben")]
        let all = [friend("w", owner: "ben"), friend("older", owner: "sam", date: "2026-11-21")]
        // The window has nights: just those, whatever the city layers say.
        XCTAssertEqual(ExploreListOrder.filled(inWindow: window, all: all, cityLayersEmpty: true).map(\.id), ["w"])
        // Nothing in the window and nothing from the city: nights from any window.
        XCTAssertEqual(ExploreListOrder.filled(inWindow: [], all: all, cityLayersEmpty: true).map(\.id), ["w", "older"])
        // The city layers have something to show: the window stays as it is.
        XCTAssertTrue(ExploreListOrder.filled(inWindow: [], all: all, cityLayersEmpty: false).isEmpty)
        let many = (0..<30).map { friend("n\($0)", owner: "ben") }
        XCTAssertEqual(ExploreListOrder.filled(inWindow: [], all: many, cityLayersEmpty: true).count, 10)
    }

    func testTheSwipeOrderFollowsTheList() {
        let p = friend("p", owner: "ben")
        let c = ExploreRoute(id: "c", kind: .crowd, title: "c", stops: [])
        let k = ExploreRoute(id: "k", kind: .pick, title: "k", stops: [])
        let y = ExploreRoute(id: "y", kind: .mine, title: "y", stops: [])
        XCTAssertEqual(ExploreBrowse.order(ExploreListOrder.browseGroups(people: [p], crowd: [c], picks: [k], yours: [y]))
            .map(\.id), ["c", "p", "k", "y"])
    }

    func testNoNotEnoughDataCopy() {
        var lines: [String] = ExploreSection.allCases.map { $0.title(.tonight) } + [ExplorePeekCopy.tagRow, ExplorePeekCopy.firstRunNote]
        for window in ExploreTimeWindow.allCases {
            for friends in 0...1 {
                for own in 0...1 {
                    for picks in 0...1 {
                        let copy = ExplorePeekCopy.make(window: window, friendRoutes: friends, ownRoutes: own,
                                                        picks: picks)
                        lines.append(copy.title)
                        lines.append(copy.subtitle)
                    }
                }
            }
        }
        for line in lines {
            for word in ["not enough", "Not enough", "no data", "No data", "quiet", "Nothing here"] {
                XCTAssertFalse(line.contains(word), "\"\(line)\"")
            }
        }
    }
}
