import Foundation
import MapKit
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the real walk between one bar and the next, from
// Apple Maps. docs/universe/bar-crawls.md, section 5.3.
//
// One ask per leg (seven at most), each good answer kept. Anything else (an error, no answer in
// four seconds, an empty answer, no connection) falls back to the grid rule for that leg, and the
// leg says so: the page writes "about 6 min walk".
//
// The directions call is a closure, so the test never reaches MapKit. And this is never the
// estimator under XCTest or the screenshot harness (`forLaunch`): those use the grid rule, which
// gives the same answer every time.

struct MapKitCrawlRouteEstimator: CrawlRouteEstimating {
    /// One walk, as the map gave it.
    struct Walk: Equatable, Sendable {
        var meters: Double
        var seconds: TimeInterval
        /// The way it goes, street by street. Empty: just the two ends.
        var path: [CrawlCoordinate] = []
    }

    /// Asks for the walk between two spots. Nil, or a throw: there's no answer to use.
    typealias Directions = @Sendable (_ from: CrawlCoordinate, _ to: CrawlCoordinate) async throws -> Walk?

    /// How long one ask may take before the grid rule answers instead.
    static let usualTimeout: TimeInterval = 4

    let timeout: TimeInterval
    private let directions: Directions
    private let kept = Kept()

    init(timeout: TimeInterval = MapKitCrawlRouteEstimator.usualTimeout,
         directions: @escaping Directions = MapKitCrawlRouteEstimator.appleMaps) {
        self.timeout = timeout
        self.directions = directions
    }

    /// The estimator the app opens with. The grid rule under tests and screenshots, so neither
    /// ever waits on a map or differs from one run to the next.
    static func forLaunch(isTesting: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
                          shotScreen: String? = UserDefaults.standard.string(forKey: "LoreShotScreen")) -> any CrawlRouteEstimating {
        isTesting || shotScreen != nil ? GridWalkEstimator() : MapKitCrawlRouteEstimator()
    }

    // MARK: CrawlRouteEstimating

    func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg] {
        let spots = try stops.map { stop -> CrawlCoordinate in
            guard let spot = stop.place.coordinate else { throw CrawlRouteError.noSpot(stopId: stop.id) }
            return spot
        }
        guard stops.count > 1 else { return [] }
        // Every leg at once, put back in the route's order.
        return await withTaskGroup(of: (Int, CrawlLeg).self) { group in
            for i in 0..<(stops.count - 1) {
                let from = stops[i].id, to = stops[i + 1].id, a = spots[i], b = spots[i + 1]
                group.addTask { (i, await self.leg(from: from, at: a, to: to, at: b)) }
            }
            var out = [CrawlLeg?](repeating: nil, count: stops.count - 1)
            for await (i, leg) in group { out[i] = leg }
            return out.compactMap { $0 }
        }
    }

    /// One leg: the answer kept from before, else the map's, else the grid rule's.
    private func leg(from: String, at a: CrawlCoordinate, to: String, at b: CrawlCoordinate) async -> CrawlLeg {
        let key = Kept.Key(from: a, to: b)
        if let walk = kept[key] { return Self.leg(from: from, to: to, walk, ends: [a, b]) }
        let directions = self.directions
        let answer = try? await Self.within(timeout) { try await directions(a, b) }
        if let walk = answer, Self.isUsable(walk) {
            kept[key] = walk
            return Self.leg(from: from, to: to, walk, ends: [a, b])
        }
        let walk = GridWalkEstimator.walk(from: a, to: b)
        return CrawlLeg(fromStopId: from, toStopId: to, meters: walk.meters, walkMinutes: walk.minutes, path: [a, b], source: .estimate)
    }

    /// An answer with no distance or no time in it isn't one.
    static func isUsable(_ walk: Walk) -> Bool {
        walk.meters.isFinite && walk.seconds.isFinite && walk.meters > 0 && walk.seconds > 0
    }

    /// Whole minutes, rounded up, never under one: as the grid rule counts them.
    static func minutes(_ seconds: TimeInterval) -> Int {
        max(1, Int(((seconds / 60) - 1e-9).rounded(.up)))
    }

    private static func leg(from: String, to: String, _ walk: Walk, ends: [CrawlCoordinate]) -> CrawlLeg {
        CrawlLeg(fromStopId: from, toStopId: to, meters: walk.meters, walkMinutes: minutes(walk.seconds),
                 path: walk.path.count > 1 ? walk.path : ends, source: .maps)
    }

    /// `work`'s answer, unless it takes longer than `seconds`: then it's stopped, and this throws.
    static func within<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                throw CrawlRouteError.unavailable
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CrawlRouteError.unavailable }
            return first
        }
    }

    // MARK: Apple Maps

    /// The walk Apple Maps gives between two spots.
    static let appleMaps: Directions = { from, to in
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: to.latitude, longitude: to.longitude)))
        request.transportType = .walking
        request.requestsAlternateRoutes = false
        let ask = MKDirections(request: request)
        let response = try await withTaskCancellationHandler {
            try await ask.calculate()
        } onCancel: {
            ask.cancel()
        }
        guard let route = response.routes.first else { return nil }
        var points = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: route.polyline.pointCount)
        route.polyline.getCoordinates(&points, range: NSRange(location: 0, length: points.count))
        return Walk(meters: route.distance, seconds: route.expectedTravelTime,
                    path: points.map { CrawlCoordinate(latitude: $0.latitude, longitude: $0.longitude) })
    }

    // MARK: What's kept

    /// The map's answers so far, by the two spots they're between: moving a stop and moving it
    /// back asks nothing twice.
    private final class Kept: @unchecked Sendable {
        struct Key: Hashable {
            let from: CrawlCoordinate
            let to: CrawlCoordinate
        }

        /// More than any draft needs; past it the oldest answers aren't worth telling apart from the rest.
        private static let most = 256
        private let lock = NSLock()
        private var walks: [Key: Walk] = [:]

        subscript(key: Key) -> Walk? {
            get {
                lock.lock()
                defer { lock.unlock() }
                return walks[key]
            }
            set {
                lock.lock()
                defer { lock.unlock() }
                if walks.count >= Self.most { walks.removeAll() }
                walks[key] = newValue
            }
        }
    }
}
