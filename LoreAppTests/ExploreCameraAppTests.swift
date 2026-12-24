import XCTest
import MapKit
import SwiftUI
import LoreCore
@testable import LoreApp

/// Explore's map and its time control on the app side (Noah and Ben, Dec 24): thinner lines, one calm camera
/// in and out, and a filter at the top. The rules are in LoreCore (ExploreFlight, ExploreLook, ExploreFriends).
@MainActor
final class ExploreCameraAppTests: XCTestCase {
    private let village = ExploreRegion(center: ExploreCoordinate(latitude: 40.7340, longitude: -74.0030),
                                        latitudeDelta: 0.014, longitudeDelta: 0.012)

    private func night(_ id: String, _ date: String, people: Int = 1) -> ExploreRoute {
        ExploreRoute(id: "friend:" + id, kind: .friend, nightId: id, ownerId: "u-sam", ownerDisplayName: "Sam Okafor",
                     title: id, nightDate: date,
                     stops: [ExploreStop(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.7296, longitude: -74.0006)),
                             ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027))],
                     peopleCount: people)
    }

    private func coordinator() -> ExploreMapView.Coordinator {
        ExploreMapView(routes: [], revealCount: 0, showsUserLocation: false, onSelect: { _ in }).makeCoordinator()
    }

    // MARK: The camera

    /// In a real window, with the search bar and the sheet over the map: a move starts from where the map
    /// is, takes its time, and ends on what it was sent to, the same both ways.
    func testTheMapGoesInAndOutWithoutJumping() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        let map = MKMapView(frame: window.bounds)
        host.view.addSubview(map)
        window.layoutIfNeeded()
        map.layoutMargins = UIEdgeInsets(top: 110, left: 8, bottom: 260, right: 8)
        map.setRegion(ExploreMapView.mkRegion(.newYork), animated: false)
        let c = coordinator()
        defer { c.land() }
        for (i, region) in [village, ExploreRegion.newYork].enumerated() {
            let from = map.camera.centerCoordinateDistance
            c.fly(map, to: ExploreCameraRequest(id: i + 1, region: region))
            XCTAssertEqual(map.camera.centerCoordinateDistance, from, accuracy: from * 0.03, "it starts where it was")
            let landed = expectation(description: "landed")
            DispatchQueue.main.asyncAfter(deadline: .now() + ExploreFlight.duration + 1) { landed.fulfill() }
            wait(for: [landed], timeout: 10)
            let after = map.camera.centerCoordinateDistance
            map.setRegion(ExploreMapView.mkRegion(region), animated: false)
            XCTAssertEqual(after, map.camera.centerCoordinateDistance, accuracy: after * 0.03, "it's there")
            if i == 0 { XCTAssertLessThan(after, from / 2) } else { XCTAssertGreaterThan(after, from * 2) }
        }
    }

    func testReduceMotionGoesStraightThere() {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        coordinator().fly(map, to: ExploreCameraRequest(id: 1, region: village, animated: false))
        XCTAssertEqual(map.region.center.latitude, village.center.latitude, accuracy: 0.002)
    }

    // MARK: The lines

    func testLinesAreThinAndStepWithThePeople() throws {
        let c = coordinator()
        func renderer(_ people: Int, _ kind: ExploreRouteKind = .friend) throws -> ExploreGlowRenderer {
            let coords = night("n", "2026-12-22").stops.map { ExploreMapView.cl($0.coordinate) }
            let line = ExploreRouteLine(coordinates: coords, count: coords.count)
            line.kind = kind
            line.people = people
            return try XCTUnwrap(c.mapView(MKMapView(), rendererFor: line) as? ExploreGlowRenderer)
        }
        XCTAssertEqual(try renderer(1).lineWidth, 2, accuracy: 0.01)
        XCTAssertEqual(try renderer(9).lineWidth, 3.25, accuracy: 0.01)
        XCTAssertLessThan(try renderer(1).glowWidth, try renderer(9).glowWidth)
        XCTAssertLessThan(try renderer(9).glowWidth, 14)
        XCTAssertLessThan(try renderer(1, .pick).lineWidth, 4)
    }

    /// Whoever posted it and everyone tagged, each once.
    func testANightCountsEveryoneOnIt() throws {
        let rows = try JSONDecoder().decode([SBNight].self, from: Data(#"""
        [{"id":"n1","user_id":"U-SAM","title":"WV Holiday Bar Crawl","person":"","date":"2026-12-12","score":9.2,
          "created_at":"2026-12-13T10:00:00+00:00",
          "stops":[{"id":"s1","name":"Dante","category":"Drinks","highlight":false,"sort_order":0,"latitude":40.7296,"longitude":-74.0006}],
          "night_tags":[{"tagged_user_id":"u-ava"},{"tagged_user_id":"U-AVA"},{"tagged_user_id":"u-sam"},{"tagged_user_id":"u-jess"}]}]
        """#.utf8))
        let routes = ExploreModel.routes(from: ExploreNightsPage(nights: rows, owners: [:]))
        XCTAssertEqual(routes.first?.peopleCount, 3)
    }

    // MARK: The time control

    private func day(_ nightsBack: Int) -> String {
        let tonight = ExploreTimeWindow.currentNight(now: Date())
        return storedDayString(Calendar.current.date(byAdding: .day, value: -nightsBack, to: tonight) ?? tonight)
    }

    func testTheTimeFiltersTheListsAndSaysWhenItHadToWiden() {
        let app = AppModel()
        app.db = AppDatabase()
        let explore = ExploreModel(friendRoutes: [night("week", day(3)), night("old", day(200))])
        explore.leadStore = ExploreLeadStore(defaults: nil)
        explore.look(at: ExploreHome.manhattan.reach)
        let cache = ExploreListsCache()
        func lists() -> ExploreRouteLists {
            cache.lists(ExploreListsCache.key(model: app, explore: explore), model: app, explore: explore)
        }
        XCTAssertEqual(lists().time.window, .allTime)
        XCTAssertEqual(lists().latest.nights.count, 2)
        explore.show(.week)
        XCTAssertEqual(lists().latest.nights.map(\.nightId), ["week"])
        explore.show(.lastNight)
        XCTAssertEqual(lists().time.window, .week)
        XCTAssertTrue(lists().time.isWidened)
        XCTAssertFalse(lists().highlights.isEmpty)
        explore.show(.allTime)
        XCTAssertEqual(lists().latest.nights.count, 2)
    }

    func testANightFromMonthsAgoIsAskedForToo() async {
        let explore = ExploreModel()
        var since: String?
        explore.nightsSource = { asked in
            since = asked
            return ExploreNightsPage(nights: [], owners: [:])
        }
        explore.closeness = { nil }
        explore.server = FixedExploreServer(value: .none)
        await explore.load()
        XCTAssertEqual(since, ExploreTimeWindow.earliestNight)
    }

    /// Search, the time and Map share one row, down to the smallest phone.
    func testTheTopRowFitsSmallPhones() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let time = XLLayoutProbe.fittingSize(ExploreTimeButton(window: .month) { _ in }.fixedSize(), width: 288, size: size)
            let map = XLLayoutProbe.fittingSize(ExploreMapButton(iconOnly: true) {}.fixedSize(), width: 288, size: size)
            XCTAssertGreaterThanOrEqual(time.height, 44)
            XCTAssertGreaterThanOrEqual(375 - 2 * Theme.spaceLG - time.width - map.width - 2 * Theme.spaceSM, 105, "\(size)")
        }
        let small = XLLayoutProbe.fittingSize(ExploreTimeButton(window: .month, iconOnly: true) { _ in }.fixedSize(),
                                              width: 288, size: .large)
        let map = XLLayoutProbe.fittingSize(ExploreMapButton(iconOnly: true) {}.fixedSize(), width: 288, size: .large)
        XCTAssertGreaterThanOrEqual(320 - 2 * Theme.spaceLG - small.width - map.width - 2 * Theme.spaceSM, 110)
    }
}
