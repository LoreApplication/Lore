import XCTest
@testable import LoreCore

/// Explore's camera (Noah, Dec 24: "it zooms in very slowly, and then when you click out of it, it zooms out
/// very fast").
final class ExploreFlightTests: XCTestCase {
    private let city = ExploreCameraPoint(center: ExploreCoordinate(latitude: 40.7330, longitude: -73.9930), meters: 15_000)!
    private let night = ExploreCameraPoint(center: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027), meters: 2_400)!
    private let other = ExploreCameraPoint(center: ExploreCoordinate(latitude: 40.7259, longitude: -73.9846), meters: 3_000)!

    private func assertClose(_ a: ExploreCameraPoint, _ b: ExploreCameraPoint, _ within: Double = 1e-9, _ what: String = "",
                             line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: within, what, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: within, what, line: line)
        XCTAssertEqual(a.zoom, b.zoom, accuracy: within * 1_000, what, line: line)
    }

    func testAPointGoesThereAndBack() {
        XCTAssertEqual(night.center.latitude, 40.7346, accuracy: 1e-9)
        XCTAssertEqual(night.center.longitude, -74.0027, accuracy: 1e-9)
        XCTAssertEqual(night.meters, 2_400, accuracy: 0.001)
        XCTAssertNil(ExploreCameraPoint(center: night.center, meters: 0))
        XCTAssertNil(ExploreCameraPoint(center: ExploreCoordinate(latitude: .nan, longitude: 0), meters: 10))
    }

    func testInAndOutAreTheSameMoveBackwards() {
        let into = ExploreFlight(from: city, to: night, now: 10), out = ExploreFlight(from: night, to: city, now: 10)
        XCTAssertEqual(into.end, out.end)
        XCTAssertEqual(into.end - 10, 0.85, accuracy: 1e-9)
        for i in 0...10 {
            let t = 0.85 * Double(i) / 10
            assertClose(into.point(at: 10 + t), out.point(at: 10 + 0.85 - t))
        }
        assertClose(into.point(at: 10), city)
        assertClose(into.point(at: 11), night)
        XCTAssertFalse(into.isOver(at: 10.8))
        XCTAssertTrue(into.isOver(at: 10.86))
    }

    func testBeingSentElsewhereMidWayNeverJumps() {
        var flight = ExploreFlight(from: city, to: night, now: 0)
        let before = flight
        flight.turn(to: other, now: 0.4)
        assertClose(flight.point(at: 0.4), before.point(at: 0.4))
        // And it carries on at the speed it had.
        let step = 0.001
        assertClose(flight.point(at: 0.4 + step), before.point(at: 0.4 + step), 1e-6)
        XCTAssertEqual(flight.end, 1.25, accuracy: 1e-9)
        assertClose(flight.point(at: 2), other)
        // Long after, what's finished is folded away and it still lands.
        flight.turn(to: city, now: 5)
        assertClose(flight.point(at: 5), other)
        assertClose(flight.point(at: 6), city)
    }

    func testAnotherSheetHeightDoesntStartTheMoveOver() {
        var flight = ExploreFlight(from: city, to: night, now: 0)
        let framed = ExploreCameraPoint(x: night.x, y: night.y - 0.002, zoom: night.zoom + 0.2)
        let before = flight.point(at: 0.1)
        flight.correct(to: framed, now: 0.1)
        assertClose(flight.point(at: 0.1), before)
        XCTAssertEqual(flight.end, 0.85, accuracy: 1e-9, "it lands when it was going to")
        assertClose(flight.point(at: 0.85), framed)
        flight.correct(to: night, now: 0.8)
        XCTAssertEqual(flight.end, 1.2, accuracy: 1e-9, "never a snap at the very end")
        let same = flight
        flight.correct(to: night, now: 0.9)
        XCTAssertEqual(flight, same, "nothing new, nothing to do")
    }

    func testMovedMarginsShiftTheWholeMove() {
        var flight = ExploreFlight(from: city, to: night, now: 0)
        let before = flight.point(at: 0.3)
        flight.shift(x: 0.01, y: -0.02)
        let after = flight.point(at: 0.3)
        XCTAssertEqual(after.x - before.x, 0.01, accuracy: 1e-9)
        XCTAssertEqual(after.y - before.y, -0.02, accuracy: 1e-9)
        XCTAssertEqual(flight.point(at: 1).x, night.x + 0.01, accuracy: 1e-9)
    }

    func testOnlyAMoveAcrossTheCountryRisesOnTheWay() {
        let boston = ExploreCameraPoint(center: ExploreCoordinate(latitude: 42.3505, longitude: -71.0765), meters: 6_000)!
        let far = ExploreFlight(from: city, to: boston, now: 0)
        XCTAssertGreaterThan(far.point(at: 0.425).meters, 60_000)
        assertClose(far.point(at: 1), boston)
        let near = ExploreFlight(from: city, to: night, now: 0)
        for i in 0...10 { XCTAssertLessThanOrEqual(near.point(at: Double(i) / 10).meters, city.meters + 0.001) }
    }
}
