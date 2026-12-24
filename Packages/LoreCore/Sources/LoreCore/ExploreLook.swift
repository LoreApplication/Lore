import Foundation

// How bright Explore's map draws things (Noah, Dec 24 2026): a night with more people on it is a little
// thicker and brighter, and a neighborhood with more nights glows a little brighter. Fixed steps with a
// floor and a cap, never measured against the busiest: one night never blazes, and a map of three still
// looks lit. The numbers are only ever drawn, never written.

/// The line that joins a night's stops, in points on screen.
public struct ExploreLine: Equatable, Sendable {
    public let width: Double
    /// The soft light under it.
    public let glowWidth: Double
    /// How strong that light is, 0 to 1.
    public let glowOpacity: Double

    /// The thinnest, one person's night, and the most a line is ever drawn.
    public static let thinnest = 2.0
    public static let thickest = 3.25

    /// `people`: whoever posted the night, and everyone tagged on it.
    public static func night(people: Int) -> ExploreLine {
        switch people {
        case ...1: return ExploreLine(width: thinnest, glowOpacity: 0.42)
        case 2: return ExploreLine(width: 2.25, glowOpacity: 0.48)
        case 3...4: return ExploreLine(width: 2.6, glowOpacity: 0.54)
        case 5...7: return ExploreLine(width: 2.95, glowOpacity: 0.60)
        default: return ExploreLine(width: thickest, glowOpacity: 0.66)
        }
    }

    /// A suggested night's dots: nobody's, so always the same.
    public static let suggested = ExploreLine(width: 3, glowOpacity: 0.32)

    private init(width: Double, glowOpacity: Double) {
        self.width = width
        glowWidth = width * 3.5
        self.glowOpacity = glowOpacity
    }
}

/// A neighborhood's glow at its brightest point, 0 to 1.
public enum ExploreGlow {
    static let yours = [0.30, 0.38, 0.46, 0.54]
    static let others = [0.17, 0.20, 0.24, 0.28]

    /// Yours are always brighter than everyone else's, however many nights those have.
    public static func strength(nights: Int, isYours: Bool) -> Double {
        let step: Int
        switch nights {
        case ...1: step = 0
        case 2...3: step = 1
        case 4...7: step = 2
        default: step = 3
        }
        return (isYours ? yours : others)[step]
    }
}
