import Foundation

/// Where Explore's pull-up panel rests: low, over the map, or the whole screen.
public enum ExploreDetent: CaseIterable, Sendable {
    case low, full
}

/// How tall the panel may be, in points up from the tab bar.
public struct ExplorePanelBounds: Equatable, Sendable {
    /// The low panel, or the open night's.
    public var low: Double
    /// As far as a finger can raise it: under the search bar, or `low` while a night is open.
    public var full: Double
    /// The browsing panel's `full`, whatever is open: where the panel covers the whole screen.
    public var ceiling: Double
    /// The last stretch below `ceiling`, over which the panel's page runs up behind the search bar
    /// and its corners go square.
    public var approach: Double
    /// A night or a neighbourhood is open: pulling it down closes it.
    public var closes: Bool

    public init(low: Double, full: Double, ceiling: Double, approach: Double, closes: Bool) {
        self.low = low
        self.full = max(low, full)
        self.ceiling = max(low, ceiling)
        self.approach = approach
        self.closes = closes
    }
}

/// The panel's rules: one finger moves the panel and its list as a single thing.
public enum ExplorePanelRules {
    public struct Move: Equatable, Sendable {
        public var height: Double
        /// How far the list is scrolled from its top.
        public var offset: Double

        public init(height: Double, offset: Double) {
            self.height = height
            self.offset = offset
        }
    }

    /// The finger moved `dy` (down is positive). Going up, the panel rises to `full` and only then
    /// the list scrolls; going down, the list goes back to its top and only then the panel lowers.
    /// Nothing is lost where one hands over to the other.
    public static func move(_ from: Move, dy: Double, full: Double) -> Move {
        if dy < 0 {
            let up = -dy
            let room = max(0, full - from.height)
            guard up > room else { return Move(height: from.height + up, offset: from.offset) }
            return Move(height: max(from.height, full), offset: from.offset + up - room)
        }
        let list = min(dy, max(0, from.offset))
        return Move(height: from.height - (dy - list), offset: from.offset - list)
    }

    /// The most the low panel gives when it's pulled down past its place.
    static let give = 60.0

    /// The height to draw for the height the finger asks for: the same, but below the low panel
    /// it pulls back. An open night follows the finger all the way, as that closes it.
    public static func shown(_ asked: Double, bounds: ExplorePanelBounds) -> Double {
        guard asked < bounds.low, !bounds.closes else { return max(0, asked) }
        let past = bounds.low - asked
        return bounds.low - give * (1 - 1 / (past * 0.55 / give + 1))
    }

    /// The other way round: a finger that lands on a moving panel picks it up where it is.
    public static func asked(_ shown: Double, bounds: ExplorePanelBounds) -> Double {
        guard shown < bounds.low, !bounds.closes else { return shown }
        let pulled = min(bounds.low - shown, give * 0.99)
        return bounds.low - (1 / (1 - pulled / give) - 1) * give / 0.55
    }

    /// A flick this fast (points a second) decides on its own.
    public static let flick = 350.0

    /// Where the panel goes when the finger lifts: the way it was flicked, else the nearer place.
    /// `velocity` up is positive. A panel already at the top stays, however its list was flicked.
    public static func settles(height: Double, velocity: Double, low: Double, full: Double) -> ExploreDetent {
        if height >= full { return .full }
        if abs(velocity) >= flick { return velocity > 0 ? .full : .low }
        return height > (low + full) / 2 ? .full : .low
    }

    /// Whether letting go of an open night closes it.
    public static func closes(height: Double, velocity: Double, low: Double) -> Bool {
        (low - height) - velocity * 0.15 > 60
    }

    /// 0 while the panel is over the map, 1 when it covers the screen, easing in between.
    public static func coverage(height: Double, ceiling: Double, approach: Double) -> Double {
        guard approach > 0 else { return height >= ceiling ? 1 : 0 }
        let t = min(1, max(0, 1 - (ceiling - height) / approach))
        return t * t * (3 - 2 * t)
    }

    /// How visible the buttons riding on the panel are: gone soon after it leaves its low place.
    public static func riderOpacity(height: Double, low: Double) -> Double {
        min(1, max(0, 1 - (height - low) / 120))
    }
}

/// The panel's spring: it starts at the finger's speed, never bounces, and can be given a new
/// target or picked up at any moment without a jump.
public struct ExplorePanelSpring: Equatable, Sendable {
    public var position: Double
    /// Points a second, up positive.
    public var velocity: Double

    /// How stiff it is: about a third of a second to arrive.
    static let omega = 2 * Double.pi / 0.35

    public init(position: Double, velocity: Double = 0) {
        self.position = position
        self.velocity = velocity
    }

    /// Moves on by `dt` seconds. True once it's there; it stops dead rather than pass `target`.
    public mutating func advance(to target: Double, dt: Double) -> Bool {
        let from = position - target
        let w = Self.omega
        let b = velocity + w * from
        let decay = exp(-w * dt)
        let left = (from + b * dt) * decay
        velocity = (b - w * (from + b * dt)) * decay
        let passed = from != 0 && (left > 0) != (from > 0)
        if passed || (abs(left) < 0.5 && abs(velocity) < 20) {
            position = target
            velocity = 0
            return true
        }
        position = target + left
        return false
    }
}
