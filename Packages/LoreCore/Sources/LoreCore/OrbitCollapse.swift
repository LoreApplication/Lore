import Foundation

// The Orbit nav folds away as you scroll (#370; the nav round 2 mockups' collapsed nav). Scroll a
// main tab's page down and the planets fold into the sun: what's left is the sun (Log a night)
// and the planet of the tab you're on, small, side by side. Scroll back up, or reach the top,
// and it opens out again with a spring and a light tap. Reduce Motion: a plain fade. The sun is
// never hidden, and with VoiceOver the folded planet reads "Show all tabs" and opens it.
//
// Pure: the state machine and the numbers. The app draws it (OrbitNavBar.swift) and feeds it
// each page's scroll offset (RootView's `OrbitScrollProbe`).

/// Whether the nav is folded, from the page's scroll offset (points scrolled down from the top).
public struct OrbitCollapse: Equatable, Sendable {
    /// Within this of the top, the nav is always open.
    public static let topZone = 24.0
    /// Scrolled down this far in one go folds it...
    public static let collapseDistance = 44.0
    /// ...and back up this far opens it.
    public static let expandDistance = 28.0
    /// Moves smaller than this (a bounce, a re-layout) don't count as a direction.
    public static let jitter = 0.5

    public private(set) var isCollapsed = false
    /// The last offset seen, or nil before any (or after a tab change).
    public private(set) var lastOffset: Double?
    /// How far it has gone in the current direction: + down, - up.
    public private(set) var travel = 0.0

    public init() {}

    /// The page is at `offset`. True when that folded or opened the nav.
    @discardableResult
    public mutating func scrolled(to offset: Double) -> Bool {
        guard offset.isFinite else { return false }
        let was = isCollapsed
        if offset <= Self.topZone {
            lastOffset = offset
            travel = 0
            isCollapsed = false
            return was != isCollapsed
        }
        guard let last = lastOffset else {
            lastOffset = offset
            return false
        }
        let delta = offset - last
        // Tiny moves add up from the last counted point, so a slow scroll still counts.
        guard abs(delta) >= Self.jitter else { return false }
        lastOffset = offset
        if (delta > 0) != (travel > 0) || travel == 0 {
            travel = delta
        } else {
            travel += delta
        }
        if travel >= Self.collapseDistance {
            isCollapsed = true
        } else if travel <= -Self.expandDistance {
            isCollapsed = false
        }
        return was != isCollapsed
    }

    /// Open it now: the folded control was tapped (or activated with VoiceOver), or the tab
    /// changed. The next scroll starts counting afresh. True when it was folded.
    @discardableResult
    public mutating func expand() -> Bool {
        let was = isCollapsed
        isCollapsed = false
        travel = 0
        lastOffset = nil
        return was
    }

    // MARK: Motion

    /// How the fold animates.
    public enum Motion: Equatable, Sendable {
        /// The planets fly into the sun and back out on a spring.
        case spring(response: Double, dampingFraction: Double)
        /// Reduce Motion: a cross-fade, nothing moves.
        case fade(duration: Double)
    }

    public static func motion(reduceMotion: Bool) -> Motion {
        reduceMotion ? .fade(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.78)
    }

    /// The light tap plays when it opens out again, not when it folds (scrolling down is
    /// reading; a tap there would nag).
    public static func playsHaptic(nowCollapsed: Bool) -> Bool { !nowCollapsed }

    // MARK: Layout, folded

    /// The sun's size folded: still well over 44 pt.
    public static let collapsedSunScale = 0.72
    /// How far the sun drops when folded (toward the home indicator).
    public static let collapsedSunDrop = 14.0
    /// The gap between the folded sun and the tab's planet beside it.
    public static let collapsedGap = 12.0

    /// Where the sun's centre is, folded or not.
    public static func sunCenter(width: Double, collapsed: Bool) -> OrbitPoint {
        let c = OrbitNav.sunCenter(width: width)
        return collapsed ? OrbitPoint(x: c.x, y: c.y + collapsedSunDrop) : c
    }

    /// Where planet `index` goes. Open: on the arc. Folded: the tab you're on sits just left of
    /// the sun at full size (44 pt, still a tap target); every other planet goes into the sun.
    public static func planetCenter(index: Int, count: Int, selected: Int?, width: Double,
                                    collapsed: Bool) -> OrbitPoint {
        let open = OrbitNav.planetCenters(count: count, width: width)
        guard collapsed else { return open.indices.contains(index) ? open[index] : sunCenter(width: width, collapsed: false) }
        let sun = sunCenter(width: width, collapsed: true)
        guard index == selected else { return sun }
        let dx = OrbitNav.sunDiameter * collapsedSunScale / 2 + collapsedGap + OrbitNav.planetDiameter / 2
        return OrbitPoint(x: sun.x - dx, y: sun.y)
    }

    /// Whether the nav draws folded: only when a planet is filled in, so there is always a
    /// folded control to open the tabs again.
    public static func isFolded(collapsed: Bool, selected: Int?, count: Int) -> Bool {
        guard collapsed, let selected else { return false }
        return selected >= 0 && selected < count
    }

    /// Which planets are shown (and in VoiceOver): all of them open; folded, only the tab you're
    /// on. The sun always is.
    public static func shownPlanets(count: Int, selected: Int?, collapsed: Bool) -> [Int] {
        guard isFolded(collapsed: collapsed, selected: selected, count: count), let selected else {
            return Array(0..<max(0, count))
        }
        return [selected]
    }

    /// What VoiceOver reads for the folded planet: it opens every tab.
    public static func collapsedAccessibilityLabel(current: String?) -> String {
        guard let current, !current.isEmpty else { return "Show all tabs" }
        return "Show all tabs, \(current) selected"
    }
}
