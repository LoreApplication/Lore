import Foundation

/// Where everyone's stars go in a night's sky (Noah and Ben, Dec 29 2026). They're joined in the order
/// people reacted, up and down from left to right, then back along the next row. A new one takes the
/// next place and the others stay put, until a row fills and they draw closer to make room. On a card they
/// always take the same strip of sky, so the card is the same height with one star, forty or none. Each night
/// has a shape of its own, the same on every phone.
public struct Constellation: Equatable, Sendable {
    /// The most stars drawn: the newest.
    public static let most = 40
    /// Everyone's name fits under their star up to here.
    public static let mostNamed = 10
    /// A star reaches this far from its middle at full size.
    public static let reach = 20.0
    /// The strip of sky they have on a card, however many there are.
    public static let cardHeight = 66.0
    /// Under a star, for its name.
    public static let nameHeight = 24.0

    public let count: Int
    public let columns: Int
    public let rows: Int
    /// How big its stars are: 1 is full size.
    public let scale: Double
    public let rowHeight: Double
    public let named: Bool

    public var height: Double { Double(rows) * rowHeight }

    /// On a card, or taller on the night's page. `named`: with room for a name under each star.
    public init(count: Int, onPage: Bool = false, named: Bool = false) {
        let n = min(max(0, count), Self.most)
        self.count = n
        self.named = named && n <= Self.mostNamed
        let page: Double
        switch n {
        case ...5: (columns, rows, scale, page) = (5, n == 0 ? 0 : 1, 1, 100)
        case ...10: (columns, rows, scale, page) = (5, 2, onPage ? 0.85 : 0.75, 84)
        case ...21: (columns, rows, scale, page) = (7, 3, onPage ? 0.62 : 0.52, 60)
        default: (columns, rows, scale, page) = (10, 4, onPage ? 0.46 : 0.4, 48)
        }
        rowHeight = (onPage ? page : Self.cardHeight / Double(max(1, rows))) + (self.named ? Self.nameHeight : 0)
    }

    /// How big its stars are in `width`: smaller where a column is narrower than one.
    public func scale(in width: Double) -> Double {
        min(scale, max(0, width) / Double(columns) / (2 * Self.reach))
    }

    /// Each star's middle, the first to react first. `night` is the night's id.
    public func points(width: Double, night: String) -> [NightSkyPoint] {
        guard count > 0, width > 0 else { return [] }
        let cell = width / Double(columns), sky = rowHeight - (named ? Self.nameHeight : 0)
        // How far a star can be from the middle of its place and still be inside it.
        let reach = Self.reach * scale(in: width)
        let up = max(0, sky / 2 - reach), across = min(8, max(0, cell / 2 - reach))
        let night = night.lowercased()
        let first = NightSkyDrift.seed(night) < 0.5 ? 1.0 : -1.0
        return (0..<count).map { i in
            let row = i / columns, along = i % columns
            let column = row.isMultiple(of: 2) ? along : columns - 1 - along
            let side = i.isMultiple(of: 2) ? first : -first
            return NightSkyPoint(
                x: (Double(column) + 0.5) * cell + across * (NightSkyDrift.seed("\(night)/x/\(i)") * 2 - 1),
                y: Double(row) * rowHeight + sky / 2 + side * up * (0.55 + 0.45 * NightSkyDrift.seed("\(night)/y/\(i)")))
        }
    }

    /// How far from a star a tap still counts: half a tap target, and a little.
    public static let tapReach = 26.0

    /// The star under a finger: the nearest within `tapReach`.
    public static func nearest(_ points: [NightSkyPoint], x: Double, y: Double) -> Int? {
        func away(_ i: Int) -> Double { hypot(points[i].x - x, points[i].y - y) }
        return points.indices.min { away($0) < away($1) }.flatMap { away($0) <= tapReach ? $0 : nil }
    }

    /// How bright star `i` is at `time`: a slow blink, each in its own time. `amount` 0 holds it still.
    public static func glow(_ i: Int, at time: TimeInterval, amount: Double) -> Double {
        let period = 3.4 + Double(i * 7 % 5) * 0.55
        return 1 - 0.38 * amount * (0.5 - 0.5 * cos(2 * .pi * (time / period + Double(i) * 0.37)))
    }
}
