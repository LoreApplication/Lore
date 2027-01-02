import XCTest
import LoreCore
@testable import LoreApp

/// `MapKitCrawlRouteEstimator` with its directions call replaced, so nothing here reaches MapKit or
/// the network: a good answer is used and marked as the map's; an error, a timeout and an empty
/// answer each fall back to the grid rule for that leg, and the leg says so.
final class CrawlRouteEstimatorAppTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Walk = MapKitCrawlRouteEstimator.Walk

    private let stops = CrawlSeed.westVillage.stops

    /// Counts the asks, and says which two spots each was between.
    private final class Asks: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [(from: CrawlCoordinate, to: CrawlCoordinate)] = []

        func note(_ from: CrawlCoordinate, _ to: CrawlCoordinate) {
            lock.lock()
            defer { lock.unlock() }
            made.append((from, to))
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return made.count
        }

        var froms: Set<CrawlCoordinate> {
            lock.lock()
            defer { lock.unlock() }
            return Set(made.map(\.from))
        }
    }

    private struct NoRoute: Error {}

    private func grid(_ stops: [CrawlStop]) throws -> [CrawlLeg] { try GridWalkEstimator.legs(between: stops) }

    // MARK: A good answer

    func testAGoodAnswerIsUsedAndMarkedAsTheMaps() async throws {
        let bend = CrawlCoordinate(latitude: 40.7340, longitude: -74.0050)
        let estimator = MapKitCrawlRouteEstimator { from, to in
            Walk(meters: 512.5, seconds: 400, path: [from, bend, to])
        }
        let legs = try await estimator.legs(between: stops)
        XCTAssertEqual(legs.count, 3)
        XCTAssertEqual(legs.map(\.source), [.maps, .maps, .maps])
        XCTAssertEqual(legs.map(\.meters), [512.5, 512.5, 512.5], "the map's own distance, not the rule's")
        XCTAssertEqual(legs.map(\.walkMinutes), [7, 7, 7], "400 seconds, rounded up")
        XCTAssertEqual(legs.map(\.fromStopId), ["s1", "s2", "s3"], "in the route's order")
        XCTAssertEqual(legs.map(\.toStopId), ["s2", "s3", "s4"])
        XCTAssertEqual(legs[0].path, [S.barPisellino.coordinate, bend, S.dante.coordinate].compactMap { $0 }, "the way the map gave")
        XCTAssertEqual(CrawlCopy.walk(legs[0]), "7 min walk", "so the page doesn't say about")
    }

    func testMinutesAreWholeAndRoundedUp() {
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(360), 6)
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(361), 7)
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(60), 1)
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(61), 2)
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(1), 1, "never under a minute")
        XCTAssertEqual(MapKitCrawlRouteEstimator.minutes(0), 1)
    }

    func testAnAnswerWithNoPathIsDrawnBetweenTheTwoEnds() async throws {
        let estimator = MapKitCrawlRouteEstimator { _, _ in Walk(meters: 300, seconds: 240) }
        let legs = try await estimator.legs(between: Array(stops.prefix(2)))
        XCTAssertEqual(legs.map(\.source), [.maps])
        XCTAssertEqual(legs[0].path, [S.barPisellino.coordinate, S.dante.coordinate].compactMap { $0 })
    }

    // MARK: Falling back

    func testAnErrorFallsBackToTheGridRule() async throws {
        let estimator = MapKitCrawlRouteEstimator { _, _ in throw NoRoute() }
        let legs = try await estimator.legs(between: stops)
        XCTAssertEqual(legs, try grid(stops), "exactly the grid rule's legs")
        XCTAssertEqual(legs.map(\.source), [.estimate, .estimate, .estimate])
        XCTAssertEqual(legs.map(\.walkMinutes), [6, 6, 8])
        XCTAssertEqual(CrawlCopy.walk(legs[0]), "about 6 min walk", "and the page says about")
    }

    func testATimeoutFallsBackToTheGridRule() async throws {
        let estimator = MapKitCrawlRouteEstimator(timeout: 0.05) { _, _ in
            // An answer that would come, far too late.
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return Walk(meters: 1, seconds: 1)
        }
        let started = Date()
        let legs = try await estimator.legs(between: stops)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "it didn't wait for the map")
        XCTAssertEqual(legs, try grid(stops))
        XCTAssertEqual(legs.map(\.source), [.estimate, .estimate, .estimate])
        XCTAssertEqual(MapKitCrawlRouteEstimator.usualTimeout, 4, "four seconds, on a phone")
        XCTAssertEqual(MapKitCrawlRouteEstimator().timeout, 4)
    }

    func testAnEmptyAnswerFallsBackToTheGridRule() async throws {
        // No route at all.
        let none = MapKitCrawlRouteEstimator { _, _ in nil }
        let noneLegs = try await none.legs(between: stops)
        XCTAssertEqual(noneLegs, try grid(stops))
        // A route with nothing in it.
        for empty in [Walk(meters: 0, seconds: 0), Walk(meters: 400, seconds: 0), Walk(meters: 0, seconds: 300),
                      Walk(meters: .nan, seconds: 300), Walk(meters: 400, seconds: .infinity), Walk(meters: -5, seconds: 300)] {
            XCTAssertFalse(MapKitCrawlRouteEstimator.isUsable(empty), "\(empty)")
            let estimator = MapKitCrawlRouteEstimator { _, _ in empty }
            let legs = try await estimator.legs(between: stops)
            XCTAssertEqual(legs, try grid(stops), "\(empty)")
        }
        XCTAssertTrue(MapKitCrawlRouteEstimator.isUsable(Walk(meters: 400, seconds: 300)))
    }

    func testOnlyTheLegThatFailedFallsBack() async throws {
        let dante = try XCTUnwrap(S.dante.coordinate)
        let estimator = MapKitCrawlRouteEstimator { from, _ in
            if from == dante { throw NoRoute() }
            return Walk(meters: 500, seconds: 420)
        }
        let legs = try await estimator.legs(between: stops)
        XCTAssertEqual(legs.map(\.source), [.maps, .estimate, .maps])
        XCTAssertEqual(legs.map(\.walkMinutes), [7, 6, 7])
        XCTAssertEqual(legs[1], try grid(stops)[1])
        XCTAssertEqual(legs.map(\.fromStopId), ["s1", "s2", "s3"])
    }

    // MARK: Asking

    func testOneAskPerLeg() async throws {
        let asks = Asks()
        let estimator = MapKitCrawlRouteEstimator { from, to in
            asks.note(from, to)
            return Walk(meters: 400, seconds: 300)
        }
        let eight = S.eightStop.stops
        let legs = try await estimator.legs(between: eight)
        XCTAssertEqual(legs.count, 7)
        XCTAssertEqual(asks.count, 7, "seven at most: one for each walk of an eight-bar crawl")
        XCTAssertEqual(asks.froms, Set(eight.dropLast().compactMap(\.place.coordinate)))
        XCTAssertEqual(legs.map(\.fromStopId), eight.dropLast().map(\.id))
    }

    func testEachAnswerIsKept() async throws {
        let asks = Asks()
        let estimator = MapKitCrawlRouteEstimator { from, to in
            asks.note(from, to)
            return Walk(meters: 400, seconds: 300)
        }
        let first = try await estimator.legs(between: stops)
        XCTAssertEqual(asks.count, 3)
        let again = try await estimator.legs(between: stops)
        XCTAssertEqual(asks.count, 3, "the same route asks nothing twice")
        XCTAssertEqual(again, first)
        // Taking the last bar off and putting it back asks nothing either.
        _ = try await estimator.legs(between: Array(stops.dropLast()))
        XCTAssertEqual(asks.count, 3)
        // A new pair of bars is one new ask.
        _ = try await estimator.legs(between: [stops[0], stops[2], stops[3]])
        XCTAssertEqual(asks.count, 4, "only the walk that's new")
    }

    func testAFallbackIsNotKeptSoTheMapIsAskedAgain() async throws {
        let asks = Asks()
        let estimator = MapKitCrawlRouteEstimator { from, to in
            asks.note(from, to)
            if asks.count <= 3 { throw NoRoute() }
            return Walk(meters: 400, seconds: 300)
        }
        let offline = try await estimator.legs(between: stops)
        XCTAssertEqual(offline.map(\.source), [.estimate, .estimate, .estimate])
        let online = try await estimator.legs(between: stops)
        XCTAssertEqual(online.map(\.source), [.maps, .maps, .maps], "back in signal, the real walks replace the estimates")
        XCTAssertEqual(asks.count, 6)
    }

    func testAStopWithNoSpotThrowsAndTheMapIsNeverAsked() async {
        let asks = Asks()
        let estimator = MapKitCrawlRouteEstimator { from, to in
            asks.note(from, to)
            return Walk(meters: 400, seconds: 300)
        }
        var nowhere = stops
        nowhere[2].place = CrawlPlace(name: "Somewhere")
        do {
            _ = try await estimator.legs(between: nowhere)
            XCTFail("a stop with no spot has no walk to it")
        } catch {
            XCTAssertEqual(error as? CrawlRouteError, .noSpot(stopId: "s3"))
        }
        XCTAssertEqual(asks.count, 0)
    }

    func testFewerThanTwoStopsHaveNoLegs() async throws {
        let asks = Asks()
        let estimator = MapKitCrawlRouteEstimator { from, to in
            asks.note(from, to)
            return Walk(meters: 400, seconds: 300)
        }
        let none = try await estimator.legs(between: [])
        let one = try await estimator.legs(between: Array(stops.prefix(1)))
        XCTAssertEqual(none, [])
        XCTAssertEqual(one, [])
        XCTAssertEqual(asks.count, 0)
    }

    // MARK: Never under tests or screenshots

    func testTheMapIsNeverTheEstimatorUnderTestsOrScreenshots() {
        XCTAssertTrue(MapKitCrawlRouteEstimator.forLaunch(isTesting: true, shotScreen: nil) is GridWalkEstimator)
        XCTAssertTrue(MapKitCrawlRouteEstimator.forLaunch(isTesting: false, shotScreen: "crawl-make-dark") is GridWalkEstimator)
        XCTAssertTrue(MapKitCrawlRouteEstimator.forLaunch(isTesting: true, shotScreen: "crawl-page") is GridWalkEstimator)
        XCTAssertTrue(MapKitCrawlRouteEstimator.forLaunch(isTesting: false, shotScreen: nil) is MapKitCrawlRouteEstimator,
                      "on a phone it's the map")
        // This run is a test run.
        XCTAssertTrue(MapKitCrawlRouteEstimator.forLaunch() is GridWalkEstimator)
        XCTAssertTrue(CrawlServices.routes is GridWalkEstimator)
        XCTAssertTrue(CrawlRouteMapView.drawsSketch, "and the route is drawn, not mapped")
    }
}
