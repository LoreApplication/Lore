import Foundation

// The dashed outline around someone you haven't invited yet (the People web's "not on Lore" face).
//
// It used to shimmer while the web turned. Two causes, both about where the stroke lands on the
// screen's pixels, neither about the dashes moving:
//   1. A face's centre is a fresh fractional point every frame (the orbit angle, plus a pixel or
//      so of bob), so the dashed stroke was rasterized at a new sub-pixel phase each time and its
//      dash edges re-aliased. `snapped` puts a face on whole device pixels, so every frame
//      draws the same bitmap, only shifted by whole pixels.
//   2. A fixed `[3, 3]` pattern on a circle whose circumference isn't a multiple of 6 leaves a
//      short, odd dash at the seam, which popped as the size changed. `dashes` picks a whole
//      number of equal dashes and gaps around the face, so the ring is even all the way round.
//
// Pure geometry, so tests check both.

public enum PeopleWebOutline {
    /// The stroke's width, in points.
    public static let lineWidth = 1.5
    /// The dash and the gap we aim for, in points; the real ones are stretched a hair to fit.
    public static let targetDash = 3.0
    /// Fewest dashes round any face, so a tiny face still reads as dashed.
    public static let minimumDashes = 8

    /// A dashed ring round a face of `diameter` (the stroke is drawn inside it, as
    /// `strokeBorder` does): a whole number of dashes, and gaps as long as the dashes.
    public struct Pattern: Equatable, Sendable {
        public let count: Int
        public let dash: Double
        public let gap: Double
        /// The radius the stroke's centre line sits at.
        public let radius: Double
    }

    public static func dashes(diameter: Double, lineWidth: Double = PeopleWebOutline.lineWidth,
                              targetDash: Double = PeopleWebOutline.targetDash) -> Pattern {
        let width = lineWidth.isFinite ? max(lineWidth, 0) : 0
        let wanted = targetDash.isFinite ? max(targetDash, 0.5) : 3
        let radius = diameter.isFinite ? max(diameter - width, 0) / 2 : 0
        let circumference = 2 * Double.pi * radius
        let count = max(minimumDashes, Int((circumference / (2 * wanted)).rounded()))
        let period = circumference / Double(count)
        // A zero-size face has no circumference: keep the pattern valid (a dash of 1 won't draw).
        let dash = period > 0 ? period / 2 : 1
        return Pattern(count: count, dash: dash, gap: period > 0 ? period - dash : 1, radius: radius)
    }

    /// `value` on the nearest device pixel (`scale` is pixels per point: 2 or 3 on an iPhone).
    public static func snapped(_ value: Double, scale: Double) -> Double {
        guard value.isFinite, scale.isFinite, scale > 0 else { return value }
        return (value * scale).rounded() / scale
    }

    /// A face's centre on whole device pixels.
    public static func snapped(_ point: CirclePoint, scale: Double) -> CirclePoint {
        CirclePoint(x: snapped(point.x, scale: scale), y: snapped(point.y, scale: scale))
    }
}
