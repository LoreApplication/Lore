import Foundation

// Live background drift (Launch 1.1, item 10): the background behind a night's words, and the
// profile header's ground, are never quite still. The night's sky floats a couple of points and
// turns a fraction of a degree about its moon; the profile header's two soft lights wander a few
// points. Slow enough that you notice it only if you look, so the photo stays the thing you see.
//
// Pure: where each thing is at a moment, from the clock alone (no state, no animation to leak
// into a layout). Reduce Motion and held-still screens (`MotionEnv.still`: screenshots, tests)
// always get the resting place, which is exactly how these were drawn before they moved.

/// Where a night's sky is, relative to its resting place.
public struct NightSkyDriftState: Equatable, Sendable {
    /// Points right and down.
    public let dx: Double
    public let dy: Double
    /// Degrees clockwise about the sky's hero (the moon's slot).
    public let degrees: Double

    public init(dx: Double, dy: Double, degrees: Double) {
        self.dx = dx
        self.dy = dy
        self.degrees = degrees
    }

    /// In place: what Reduce Motion and screenshots draw.
    public static let rest = NightSkyDriftState(dx: 0, dy: 0, degrees: 0)
}

public enum NightSkyDrift {
    /// How far the sky floats, in points.
    public static let amplitudeX = 2.4
    public static let amplitudeY = 1.6
    /// How far it turns about the moon, in degrees each way.
    public static let swing = 0.45
    /// Seconds for one float across, one down, and one turn. They share no small multiple, so the
    /// path doesn't visibly repeat.
    public static let periodX = 47.0
    public static let periodY = 61.0
    public static let periodSwing = 89.0
    /// Seconds between frames: the sky moves under a third of a point a second, so 30 a second
    /// is already smooth.
    public static let frameInterval = 1.0 / 30.0

    /// The furthest the moon itself moves (it is the pivot, so only the float moves it).
    public static var maxTravelAtPivot: Double { (amplitudeX * amplitudeX + amplitudeY * amplitudeY).squareRoot() }

    /// Whether anything moves at all.
    public static func isLive(reduceMotion: Bool, still: Bool) -> Bool { !reduceMotion && !still }

    /// Where the sky is at `time` (seconds on any steady clock). `seed` (0 to 1) starts each
    /// night at its own point of the path, so two cards on screen never move in step.
    public static func state(at time: Double, seed: Double = 0, reduceMotion: Bool, still: Bool) -> NightSkyDriftState {
        guard isLive(reduceMotion: reduceMotion, still: still), time.isFinite else { return .rest }
        let s = seed.isFinite ? seed : 0
        let turn = 2 * Double.pi
        return NightSkyDriftState(
            dx: amplitudeX * sin(turn * (time / periodX + s)),
            dy: amplitudeY * sin(turn * (time / periodY + s * 1.7 + 0.25)),
            degrees: swing * sin(turn * (time / periodSwing + s * 2.3)))
    }

    /// A night's own starting point on the path, 0 to 1: the same every time for the same `key`
    /// (the night's id), whatever the process.
    public static func seed(_ key: String) -> Double {
        // FNV-1a, 64 bit: `hashValue` changes between launches.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Double(hash % 10_000) / 10_000
    }

    /// How much larger than its block the sky is drawn on every side, so its edge never shows as
    /// it floats and turns about (`pivotX`, `pivotY`): the float, plus how far the turn carries
    /// the block's farthest corner, plus a point to spare.
    public static func overscan(width: Double, height: Double, pivotX: Double, pivotY: Double) -> Double {
        let w: Double = max(0, width), h: Double = max(0, height)
        // The farthest corner is the far one on each axis.
        let farX: Double = max(abs(pivotX), abs(w - pivotX))
        let farY: Double = max(abs(pivotY), abs(h - pivotY))
        let reach: Double = (farX * farX + farY * farY).squareRoot()
        let turned: Double = reach * sin(swing * Double.pi / 180)
        return (max(amplitudeX, amplitudeY) + turned + 1).rounded(.up)
    }
}

// MARK: - The profile header

/// The profile header's two soft lights (the white blobs on its dusk gradient) wander a few
/// points. The name, the photo and the stats don't move.
public enum ProfileHeaderDrift {
    /// How far each light wanders, in points: the big one more than the small one.
    public static let amplitudes: [(x: Double, y: Double)] = [(12, 7), (8, 10)]
    /// Seconds for one pass, across and down, for each light.
    public static let periods: [(x: Double, y: Double)] = [(53, 71), (67, 43)]
    public static let frameInterval = 1.0 / 30.0

    public static var count: Int { amplitudes.count }

    public static func isLive(reduceMotion: Bool, still: Bool) -> Bool { !reduceMotion && !still }

    /// Light `index`'s offset from its resting place at `time`. Zero with Reduce Motion, on a
    /// held-still screen, and for a light that doesn't exist.
    public static func offset(light index: Int, at time: Double, reduceMotion: Bool, still: Bool) -> (x: Double, y: Double) {
        guard isLive(reduceMotion: reduceMotion, still: still), time.isFinite,
              amplitudes.indices.contains(index) else { return (0, 0) }
        let a = amplitudes[index], p = periods[index]
        let turn = 2 * Double.pi
        // The second light starts a third of the way round, so the two never move together.
        let phase = Double(index) / 3
        return (a.x * sin(turn * (time / p.x + phase)), a.y * cos(turn * (time / p.y + phase)))
    }
}
