/// Where Explore's row of night cards stops: each card in the middle of the screen, except the
/// first and the last, which keep to the row's ends.
public struct ExploreCardRow: Equatable, Sendable {
    public var count: Int
    public var card: Double
    public var spacing: Double
    /// The room before the first card and after the last.
    public var edge: Double
    public var viewport: Double

    public init(count: Int, card: Double, spacing: Double, edge: Double, viewport: Double) {
        self.count = count
        self.card = card
        self.spacing = spacing
        self.edge = edge
        self.viewport = viewport
    }

    private var end: Double {
        max(0, edge * 2 + Double(count) * card + Double(max(0, count - 1)) * spacing - viewport)
    }

    /// How far the row is scrolled with card `i` in the middle.
    public func offset(of i: Int) -> Double {
        min(max(edge + Double(i) * (card + spacing) + card / 2 - viewport / 2, 0), end)
    }

    /// The card nearest the middle when the row is scrolled this far; nil for an empty row.
    public func index(at offset: Double) -> Int? {
        (0..<max(0, count)).min { abs(self.offset(of: $0) - offset) < abs(self.offset(of: $1) - offset) }
    }

    /// Where a swipe lands: one card at a time, so the map can go with it. `start`: how far the row was
    /// scrolled when the finger came down; `landing`: where it would coast to. A short, sure swipe is
    /// enough to move on.
    public func index(from start: Double, landing: Double) -> Int? {
        guard let from = index(at: start), let nearest = index(at: landing) else { return nil }
        if nearest != from { return from + (nearest > from ? 1 : -1) }
        let moved = landing - offset(of: from)
        guard abs(moved) > (card + spacing) * 0.2 else { return from }
        return min(max(from + (moved > 0 ? 1 : -1), 0), count - 1)
    }
}
