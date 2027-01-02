import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the walk between one bar and the next.
// docs/universe/bar-crawls.md, section 5.3. Nothing here asks a map or a server: the real walking
// route (MapKit, Part 2) lives in the app behind `CrawlRouteEstimating`, and falls back to the grid rule.

/// A spot on the map.
public struct CrawlCoordinate: Equatable, Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Straight-line metres to another spot.
    public func meters(to other: CrawlCoordinate) -> Double {
        draftDistanceMeters(latitude, longitude, other.latitude, other.longitude)
    }
}

/// The walk from one stop to the next.
public struct CrawlLeg: Equatable, Codable, Sendable {
    /// Where the numbers came from. An estimate reads "about 6 min".
    public enum Source: String, Codable, Sendable { case estimate, maps }

    public var fromStopId: String
    public var toStopId: String
    /// Metres on foot, along the streets as far as they're known.
    public var meters: Double
    public var walkMinutes: Int
    public var path: [CrawlCoordinate]
    public var source: Source

    public init(fromStopId: String, toStopId: String, meters: Double, walkMinutes: Int,
                path: [CrawlCoordinate] = [], source: Source = .estimate) {
        self.fromStopId = fromStopId
        self.toStopId = toStopId
        self.meters = meters
        self.walkMinutes = walkMinutes
        self.path = path
        self.source = source
    }
}

public enum CrawlRouteError: Error, Equatable, Sendable {
    /// A stop has no spot on the map, so there's no walk to or from it.
    case noSpot(stopId: String)
    /// The estimator couldn't answer (a test's, or a map that didn't).
    case unavailable
}

public protocol CrawlRouteEstimating: Sendable {
    /// One leg between each stop and the next. Throws when a stop has no spot.
    func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg]
}

/// The deterministic walking rule: straight-line metres, times 1.3 for streets, at 80 metres a
/// minute, rounded up, never under a minute. The path is the two ends. Same input, same answer, on a
/// Mac or a phone: this is what tests, screenshots and the web page use.
public struct GridWalkEstimator: CrawlRouteEstimating {
    /// Streets aren't straight lines.
    public static let streetFactor = 1.3
    public static let metersPerMinute = 80.0

    public init() {}

    /// The walk between two spots: metres on foot and whole minutes.
    public static func walk(from a: CrawlCoordinate, to b: CrawlCoordinate) -> (meters: Double, minutes: Int) {
        let meters = a.meters(to: b) * streetFactor
        // A hair under a whole minute of rounding error mustn't tip 6.0 into 7.
        let minutes = Int(((meters / metersPerMinute) - 1e-9).rounded(.up))
        return (meters, max(1, minutes))
    }

    /// The same rule for a whole route, without waiting: for seed data and for saving.
    public static func legs(between stops: [CrawlStop]) throws -> [CrawlLeg] {
        let spots = try stops.map { stop -> CrawlCoordinate in
            guard let spot = stop.place.coordinate else { throw CrawlRouteError.noSpot(stopId: stop.id) }
            return spot
        }
        return zip(stops.indices, stops.indices.dropFirst()).map { i, j in
            let walk = Self.walk(from: spots[i], to: spots[j])
            return CrawlLeg(fromStopId: stops[i].id, toStopId: stops[j].id, meters: walk.meters,
                            walkMinutes: walk.minutes, path: [spots[i], spots[j]], source: .estimate)
        }
    }

    public func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg] { try Self.legs(between: stops) }
}

/// Answers from a table, or throws: for tests.
public struct FixedRouteEstimator: CrawlRouteEstimating {
    /// The minutes of each leg in order. A leg past the end of the table takes `fallback`.
    public var minutes: [Int]
    public var fallback: Int
    public var source: CrawlLeg.Source
    /// Thrown on every ask, when set.
    public var error: CrawlRouteError?

    public init(minutes: [Int] = [], fallback: Int = 5, source: CrawlLeg.Source = .maps, error: CrawlRouteError? = nil) {
        self.minutes = minutes
        self.fallback = fallback
        self.source = source
        self.error = error
    }

    public func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg] {
        if let error { throw error }
        return zip(stops.indices, stops.indices.dropFirst()).map { i, j in
            let walk = i < minutes.count ? minutes[i] : fallback
            return CrawlLeg(fromStopId: stops[i].id, toStopId: stops[j].id,
                            meters: Double(walk) * GridWalkEstimator.metersPerMinute, walkMinutes: walk,
                            path: [stops[i].place.coordinate, stops[j].place.coordinate].compactMap { $0 }, source: source)
        }
    }
}

public enum CrawlSchedule {
    /// When the crawl gets to each stop: the start, then a stay and a walk for each leg.
    /// One more time than there are legs.
    public static func times(start: Date, stay: Int = CrawlRules.usualStay, legs: [CrawlLeg]) -> [Date] {
        var out = [start]
        for leg in legs {
            out.append((out.last ?? start).addingTimeInterval(Double(stay + leg.walkMinutes) * 60))
        }
        return out
    }
}

/// Where the stops go in a drawing with no map tiles: screenshots and tests never wait for a map.
public enum CrawlRouteSketch {
    public struct Point: Equatable, Sendable {
        public let stopId: String
        /// 1 for the first stop.
        public let number: Int
        /// 0...1 of the frame's width and height, north up.
        public let x: Double
        public let y: Double
    }

    /// The edge kept clear on every side, so a pin and its number never sit on the frame.
    public static let inset = 0.12

    /// One point per stop, in the crawl's order, every one inside the frame. The shape is the
    /// route's own (east is right, north is up, the same scale both ways). When any stop has no
    /// spot, or they're all in one place, the stops fall back to the plan's zigzag (`PlanSky.stops`).
    public static func points(for stops: [CrawlStop]) -> [Point] {
        let spots = stops.compactMap(\.place.coordinate)
        guard spots.count == stops.count, let first = spots.first else { return zigzag(stops) }
        // Metres east and north of the first stop: a degree of longitude is shorter this far north.
        let east = cos(first.latitude * .pi / 180)
        let flat = spots.map { (x: ($0.longitude - first.longitude) * east, y: $0.latitude - first.latitude) }
        let minX = flat.map(\.x).min() ?? 0, maxX = flat.map(\.x).max() ?? 0
        let minY = flat.map(\.y).min() ?? 0, maxY = flat.map(\.y).max() ?? 0
        let span = max(maxX - minX, maxY - minY)
        guard span > 1e-9 else { return zigzag(stops) }
        let room = 1 - 2 * inset
        // Centred in the frame on the shorter side.
        let padX = (span - (maxX - minX)) / 2, padY = (span - (maxY - minY)) / 2
        return zip(stops.indices, flat).map { i, p in
            let x = inset + (p.x - minX + padX) / span * room
            let y = inset + (1 - (p.y - minY + padY) / span) * room
            return Point(stopId: stops[i].id, number: i + 1, x: clamp(x), y: clamp(y))
        }
    }

    private static func zigzag(_ stops: [CrawlStop]) -> [Point] {
        zip(stops.indices, PlanSky.stops(stops.count)).map { i, p in
            Point(stopId: stops[i].id, number: i + 1, x: clamp(p.x), y: clamp(p.y))
        }
    }

    private static func clamp(_ v: Double) -> Double { min(1 - inset, max(inset, v)) }
}
