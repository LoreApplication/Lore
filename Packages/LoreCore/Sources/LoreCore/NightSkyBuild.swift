import Foundation

/// The sky over the three screens of adding a night (`LaunchFlags.nightSkyBuilds`; Noah, Dec 31 2026), which
/// fills in as you answer: a star for each place, joined in the night's order (`Constellation`), the faces
/// of who was there by the last one, and the night's name under them. Where all of it goes, in points.
public struct NightSkyBuild: Equatable, Sendable {
    /// With room for everything.
    public static let full = 200.0
    /// The top bar's own height: all that's left of the sky when the screen has no more to give.
    public static let band = 52.0
    /// Below this it's the band: a sky this thin is only in the way.
    public static let least = 120.0
    /// Below this the places' names and the faces go, and the stars and the night's name stay.
    public static let roomy = 170.0
    /// Names fit under the stars up to here. After that, only stars.
    public static let mostNamed = 5
    public static let mostFaces = 4
    public static let faceSize = 24.0
    /// From a star's middle to the middle of its name.
    public static let nameDrop = 23.0
    /// From the sky's foot to the middle of the night's name.
    public static let titleLift = 23.0
    /// Kept clear at the sides.
    public static let edge = 16.0

    /// How tall the sky is on a screen with this much room, which is less with the keyboard up. The question
    /// and the button come first: it never takes more than three tenths.
    public static func height(room: Double) -> Double {
        guard room > 0 else { return full }
        let h = min(full, (room * 0.3).rounded())
        return h < least ? band : h
    }

    public let count: Int
    public let width: Double
    public let height: Double
    private let stars: Constellation

    public init(count: Int, width: Double, height: Double) {
        self.count = max(0, count)
        self.width = width
        self.height = height
        stars = Constellation(count: count, named: count <= Self.mostNamed && height >= Self.roomy)
    }

    /// Whether there's anything on it but sky.
    public var showsNight: Bool { height >= Self.least }
    public var namesPlaces: Bool { stars.named }
    public var showsFaces: Bool { height >= Self.roomy }
    /// The widest a place's name can be.
    public var nameWidth: Double { max(0, width) / Double(stars.columns) - 4 }
    public var titleY: Double { height - Self.titleLift }

    /// Under the top bar, over the night's name.
    private var top: Double { Self.band + 4 }
    private var foot: Double { height - 2 * Self.titleLift + 6 }
    /// How much closer the rows are where there's less room than a card has.
    private var squeeze: Double { min(1, max(0, foot - top) / max(1, stars.height)) }

    public var starScale: Double { 0.9 * stars.scale(in: width) * max(0.6, squeeze) }

    /// Each star's middle, in the night's order. One added at the end leaves the others where they are, until
    /// a row fills.
    public func points(night: String) -> [NightSkyPoint] {
        stars.points(width: width, night: night).map { NightSkyPoint(x: $0.x, y: top + $0.y * squeeze) }
    }

    /// Four faces at most, then how many more.
    public static func faces(of people: Int) -> (shown: Int, more: Int) {
        (min(max(0, people), mostFaces), max(0, people - mostFaces))
    }

    /// The middle of each face, and of "+2" after them, in a row under the last star and its name.
    public func faces(_ people: Int, by star: NightSkyPoint?) -> [NightSkyPoint] {
        let (shown, more) = Self.faces(of: people)
        let n = shown + (more > 0 ? 1 : 0)
        guard n > 0 else { return [] }
        let step = Self.faceSize * 0.8, across = Double(n - 1) * step, half = Self.faceSize / 2
        let at = star ?? NightSkyPoint(x: width / 2, y: top)
        let first = min(max(at.x - across / 2, Self.edge + half), width - Self.edge - half - across)
        let y = min(at.y + (namesPlaces ? Self.nameDrop + 9 : 12) + half, titleY - 14 - half)
        return (0..<n).map { NightSkyPoint(x: first + Double($0) * step, y: y) }
    }

    /// What VoiceOver reads: "Dante, Smalls. Ava, Jo. WV Holiday Bar Crawl". Empty for an empty sky.
    public static func spoken(places: [String], people: [String], title: String) -> String {
        [places.joined(separator: ", "), people.joined(separator: ", "),
         title.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// How the sky moves: one thing at a time, and none of it by itself.
public enum NightSkyBuildMotion {
    /// The line runs out to a new star, then the star comes up at the end of it.
    public static let line = 0.35
    public static let star = 0.45
    /// Several at once come in one after the other, this far apart.
    public static let gap = 0.25
    public static let face = 0.55
    public static let name = 0.6
    /// A sheet over the sky is on its way down: what it added waits this long.
    public static let sheet = 0.3
    /// Rank it: the sky grows over the screen, then lets ranking through. Ranking is already there under it.
    public static let grow = 0.32
    public static let letGo = 0.22

    /// When the `order`th of the new stars starts, the first being 0. A long night doesn't wait for all of them.
    public static func start(_ order: Int) -> Double { Double(min(max(0, order), 5)) * gap }
    /// When it has landed. The first star of a night has no line to wait for.
    public static func lands(_ order: Int, hasLine: Bool) -> Double { start(order) + (hasLine ? line : 0) + star * 0.6 }
}
