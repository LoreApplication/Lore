import Foundation

// The motion pass (Dec 20): the approved mockups' timings, springs and haptic tags as plain
// numbers, so the screens that play them (LogNight views, the people web, first run, Feed, Nights,
// Lists) share one source and the sequencing is checked by unit tests. No UI here: the app turns
// these into SwiftUI animations and haptics. Every plan has a Reduce Motion form (a fade, or the
// end state at once) and a still form for screenshots and tests.

// MARK: - Cards rising in

/// How one card or row comes in.
public struct RiseInPlan: Equatable, Sendable {
    /// Points below its place it starts (0 with Reduce Motion).
    public let offset: Double
    /// Seconds before it starts.
    public let delay: Double
    /// Seconds it takes.
    public let duration: Double
    /// False draws it in place at once: nothing to animate.
    public let animates: Bool
}

/// Cards and rows rise in one after another (the mockups' `rise`: 12 to 16 pt, about half a
/// second, `OUT`). Only the first few stagger, so a long list never waits on its own entrance.
public enum RiseIn {
    /// The first card's wait, then this much more for each one after it.
    public static let firstDelay = 0.08
    public static let stagger = 0.07
    /// Points a card travels.
    public static let distance = 14.0
    public static let duration = 0.52
    /// With Reduce Motion: a fade this long, all together.
    public static let fadeDuration = 0.25
    /// Cards past this one come in with it instead of later still.
    public static let maxStaggered = 6

    public static func delay(index: Int) -> Double {
        firstDelay + Double(min(max(0, index), maxStaggered)) * stagger
    }

    /// `still` (screenshots, tests, or a card that scrolled in after the entrance) is in place at
    /// once. Reduce Motion fades in place. Otherwise it rises, later for a later `index`.
    public static func plan(index: Int, reduceMotion: Bool, still: Bool) -> RiseInPlan {
        if still { return RiseInPlan(offset: 0, delay: 0, duration: 0, animates: false) }
        if reduceMotion { return RiseInPlan(offset: 0, delay: 0, duration: fadeDuration, animates: true) }
        return RiseInPlan(offset: distance, delay: delay(index: index), duration: duration, animates: true)
    }
}

/// Which cards rise: only the ones on screen when the screen opens. A card that scrolls into
/// view later is simply there, so scrolling never replays the entrance. One gate for the app;
/// a screen is a `scope` ("feed", "nights").
public struct RiseInGate: Equatable, Sendable {
    /// Seconds after a screen's first card asks during which cards still rise.
    public static let window = 0.9

    private var opened: [String: Double] = [:]

    public init() {}

    /// True while `scope`'s entrance is still playing. The first ask starts it.
    public mutating func shouldRise(_ scope: String, at now: Double) -> Bool {
        if let t0 = opened[scope] { return now >= t0 && now - t0 <= Self.window }
        opened[scope] = now
        return true
    }

    /// The screen went away: its next visit plays the entrance again.
    public mutating func reset(_ scope: String) { opened[scope] = nil }
}

// MARK: - Pins dropping and the route drawing

/// Last night's photos become pins: they drop in time order, a soft tap as each lands, and the
/// route draws from pin to pin, reaching each one as it lands (the mockup's stops screen: the
/// first pin at 380 ms, 430 ms apart, the tap 380 ms into each drop).
public enum PinDropPlan {
    public static let firstDrop = 0.38
    public static let gap = 0.43
    /// A pin's fall, on a spring.
    public static let dropDuration = 0.62
    /// How long after a pin starts falling it lands (the haptic).
    public static let landAfter = 0.38
    /// After the last pin, before the screen stops counting pins.
    public static let settleAfter = 0.2

    /// When pin `index` (0 is the earliest stop) starts to fall.
    public static func dropTime(_ index: Int) -> Double { firstDrop + Double(max(0, index)) * gap }
    /// When it lands: the soft tap.
    public static func landTime(_ index: Int) -> Double { dropTime(index) + landAfter }
    /// When every pin is down.
    public static func settleTime(count: Int) -> Double { firstDrop + Double(max(0, count)) * gap + settleAfter }

    /// How far the route has drawn once `shown` pins are down, in segments: 0 with one pin,
    /// 1 with two. Never negative.
    public static func routeHead(shown: Int) -> Double { Double(max(0, shown - 1)) }
}

/// A route drawn part of the way.
public enum RouteTrim {
    /// `points` up to `head` segments along: 1.5 is the first segment and half of the second.
    /// Fewer than two points back means there is nothing to draw yet.
    public static func points(_ points: [CirclePoint], head: Double) -> [CirclePoint] {
        guard points.count > 1, head > 0, !head.isNaN else { return [] }
        let last = Double(points.count - 1)
        if head >= last { return points }
        let whole = Int(head.rounded(.down))
        let part = head - Double(whole)
        var out = Array(points.prefix(whole + 1))
        if part > 0.0001 {
            let a = points[whole], b = points[whole + 1]
            out.append(CirclePoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
        }
        return out.count > 1 ? out : []
    }
}

// MARK: - The face-off

/// "Which was better?": the two cards slide in from their own sides, the winner swells and
/// settles a touch bigger, the loser steps back (the mockup's `.fo`).
public enum FaceOffMotion {
    /// Points each card starts off to its side.
    public static let enterOffset = 60.0
    public static let enterDuration = 0.52
    /// The right card starts this much after the left.
    public static let enterStagger = 0.07

    /// Degrees each card leans toward the other, and how far off that it comes in.
    public static let restTilt = 2.0
    public static let enterTilt = 6.0
    /// "vs" lands once the cards are nearly down.
    public static let vsDelay = 0.36

    public static let winnerPeak = 1.06
    public static let winnerRest = 1.03
    public static let winnerLift = 8.0
    public static let loserSlide = 12.0
    public static let loserScale = 0.92
    public static let loserDrop = 8.0
    public static let loserOpacity = 0.45
    /// The answer's spring (response, damping): the winner swells to `winnerPeak` on it, then
    /// settles to `winnerRest` from `winnerSettleAfter`, where the spring first reaches its target.
    public static let answerResponse = 0.42
    public static let answerDamping = 0.55
    public static let winnerSettleAfter = 0.19
    /// The win shows this long before the flow moves on.
    public static let answerHold = 0.7

    /// Where a card sits before it enters: left of its place for the left card, right for the right.
    public static func startOffset(isRight: Bool, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : (isRight ? enterOffset : -enterOffset)
    }

    public static func startTilt(isRight: Bool, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : (isRight ? enterTilt : -enterTilt)
    }

    /// A card's lean: toward the other one, straight once it wins, away once it loses. With Reduce
    /// Motion it never changes.
    public static func tilt(isRight: Bool, won: Bool, lost: Bool, reduceMotion: Bool) -> Double {
        let rest = isRight ? -restTilt : restTilt
        guard !reduceMotion else { return rest }
        return won ? 0 : (lost ? -rest * 2 : rest)
    }

    /// The loser goes back to the side it came from.
    public static func slide(isRight: Bool, lost: Bool, reduceMotion: Bool) -> Double {
        guard lost, !reduceMotion else { return 0 }
        return isRight ? loserSlide : -loserSlide
    }

    public static func lift(won: Bool, reduceMotion: Bool) -> Double {
        won && !reduceMotion ? winnerLift : 0
    }

    public static func enterDelay(isRight: Bool) -> Double { isRight ? enterStagger : 0 }

    /// A card's scale once one of them won: the winner at `winnerPeak` while it `swells`, then
    /// `winnerRest`. With Reduce Motion nothing grows or shrinks; the loser only dims.
    public static func scale(won: Bool, lost: Bool, swells: Bool = false, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 1 }
        return won ? (swells ? winnerPeak : winnerRest) : (lost ? loserScale : 1)
    }

    public static func drop(lost: Bool, reduceMotion: Bool) -> Double {
        lost && !reduceMotion ? loserDrop : 0
    }
}

// MARK: - A stop landing in its list

/// How tall the two photos are: as tall as the screen allows with the question over them, the names
/// and stops under them, and nothing pushed off it on a small phone.
public enum FaceOffLayout {
    public static let shortest = 180.0
    public static let tallest = 320.0
    /// The question, the words on the cards and the room between them, at the standard text size.
    public static let words = 290.0

    /// `viewport` is the height above Too tough and Skip.
    public static func photoHeight(viewport: Double) -> Double {
        min(max(viewport - words, shortest), tallest)
    }
}

/// The stop climbs into its row, then one tap as it lands: success for a new #1, soft otherwise.
public enum ClimbMotion {
    /// When the row lands (the mockup's 760 ms).
    public static let landTime = 0.76
    /// The row starts this many points below its place, waits `riseDelay`, and takes
    /// `riseDuration` to climb.
    public static let riseFrom = 120.0
    public static let riseDelay = 0.18
    public static let riseDuration = 0.76

    /// From one row passed to the next, and what the last one takes to settle.
    public static let passGap = 0.15
    public static let settle = 0.32

    /// The rows under the new one's place, which it climbs past.
    public static func passes(rowCount: Int, newIndex: Int) -> Int { max(0, rowCount - 1 - newIndex) }

    /// When the row lands, having passed that many.
    public static func landTime(passing passes: Int) -> Double {
        max(landTime, riseDelay + Double(max(0, passes)) * passGap + settle)
    }

    /// The rows from top to bottom (as indices into the finished list) while the new one is at `slot`.
    public static func order(count: Int, newIndex: Int, slot: Int) -> [Int] {
        guard count > 0, (0..<count).contains(newIndex) else { return Array(0..<max(0, count)) }
        var rows = Array(0..<count)
        rows.remove(at: newIndex)
        rows.insert(newIndex, at: min(max(slot, 0), count - 1))
        return rows
    }

    /// Where the new row sits before it climbs: in place with Reduce Motion (it fades).
    public static func startOffset(reduceMotion: Bool) -> Double { reduceMotion ? 0 : riseFrom }

    public static func landHaptic(isNewNumberOne: Bool) -> RevealHaptic {
        isNewNumberOne ? .success : .soft
    }

    /// Seconds after the screen appears that the tap plays: at once when nothing moves.
    public static func hapticDelay(reduceMotion: Bool, animatesIn: Bool, passing passes: Int = 0) -> Double {
        reduceMotion || !animatesIn ? 0 : landTime(passing: passes)
    }
}

// MARK: - The rank counting up into place

/// The night's rank counts up into place: #7, #6 … #2 in about half a second.
public enum RankCountUp {
    /// How many places back it starts.
    public static let lead = 5
    public static let duration = 0.56

    /// The number showing `progress` (0 to 1) of the way through. It never shows a place past
    /// `total` ("#7 of your 4 nights"), and never one better than the real rank.
    public static func shown(rank: Int, total: Int? = nil, progress: Double) -> Int {
        let f = progress.isNaN ? 1 : min(1, max(0, progress))
        let eased = 1 - pow(1 - f, 3)
        var v = Int((Double(rank) + Double(lead) * (1 - eased)).rounded())
        if let total { v = min(v, max(total, rank)) }
        return max(rank, v)
    }

    /// Every number it passes, in order, ending on `rank`: [7, 6, 5, 4, 3, 2] for #2.
    public static func steps(rank: Int, total: Int? = nil) -> [Int] {
        let start = shown(rank: rank, total: total, progress: 0)
        return Array(stride(from: start, through: rank, by: -1))
    }
}

// MARK: - Rings drawing in

/// The people web's rings draw in clockwise from the top, the inner one first (the mockup's
/// `drawAt`, `drawDur` and `drawStag`).
public enum RingDraw {
    public static let firstDelay = 0.12
    public static let stagger = 0.16
    public static let duration = 1.0
    /// Where a ring starts drawing: the top, in degrees for a rotation.
    public static let startDegrees = -90.0

    public static func delay(ring: Int) -> Double { firstDelay + Double(max(0, ring)) * stagger }
    /// When the last of `rings` has finished drawing.
    public static func total(rings: Int) -> Double { delay(ring: max(0, rings - 1)) + duration }
}

// MARK: - Haptic patterns

/// One beat of a pattern for the Taptic Engine: when, how strong and how sharp (each 0 to 1).
public struct MotionHapticEvent: Equatable, Sendable {
    public let time: Double
    public let intensity: Double
    public let sharpness: Double

    public init(time: Double, intensity: Double, sharpness: Double) {
        self.time = time
        self.intensity = intensity
        self.sharpness = sharpness
    }
}

/// How a pattern is played.
public enum MotionHapticRoute: Equatable {
    /// Nothing: haptics are off, or the pattern is empty.
    case silent
    /// UIKit's feedback generators, each beat at its own time.
    case generators([MotionHapticBeat])
    /// One Core Haptics pattern, so the beats keep their timing exactly.
    case engine([MotionHapticEvent])
}

/// One generator beat and when it plays.
public struct MotionHapticBeat: Equatable {
    public let haptic: RevealHaptic
    public let time: Double

    public init(_ haptic: RevealHaptic, at time: Double) {
        self.haptic = haptic
        self.time = time
    }
}

public enum MotionHapticPattern {
    /// The two taps a success is made of on the engine, this far apart.
    public static let successGap = 0.1

    /// The beats of `pattern`, `gap` apart.
    public static func beats(_ pattern: [RevealHaptic], gap: Double = RevealTier.hapticGap) -> [MotionHapticBeat] {
        pattern.enumerated().map { MotionHapticBeat($1, at: Double($0) * gap) }
    }

    /// The same pattern for the Taptic Engine. A success is two quick taps, the second stronger;
    /// a heavy is deep (low sharpness) at its own strength, so three rising heavies really rise.
    /// What comes after a success waits for its second tap.
    public static func events(_ pattern: [RevealHaptic], gap: Double = RevealTier.hapticGap) -> [MotionHapticEvent] {
        var out: [MotionHapticEvent] = []
        var t = 0.0
        for h in pattern {
            switch h {
            case .success:
                out.append(MotionHapticEvent(time: t, intensity: 0.6, sharpness: 0.5))
                out.append(MotionHapticEvent(time: t + successGap, intensity: 0.9, sharpness: 0.7))
                t += successGap
            case .heavy(let i):
                let strength = i.isNaN ? 1 : min(1, max(0, i))
                out.append(MotionHapticEvent(time: t, intensity: strength, sharpness: 0.25))
            case .medium:
                out.append(MotionHapticEvent(time: t, intensity: 0.7, sharpness: 0.5))
            case .light:
                out.append(MotionHapticEvent(time: t, intensity: 0.45, sharpness: 0.7))
            case .soft:
                out.append(MotionHapticEvent(time: t, intensity: 0.5, sharpness: 0.1))
            }
            t += gap
        }
        return out
    }

    /// Where `pattern` plays. Off (Lore's switch, or no Taptic Engine) is silent. One beat goes
    /// to UIKit's generators. Two or more go to the engine as one pattern when it is there, and
    /// to the generators when it isn't.
    public static func route(_ pattern: [RevealHaptic], enabled: Bool, engineAvailable: Bool,
                             gap: Double = RevealTier.hapticGap) -> MotionHapticRoute {
        guard enabled, !pattern.isEmpty else { return .silent }
        if pattern.count > 1 && engineAvailable { return .engine(events(pattern, gap: gap)) }
        return .generators(beats(pattern, gap: gap))
    }
}

// MARK: - First run's backdrop: stars into strings

/// One string of the backdrop: from you to a face's star.
public struct BackdropString: Equatable, Sendable {
    /// The star's place, as fractions of the backdrop's width and height.
    public let x: Double
    public let y: Double
}

/// "Stars into strings" (the onboarding mockup's backdrop, direction 3): the night's stars, and
/// each face that lands in your web becomes a star of its own with a line to you. The line shoots
/// out straight, then relaxes into a hanging string that sways, and is plucked when something
/// lands. Reduce Motion gets the strings already hanging, still.
public enum StringsBackdropSpec {
    /// Where you are: the same point the star field turns about.
    public static let youX = 0.5
    public static let youY = 0.42
    /// Strings drawn at most: more faces than this only add stars.
    public static let maxStrings = 12
    /// The brightest a string is drawn. No brighter than a star, so the text contrast rule
    /// (`OnboardingBackdropSpec.worstTextBackdrop`) covers the strings too.
    public static let maxStringOpacity = OnboardingBackdropSpec.maxStarOpacity
    /// Points along one string.
    public static let segments = 24

    /// A string stays straight this long, then takes `relaxDuration` to hang.
    public static let relaxDelay = 0.35
    public static let relaxDuration = 0.9
    /// A pluck rings for this long.
    public static let pluckDuration = 2.2

    public static func stringCount(landedFaces: Int) -> Int { min(maxStrings, max(0, landedFaces)) }

    /// Face `index`'s star: around you by the golden angle, a little further out each time, so
    /// strings never stack and an old one never moves when a new face lands.
    public static func star(_ index: Int) -> BackdropString {
        let i = Double(max(0, index))
        let angle = (-90 + i * 137.5) * .pi / 180
        let radius = 0.2 + 0.035 * Double(max(0, index) % 5) + 0.008 * i
        // The backdrop is taller than wide (393 by 700), so the same reach in y is a smaller fraction.
        return BackdropString(x: youX + cos(angle) * radius, y: youY + sin(angle) * radius * 0.56)
    }

    /// 0 while the string is still straight, 1 once it hangs. `life` is seconds since it was born.
    public static func relax(life: Double, reduceMotion: Bool) -> Double {
        if reduceMotion { return 1 }
        return easeOut((life - relaxDelay) / relaxDuration)
    }

    /// How much a string's middle hangs below the straight line, in points.
    public static func sag(length: Double, strings: Int, relax: Double) -> Double {
        let tight = max(0.35, 1 - Double(max(1, strings) - 1) * 0.1)
        return (5 + length * 0.13) * tight * relax
    }

    /// The pluck's swing `age` seconds after it, in points: it dies away, and is gone by
    /// `pluckDuration`. None with Reduce Motion.
    public static func pluckAmplitude(length: Double, age: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion, age >= 0, age < pluckDuration else { return 0 }
        return min(10, length * 0.06) * exp(-age * 2.4)
    }

    /// The string from `from` to `to` (points): `segments + 1` points along it at `time`, hanging
    /// by its sag, swaying a little, and vibrating if it was plucked `pluckAge` seconds ago.
    public static func points(from: CirclePoint, to: CirclePoint, life: Double, pluckAge: Double, time: Double,
                              strings: Int, reduceMotion: Bool) -> [CirclePoint] {
        let ux = to.x - from.x, uy = to.y - from.y
        let length = max(1, (ux * ux + uy * uy).squareRoot())
        let nx = -uy / length, ny = ux / length
        let r = relax(life: life, reduceMotion: reduceMotion)
        let hang = sag(length: length, strings: strings, relax: r)
        let sway = reduceMotion ? 0 : sin(time * 0.7 + to.x * 0.05) * 2.6 * r
        let amp = pluckAmplitude(length: length, age: pluckAge, reduceMotion: reduceMotion)
        return (0...segments).map { k in
            let u = Double(k) / Double(segments)
            let bow = 4 * u * (1 - u)
            let pluck = amp == 0 ? 0 : amp * (sin(.pi * u) * sin(pluckAge * 2 * .pi * 3.1)
                + 0.4 * sin(2 * .pi * u) * sin(pluckAge * 2 * .pi * 5.3))
            return CirclePoint(x: from.x + ux * u + sway * bow + nx * pluck,
                               y: from.y + uy * u + hang * bow + ny * pluck)
        }
    }

    /// The mockup's `eo`: a cubic ease out, clamped to 0...1.
    public static func easeOut(_ t: Double) -> Double {
        let c = t.isNaN ? 0 : min(1, max(0, t))
        return 1 - pow(1 - c, 3)
    }
}
