import Foundation

// Profile v2's People tab as a layered web (Noah's "Web-8", "Web-40", "Web-Friend" and "Web-XL"
// mockups, Dec 17). The profile's person sits in the middle with up to three rings around them.
// Who you go out with most is closest and biggest, everyone else a little further out and a little
// smaller (Noah, Dec 29). It is all relative to your own people: no ring stands for a number of nights.
//
// Ben and Noah's picks (Dec 19, PeopleWebPicks.swift): the web holds your closest ~15
// (`PeopleWebDensity.maxFaces`); everyone else is behind "More", which opens the list. The web
// never says how many people that is. The rings turn slowly (`PeopleWebLayout.turned(at:)`), and
// names find a clear side of their face (`PeopleWebLabels`).
//
// Your own web also has a private account you don't follow (a solid lock) and people not on Lore
// yet (a dashed face with an outlined lock, placed and sized like everyone else). A friend's web has Lore
// users only, and the private ones are one locked "+3 private" bubble.
//
// Pure geometry: the same people always land in the same places, and tests check nothing overlaps.

// MARK: - Rings

public enum PeopleRing: Int, CaseIterable, Comparable, Sendable {
    case inner = 0, middle, outer

    public static func < (a: PeopleRing, b: PeopleRing) -> Bool { a.rawValue < b.rawValue }

    /// The ring someone this close belongs on (`PeopleWeb.closeness`), before a full ring spills outward.
    public static func forCloseness(_ closeness: Double) -> PeopleRing {
        if closeness >= innerFrom { return .inner }
        if closeness >= middleFrom { return .middle }
        return .outer
    }

    /// At least this share of the most nights: inner, then middle. Anyone below is on the outer ring.
    static let innerFrom = 0.6
    static let middleFrom = 0.25
}

extension PeopleRow {
    /// Someone you follow you haven't logged a night with yet (your own web): the outer ring,
    /// the smallest face, no See nights.
    public var hasNoNights: Bool { kind == .lore && nightsTogether == 0 }

    /// A private account or someone not on Lore: a lock on their face.
    public var isLocked: Bool { kind == .privateAccount || kind == .notOnLore }

    /// "Ben" from "Ben Wilson": the label under a face.
    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}

// MARK: - Layout

public enum PeopleWeb {
    /// The width the mockups draw the web at; everything scales from here.
    public static let referenceSide = 353.0
    public static let centerDiameter = 54.0
    /// Inner, middle and outer ring radii at the reference width.
    public static let ringRadii: [Double] = [68, 112, 150]
    /// How big a face gets on each ring, inner to outer. Small enough that faces on neighbouring
    /// rings (and "More" and "+3 private") never touch as the rings turn past each other.
    static let ringDiameters: [ClosedRange<Double>] = [38...48, 29...33, 24...27]
    public static var minDiameter: Double { ringDiameters[2].lowerBound }
    public static var maxDiameter: Double { ringDiameters[0].upperBound }
    /// Someone you follow with no nights together yet: the smallest face.
    public static let noNightsDiameter = 20.0
    /// "+N" and "+3 private".
    public static let bubbleDiameter = 32.0
    /// The lock on a face.
    public static let badgeDiameter = 16.0
    /// Room a first name takes under a face, side to side.
    public static let labelWidth = 48.0
    /// Room under the square for the names under the lowest faces.
    public static let labelRoom = 28.0
    /// Where each ring's first face goes (degrees, 0 = right, y down so -90 is up), as drawn.
    /// The middle and outer rings turn from there when a name would land on a face (`clearStart`).
    public static let startAngles: [Double] = [-35, -100, -57]

    /// How close someone is: their nights together against the most nights with any one person on
    /// the web, 0 to 1. 1 is who you go out with most, 0 someone with no nights yet.
    public static func closeness(nights: Int, most: Int) -> Double {
        guard nights > 0, most > 0 else { return 0 }
        return min(1, Double(nights) / Double(most))
    }

    /// A face's diameter at the reference width. It grows with closeness inside its ring's range, so
    /// a closer person is never smaller. The same for a dashed face (not on Lore) as for any other.
    static func diameter(closeness: Double, ring: PeopleRing) -> Double {
        guard closeness > 0 else { return noNightsDiameter }
        let from = [PeopleRing.innerFrom, PeopleRing.middleFrom, 0][ring.rawValue]
        let to = [1, PeopleRing.innerFrom, PeopleRing.middleFrom][ring.rawValue]
        let t = min(1, max(0, (closeness - from) / (to - from)))
        let range = ringDiameters[ring.rawValue]
        return range.lowerBound + (range.upperBound - range.lowerBound) * t
    }

    /// The web's order: most nights first, Lore before not on Lore, then the list's order (latest
    /// night, name); people you follow with no nights last. Each person once.
    public static func ordered(_ people: [PeopleRow]) -> [PeopleRow] {
        let ranked = PeopleList.ranked(people, keepsNoNights: true)
        let index = Dictionary(ranked.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return ranked.sorted { a, b in
            if a.nightsTogether != b.nightsTogether { return a.nightsTogether > b.nightsTogether }
            let na = a.kind == .notOnLore, nb = b.kind == .notOnLore
            if na != nb { return !na }
            return (index[a.id] ?? 0) < (index[b.id] ?? 0)
        }
    }

    /// How many fit on a ring of `radius` side by side with their names, at the reference size.
    /// (Never from the drawn size: a zero width, a layout pass before the view has a size, divided
    /// 0 by 0, and Int(NaN) crashed the People tab.)
    static func capacity(radius: Double, widest: Double) -> Int {
        max(1, Int((2 * .pi * radius) / (max(widest, labelWidth) + 6)))
    }

    static func capacities(_ radii: [Double]) -> [Int] { radii.map { capacity(radius: $0, widest: maxDiameter) } }

    /// The ring each person is on, for `nights` with the most first. Nil: no room, behind "More".
    ///
    /// People with the same nights share a ring: when theirs hasn't room for all of them, they go
    /// together to the next one out that has. Only when that would push someone off the web do they
    /// split, filling each ring before the next. Nobody is ever nearer than someone with more nights.
    static func assignRings(nights: [Int], room: [Int]) -> [PeopleRing?] {
        let most = nights.first ?? 0
        func assign(tiesTogether: Bool) -> [PeopleRing?] {
            var room = room, out: [PeopleRing?] = [], ring = 0, i = 0
            while i < nights.count {
                let end = nights[i...].firstIndex { $0 != nights[i] } ?? nights.count
                ring = max(ring, PeopleRing.forCloseness(closeness(nights: nights[i], most: most)).rawValue)
                if tiesTogether, let fits = (ring..<room.count).first(where: { room[$0] >= end - i }) { ring = fits }
                for _ in i..<end {
                    while ring < room.count - 1 && room[ring] <= 0 { ring += 1 }
                    out.append(room[ring] > 0 ? PeopleRing(rawValue: ring) : nil)
                    room[ring] -= 1
                }
                i = end
            }
            return out
        }
        let together = assign(tiesTogether: true)
        guard together.contains(where: { $0 == nil }) else { return together }
        let split = assign(tiesTogether: false)
        return split.filter { $0 == nil }.count < together.filter { $0 == nil }.count ? split : together
    }

    /// The ring each of these people is on, by key: whether someone moved closer. Anyone who isn't
    /// drawn is left out.
    static func rings(_ nights: [String: Int], tier: WebTier = .sky) -> [String: PeopleRing] {
        let people = nights.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(PeopleWebDensity.standard.maxFaces)
        let rings = assignRings(nights: people.map(\.value), room: capacities(tier == .orbit ? orbitRadii : ringRadii))
        return Dictionary(zip(people, rings).compactMap { p, ring in ring.map { (p.key, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Where every face and bubble goes in a `width`-wide square, before the rings turn.
    ///
    /// Your closest `density.maxFaces` (in `ordered`'s order) are drawn; the rest are behind "More"
    /// (`hiddenIds`), first on the outer ring. A full ring spills onto the next one out. A friend's
    /// private people are one "+3 private" bubble, last on the outer ring.
    public static func layout(people input: [PeopleRow], privateCount: Int = 0, width: Double,
                              density: PeopleWebDensity = .standard) -> PeopleWebLayout {
        let side = width.isFinite ? min(max(width, 0), 440) : 0
        return ringLayout(ordered(input), privateCount: privateCount, side: side, scale: side / referenceSide,
                          centre: CirclePoint(x: side / 2, y: side / 2), radii: ringRadii, density: density)
    }

    /// The web on its rings: your sky, and your orbit (`tier`, `height`), which is a little smaller.
    /// `radii` are at scale 1; `everyone` is in the web's order.
    static func ringLayout(_ everyone: [PeopleRow], privateCount: Int = 0, side: Double, scale: Double,
                           centre: CirclePoint, radii base: [Double], density: PeopleWebDensity,
                           tier: WebTier = .sky, height: Double? = nil) -> PeopleWebLayout {
        let radii = base.map { $0 * scale }
        let people = Array(everyone.prefix(density.maxFaces))
        let most = people.first?.nightsTogether ?? 0

        func point(_ ring: PeopleRing, angle: Double) -> CirclePoint {
            let a = angle * .pi / 180, r = radii[ring.rawValue]
            return CirclePoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
        }
        func size(_ p: PeopleRow, _ ring: PeopleRing) -> Double {
            diameter(closeness: closeness(nights: p.nightsTogether, most: most), ring: ring) * scale
        }

        // The outer ring keeps a place for the private bubble, and one for "More" when anyone is behind it.
        var room = capacities(base)
        if privateCount > 0 { room[2] -= 1 }
        let nights = people.map(\.nightsTogether)
        if everyone.count > people.count { room[2] -= 1 }
        var rings = assignRings(nights: nights, room: room)
        if everyone.count == people.count, rings.contains(where: { $0 == nil }) {
            room[2] -= 1
            rings = assignRings(nights: nights, room: room)
        }
        let hidden = zip(people, rings).filter { $0.1 == nil }.map { $0.0.id } + everyone.dropFirst(people.count).map(\.id)

        var nodes: [PeopleWebNode] = []
        var bubbles: [PeopleWebBubble] = []
        // The faces placed so far, with the names under them (#335: each ring turns from its start
        // until its names clear the rings inside it).
        var spots: [PeopleWebSpot] = []

        for ring in PeopleRing.allCases {
            let shown = zip(people, rings).filter { $0.1 == ring }.map { $0.0 }
            // On the outer ring: "More" first, at the top, then the faces, then the private bubble.
            let more = ring == .outer && !hidden.isEmpty ? 1 : 0
            let locked = ring == .outer && privateCount > 0 ? 1 : 0
            let step = 360 / Double(max(more + shown.count + locked, 1))
            func ringSpots(_ start: Double) -> [PeopleWebSpot] {
                var out = shown.enumerated().map { i, p in
                    PeopleWebSpot(center: point(ring, angle: start + step * Double(more + i)), diameter: size(p, ring),
                                  locked: p.isLocked, lines: p.kind == .notOnLore ? 2 : 1, scale: scale)
                }
                if locked == 1 {
                    out.append(PeopleWebSpot(center: point(ring, angle: start + step * Double(more + shown.count)),
                                             diameter: bubbleDiameter * scale, locked: true, lines: 1, scale: scale))
                }
                return out
            }
            // "More" stays on top; without it the ring turns clear of the names inside it.
            let start = more == 1 ? -90 : clearStart(ring, step: step, placed: spots, scale: scale, spots: ringSpots)
            spots += ringSpots(start)
            for (i, p) in shown.enumerated() {
                let angle = start + step * Double(more + i)
                nodes.append(PeopleWebNode(id: p.id, ring: ring, center: point(ring, angle: angle),
                                           diameter: size(p, ring), angle: angle))
            }
            if more == 1 {
                bubbles.append(PeopleWebBubble(kind: .more, count: hidden.count, center: point(ring, angle: start),
                                               diameter: bubbleDiameter * scale, angle: start))
            }
            if locked == 1 {
                let angle = start + step * Double(more + shown.count)
                bubbles.append(PeopleWebBubble(kind: .privateAccounts, count: privateCount, center: point(ring, angle: angle),
                                               diameter: bubbleDiameter * scale, angle: angle))
            }
        }

        return PeopleWebLayout(side: side, scale: scale, center: centre, centerDiameter: centerDiameter * scale,
                               ringRadii: radii, nodes: nodes, bubbles: bubbles, hiddenIds: hidden, tier: tier,
                               height: height)
    }

    /// Where a ring's first face goes: its place in `startAngles`, or turned on, 5 degrees at a time,
    /// until no name on the ring touches a face or a name on the rings inside it (or the turn with
    /// the most room, when the web is too full for that). The same people always land the same way.
    static func clearStart(_ ring: PeopleRing, step: Double, placed: [PeopleWebSpot], scale: Double,
                           spots: (Double) -> [PeopleWebSpot]) -> Double {
        let first = startAngles[ring.rawValue]
        guard !placed.isEmpty else { return first }
        var best = first
        var bestRoom = -Double.infinity
        for turn in stride(from: 0.0, to: step, by: 5.0) {
            var room = Double.infinity
            for spot in spots(first + turn) {
                for other in placed { room = min(room, spot.room(to: other)) }
            }
            if room >= 4 * scale { return first + turn }
            if room > bestRoom {
                bestRoom = room
                best = first + turn
            }
        }
        return best
    }

    /// Where a face's lock goes: on its lower right edge, as drawn.
    public static func badgeCenter(for node: PeopleWebNode, scale: Double = 1) -> CirclePoint {
        badgeCenter(center: node.center, diameter: node.diameter, scale: scale)
    }

    public static func badgeCenter(center: CirclePoint, diameter: Double, scale: Double = 1) -> CirclePoint {
        let offset = diameter / 2 * 0.72 + 3.5 * scale
        return CirclePoint(x: center.x + offset, y: center.y + offset)
    }

    /// While the web turns, a lock rides along its own ring just ahead of its face (70° past the
    /// line out from the middle, tipped a little outward), so it never swings into the next ring.
    /// Still: the lower right edge, as `badgeCenter(center:diameter:scale:)`.
    public static func badgeCenter(center: CirclePoint, diameter: Double, scale: Double = 1,
                                   webCenter: CirclePoint, turning: Bool) -> CirclePoint {
        guard turning else { return badgeCenter(center: center, diameter: diameter, scale: scale) }
        let reach = (diameter / 2 * 0.72 + 3.5 * scale) * Double(2).squareRoot()
        let out = atan2(center.y - webCenter.y, center.x - webCenter.x)
        let q = out + 70 * .pi / 180
        return CirclePoint(x: center.x + reach * cos(q), y: center.y + reach * sin(q))
    }

    /// From a face's middle down to the middle of the words under it: just below the face, or below
    /// its lock when it has one, so the lock never touches them. `lines`: 2 for a name with
    /// "Invite" under it.
    public static func captionOffset(diameter: Double, locked: Bool, lines: Int = 1, scale: Double = 1) -> Double {
        let half = (lines > 1 ? 13.5 : 7) * scale
        let underFace = diameter / 2 + 3 * scale + half
        guard locked else { return underFace }
        let badge = badgeCenter(center: CirclePoint(x: 0, y: 0), diameter: diameter, scale: scale)
        return max(underFace, badge.y + badgeDiameter / 2 * scale + scale + half)
    }
}

/// A face and the words under it, while the web is laid out: how near two of them come.
struct PeopleWebSpot {
    let center: CirclePoint
    let radius: Double
    let caption: CirclePoint
    let halfWidth: Double
    let halfHeight: Double
    /// The lock on it, where a still web has it.
    let lock: (center: CirclePoint, radius: Double)?

    /// The words are taken as 36 wide (most first names) and 13 a line.
    init(center: CirclePoint, diameter: Double, locked: Bool, lines: Int, scale: Double) {
        self.center = center
        radius = diameter / 2
        let drop = PeopleWeb.captionOffset(diameter: diameter, locked: locked, lines: lines, scale: scale)
        caption = CirclePoint(x: center.x, y: center.y + drop)
        halfWidth = 18 * scale
        halfHeight = (lines > 1 ? 13 : 6.5) * scale
        lock = locked ? (PeopleWeb.badgeCenter(center: center, diameter: diameter, scale: scale),
                         PeopleWeb.badgeDiameter / 2 * scale) : nil
    }

    /// The least room between either one's words or lock and the other's face, or their words. Below
    /// 0: they touch.
    func room(to other: PeopleWebSpot) -> Double {
        let dx = abs(caption.x - other.caption.x) - halfWidth - other.halfWidth
        let dy = abs(caption.y - other.caption.y) - halfHeight - other.halfHeight
        return min(wordsRoom(to: other), other.wordsRoom(to: self), max(dx, dy), lockRoom(to: other), other.lockRoom(to: self))
    }

    /// From these words to the other one's face.
    private func wordsRoom(to other: PeopleWebSpot) -> Double {
        let dx = max(abs(other.center.x - caption.x) - halfWidth, 0)
        let dy = max(abs(other.center.y - caption.y) - halfHeight, 0)
        return (dx * dx + dy * dy).squareRoot() - other.radius
    }

    /// From this lock to the other one's face.
    private func lockRoom(to other: PeopleWebSpot) -> Double {
        lock.map { $0.center.distance(to: other.center) - $0.radius - other.radius } ?? .infinity
    }
}

/// One face on the web.
public struct PeopleWebNode: Equatable, Sendable {
    public let id: String
    public let ring: PeopleRing
    public let center: CirclePoint
    public let diameter: Double
    /// Where on its ring it sits (degrees, 0 = right, y down), before or after the rings turn.
    public let angle: Double
    /// Every face has a name; `PeopleWebLabels` decides where it goes, or that it steps out for a
    /// moment when there's no room.
    public var showsLabel: Bool { true }
}

/// "More" (opens the list) or a friend's "+3 private".
public struct PeopleWebBubble: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case more, privateAccounts }
    public let kind: Kind
    /// How many are behind it. Read by VoiceOver for "+3 private" only: the web never shows how
    /// many people are behind "More".
    public let count: Int
    public let center: CirclePoint
    public let diameter: Double
    public let angle: Double
}

/// The whole web: a square `side` wide, the middle, the faces, the bubbles, and who didn't fit
/// (they are behind "More" and in the list).
public struct PeopleWebLayout: Equatable, Sendable {
    public let side: Double
    public let scale: Double
    public let center: CirclePoint
    public let centerDiameter: Double
    public let ringRadii: [Double]
    public let nodes: [PeopleWebNode]
    public let bubbles: [PeopleWebBubble]
    public let hiddenIds: [String]
    /// How big the web is (PeopleWebTiers.swift): your sky unless a smaller tier
    /// drew it. Decides how many rings show, the pair's shared line, and how fast faces turn.
    public var tier: WebTier = .sky
    /// The drawn height when it isn't the square plus room for names (the smaller tiers).
    public var height: Double? = nil
    /// The height it is drawn at: `height`, else the square plus room for the names.
    public var drawnHeight: Double { height ?? side + PeopleWeb.labelRoom * scale }

    public var moreCount: Int { bubbles.first { $0.kind == .more }?.count ?? 0 }
    public var hasMore: Bool { moreCount > 0 }

    /// The rings to draw: only the ones with someone on them. "More" and "+3 private" sit on the outer.
    public var visibleRings: [Int] {
        guard PeopleWeb.drawnRings(tier) > 0 else { return [] }
        var on = Set(nodes.map(\.ring.rawValue))
        if !bubbles.isEmpty { on.insert(PeopleRing.outer.rawValue) }
        return on.sorted()
    }

    public func node(_ id: String) -> PeopleWebNode? { nodes.first { $0.id == id } }

    /// The web `t` seconds into its slow turn (`PeopleWebOrbit`): every face and bubble moved
    /// round its own ring, clockwise. Sizes, rings and who's on it don't change.
    public func turned(at t: Double) -> PeopleWebLayout {
        // Two of you stays still: the pair and their line.
        guard t.isFinite, t > 0, tier != .twoOfYou else { return self }
        let turns = PeopleRing.allCases.map { ring -> (degrees: Double, cos: Double, sin: Double) in
            let a = PeopleWebOrbit.turn(ring: ring, tier: tier, at: t), rad = a * .pi / 180
            return (a, cos(rad), sin(rad))
        }
        // Round the middle, each at its own distance.
        func moved(_ ring: PeopleRing, _ from: CirclePoint, _ angle: Double) -> (CirclePoint, Double) {
            let turn = turns[ring.rawValue], dx = from.x - center.x, dy = from.y - center.y
            return (CirclePoint(x: center.x + dx * turn.cos - dy * turn.sin, y: center.y + dx * turn.sin + dy * turn.cos),
                    angle + turn.degrees)
        }
        let n = nodes.map { node -> PeopleWebNode in
            let (c, a) = moved(node.ring, node.center, node.angle)
            return PeopleWebNode(id: node.id, ring: node.ring, center: c, diameter: node.diameter, angle: a)
        }
        let b = bubbles.map { bubble -> PeopleWebBubble in
            let (c, a) = moved(.outer, bubble.center, bubble.angle)
            return PeopleWebBubble(kind: bubble.kind, count: bubble.count, center: c, diameter: bubble.diameter, angle: a)
        }
        return PeopleWebLayout(side: side, scale: scale, center: center, centerDiameter: centerDiameter,
                               ringRadii: ringRadii, nodes: n, bubbles: b, hiddenIds: hiddenIds, tier: tier,
                               height: height)
    }
}

// MARK: - Words

public enum PeopleWebCopy {
    /// Under the heading: what the rings mean, or the list's order. Never how many people there
    /// are (Ben and Noah, Dec 19: no number for the size of a web).
    public static func subheading(isOwn: Bool, showsList: Bool) -> String {
        if showsList { return "Closest first" }
        return isOwn ? "Closer means more nights together" : "Who they\u{2019}re tagged with"
    }

    /// Over the list at accessibility text sizes.
    public static let largeTextNote = "At this text size People opens as a list. The web is one tap away."

    /// "Dec 12" from "2026-12-12". Nil for anything else.
    public static func shortDate(_ stored: String?) -> String? {
        guard let stored else { return nil }
        let parts = stored.prefix(10).split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(names[month - 1]) \(day)"
    }

    /// The card a tap on a face opens.
    /// - Yours: "12 nights together · last: WV Holiday Bar Crawl" (or the date).
    /// - A private account: "Private account", nothing more.
    /// - Not on Lore: "Not on Lore yet · 3 nights", or "Not on Lore yet · invited".
    /// - Someone you follow with no nights yet: "No nights together yet".
    /// - On a friend's web: "7 nights with Ben"; you: "12 nights together".
    public static func cardLine(_ p: PeopleRow, isOwn: Bool, ownerFirstName: String) -> String {
        switch p.kind {
        case .privateAccount:
            return PeopleListCopy.privateTitle
        case .notOnLore:
            return p.invited ? "Not on Lore yet · invited" : "Not on Lore yet · \(PeopleListCopy.nights(p.nightsTogether))"
        case .you:
            return PeopleListCopy.nightsTogether(p.nightsTogether)
        case .lore:
            if p.nightsTogether == 0 { return PeopleListCopy.noNightsTogetherYet }
            guard isOwn else { return "\(PeopleListCopy.nights(p.nightsTogether)) with \(ownerFirstName)" }
            if let last = p.lastNightTitle ?? shortDate(p.lastNightAt) {
                return "\(PeopleListCopy.nightsTogether(p.nightsTogether)) · last: \(last)"
            }
            return PeopleListCopy.nightsTogether(p.nightsTogether)
        }
    }

    /// Under the bubble that opens the list. No number: the web never says how big it is.
    public static let moreCaption = "More"

    /// What VoiceOver reads for it.
    public static let moreLabel = "More people, opens the list"

    /// Under the "+3" bubble.
    public static let privateBubbleCaption = "private"

    /// The card a tap on "+3 private" opens.
    public static func privateCardLine(_ n: Int) -> String {
        n == 1 ? "1 person here keeps their profile private" : "\(n) people here keep their profile private"
    }

    public static let webTitle = "Web"
    public static let listTitle = "List"
    public static let toggleLabel = "Show people as"
}
