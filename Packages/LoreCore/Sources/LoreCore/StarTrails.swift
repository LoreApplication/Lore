import Foundation

// First run's background (Noah's Dec 20 decision): star trails, the arcs a long exposure draws as
// the sky turns about its pole. The pole is you, the same point the earlier backdrops turned
// about. Every arc is drawn in one layer at `OnboardingBackdropSpec.maxStarOpacity`, so the text
// contrast rule there covers it. The app draws it in OnboardingBackdrop.swift.

/// One star's trail: an arc about the pole.
public struct StarTrail: Equatable, Sendable {
    /// Its distance from the pole, as a fraction of the reach (the pole to the furthest corner).
    public let radius: Double
    /// Where its star starts, in degrees clockwise from three o'clock.
    public let start: Double
    /// Its share of the arc's length: stars don't all leave the same one.
    public let share: Double
    /// Line width in points.
    public let width: Double
    /// 0 to 1, over the layer's own opacity.
    public let brightness: Double
}

public enum StarTrailsSpec {
    /// The pole: you, at the same point `StringsBackdropSpec` used.
    public static let poleX = StringsBackdropSpec.youX
    public static let poleY = StringsBackdropSpec.youY

    /// Trails before anyone lands. Each landed face adds one in color, up to `maxFaceTrails`.
    public static let skyTrails = 64
    public static let maxFaceTrails = 12

    /// The whole layer's opacity: no brighter than the stars were.
    public static let maxOpacity = OnboardingBackdropSpec.maxStarOpacity

    /// The arcs are already trails when the page opens, then keep growing slowly toward `longArc`.
    public static let shortArc = 16.0
    public static let longArc = 44.0
    /// Seconds for the growth to slow to about a third.
    public static let growth = 45.0
    /// The still frame's arc (Reduce Motion, tests, screenshots).
    public static let stillArc = 34.0
    /// Each success moment (Follow all, the inner ring) draws every trail a little longer.
    public static let pulseArc = 5.0
    public static let maxPulses = 4

    /// A new face's trail takes this long to draw.
    public static let faceDrawDuration = 0.9

    /// The arc's full length in degrees, `elapsed` seconds after the page opened. `growth` is first
    /// run's unless the main tabs pass their own (`TabSkySpec`).
    public static func arc(elapsed: Double, pulses: Int, still: Bool, growth: Double = growth) -> Double {
        let extra = Double(min(maxPulses, max(0, pulses))) * pulseArc
        if still { return stillArc + extra }
        let t = max(0, elapsed.isFinite ? elapsed : 0)
        return longArc - (longArc - shortArc) * exp(-t / growth) + extra
    }

    /// How far the whole sky has turned, in degrees, at first run's rate unless the main tabs pass
    /// their own (`TabSkySpec`).
    public static func turn(elapsed: Double, still: Bool,
                            degreesPerSecond: Double = OnboardingBackdropSpec.driftDegreesPerSecond) -> Double {
        still || !elapsed.isFinite ? 0 : max(0, elapsed) * degreesPerSecond
    }

    /// The sky's trails: the same every time, spread evenly over the disc (so the middle isn't
    /// crowded) and never close enough to the pole to be a dot.
    public static func trails(count: Int = skyTrails, seed: UInt64 = 1220) -> [StarTrail] {
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        let n = max(0, count)
        return (0..<n).map { i in
            // One trail per ring of equal area, a little off its middle.
            let spot = (Double(i) + 0.2 + 0.6 * next()) / Double(max(1, n))
            return StarTrail(radius: 0.08 + 0.92 * spot.squareRoot(), start: next() * 360,
                             share: 0.45 + 0.55 * next(), width: 0.7 + 0.9 * next(), brightness: 0.35 + 0.55 * next())
        }
    }

    public static func faceTrailCount(landedFaces: Int) -> Int { min(maxFaceTrails, max(0, landedFaces)) }

    /// Face `index`'s trail, in color: around you by the golden angle, a little further out each
    /// time, so an old one never moves when a new face lands.
    public static func faceTrail(_ index: Int) -> StarTrail {
        let i = max(0, index)
        return StarTrail(radius: 0.2 + 0.045 * Double(i % maxFaceTrails),
                         start: (-90 + Double(i) * 137.5).truncatingRemainder(dividingBy: 360),
                         share: 1, width: 2, brightness: 1)
    }

    /// How much of a face's trail is drawn, `life` seconds after it landed.
    public static func faceDraw(life: Double, still: Bool) -> Double {
        still ? 1 : StringsBackdropSpec.easeOut(life / faceDrawDuration)
    }

    /// The pole to the furthest corner of a `width` by `height` page: the trail at radius 1.
    public static func reach(width: Double, height: Double) -> Double {
        let dx = max(poleX, 1 - poleX) * max(0, width), dy = max(poleY, 1 - poleY) * max(0, height)
        return (dx * dx + dy * dy).squareRoot()
    }
}

// MARK: - The same sky behind the main tabs

/// Star trails behind Feed, Explore's sheet and Profile. One sky, the size of the screen:
/// each place that shows it is a window onto it, so it doesn't start over from tab to tab.
///
/// Text rule: `Palette.text` reads at 4.5:1 or better straight on the brightest trail. Quieter inks
/// (secondary, accent) don't, so they sit on the first-run scrim
/// (`OnboardingBackdropSpec.scrimOpacity`). `TabSkyTests` checks both, on every tab, in both modes.
public enum TabSkySpec {
    /// Trails in color before you follow anyone, so a new account's sky isn't bare. Each person
    /// you follow adds one, up to `StarTrailsSpec.maxFaceTrails`.
    public static let restingFaces = 3

    /// `following` is nil until it has loaded.
    public static func landedFaces(following: Int?) -> Int {
        min(StarTrailsSpec.maxFaceTrails, restingFaces + max(0, min(following ?? 0, StarTrailsSpec.maxFaceTrails)))
    }

    /// The trails' opacity on `tab`, never over first run's. Light is lower than dark: dark lines on
    /// white read as heavier. Explore is the faintest, since its sheet is the densest with words.
    /// Activity and Lists have no sky: their pages are plain.
    public static func opacity(on tab: MainTab, dark: Bool) -> Double {
        switch tab {
        case .feed: return dark ? 0.30 : 0.24
        case .profile: return dark ? 0.28 : 0.22
        case .explore: return dark ? 0.24 : 0.18
        case .activity, .lists: return 0
        }
    }

    /// Half first run's 30: the trails move about a point or two a frame at most, and these screens
    /// stay open for longer.
    public static let framesPerSecond = 15.0

    /// The tab sky moves at twice first run's speed: it turns at 0.5 degrees a second (first run:
    /// 0.25), and its arcs grow with half the time constant (first run: 45 seconds).
    public static let driftDegreesPerSecond = 0.5
    public static let growth = 22.5

    /// `StarTrailsSpec.turn` at the tab sky's rate.
    public static func turn(elapsed: Double, still: Bool) -> Double {
        StarTrailsSpec.turn(elapsed: elapsed, still: still, degreesPerSecond: driftDegreesPerSecond)
    }

    /// `StarTrailsSpec.arc` at the tab sky's growth.
    public static func arc(elapsed: Double, pulses: Int, still: Bool) -> Double {
        StarTrailsSpec.arc(elapsed: elapsed, pulses: pulses, still: still, growth: growth)
    }

    /// The trails fade out between these shares of the screen's height, so nothing runs behind the
    /// Orbit nav's planets and labels.
    public static let fadeStart = 0.80
    public static let fadeEnd = 0.92

    /// 1 above the fade, 0 below it, at `y` (a share of the screen's height).
    public static func strength(atHeight y: Double) -> Double {
        min(1, max(0, (fadeEnd - y) / (fadeEnd - fadeStart)))
    }

    /// Increase Contrast asks for plain grounds: no sky.
    public static func isShown(increasedContrast: Bool) -> Bool { !increasedContrast }

    /// A still frame only with Reduce Motion. The sky keeps moving in Low Power Mode: `lowPower`
    /// changes nothing, and is here so that rule is tested.
    public static func isStill(reduceMotion: Bool, lowPower: Bool = false) -> Bool { reduceMotion }

    /// The brightest pixel a trail in `ink` makes on `tab`'s page.
    public static func brightestPixel(ink: UInt32, background: UInt32, on tab: MainTab, dark: Bool) -> UInt32 {
        OnboardingBackdropSpec.blend(ink, over: background, alpha: opacity(on: tab, dark: dark))
    }

    /// The same pixel under the scrim that quieter text sits on.
    public static func scrimmedPixel(ink: UInt32, background: UInt32, on tab: MainTab, dark: Bool) -> UInt32 {
        OnboardingBackdropSpec.blend(background, over: brightestPixel(ink: ink, background: background, on: tab, dark: dark),
                                     alpha: OnboardingBackdropSpec.scrimOpacity)
    }
}

// MARK: - Faces flying in from the list

/// "Already on Lore": following someone lifts their face off the list and lands it on your web.
/// Points are the page's own. Reduce Motion has no flight: the face is simply on the web.
public enum FaceFlightSpec {
    public static let duration = 0.62
    /// The face on its row, and on the web.
    public static let rowSize = 44.0
    public static let webSize = 34.0
    /// How far the path bows out of the straight line, as a share of its length.
    public static let bow = 0.18
    public static let maxBow = 46.0

    /// Where the flight starts: the row's face, or the list's edge when the row is scrolled out
    /// of sight, so a face never flies in from nowhere.
    public static func start(row: CirclePoint, listTop: Double, listBottom: Double) -> CirclePoint {
        CirclePoint(x: row.x, y: min(max(row.y, min(listTop, listBottom)), max(listTop, listBottom)))
    }

    /// The face's centre at `progress` (0 on the row, 1 on the web), eased and bowed.
    public static func point(from: CirclePoint, to: CirclePoint, progress: Double) -> CirclePoint {
        let e = eased(progress)
        let dx = to.x - from.x, dy = to.y - from.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return to }
        let out = min(maxBow, length * bow) * 4 * e * (1 - e)
        // Bowed to the outside: left of a face heading right, right of one heading left.
        let side: Double = dx >= 0 ? 1 : -1
        return CirclePoint(x: from.x + dx * e + side * dy / length * out,
                           y: from.y + dy * e - side * dx / length * out)
    }

    /// The face's size over `rowSize` at `progress`.
    public static func scale(progress: Double) -> Double {
        1 + (webSize / rowSize - 1) * eased(progress)
    }

    /// A slow start and a soft landing.
    static func eased(_ progress: Double) -> Double {
        guard progress.isFinite else { return 1 }
        let p = min(1, max(0, progress))
        return p * p * (3 - 2 * p)
    }
}
