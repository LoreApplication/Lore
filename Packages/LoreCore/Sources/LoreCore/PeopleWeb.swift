import Foundation

// Profile v2's People tab as a layered web (Noah's "Web-8", "Web-40", "Web-Friend" and "Web-XL"
// mockups, Dec 17). The profile's person sits in the middle with three rings around them: inner
// for 5+ nights together, middle for 2–4, outer for 1. A face grows with nights together. Past 12
// on the outer ring it collapses into "+N", which opens the list (PeopleList.swift).
//
// Your own web also has a private account you don't follow (a solid lock) and people not on Lore
// yet (a dashed face with an outlined lock, always on the outer ring). A friend's web has Lore
// users only, and the private ones are one locked "+3 private" bubble.
//
// Pure geometry: the same people always land in the same places, and tests check nothing overlaps.

// MARK: - Rings

public enum PeopleRing: Int, CaseIterable, Comparable, Sendable {
    case inner = 0, middle, outer

    public static func < (a: PeopleRing, b: PeopleRing) -> Bool { a.rawValue < b.rawValue }

    /// 5+ nights: inner. 2–4: middle. 1 (or fewer): outer. One night is enough to appear.
    public static func forNights(_ nights: Int) -> PeopleRing {
        if nights >= 5 { return .inner }
        if nights >= 2 { return .middle }
        return .outer
    }
}

extension PeopleRow {
    /// Someone not on Lore is always on the outer ring; everyone else by nights together.
    public var ring: PeopleRing {
        kind == .notOnLore ? .outer : PeopleRing.forNights(nightsTogether)
    }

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
    public static let minDiameter = 22.5
    public static let maxDiameter = 50.0
    /// Someone you follow with no nights together yet: 20 + 2.5 × 0.
    public static let noNightsDiameter = 20.0
    /// A dashed face (not on Lore): room for its initial.
    public static let notOnLoreDiameter = 28.0
    /// "+N" and "+3 private".
    public static let bubbleDiameter = 32.0
    /// The lock on a face.
    public static let badgeDiameter = 16.0
    /// Room a first name takes under a face, side to side.
    public static let labelWidth = 48.0
    /// Room under the square for the names under the lowest faces.
    public static let labelRoom = 28.0
    /// The outer ring holds this many before it collapses into "+N".
    public static let outerRingLimit = 12
    /// Faces left on a collapsed outer ring, beside "+N".
    public static let outerFacesWhenCollapsed = 10
    /// Where each ring's first face goes (degrees, 0 = right, y down so -90 is up), as drawn.
    /// The middle and outer rings turn from there when a name would land on a face (`clearStart`).
    public static let startAngles: [Double] = [-35, -100, -57]

    /// A face's diameter at the reference width: 20 + 2.5 per night, from 22.5 for one night to 50
    /// at 12 or more; 20 for someone you follow with no nights yet. A dashed face (not on Lore) is 28.
    public static func diameter(nights: Int, kind: PeopleRowKind = .lore) -> Double {
        if kind == .notOnLore { return notOnLoreDiameter }
        if nights <= 0 { return noNightsDiameter }
        return min(maxDiameter, max(minDiameter, 20 + 2.5 * Double(max(1, nights))))
    }

    /// The web's order: ring (inner first), then the list's order (nights, latest night, name),
    /// with Lore before not on Lore; people you follow with no nights last. Each person once.
    public static func ordered(_ people: [PeopleRow]) -> [PeopleRow] {
        let ranked = PeopleList.ranked(people, keepsNoNights: true)
        let index = Dictionary(ranked.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return ranked.sorted { a, b in
            if a.ring != b.ring { return a.ring < b.ring }
            if a.nightsTogether != b.nightsTogether { return a.nightsTogether > b.nightsTogether }
            let na = a.kind == .notOnLore, nb = b.kind == .notOnLore
            if na != nb { return !na }
            return (index[a.id] ?? 0) < (index[b.id] ?? 0)
        }
    }

    /// Where every face and bubble goes in a `width`-wide square.
    public static func layout(people input: [PeopleRow], privateCount: Int = 0, width: Double) -> PeopleWebLayout {
        let side = width.isFinite ? min(max(width, 0), 440) : 0
        let scale = side / referenceSide
        let centre = CirclePoint(x: side / 2, y: side / 2)
        let radii = ringRadii.map { $0 * scale }
        let people = ordered(input)

        func point(_ ring: PeopleRing, angle: Double) -> CirclePoint {
            let a = angle * .pi / 180, r = radii[ring.rawValue]
            return CirclePoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
        }

        func spot(_ p: PeopleRow, at center: CirclePoint) -> PeopleWebSpot {
            PeopleWebSpot(center: center, diameter: diameter(nights: p.nightsTogether, kind: p.kind) * scale,
                          locked: p.isLocked, lines: p.kind == .notOnLore ? 2 : 1, scale: scale)
        }

        var nodes: [PeopleWebNode] = []
        var bubbles: [PeopleWebBubble] = []
        var hidden: [String] = []
        // The faces placed so far, with the names under them.
        var spots: [PeopleWebSpot] = []

        // Inner and middle: as many as fit side by side with their names; the rest join "+N".
        for ring in [PeopleRing.inner, .middle] {
            let all = people.filter { $0.ring == ring }
            let widest = all.map { diameter(nights: $0.nightsTogether, kind: $0.kind) }.max() ?? 0
            // At the reference size: the scale cancels out, and a zero width (a layout pass
            // before the view has a size) divided 0 by 0, and Int(NaN) crashed the People tab.
            let slot = max(widest, labelWidth) + 6
            let capacity = max(1, Int((2 * .pi * ringRadii[ring.rawValue]) / slot))
            let shown = Array(all.prefix(capacity))
            hidden += all.dropFirst(capacity).map(\.id)
            let step = 360 / Double(max(shown.count, 1))
            let start = clearStart(ring, step: step, placed: spots, scale: scale) { start in
                shown.enumerated().map { i, p in
                    spot(p, at: point(ring, angle: start + step * Double(i)))
                }
            }
            for (i, p) in shown.enumerated() {
                let at = point(ring, angle: start + step * Double(i))
                spots.append(spot(p, at: at))
                nodes.append(PeopleWebNode(id: p.id, ring: ring, center: at,
                                           diameter: diameter(nights: p.nightsTogether, kind: p.kind) * scale,
                                           showsLabel: true))
            }
        }

        // Outer: up to 12 places (the private bubble takes one). Past that, 10 faces without
        // names and "+N" on top.
        let outer = people.filter { $0.ring == .outer }
        let privateSlot = privateCount > 0 ? 1 : 0
        let collapsed = outer.count + privateSlot > outerRingLimit
        let shownOuter = collapsed ? Array(outer.prefix(outerFacesWhenCollapsed)) : outer
        hidden += outer.dropFirst(shownOuter.count).map(\.id)
        let moreCount = hidden.count
        var slots: [PeopleRow?] = moreCount > 0 ? [nil] : []   // nil: "+N"
        slots += shownOuter.map { Optional($0) }
        let outerStep = 360 / Double(max(slots.count + privateSlot, 1))
        // "+N" stays on top; without it the ring turns clear of the middle one's names.
        let outerStart = moreCount > 0 ? -90 : clearStart(.outer, step: outerStep, placed: spots, scale: scale) { start in
            var ring = shownOuter.enumerated().map { i, p in
                spot(p, at: point(.outer, angle: start + outerStep * Double(i)))
            }
            if privateSlot == 1 {
                let at = point(.outer, angle: start + outerStep * Double(shownOuter.count))
                ring.append(PeopleWebSpot(center: at, diameter: bubbleDiameter * scale, locked: true, lines: 1,
                                          scale: scale))
            }
            return ring
        }
        for (i, slot) in slots.enumerated() {
            let at = point(.outer, angle: outerStart + outerStep * Double(i))
            if let p = slot {
                nodes.append(PeopleWebNode(id: p.id, ring: .outer, center: at,
                                           diameter: diameter(nights: p.nightsTogether, kind: p.kind) * scale,
                                           showsLabel: !collapsed))
            } else {
                bubbles.append(PeopleWebBubble(kind: .more, count: moreCount, center: at,
                                               diameter: bubbleDiameter * scale))
            }
        }
        if privateSlot == 1 {
            let at = point(.outer, angle: outerStart + outerStep * Double(slots.count))
            bubbles.append(PeopleWebBubble(kind: .privateAccounts, count: privateCount, center: at,
                                           diameter: bubbleDiameter * scale))
        }

        return PeopleWebLayout(side: side, scale: scale, center: centre, centerDiameter: centerDiameter * scale,
                               ringRadii: radii, nodes: nodes, bubbles: bubbles, hiddenIds: hidden,
                               outerCount: outer.count, isOuterCollapsed: collapsed)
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

    /// The words are taken as 36 wide (most first names) and 13 a line.
    init(center: CirclePoint, diameter: Double, locked: Bool, lines: Int, scale: Double) {
        self.center = center
        radius = diameter / 2
        let drop = PeopleWeb.captionOffset(diameter: diameter, locked: locked, lines: lines, scale: scale)
        caption = CirclePoint(x: center.x, y: center.y + drop)
        halfWidth = 18 * scale
        halfHeight = (lines > 1 ? 13 : 6.5) * scale
    }

    /// The least room between either one's words and the other's face or words. Below 0: they touch.
    func room(to other: PeopleWebSpot) -> Double {
        let dx = abs(caption.x - other.caption.x) - halfWidth - other.halfWidth
        let dy = abs(caption.y - other.caption.y) - halfHeight - other.halfHeight
        return min(wordsRoom(to: other), other.wordsRoom(to: self), max(dx, dy))
    }

    /// From these words to the other one's face.
    private func wordsRoom(to other: PeopleWebSpot) -> Double {
        let dx = max(abs(other.center.x - caption.x) - halfWidth, 0)
        let dy = max(abs(other.center.y - caption.y) - halfHeight, 0)
        return (dx * dx + dy * dy).squareRoot() - other.radius
    }
}

/// One face on the web.
public struct PeopleWebNode: Equatable, Sendable {
    public let id: String
    public let ring: PeopleRing
    public let center: CirclePoint
    public let diameter: Double
    /// A first name under it (not on a collapsed outer ring).
    public let showsLabel: Bool
}

/// "+N" (opens the list) or a friend's "+3 private".
public struct PeopleWebBubble: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case more, privateAccounts }
    public let kind: Kind
    public let count: Int
    public let center: CirclePoint
    public let diameter: Double
}

/// The whole web: a square `side` wide, the middle, the faces, the bubbles, and who didn't fit
/// (they are in "+N" and in the list).
public struct PeopleWebLayout: Equatable, Sendable {
    public let side: Double
    public let scale: Double
    public let center: CirclePoint
    public let centerDiameter: Double
    public let ringRadii: [Double]
    public let nodes: [PeopleWebNode]
    public let bubbles: [PeopleWebBubble]
    public let hiddenIds: [String]
    /// Everyone on the outer ring, shown or not.
    public let outerCount: Int
    /// More than 12 on the outer ring: 10 faces without names, and "+N".
    public let isOuterCollapsed: Bool

    public var moreCount: Int { bubbles.first { $0.kind == .more }?.count ?? 0 }

    public func node(_ id: String) -> PeopleWebNode? { nodes.first { $0.id == id } }
}

// MARK: - Words

public enum PeopleWebCopy {
    /// Under the heading: what the rings mean, or how crowded the outer ring is, or the list's order.
    public static func subheading(isOwn: Bool, showsList: Bool, collapsedOuterCount: Int? = nil) -> String {
        if showsList { return "Closest first" }
        if let n = collapsedOuterCount { return "\(n) people on the outer ring" }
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

    /// "+18".
    public static func moreBubble(_ n: Int) -> String { "+\(n)" }

    /// "18 more people, opens the list".
    public static func moreLabel(_ n: Int) -> String {
        n == 1 ? "1 more person, opens the list" : "\(n) more people, opens the list"
    }

    /// Under the "+3" bubble.
    public static let privateBubbleCaption = "private"

    /// The card a tap on "+3 private" opens.
    public static func privateCardLine(_ n: Int) -> String {
        n == 1 ? "1 person here keeps their profile private" : "\(n) people here keep their profile private"
    }

    /// The key under the web; the lock's words only when a lock is on it.
    public static func legend(isOwn: Bool, hasLocks: Bool) -> [String] {
        var items = ["5+ nights", "2–4", "1"]
        if hasLocks { items.append(isOwn ? "Private / not on Lore" : "Private") }
        return items
    }

    public static let webTitle = "Web"
    public static let listTitle = "List"
    public static let toggleLabel = "Show people as"
}
