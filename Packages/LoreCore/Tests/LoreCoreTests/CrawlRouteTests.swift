import XCTest
@testable import LoreCore

final class CrawlRouteTests: XCTestCase {

    private let start = CrawlSeed.at(16, 20)

    /// A spot `meters` due north of another. A degree of latitude is the same length everywhere.
    private func north(of spot: CrawlCoordinate, meters: Double) -> CrawlCoordinate {
        CrawlCoordinate(latitude: spot.latitude + meters / (6_371_000.0 * .pi / 180), longitude: spot.longitude)
    }

    private func stop(_ id: String, _ spot: CrawlCoordinate?) -> CrawlStop {
        CrawlStop(id: id, place: CrawlPlace(name: id, latitude: spot?.latitude, longitude: spot?.longitude), arrivesAt: start)
    }

    private let origin = CrawlCoordinate(latitude: 40.7330, longitude: -74.0034)

    // MARK: The grid rule

    func testFourHundredMetresInALineIsSevenMinutes() {
        let walk = GridWalkEstimator.walk(from: origin, to: north(of: origin, meters: 400))
        XCTAssertEqual(walk.meters, 520, accuracy: 0.01, "straight-line metres, times 1.3 for streets")
        XCTAssertEqual(walk.minutes, 7, "520 m at 80 m a minute is 6.5, rounded up")
    }

    func testTheGridRuleOnKnownPairs() {
        // Straight-line metres -> minutes on foot.
        for (meters, minutes) in [(10.0, 1), (61.0, 1), (62.0, 2), (123.0, 2), (124.0, 3), (246.0, 4), (247.0, 5),
                                  (369.0, 6), (370.0, 7), (800.0, 13), (1600.0, 26)] {
            XCTAssertEqual(GridWalkEstimator.walk(from: origin, to: north(of: origin, meters: meters)).minutes, minutes,
                           "\(meters) m")
        }
    }

    func testAWalkIsNeverUnderAMinute() {
        XCTAssertEqual(GridWalkEstimator.walk(from: origin, to: origin).minutes, 1)
        XCTAssertEqual(GridWalkEstimator.walk(from: origin, to: origin).meters, 0)
        XCTAssertEqual(GridWalkEstimator.walk(from: origin, to: north(of: origin, meters: 2)).minutes, 1)
    }

    func testAWholeNumberOfMinutesIsNotRoundedUpAgain() {
        // 480 m on foot is 6 minutes on the nose: rounding error mustn't make it 7.
        XCTAssertEqual(GridWalkEstimator.walk(from: origin, to: north(of: origin, meters: 480 / 1.3)).minutes, 6)
    }

    func testTheSameAnswerTwiceAndEitherWay() async throws {
        let stops = CrawlSeed.westVillage.stops
        let first = try await GridWalkEstimator().legs(between: stops)
        let second = try await GridWalkEstimator().legs(between: stops)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, try GridWalkEstimator.legs(between: stops), "waiting or not, it's the same rule")
        let there = GridWalkEstimator.walk(from: origin, to: north(of: origin, meters: 333))
        let back = GridWalkEstimator.walk(from: north(of: origin, meters: 333), to: origin)
        XCTAssertEqual(there.minutes, back.minutes)
        XCTAssertEqual(there.meters, back.meters, accuracy: 0.001)
    }

    func testOneLegBetweenEachStopAndTheNext() throws {
        let stops = [stop("a", origin), stop("b", north(of: origin, meters: 400)), stop("c", north(of: origin, meters: 500))]
        let legs = try GridWalkEstimator.legs(between: stops)
        XCTAssertEqual(legs.map(\.fromStopId), ["a", "b"])
        XCTAssertEqual(legs.map(\.toStopId), ["b", "c"])
        XCTAssertEqual(legs.map(\.walkMinutes), [7, 2])
        XCTAssertEqual(legs.map(\.source), [.estimate, .estimate])
        XCTAssertEqual(legs[0].path, [origin, north(of: origin, meters: 400)], "the path is the two ends")
        XCTAssertEqual(try GridWalkEstimator.legs(between: [stop("a", origin)]), [])
        XCTAssertEqual(try GridWalkEstimator.legs(between: []), [])
    }

    func testAStopWithNoSpotThrows() async {
        let stops = [stop("a", origin), stop("b", nil), stop("c", origin)]
        XCTAssertThrowsError(try GridWalkEstimator.legs(between: stops)) {
            XCTAssertEqual($0 as? CrawlRouteError, .noSpot(stopId: "b"))
        }
        do {
            _ = try await GridWalkEstimator().legs(between: stops)
            XCTFail("a stop with no spot has no walk to it")
        } catch {
            XCTAssertEqual(error as? CrawlRouteError, .noSpot(stopId: "b"))
        }
    }

    // MARK: The table

    func testTheFixedEstimatorAnswersItsTable() async throws {
        let stops = [stop("a", origin), stop("b", nil), stop("c", origin), stop("d", origin)]
        let legs = try await FixedRouteEstimator(minutes: [6, 9], fallback: 4).legs(between: stops)
        XCTAssertEqual(legs.map(\.walkMinutes), [6, 9, 4], "past the end of the table it's the fallback")
        XCTAssertEqual(legs.map(\.meters), [480, 720, 320])
        XCTAssertEqual(legs.map(\.fromStopId), ["a", "b", "c"])
        XCTAssertEqual(Set(legs.map(\.source)), [.maps])
        let estimated = try await FixedRouteEstimator(source: .estimate).legs(between: stops)
        XCTAssertEqual(Set(estimated.map(\.source)), [.estimate])
    }

    func testTheFixedEstimatorThrowsOnRequest() async {
        do {
            _ = try await FixedRouteEstimator(minutes: [6], error: .unavailable).legs(between: CrawlSeed.westVillage.stops)
            XCTFail("it was told to throw")
        } catch {
            XCTAssertEqual(error as? CrawlRouteError, .unavailable)
        }
    }

    // MARK: The times

    func testTheTimesAreTheStartThenAStayAndAWalkEach() {
        let legs = [CrawlLeg(fromStopId: "a", toStopId: "b", meters: 480, walkMinutes: 6),
                    CrawlLeg(fromStopId: "b", toStopId: "c", meters: 720, walkMinutes: 9)]
        XCTAssertEqual(CrawlSchedule.times(start: start, legs: legs),
                       [start, start.addingTimeInterval(51 * 60), start.addingTimeInterval(105 * 60)])
        XCTAssertEqual(CrawlSchedule.times(start: start, stay: 30, legs: legs),
                       [start, start.addingTimeInterval(36 * 60), start.addingTimeInterval(75 * 60)])
        XCTAssertEqual(CrawlSchedule.times(start: start, legs: []), [start])
    }

    // MARK: The sketch

    func testTheSketchKeepsEveryStopInsideItsFrameAndInOrder() {
        for plan in CrawlSeed.world(at: .weekBefore).plans {
            let points = CrawlRouteSketch.points(for: plan.stops)
            XCTAssertEqual(points.map(\.stopId), plan.stops.map(\.id), plan.name)
            XCTAssertEqual(points.map(\.number), Array(1...plan.stops.count), plan.name)
            for p in points {
                XCTAssertTrue((CrawlRouteSketch.inset...(1 - CrawlRouteSketch.inset)).contains(p.x), "\(plan.name) \(p)")
                XCTAssertTrue((CrawlRouteSketch.inset...(1 - CrawlRouteSketch.inset)).contains(p.y), "\(plan.name) \(p)")
            }
            XCTAssertEqual(Set(points.map { "\($0.x),\($0.y)" }).count, points.count, "\(plan.name): no two on one spot")
        }
    }

    func testTheSketchIsTheRoutesOwnShape() {
        // North is up and east is right.
        let east = CrawlCoordinate(latitude: origin.latitude, longitude: origin.longitude + 0.004)
        let points = CrawlRouteSketch.points(for: [stop("a", origin), stop("b", north(of: origin, meters: 300)), stop("c", east)])
        XCTAssertLessThan(points[1].y, points[0].y, "north is up")
        XCTAssertEqual(points[1].x, points[0].x, accuracy: 0.0001)
        XCTAssertGreaterThan(points[2].x, points[0].x, "east is right")
        XCTAssertEqual(points[2].y, points[0].y, accuracy: 0.0001)
    }

    func testTheSketchFallsBackToAZigzagWithoutSpots() {
        let unplaced = [stop("a", origin), stop("b", nil), stop("c", origin)]
        let points = CrawlRouteSketch.points(for: unplaced)
        XCTAssertEqual(points.map(\.stopId), ["a", "b", "c"])
        XCTAssertEqual(Set(points.map { "\($0.x),\($0.y)" }).count, 3)
        // All in one place: nothing to scale by.
        let stacked = CrawlRouteSketch.points(for: [stop("a", origin), stop("b", origin), stop("c", origin)])
        XCTAssertEqual(Set(stacked.map { "\($0.x),\($0.y)" }).count, 3)
        for p in points + stacked {
            XCTAssertTrue((CrawlRouteSketch.inset...(1 - CrawlRouteSketch.inset)).contains(p.x))
            XCTAssertTrue((CrawlRouteSketch.inset...(1 - CrawlRouteSketch.inset)).contains(p.y))
        }
        XCTAssertEqual(CrawlRouteSketch.points(for: []), [])
    }
}
