import Foundation

// The bottom nav, "Orbit" (nav round 2, picked by Noah and Ben on Dec 19): the tabs are planets on
// one dashed arc, the tab you're on fills in and has a small moon going around it, and Log a night
// is a glowing sun in the middle that sends out two soft rings when tapped. The numbers here are
// the mockup's (nav-round2 template.html, `.ob`, `.obt`, `.moon`, `.sun`, `.wave`) on its 393 pt
// phone. The app draws them (LoreApp/Facelift/OrbitNav.swift); this file holds what can be tested
// without a screen: which planets the bar has, what they say, where they sit and how they move.

/// One planet: a tab, what's written under it and what VoiceOver says.
public struct OrbitPlanet: Equatable, Sendable {
    public let tab: MainTab
    /// The word under the planet, lowercase as written ("feed", "you"). Drawn in capitals.
    public let label: String
    /// What VoiceOver reads ("Feed", "Profile").
    public let accessibilityLabel: String
    /// The UI tests find the tabs by these. The same as the bar before Orbit.
    public let identifier: String
    /// The SF Symbol drawn on the planet, or nil for Profile, which shows your initial.
    public let symbol: String?
    /// The planet has a dot: Activity with something new, or you with follow requests waiting
    /// (the mockup's `.ndot`).
    public let hasDot: Bool
}

/// A point in the nav, in points, from its top-left corner.
public struct OrbitPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// One of the rings the sun sends out when tapped.
public struct OrbitRing: Equatable, Sendable {
    /// Seconds after the tap.
    public let delay: Double
    public let duration: Double
    /// The ring's size at the end, as a multiple of the sun's.
    public let endScale: Double
    public let startOpacity: Double
}

/// The plus on the sun turning over once, like a coin, when tapped: one turn around its upright
/// axis on a spring that goes a little past and settles.
public struct OrbitFlip: Equatable, Sendable {
    /// How far each tap turns it.
    public let degrees: Double
    /// The spring's (SwiftUI's `response` and `dampingFraction`).
    public let response: Double
    public let damping: Double

    /// How far past `degrees` the spring goes before it settles.
    public var overshootDegrees: Double {
        guard damping > 0, damping < 1 else { return 0 }
        return degrees * exp(-damping * .pi / (1 - damping * damping).squareRoot())
    }

    /// Seconds until it's furthest past: the turn is made by then.
    public var peakTime: Double {
        guard damping > 0, damping < 1 else { return response }
        return response / 2 / (1 - damping * damping).squareRoot()
    }
}

public enum OrbitNav {
    // MARK: Sizes (the mockup's)

    /// The mockup's phone width. Planets keep their place along the arc on other widths.
    public static let referenceWidth = 393.0
    /// The nav's height on the mockup's phone, from the top of its fade to the screen's bottom
    /// edge, of which `referenceBottomInset` is the home indicator's safe area.
    public static let referenceHeight = 150.0
    public static let referenceBottomInset = 34.0
    /// The nav's height above the bottom safe area.
    public static var heightAboveSafeArea: Double { referenceHeight - referenceBottomInset }

    /// The dashed arc: half an ellipse from `arcInset` in from each side, centred `arcCenterY`
    /// from the top and `arcRadiusY` tall (`M24.5 85A172 54 0 0 1 368.5 85`).
    public static let arcInset = 24.5
    public static let arcCenterY = 85.0
    public static let arcRadiusY = 54.0
    public static let arcLineWidth = 1.5
    /// The dash and the gap, with round caps (`stroke-dasharray="1.5 6"`).
    public static let arcDash = [1.5, 6.0]

    /// A planet's diameter. Also its tap target's smallest side, so it is never under 44.
    public static let planetDiameter = 44.0
    /// A planet's button: 66 wide, from 24 above the planet's centre down past its label.
    public static let planetButtonWidth = 66.0
    public static let planetButtonTopAboveCenter = 24.0
    /// From the bottom of a planet to the top of its label.
    public static let labelGap = 9.0
    /// The label's size at the standard text size (DM Mono Medium, tracked 0.1 em, capitals).
    public static let labelSize = 10.0
    public static let labelTracking = 0.1

    /// The sun: 74 across, its top 48 from the nav's top, with a 9 pt halo.
    public static let sunDiameter = 74.0
    public static let sunTop = 48.0
    public static var sunCenterY: Double { sunTop + sunDiameter / 2 }
    public static let sunHalo = 9.0
    /// Room kept under the sun on a phone with no home indicator, so it isn't cut off.
    public static let sunBottomClearance = 8.0

    /// The moon: a 10 pt pastel dot 29 pt from its planet's centre.
    public static let moonDiameter = 10.0
    public static let moonOrbitRadius = 29.0
    /// One turn takes 14 s, starting up and to the right (-40°, clockwise from 3 o'clock).
    public static let moonPeriod = 14.0
    public static let moonStartAngle = -40.0

    // MARK: Planets

    /// The planets for `nav`'s bar, left to right. The sun sits between the two halves.
    public static func planets(for nav: MainNav, activityUnread: Bool = false,
                               followRequests: Int = 0) -> [OrbitPlanet] {
        nav.tabs.map { planet(for: $0, activityUnread: activityUnread, followRequests: followRequests) }
    }

    /// Profile's VoiceOver label: "Profile", or "Profile, 1 follow request" while its dot shows
    /// (the mockup's `PROFILE_VO`).
    public static func profileAccessibilityLabel(followRequests: Int) -> String {
        guard followRequests > 0 else { return "Profile" }
        return "Profile, \(followRequests) follow \(followRequests == 1 ? "request" : "requests")"
    }

    public static func planet(for tab: MainTab, activityUnread: Bool = false,
                              followRequests: Int = 0) -> OrbitPlanet {
        let id = "tab.\(tab.rawValue)"
        switch tab {
        case .feed:
            return OrbitPlanet(tab: tab, label: "feed", accessibilityLabel: "Feed", identifier: id,
                               symbol: "text.below.photo", hasDot: false)
        case .explore:
            return OrbitPlanet(tab: tab, label: "explore", accessibilityLabel: "Explore", identifier: id,
                               symbol: "map", hasDot: false)
        case .lists:
            return OrbitPlanet(tab: tab, label: "lists", accessibilityLabel: "Lists", identifier: id,
                               symbol: "bookmark", hasDot: false)
        case .activity:
            return OrbitPlanet(tab: tab, label: "activity",
                               accessibilityLabel: activityUnread ? "Activity, new activity" : "Activity",
                               identifier: id, symbol: "bell", hasDot: activityUnread)
        case .profile:
            // "you" under your initial; VoiceOver keeps the tab's name.
            return OrbitPlanet(tab: tab, label: "you",
                               accessibilityLabel: profileAccessibilityLabel(followRequests: followRequests),
                               identifier: id, symbol: nil, hasDot: followRequests > 0)
        }
    }

    /// The planet that's filled in (with the moon) while `tab` is on screen: `tab`'s own, or the
    /// one `nav` sends it to (Activity with Profile v2 is on Feed). Nil if neither is on the bar.
    public static func selectedIndex(for tab: MainTab, in nav: MainNav) -> Int? {
        nav.tabs.firstIndex(of: nav.resolve(tab))
    }

    /// The text written under Profile's planet: your initial, or "" (the planet then shows a
    /// person symbol).
    public static func initial(for username: String) -> String {
        FaceInitial.of(username)
    }

    // MARK: Where things sit

    /// The arc's horizontal radius on a screen `width` wide.
    public static func arcRadiusX(width: Double) -> Double { max(0, width / 2 - arcInset) }

    /// The arc's height `y` at `x`, on a screen `width` wide.
    public static func arcY(x: Double, width: Double) -> Double {
        let rx = arcRadiusX(width: width)
        guard rx > 0 else { return arcCenterY }
        let f = min(1, abs(x - width / 2) / rx)
        return arcCenterY - arcRadiusY * (1 - f * f).squareRoot()
    }

    /// The mockup's two places a side, as a share of the arc's horizontal radius: Feed and you at
    /// x = 44 and 349, Explore and Lists at 118 and 275, on a 393 pt phone.
    public static let outerShare = 152.5 / 172
    public static let innerShare = 78.5 / 172

    /// Where `count` planets sit along the arc, left to right, as a share of its horizontal
    /// radius (-1 is its left end). Four are the mockup's; the bar before Profile v2 had two
    /// (Feed and Profile), which take the outer places. The first half go left of the sun.
    public static func shares(count: Int) -> [Double] {
        guard count > 0 else { return [] }
        if count == 4 { return [-outerShare, -innerShare, innerShare, outerShare] }
        let left = (count + 1) / 2
        let right = count - left
        func side(_ n: Int) -> [Double] {
            guard n > 1 else { return n == 1 ? [outerShare] : [] }
            return (0..<n).map { i in outerShare - (outerShare - innerShare) * Double(i) / Double(n - 1) }
        }
        return side(left).map { -$0 } + side(right).reversed()
    }

    /// The planets' centres on a screen `width` wide, left to right.
    public static func planetCenters(count: Int, width: Double) -> [OrbitPoint] {
        let rx = arcRadiusX(width: width)
        return shares(count: count).map { share in
            let x = width / 2 + share * rx
            return OrbitPoint(x: x, y: arcY(x: x, width: width))
        }
    }

    /// The sun's centre on a screen `width` wide.
    public static func sunCenter(width: Double) -> OrbitPoint { OrbitPoint(x: width / 2, y: sunCenterY) }

    /// How far the sun's centre is above the screen's bottom edge, open or folded: where Log a
    /// night's opening starts, so it flies out of the sun you tapped.
    public static func sunCenterFromBottom(bottomInset: Double, collapsed: Bool) -> Double {
        let drop = collapsed ? OrbitCollapse.collapsedSunDrop : 0
        return max(0, bottomInset) + extraBottomPadding(bottomInset: bottomInset)
            + heightAboveSafeArea - sunCenterY - drop
    }

    /// The top of every label. In the mockup each label hung under its own planet, so the inner
    /// two sat 23 pt above the outer two and the row read as two lines. They now share one line,
    /// under the lowest planets.
    public static func labelTop(count: Int, width: Double) -> Double {
        let lowest = planetCenters(count: count, width: width).map(\.y).max() ?? arcCenterY
        return lowest + planetDiameter / 2 + labelGap
    }

    /// Extra room under the nav on a phone whose bottom safe area is `bottomInset` tall, so the
    /// sun keeps `sunBottomClearance` from the screen's edge (a phone with a Home button has none).
    public static func extraBottomPadding(bottomInset: Double) -> Double {
        let sunBottom = sunTop + sunDiameter + sunBottomClearance
        return max(0, sunBottom - heightAboveSafeArea - max(0, bottomInset))
    }

    // MARK: Motion

    /// The moon's angle in degrees, `elapsed` seconds after it started: one turn every
    /// `moonPeriod`. With Reduce Motion it stays at its starting place.
    public static func moonAngle(elapsed: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion, elapsed.isFinite, elapsed > 0 else { return moonStartAngle }
        let turns = (elapsed / moonPeriod).truncatingRemainder(dividingBy: 1)
        return moonStartAngle + 360 * turns
    }

    /// The moon's centre relative to its planet's, at `angle` degrees (screen coordinates: y down).
    public static func moonOffset(angle: Double) -> OrbitPoint {
        let r = angle * .pi / 180
        return OrbitPoint(x: moonOrbitRadius * cos(r), y: moonOrbitRadius * sin(r))
    }

    /// Whether the moon goes around at all.
    public static func moonMoves(reduceMotion: Bool) -> Bool { !reduceMotion }

    /// The rings a tap on the sun sends out: two, the second 0.18 s after the first, each
    /// growing to 2.3 times the sun and fading out over 0.9 s. With Reduce Motion, none: the
    /// sun only brightens for a moment, and Log a night opens either way.
    public static func sunRings(reduceMotion: Bool) -> [OrbitRing] {
        guard !reduceMotion else { return [] }
        return [0.0, 0.18].map { OrbitRing(delay: $0, duration: 0.9, endScale: 2.3, startOpacity: 0.8) }
    }

    /// The plus's coin flip on a tap (Noah and Ben, Dec 22), over the rings and the sun's dip, which
    /// stay as they are. Only the plus turns: the sun isn't a coin. Half a turn, which lands on the
    /// same plus: a whole one that fast read as a flicker. Nil with Reduce Motion.
    public static func plusFlip(reduceMotion: Bool) -> OrbitFlip? {
        reduceMotion ? nil : OrbitFlip(degrees: 180, response: 0.45, damping: 0.86)
    }

    /// How far a planet dips when tapped (`pop2`), and the sun (`flare`). 1 with Reduce Motion.
    public static func planetPressScale(reduceMotion: Bool) -> Double { reduceMotion ? 1 : 0.84 }
    public static func sunPressScale(reduceMotion: Bool) -> Double { reduceMotion ? 1 : 0.88 }

    // MARK: The fade behind it

    /// The fade from the page above into the nav, as (location 0 to 1 down the nav, the page
    /// color's opacity): clear at the top, 82% at 32%, solid from 62%, so labels never sit on a
    /// photo. With Reduce Transparency it is solid 12 pt down.
    public static func scrimStops(reduceTransparency: Bool, height: Double = referenceHeight) -> [(location: Double, opacity: Double)] {
        if reduceTransparency {
            let solidAt = height > 0 ? min(1, 12 / height) : 0
            return [(0, 0), (solidAt, 1), (1, 1)]
        }
        return [(0, 0), (0.32, 0.82), (0.62, 1), (1, 1)]
    }
}
