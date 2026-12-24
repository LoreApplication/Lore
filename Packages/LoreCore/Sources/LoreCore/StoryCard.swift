import CoreGraphics
import Foundation

// The share card people post (Dec 23, second look the same day): the night's photo, full screen, under
// its own sky, with a big Lore mark, the name, who was there and the stops, like the night's page.
// Made for Instagram Stories first (1080x1920). These are its rules: what the words say, what fits,
// where everything sits. The drawing is in the app's StoryCardView.swift.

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
    /// The same in the card's points (the export is 3x). No words or prints go in either band.
    public static let safeInset = instagramChromePixels / 3
    /// The words' left and right edge, and the width between.
    public static let edge = 24.0
    public static let width = Double(ShareCardCanvas.size.width) - edge * 2

    // The top: the mark on the left, the day and the neighborhood on the right.
    public static let topY = safeInset + 1
    public static let wordmarkHeight = 38.0
    /// LoreWordmark.svg is 780.13 by 330.96.
    public static let wordmarkWidth = wordmarkHeight * 780.13 / 330.96
    public static let whenPoints = 11.5
    public static let whenLine = 16.0
    public static let whenWidth = width - wordmarkWidth - 16
    /// DM Mono: every letter is this wide, as a multiple of its size.
    public static let monoLetter = 0.6

    // The bottom: the name, the score and people, the stops.
    public static let bottomInset = safeInset + 3
    /// A line of the name, as a multiple of its type size.
    public static let titleLine = 1.06
    public static let rowGap = 12.0
    public static let rowHeight = 32.0
    /// Between the score, the hairline, the faces and the words.
    public static let rowSpace = 10.0
    public static let scorePoints = 32.0
    public static let peoplePoints = 14.0
    /// A face, the dark ring around it, and how far the next one slides over it.
    public static let face = 26.0
    public static let faceRing = 2.0
    public static let faceOverlap = 8.0
    public static let listGap = 16.0
    public static let stopLine = 24.0
    public static let stopPoints = 13.0
    public static let timePoints = 11.5
    public static let timeWidth = 38.0
    public static let columnGap = 10.0
    public static let dot = 8.0
    public static let routeWidth = 1.6

    /// The words, the stops' dots and the mark.
    public static let ink: UInt32 = 0xFBF7F1
    /// How strong the ink is on the stops' times.
    public static let timeInk = 0.72
    /// The score, and the route from the first stop to the last: Lore's pink, peach and lilac.
    public static let line: [UInt32] = [0xF9A8C9, 0xFFCBA4, 0xCDB4F6]

    // The scrim behind the words.
    public static let shade = CardRGB(r: 10.0 / 255, g: 6.0 / 255, b: 5.0 / 255)
    /// Behind the name, from the score's row down, and at the bottom of the card.
    public static let scrimTop = 0.64
    public static let scrimRow = 0.76
    public static let scrimBottom = 0.86
    /// Above the words it fades in over this height, along these stops, so there's no edge.
    public static let fadeHeight = 110.0
    public static let fade: [(location: Double, opacity: Double)] = [
        (0, 0), (0.2, 0.06), (0.4, 0.2), (0.6, 0.39), (0.8, 0.56), (1, scrimTop),
    ]

    /// With no photo the sky is dark already, so the words get a lighter shade of its own
    /// colour, starting under the big moon.
    public static let shadeAbove = 24.0
    public static let shadeTop = 0.35
    public static let shadeRow = 0.7
    public static let shadeBottom = 0.8

    // The sky across the top of a photo.
    /// Strongest where the mark and the date are, then gone before the faces in most photos.
    public static let skyHeight = 290.0
    public static let sky: [(location: Double, opacity: Double)] = [
        (0, 0.97), (0.38, 0.9), (0.44, 0.86), (0.72, 0.36), (1, 0),
    ]
    /// The moon over a photo: above the date, off the words.
    public static let moonSlot = NightSkySlot(x: -74, y: 52)
    public static let moonRadius = 15.0
    /// With no photo the sky is the whole card, and the moon is this much bigger.
    public static let bigMoonRadius = 40.0

    /// With no photo: right of the middle, between the date and the name however long it is.
    public static func bigMoonSlot(wordsTop: Double) -> NightSkySlot {
        NightSkySlot(x: -110, y: min(235, wordsTop - shadeAbove - bigMoonRadius))
    }

    /// The sky a night gets when nothing says where or when it was: pastel glows, no moon.
    /// Each is a colour, how strong, and its middle as a share of the card.
    public static let glows: [(hex: UInt32, opacity: Double, x: Double, y: Double)] = [
        (0xCDB4F6, 0.44, 0.85, 0.04), (0xF9A8C9, 0.38, 0.05, 0.4), (0xFFCBA4, 0.27, 0.95, 0.58),
    ]
    public static let glowReach = 270.0

    /// How strong the sky is over a photo, `y` points down the card.
    public static func skyOpacity(at y: Double) -> Double {
        let at = y / skyHeight
        guard at > 0 else { return sky[0].opacity }
        for i in 1..<sky.count where at <= sky[i].location {
            let from = sky[i - 1], to = sky[i]
            return from.opacity + (to.opacity - from.opacity) * (at - from.location) / (to.location - from.location)
        }
        return 0
    }

    /// `top` over `under`, `opacity` strong.
    public static func over(_ under: CardRGB, _ top: CardRGB, opacity: Double) -> CardRGB {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * opacity }
        return CardRGB(r: mix(under.r, top.r), g: mix(under.g, top.g), b: mix(under.b, top.b))
    }

    /// `photo`'s colour once the scrim is over it.
    public static func scrimmed(_ photo: CardRGB, opacity: Double) -> CardRGB { over(photo, shade, opacity: opacity) }
}

/// Where the card's bottom half sits, worked out from what's on it: the name's height, the row of
/// score and people, the stops, the small prints.
public struct StoryCardLayout: Equatable, Sendable {
    /// Under the row: the stops, with the prints beside them.
    public let listHeight: Double
    /// The words' first line to the card's bottom edge.
    public let wordsHeight: Double
    public let wordsTop: Double
    /// The stops' width: all of it, or what the prints leave.
    public let listWidth: Double
    /// Where, down the words, the score's row starts (0 to 1).
    public let rowAt: Double

    public init(titleHeight: Double, hasRow: Bool, rows: Int, prints: Int) {
        let box = StoryCardPrints.box(prints)
        listHeight = max(Double(rows) * StoryCardSpec.stopLine, Double(box.height))
        var height = titleHeight
        if hasRow { height += StoryCardSpec.rowGap + StoryCardSpec.rowHeight }
        if listHeight > 0 { height += StoryCardSpec.listGap + listHeight }
        wordsHeight = height + StoryCardSpec.bottomInset
        wordsTop = Double(ShareCardCanvas.size.height) - wordsHeight
        listWidth = StoryCardSpec.width - (prints > 0 ? Double(box.width) + StoryCardSpec.columnGap : 0)
        rowAt = (titleHeight + StoryCardSpec.rowGap) / wordsHeight
    }

    /// What's laid behind the words up from the card's bottom edge: how tall, and how strong down
    /// it. One gradient, so there's never a seam where it meets the photo or itself.
    public struct Shade: Equatable, Sendable {
        public struct Stop: Equatable, Sendable {
            public let location: Double
            public let opacity: Double
        }
        public let height: Double
        public let stops: [Stop]
    }

    /// Over a photo.
    public var scrim: Shade {
        shade(above: StoryCardSpec.fadeHeight, fade: StoryCardSpec.fade,
              row: StoryCardSpec.scrimRow, bottom: StoryCardSpec.scrimBottom)
    }

    /// Over the real sky, with no photo.
    public var skyShade: Shade {
        shade(above: StoryCardSpec.shadeAbove, fade: [(0, 0), (1, StoryCardSpec.shadeTop)],
              row: StoryCardSpec.shadeRow, bottom: StoryCardSpec.shadeBottom)
    }

    private func shade(above: Double, fade: [(location: Double, opacity: Double)], row: Double, bottom: Double) -> Shade {
        let height = above + wordsHeight
        var stops = fade.map { Shade.Stop(location: $0.location * above / height, opacity: $0.opacity) }
        stops.append(Shade.Stop(location: (above + rowAt * wordsHeight) / height, opacity: row))
        stops.append(Shade.Stop(location: 1, opacity: bottom))
        return Shade(height: height, stops: stops)
    }
}

// MARK: - The name

/// The night's name, broken into lines at the biggest size that suits its length.
public struct StoryCardTitle: Equatable, Sendable {
    public let size: Double
    public let lines: [String]

    /// The sizes, biggest first, and the most lines each may take. A long name gets smaller type
    /// before it gets taller, so the photo keeps the top half of the card.
    public static let steps: [(size: Double, maxLines: Int)] = [(46, 2), (42, 2), (36, 3), (31, 4), (27, 5)]
    /// A word wider than the card is only broken at this size or smaller.
    static let breaksWordsAt = 36.0

    /// How tall the name is on the card.
    public var height: Double { size * StoryCardSpec.titleLine * Double(lines.count) }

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

/// A stop as the card sees it.
public struct StoryCardStop: Equatable, Sendable {
    public let name: String
    /// Minutes after midnight, when it was logged with a time.
    public let minutes: Int?
    /// Someone's place (`PrivatePlace`): it isn't on the card at all.
    public let isPrivate: Bool

    public init(name: String, minutes: Int? = nil, isPrivate: Bool = false) {
        self.name = Self.oneLine(name)
        self.minutes = minutes
        self.isPrivate = isPrivate
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

/// One line of the route: a stop, or "+4 more".
public struct StoryCardRow: Equatable, Sendable {
    /// "8:15". Nil when the stop has none.
    public let time: String?
    public let name: String
    /// "Dante, 8:15 PM", "4 more".
    public let spoken: String

    /// The most lines on the card.
    public static let most = 4

    /// Up to four stops; with more, the first two, "+N more" and the last. A private stop leaves no
    /// trace, not even in the count.
    public static func rows(_ stops: [StoryCardStop]) -> [StoryCardRow] {
        let shown = stops.filter { !$0.isPrivate && !$0.name.isEmpty }
        guard shown.count > most, let last = shown.last else { return shown.map(row) }
        let left = shown.count - (most - 1)
        return shown.prefix(most - 2).map(row)
            + [StoryCardRow(time: nil, name: "+\(left) more", spoken: "\(left) more"), row(last)]
    }

    private static func row(_ stop: StoryCardStop) -> StoryCardRow {
        StoryCardRow(time: stop.minutes.map(clock), name: stop.name,
                     spoken: stop.minutes.map { "\(stop.name), \(clockLabel($0))" } ?? stop.name)
    }

    /// "8:15", "1:05": on a night out, morning or evening is plain.
    static func clock(_ minutes: Int) -> String {
        let wrapped = ((minutes % 1440) + 1440) % 1440
        let hour = (wrapped / 60) % 12
        return String(format: "%d:%02d", hour == 0 ? 12 : hour, wrapped % 60)
    }
}

// MARK: - The people

/// Who was there, from the night's "with" text: a few faces and "with Sam and Ava".
public struct StoryCardPeople: Equatable, Sendable {
    /// First names, or a group as it was typed ("the whole office").
    public let names: [String]
    /// Everyone but you, those counted but not named too.
    public let count: Int
    /// Who gets a face: up to three people, never a group.
    public let faces: [String]

    public static let mostFaces = 3

    /// Nil when nobody else was there.
    public init?(person: String) {
        let party = shareParty(person: person)
        guard party.others > 0 else { return nil }
        let shown = party.names.map(Self.first)
        names = shown.map(\.name)
        count = party.others
        faces = Array(shown.filter { !$0.isGroup }.map(\.name).prefix(Self.mostFaces))
    }

    /// "with Ade, Jess and 4 more", then shorter ways to say the same number of people.
    public var wordings: [String] {
        let others = count == 1 ? "with 1 other" : "with \(count) others"
        guard let first = names.first else { return [others] }
        guard count > 1 else { return ["with \(first)"] }
        let short = ["with \(first) and \(count - 1) more", others]
        guard names.count > 1 else { return short }
        return [count == 2 ? "with \(first) and \(names[1])" : "with \(first), \(names[1]) and \(count - 2) more"] + short
    }

    /// The fullest words that fit in `width` beside at least two faces, and how many faces go with
    /// them. One long name on its own is left for the card to cut.
    /// - measure: a text's width in the card's font.
    public func fitting(_ width: Double, measure: (String) -> Double) -> (words: String, faces: Int) {
        let least = min(2, faces.count)
        for words in wordings {
            for shown in stride(from: faces.count, through: least, by: -1)
            where Self.facesWidth(shown) + measure(words) <= width {
                return (words, shown)
            }
        }
        return (wordings[wordings.count - 1], least)
    }

    /// The faces and the space after them.
    static func facesWidth(_ count: Int) -> Double {
        guard count > 0 else { return 0 }
        let one = StoryCardSpec.face + StoryCardSpec.faceRing * 2
        return one + Double(count - 1) * (one - StoryCardSpec.faceOverlap) + StoryCardSpec.rowSpace
    }

    /// "Sam" for "Sam Lee". Typed words that aren't someone's first and last name stay whole: "the
    /// whole office", "Work friends", "Sam's roommates", "Uncle Bob".
    private static func first(_ typed: String) -> (name: String, isGroup: Bool) {
        let words = typed.split(separator: " ").map(String.init)
        guard words.count > 1 else { return (typed, false) }
        let notNames: Set<String> = ["the", "my", "our", "a", "an", "some", "all", "team", "uncle", "aunt"]
        let isName = !notNames.contains(words[0].lowercased())
            && words.allSatisfy { $0.first.map { $0.isLetter && !$0.isLowercase } ?? false }
            && !words[0].hasSuffix("'s") && !words[0].hasSuffix("\u{2019}s")
        return isName ? (words[0], false) : (typed, true)
    }
}

// MARK: - The small prints

/// One small print: its middle in `StoryCardPrints.box`, and its tilt.
public struct StoryCardPrint: Equatable, Sendable {
    public let center: CGPoint
    public let degrees: Double
}

/// Up to two of the night's other photos, tilted, beside the stops.
public enum StoryCardPrints {
    public static let most = 2
    /// A print with its white edge.
    public static let size = CGSize(width: 68, height: 84)
    public static let border = 3.0

    /// The room the prints take, tilted corners and all.
    public static func box(_ count: Int) -> CGSize {
        switch count {
        case ...0: return .zero
        case 1: return CGSize(width: 78, height: 92)
        default: return CGSize(width: 114, height: 98)
        }
    }

    /// Back to front.
    public static func places(_ count: Int) -> [StoryCardPrint] {
        switch count {
        case ...0: return []
        case 1: return [StoryCardPrint(center: CGPoint(x: 39, y: 46), degrees: 6)]
        default: return [StoryCardPrint(center: CGPoint(x: 39, y: 46), degrees: -7),
                         StoryCardPrint(center: CGPoint(x: 75, y: 52), degrees: 6)]
        }
    }

    /// The night's other photos for the prints: ones already on the phone, from other stops than
    /// the main photo and each other where there are any. None without a main photo.
    ///
    /// Someone's place stays off the card, photos too. On a night with one, a photo that isn't tied
    /// to a stop could be from there, so it's left out.
    /// - stops: the stop each photo was taken at, when known.
    public static func pick(photos: [String], stops: [String: Int], main: String?, privateStops: Set<Int>,
                            loaded: Set<String>) -> [String] {
        guard let main else { return [] }
        var seen: Set<String> = [main]
        var left = photos.filter { photo in
            guard loaded.contains(photo), seen.insert(photo).inserted else { return false }
            guard !privateStops.isEmpty else { return true }
            return stops[photo].map { !privateStops.contains($0) } ?? false
        }
        var used = Set([stops[main]].compactMap { $0 })
        var picked: [String] = []
        while picked.count < most, !left.isEmpty {
            // A stop not on the card yet, then a photo of no particular stop, then any.
            let at = left.firstIndex { stops[$0].map { !used.contains($0) } ?? false }
                ?? left.firstIndex { stops[$0] == nil } ?? 0
            let photo = left.remove(at: at)
            if let stop = stops[photo] { used.insert(stop) }
            picked.append(photo)
        }
        return picked
    }
}

// MARK: - What the card says

public struct StoryCardContent: Equatable, Sendable {
    /// The night's name.
    public let title: String
    /// "Sat, Dec 19", or nil when the date isn't known.
    public let day: String?
    /// "West Village".
    public let area: String?
    /// "9.1", only on a night you loved (`score(_:loved:)`).
    public let score: String?
    public let people: StoryCardPeople?
    /// The route, top to bottom. Empty when it would only repeat the name.
    public let rows: [StoryCardRow]

    public static let untitled = "A night out"

    /// - score: nil until night scores are unlocked.
    /// - date: the night's "yyyy-MM-dd".
    public init(title: String, stops: [StoryCardStop], person: String = "", score: Double? = nil, loved: Bool = false,
                date: String = "", area: String? = nil, locale: Locale = .current) {
        let clean = StoryCardStop.oneLine(title)
        self.title = clean.isEmpty ? Self.untitled : clean
        let all = StoryCardRow.rows(stops)
        // A night named after its one stop says it once.
        rows = all.count == 1 && all[0].name.lowercased() == clean.lowercased() ? [] : all
        people = StoryCardPeople(person: person)
        self.score = Self.score(score, loved: loved)
        day = formatShareCardDay(date) == nil ? nil : formatDateLabelWeekday(date, locale: locale)
        let place = StoryCardStop.oneLine(area ?? "")
        self.area = place.isEmpty ? nil : place
    }

    /// The number goes on the card only when the night is one you loved: nobody posts a low score
    /// by accident.
    static func score(_ score: Double?, loved: Bool) -> String? {
        guard loved, let score, score.isFinite else { return nil }
        return String(format: "%.1f", score)
    }

    /// The row under the name: the score, the people, or both.
    public var hasRow: Bool { score != nil || people != nil }
    /// Any stop with a time gives the list its time column.
    public var hasTimes: Bool { rows.contains { $0.time != nil } }

    /// "Share card: WV Holiday Bar Crawl. Sat, Dec 19, West Village. Scored 9.1, with Sam and Ava.
    /// Dante, 8:15 PM. Smalls, 10 PM. 2 small photos."
    public func spoken(people words: String?, prints: Int) -> String {
        var parts = ["Share card: \(title)"]
        let when = [day, area].compactMap { $0 }.joined(separator: ", ")
        if !when.isEmpty { parts.append(when) }
        switch (score, words) {
        case (let score?, let words?): parts.append("Scored \(score), \(words)")
        case (let score?, nil): parts.append("Scored \(score)")
        case (nil, let words?): parts.append(words)
        case (nil, nil): break
        }
        parts += rows.map(\.spoken)
        if prints > 0 { parts.append(prints == 1 ? "1 small photo" : "\(prints) small photos") }
        return parts.joined(separator: ". ")
    }
}
