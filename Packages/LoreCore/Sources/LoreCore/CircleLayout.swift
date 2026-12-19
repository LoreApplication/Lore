import Foundation

// Profile v2 (behind `LaunchFlags.profileV2`): where the circle web draws each face. The person
// whose circle it is sits in the middle; their people go around them on an ellipse, heaviest
// (most nights together, recent ones counting double) closest and biggest. Pure geometry so the
// same members always land in the same places, and tests can check nothing overlaps.

/// A point in the web's own coordinates (points, origin top left, y down).
public struct CirclePoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: CirclePoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// One member going into the layout: their id and the server's weight.
public struct CircleLayoutInput: Equatable, Sendable {
    public let id: String
    public let weight: Int

    public init(id: String, weight: Int) {
        self.id = id
        self.weight = weight
    }
}

/// Where one face goes: its centre and radius.
public struct CircleNodePlacement: Equatable, Sendable {
    public let id: String
    public let center: CirclePoint
    public let radius: Double
    /// 0 for the heaviest member, 1 for the next, and so on. -1 for the middle and the private bubble.
    public let rank: Int

    public init(id: String, center: CirclePoint, radius: Double, rank: Int) {
        self.id = id
        self.center = center
        self.radius = radius
        self.rank = rank
    }
}

/// The whole web: the middle, each member (heaviest first), and the "+N private" bubble.
public struct CircleLayoutResult: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let center: CircleNodePlacement
    public let members: [CircleNodePlacement]
    public let privateBubble: CircleNodePlacement?

    public func placement(for id: String) -> CircleNodePlacement? {
        if id == center.id { return center }
        return members.first { $0.id == id }
    }
}

public enum CircleLayout {
    /// The most members the web draws (the server sends at most this many).
    public static let maxMembers = 8
    /// The id the middle face gets in a layout.
    public static let centerId = "circle.center"
    /// The id the private bubble gets.
    public static let privateId = "circle.private"

    public static let centerRadius = 28.0
    public static let maxNodeRadius = 22.0
    public static let minNodeRadius = 14.0
    public static let privateRadius = 15.0
    /// Room under each face for its first name.
    public static let labelRoom = 16.0
    /// Room on either side for a first name wider than its face.
    public static let labelHalfWidth = 30.0
    /// The web's height at the standard size.
    public static let preferredHeight = 280.0

    /// Slots around the middle, in the order they fill (degrees, 0 = right, y down so 270 is
    /// up). Top first, then alternating sides downwards, so the heaviest people sit above.
    public static let slotAngles: [Double] = [285, 245, 325, 205, 5, 165, 45, 125, 85]

    /// How far out a member sits, as a share of the ellipse: 0.8 for the heaviest, 1 for the eighth.
    static func distanceFactor(rank: Int) -> Double {
        0.8 + 0.2 * Double(min(max(rank, 0), maxMembers - 1)) / Double(maxMembers - 1)
    }

    /// A member's face radius: bigger for more weight, relative to the heaviest.
    public static func nodeRadius(weight: Int, maxWeight: Int) -> Double {
        guard maxWeight > 0 else { return minNodeRadius }
        let share = Double(min(max(weight, 0), maxWeight)) / Double(maxWeight)
        return minNodeRadius + (maxNodeRadius - minNodeRadius) * share
    }

    /// The line from the middle to a member: 1.5 pt for the lightest, 5 pt for the heaviest.
    public static func spokeWidth(weight: Int, maxWeight: Int) -> Double {
        guard maxWeight > 0 else { return 1.5 }
        let share = Double(min(max(weight, 0), maxWeight)) / Double(maxWeight)
        return 1.5 + 3.5 * share
    }

    /// Friend-to-friend lines are thin.
    public static let edgeWidth = 1.0

    /// Places up to `maxMembers` members (heaviest first; equal weights keep the order given,
    /// which is the server's tie order) and the private bubble when `privateCount > 0`.
    /// The same input always gives the same layout.
    public static func layout(members input: [CircleLayoutInput], privateCount: Int,
                              width: Double, height: Double = preferredHeight) -> CircleLayoutResult {
        var seen = Set<String>()
        let unique = input.filter { seen.insert($0.id).inserted }
        let ordered = unique.enumerated().sorted { a, b in
            a.element.weight != b.element.weight ? a.element.weight > b.element.weight : a.offset < b.offset
        }.map(\.element).prefix(maxMembers)
        let maxWeight = ordered.map(\.weight).max() ?? 0
        let cx = width / 2, cy = height / 2
        let rx = max(0, width / 2 - maxNodeRadius - labelHalfWidth)
        let ry = max(0, height / 2 - maxNodeRadius - labelRoom)

        func point(slot: Int, factor: Double) -> CirclePoint {
            let a = slotAngles[slot] * .pi / 180
            return CirclePoint(x: cx + rx * factor * cos(a), y: cy + ry * factor * sin(a))
        }

        let members = ordered.enumerated().map { rank, member in
            CircleNodePlacement(id: member.id, center: point(slot: rank, factor: distanceFactor(rank: rank)),
                                radius: nodeRadius(weight: member.weight, maxWeight: maxWeight), rank: rank)
        }
        let bubble = privateCount > 0
            ? CircleNodePlacement(id: privateId, center: point(slot: members.count, factor: 1),
                                  radius: privateRadius, rank: -1)
            : nil
        return CircleLayoutResult(width: width, height: height,
                                  center: CircleNodePlacement(id: centerId, center: CirclePoint(x: cx, y: cy),
                                                              radius: centerRadius, rank: -1),
                                  members: members, privateBubble: bubble)
    }

    /// How far `p` is from the segment `a`–`b`.
    public static func distance(from p: CirclePoint, toSegment a: CirclePoint, _ b: CirclePoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return p.distance(to: a) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return p.distance(to: CirclePoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    /// The line a tap at `p` lands on: the nearest one within `tolerance`, or nil. A tap on a
    /// face is the face's, not a line's, so taps inside any node are ignored.
    public static func lineHit(at p: CirclePoint, lines: [(a: String, b: String)],
                               in layout: CircleLayoutResult, tolerance: Double = 14) -> (a: String, b: String)? {
        let nodes = [layout.center] + layout.members + (layout.privateBubble.map { [$0] } ?? [])
        if nodes.contains(where: { p.distance(to: $0.center) <= $0.radius }) { return nil }
        var best: (line: (a: String, b: String), distance: Double)?
        for line in lines {
            guard let a = layout.placement(for: line.a), let b = layout.placement(for: line.b) else { continue }
            let d = distance(from: p, toSegment: a.center, b.center)
            if d <= tolerance, d < (best?.distance ?? .infinity) { best = (line, d) }
        }
        return best?.line
    }
}
