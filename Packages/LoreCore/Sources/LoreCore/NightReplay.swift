import Foundation

// The night draws itself: the first time a night is opened, its route runs from stop to stop on the
// map and each pin (with its photo) settles in as the line reaches it. The whole thing is a clock:
// the app asks where the line is at a time, so a touch can end it at once and nothing is left moving.

public struct NightReplay: Equatable {
    /// Stops with a place on the map.
    public let stops: Int

    public init(stops: Int) { self.stops = stops }

    /// One stop has no route to draw.
    public var plays: Bool { stops > 1 }

    /// Before the line leaves, while the page finishes opening.
    static let lead = 0.2
    /// How long a pin takes to settle once the line is there.
    static let settle = 0.45

    /// 2 seconds for two stops, 3 at most however long the night.
    public var duration: Double { min(3, 2 + 0.25 * Double(max(0, stops - 2))) }

    private var travel: Double { duration - Self.lead - Self.settle }
    private var last: Double { Double(max(0, stops - 1)) }

    /// How far the line has drawn at `seconds`, in segments (`RouteTrim`). It leaves and arrives softly.
    public func head(at seconds: Double) -> Double {
        guard plays, seconds.isFinite else { return last }
        let u = min(1, max(0, (seconds - Self.lead) / travel))
        return last * (1 - cos(Double.pi * u)) / 2
    }

    /// When the line reaches stop `index` (0 is the first).
    public func arrival(_ index: Int) -> Double {
        guard plays else { return 0 }
        let x = min(1, max(0, Double(index) / last))
        return Self.lead + travel * acos(1 - 2 * x) / Double.pi
    }

    /// How settled pin `index` is, 0 (not there) to 1 (at rest).
    public func settled(_ index: Int, at seconds: Double) -> Double {
        guard plays, seconds.isFinite else { return 1 }
        let u = min(1, max(0, (seconds - arrival(index)) / Self.settle))
        return u * u * (3 - 2 * u)
    }

    public static let replayLabel = "Replay the night"
}

/// The nights that have drawn themselves on this phone, newest last. Kept short: a night that falls
/// off the end would only play once more.
public struct DrawnNights: Equatable, Codable {
    public static let limit = 400
    public private(set) var ids: [String]

    public init(ids: [String] = []) { self.ids = ids }

    public func contains(_ nightId: String) -> Bool { ids.contains(nightId.lowercased()) }

    public mutating func add(_ nightId: String) {
        let key = nightId.lowercased()
        guard !ids.contains(key) else { return }
        ids.append(key)
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
    }
}

/// A thumb sliding along a strip of photos.
public enum PhotoScrub {
    /// The photo under the thumb. Past either end is the first or the last.
    public static func index(at x: Double, width: Double, count: Int) -> Int? {
        guard count > 0, width > 0, x.isFinite else { return nil }
        return min(count - 1, max(0, Int((x / width * Double(count)).rounded(.down))))
    }

    /// "Photo 2 of 6".
    public static func spoken(_ index: Int, of count: Int) -> String { "Photo \(index + 1) of \(count)" }
}
