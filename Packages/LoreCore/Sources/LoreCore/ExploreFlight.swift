import Foundation

// Every move of Explore's map (Noah, Dec 24 2026: it zoomed in very slowly and out very fast). Apple's own
// animation picks its own length for each move. This one takes the same time, eased the same way, in and
// out. Sent somewhere else mid-way it bends toward the new place instead of stopping and starting over.

/// Where the camera is: its middle, flat as the map draws it, and how far up, on a scale where each step
/// doubles the distance, so zooming feels even all the way.
public struct ExploreCameraPoint: Equatable, Sendable {
    /// Degrees east.
    public var x: Double
    /// Degrees north, stretched as the map stretches them.
    public var y: Double
    /// The power of two its height in meters is.
    public var zoom: Double

    public init(x: Double, y: Double, zoom: Double) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }

    /// Nil for a camera that is nowhere (a map that hasn't been laid out).
    public init?(center: ExploreCoordinate, meters: Double) {
        guard center.latitude.isFinite, center.longitude.isFinite, abs(center.latitude) < 86,
              meters.isFinite, meters > 0 else { return nil }
        let lat = center.latitude * .pi / 180
        self.init(x: center.longitude, y: log(tan(.pi / 4 + lat / 2)) * 180 / .pi, zoom: log2(meters))
    }

    public var center: ExploreCoordinate {
        let lat = (2 * atan(exp(y * .pi / 180)) - .pi / 2) * 180 / .pi
        return ExploreCoordinate(latitude: lat, longitude: x)
    }

    public var meters: Double { exp2(zoom) }

    static func + (a: Self, b: Self) -> Self { Self(x: a.x + b.x, y: a.y + b.y, zoom: a.zoom + b.zoom) }
    static func - (a: Self, b: Self) -> Self { Self(x: a.x - b.x, y: a.y - b.y, zoom: a.zoom - b.zoom) }
    static func * (a: Self, k: Double) -> Self { Self(x: a.x * k, y: a.y * k, zoom: a.zoom * k) }
}

public struct ExploreFlight: Equatable, Sendable {
    /// How long every move takes, in or out.
    public static let duration = 0.85
    /// The least a correction takes, so one that comes at the very end doesn't snap.
    static let gentlest = 0.4

    /// One move, added to whatever is still going on.
    private struct Leg: Equatable, Sendable {
        let change: ExploreCameraPoint
        /// How far it rises on the way, so a move across the country isn't a blur of streets.
        let rise: Double
        let start: Double
        let length: Double

        func value(at now: Double) -> ExploreCameraPoint {
            let t = min(1, max(0, (now - start) / length))
            let e = t * t * (3 - 2 * t)
            var moved = change * e
            moved.zoom += rise * 4 * e * (1 - e)
            return moved
        }
    }

    private var origin: ExploreCameraPoint
    private var legs: [Leg] = []
    public private(set) var target: ExploreCameraPoint

    /// `now`: seconds on any clock that only goes forward.
    public init(from: ExploreCameraPoint, to: ExploreCameraPoint, now: Double) {
        origin = from
        target = from
        turn(to: to, now: now)
    }

    public func point(at now: Double) -> ExploreCameraPoint {
        legs.reduce(origin) { $0 + $1.value(at: now) }
    }

    public var end: Double { legs.map { $0.start + $0.length }.max() ?? 0 }
    public func isOver(at now: Double) -> Bool { now >= end }

    /// Somewhere else, a whole move's time from now.
    public mutating func turn(to next: ExploreCameraPoint, now: Double) {
        add(next, now: now, length: Self.duration)
    }

    /// The same place, framed for a map that turned out taller or shorter: it still lands when it was
    /// going to.
    public mutating func correct(to next: ExploreCameraPoint, now: Double) {
        add(next, now: now, length: max(Self.gentlest, end - now))
    }

    /// The map's margins changed: the same streets are now under another middle.
    public mutating func shift(x: Double, y: Double) {
        let by = ExploreCameraPoint(x: x, y: y, zoom: 0)
        origin = origin + by
        target = target + by
    }

    private mutating func add(_ next: ExploreCameraPoint, now: Double, length: Double) {
        let change = next - target
        guard change != ExploreCameraPoint(x: 0, y: 0, zoom: 0) else { return }
        for leg in legs where now >= leg.start + leg.length { origin = origin + leg.change }
        legs.removeAll { now >= $0.start + $0.length }
        let across = hypot(change.x, change.y) * 111_000 * cos(next.center.latitude * .pi / 180)
        let highest = max(next.meters, target.meters)
        legs.append(Leg(change: change, rise: max(0, log2(max(across, 1) / (2 * highest))), start: now, length: length))
        target = next
    }
}
