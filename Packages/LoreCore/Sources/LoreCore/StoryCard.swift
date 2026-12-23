import CoreGraphics
import Foundation

// The share card people post (Dec 23): one full-screen photo, the night's name, the route as a thin
// line and a small Lore mark. Made for Instagram Stories first (1080x1920). These are its rules:
// what the words say, how the name fits, and the shape of the route. The drawing is in the app's
// StoryCardView.swift.

/// The share card's designs. The app shares `standard`; there is nothing to choose. The two it
/// replaced are kept, one value away.
public enum ShareCardStyle: String, CaseIterable, Equatable, Sendable {
    /// One full-screen photo (`StoryCardSpec`).
    case photo
    /// The photo over the night's own sky (C1), when the night's date is known.
    case sky
    /// The polaroids and the score ticket, or the receipt with no photos.
    case polaroids

    public static let standard: ShareCardStyle = .photo
}

/// The one photo on the photo card. It starts as the night's cover. Trying another here changes
/// only this card, never the cover.
public enum CardPhotoPick: Equatable, Sendable {
    case cover
    case photo(String)
    /// No photo: the night sky and its star trails.
    case none

    /// The photo on the card, as a key.
    public func key(cover: String?) -> String? {
        switch self {
        case .cover: return cover
        case .photo(let key): return key
        case .none: return nil
        }
    }

    /// After a tap on a photo: it goes on the card, or comes off if it was on it.
    public func tapping(_ key: String, cover: String?) -> CardPhotoPick {
        self.key(cover: cover) == key ? CardPhotoPick.none : .photo(key)
    }
}

// MARK: - Sizes and contrast

public enum StoryCardSpec {
    /// Instagram covers about this much of the 1080x1920 story at its top and its bottom.
    public static let instagramChromePixels = 250.0
    /// The same in the card's points (the export is 3x). No words or route go in either band.
    public static let safeInset = instagramChromePixels / 3
    /// The words' left and right edge, and the width between.
    public static let edge = 24.0
    public static let width = Double(ShareCardCanvas.size.width) - edge * 2
    /// The most height the route takes, and a stop's dot.
    public static let routeHeight = 56.0
    public static let dot = 6.8
    /// The least room between one stop and the next on the drawn line.
    public static let leastGap = 14.0
    public static let stopsPoints = 11.5
    public static let wordmarkHeight = 17.0
    /// A line of the name, as a multiple of its type size.
    public static let titleLine = 1.06

    /// The scrim's ink, and how strong it is behind the first and the last word.
    public static let shade = CardRGB(r: 10.0 / 255, g: 6.0 / 255, b: 5.0 / 255)
    public static let scrimTop = 0.64
    public static let scrimBottom = 0.80
    /// Above the words it fades in over this height, along these stops, so there's no edge.
    public static let fadeHeight = 110.0
    public static let fade: [(location: Double, opacity: Double)] = [
        (0, 0), (0.2, 0.06), (0.4, 0.2), (0.6, 0.39), (0.8, 0.56), (1, scrimTop),
    ]
    /// The words, the stops' dots and the mark.
    public static let ink: UInt32 = 0xFBF7F1
    /// The route's line, left to right: Lore's pink, peach and lilac.
    public static let line: [UInt32] = [0xF9A8C9, 0xFFCBA4, 0xCDB4F6]

    /// `photo`'s colour once the scrim is over it.
    public static func scrimmed(_ photo: CardRGB, opacity: Double) -> CardRGB {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * opacity }
        return CardRGB(r: mix(photo.r, shade.r), g: mix(photo.g, shade.g), b: mix(photo.b, shade.b))
    }
}

// MARK: - The name

/// The night's name, broken into lines at the biggest size that suits its length.
public struct StoryCardTitle: Equatable, Sendable {
    public let size: Double
    public let lines: [String]

    /// The sizes, biggest first, and the most lines each may take. A long name gets smaller type
    /// before it gets taller, so the photo keeps the top half of the card.
    public static let steps: [(size: Double, maxLines: Int)] = [(56, 1), (48, 2), (42, 2), (36, 3), (31, 4), (27, 5)]
    /// A word wider than the card is only broken at this size or smaller.
    static let breaksWordsAt = 36.0

    /// - em: a text's width as a multiple of its type size, in the card's font.
    public init(_ title: String, width: Double = StoryCardSpec.width, em: (String) -> Double) {
        let words = title.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for step in Self.steps {
            if let lines = Self.wrap(words, size: step.size, width: width, em: em), lines.count <= step.maxLines {
                self.size = step.size
                self.lines = lines
                return
            }
        }
        // Longer than five small lines: cut, with an ellipsis that fits.
        let last = Self.steps[Self.steps.count - 1]
        var kept = Array((Self.wrap(words, size: last.size, width: width, em: em) ?? []).prefix(last.maxLines))
        if var end = kept.popLast() {
            while !end.isEmpty, em(end + "…") * last.size > width { end.removeLast() }
            kept.append(end.trimmingCharacters(in: .whitespaces) + "…")
        }
        self.size = last.size
        self.lines = kept
    }

    /// `words` on lines no wider than `width`, or nil when a word is too wide for this size.
    private static func wrap(_ words: [String], size: Double, width: Double, em: (String) -> Double) -> [String]? {
        var lines: [String] = []
        for word in words {
            if let line = lines.last, em(line + " " + word) * size <= width {
                lines[lines.count - 1] = line + " " + word
            } else if em(word) * size <= width {
                lines.append(word)
            } else {
                guard size <= breaksWordsAt else { return nil }
                var piece = ""
                for character in word {
                    if !piece.isEmpty, em(piece + String(character)) * size > width {
                        lines.append(piece)
                        piece = ""
                    }
                    piece.append(character)
                }
                lines.append(piece)
            }
        }
        return lines
    }
}

// MARK: - The stops

/// A stop as the photo card sees it.
public struct StoryCardStop: Equatable, Sendable {
    public let name: String
    public let latitude: Double?
    public let longitude: Double?
    /// Someone's place (`PrivatePlace`): it isn't on the card at all.
    public let isPrivate: Bool

    public init(name: String, latitude: Double? = nil, longitude: Double? = nil, isPrivate: Bool = false) {
        self.name = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        self.latitude = latitude
        self.longitude = longitude
        self.isPrivate = isPrivate
    }
}

/// What the photo card says and draws.
public struct StoryCardContent: Equatable, Sendable {
    /// The night's name.
    public let title: String
    /// The stops by name in the night's order, on two lines at most: "Dante · Bar Pisellino ·" and
    /// "Smalls". Empty when there's nothing to add to the name.
    public let stopLines: [String]
    /// The route's stops in a box `StoryCardSpec.width` wide and at most `routeHeight` tall. Empty
    /// with fewer than two stops.
    public let route: [CGPoint]
    /// The stops' names, for VoiceOver.
    public let names: [String]

    public static let untitled = "A night out"

    /// A private stop is left out of everything: its name, its dot, its spot, and any count.
    public init(title: String, stops: [StoryCardStop]) {
        let clean = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        self.title = clean.isEmpty ? Self.untitled : clean
        let shown = stops.filter { !$0.isPrivate && !$0.name.isEmpty }
        names = shown.map(\.name)
        // A night named after its one stop says it once.
        let repeatsTitle = shown.count == 1 && shown[0].name.lowercased() == clean.lowercased()
        stopLines = repeatsTitle ? [] : StoryCardStops.lines(shown.map(\.name))
        route = StoryCardRoute.points(shown)
    }

    /// "Share card: WV Holiday Bar Crawl. Dante, Bar Pisellino, Smalls".
    public var spoken: String {
        names.isEmpty ? "Share card: \(title)" : "Share card: \(title). \(names.joined(separator: ", "))"
    }
}

/// The stops under the name.
public enum StoryCardStops {
    /// The letters that fit beside the Lore mark: the type is DM Mono, so every letter is as wide.
    public static let lettersPerLine = 35
    public static let maxLines = 2
    static let separator = " · "

    /// As many names as fit on two lines, then "+2 more". A name never breaks across lines; one too
    /// long for a line is cut.
    public static func lines(_ names: [String]) -> [String] {
        let longest = lettersPerLine - 2
        let short = names.map { $0.count <= longest ? $0 : cut($0, to: longest) }
        for shown in stride(from: short.count, to: 0, by: -1) {
            let left = short.count - shown
            let packed = pack(Array(short.prefix(shown)) + (left > 0 ? ["+\(left) more"] : []))
            if packed.count <= maxLines { return packed }
        }
        return Array(short.prefix(1))
    }

    private static func cut(_ name: String, to count: Int) -> String {
        name.prefix(count - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func pack(_ parts: [String]) -> [String] {
        var lines: [String] = []
        for (i, part) in parts.enumerated() {
            // Room for the dot that ends a line when more follows.
            let room = lettersPerLine - (i < parts.count - 1 ? 2 : 0)
            if let line = lines.last, line.count + separator.count + part.count <= room {
                lines[lines.count - 1] = line + separator + part
            } else {
                if let line = lines.last { lines[lines.count - 1] = line + " ·" }
                lines.append(part)
            }
        }
        return lines
    }
}

/// The route as a thin line. No map: three or more stops that are all on the map keep the real
/// shape of the walk, turned so it runs left to right. Anything else is an easy wave with one dot a
/// stop.
public enum StoryCardRoute {
    private typealias Spot = (x: Double, y: Double)

    public static func points(_ stops: [StoryCardStop], width: Double = StoryCardSpec.width,
                              height: Double = StoryCardSpec.routeHeight) -> [CGPoint] {
        guard stops.count > 1 else { return [] }
        return walk(stops, width: width, height: height) ?? wave(stops.count, width: width)
    }

    /// The real shape, or nil when a stop isn't on the map or two in a row would land on top of
    /// each other.
    static func walk(_ stops: [StoryCardStop], width: Double, height: Double) -> [CGPoint]? {
        guard stops.count > 2 else { return nil }
        var spots: [ImportSpot] = []
        for stop in stops {
            guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
            let spot = ImportSpot(latitude: lat, longitude: lon)
            guard spot.isReal else { return nil }
            spots.append(spot)
        }
        let n = Double(spots.count)
        let midLat: Double = spots.reduce(0.0) { $0 + $1.latitude } / n
        let midLon: Double = spots.reduce(0.0) { $0 + $1.longitude } / n
        let shrink = cos(midLat * Double.pi / 180)
        let flat: [Spot] = spots.map { spot -> Spot in
            (x: (spot.longitude - midLon) * shrink, y: midLat - spot.latitude)
        }

        // Turned about its middle so its long side lies flat, first stop on the left.
        var xx = 0.0, yy = 0.0, xy = 0.0
        for p in flat { xx += p.x * p.x; yy += p.y * p.y; xy += p.x * p.y }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        let c = cos(angle), s = sin(angle)
        var turned: [Spot] = flat.map { p -> Spot in (x: p.x * c + p.y * s, y: p.y * c - p.x * s) }
        if turned[turned.count - 1].x < turned[0].x {
            turned = turned.map { p -> Spot in (x: -p.x, y: -p.y) }
        }

        let xs = turned.map { $0.x }, ys = turned.map { $0.y }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
              maxX - minX > 1e-9 else { return nil }
        let across = width / (maxX - minX)
        let scale = maxY > minY ? min(across, height / (maxY - minY)) : across
        let points = turned.map { p -> CGPoint in CGPoint(x: (p.x - minX) * scale, y: (p.y - minY) * scale) }
        for i in 1..<points.count {
            let dx = Double(points[i].x - points[i - 1].x), dy = Double(points[i].y - points[i - 1].y)
            if (dx * dx + dy * dy).squareRoot() < StoryCardSpec.leastGap { return nil }
        }
        return points
    }

    /// Where the wave's stops sit, in points down.
    private static let heights: [Double] = [27, 10, 32, 15, 25, 3]
    /// The furthest apart two stops are, so two or three don't stretch across the card.
    private static let widestStep = 130.0

    static func wave(_ count: Int, width: Double) -> [CGPoint] {
        let step = min(width / Double(max(1, count - 1)), widestStep)
        let top = heights.prefix(count).min() ?? 0
        return (0..<count).map { i -> CGPoint in
            CGPoint(x: Double(i) * step, y: heights[i % heights.count] - top)
        }
    }
}
