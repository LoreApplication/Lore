import Foundation

// The facelift applied to the screens (facelift-v2 mockups, Dec 19: Feed, the night page,
// Profile, Lists). The pure pieces live here, Foundation only, so tests can check them: the
// pastel faces, the feed cover's chips, the night page's header lines and its top bar.

// MARK: - Pastel faces

/// The mockups' faces: a pastel disc with the initial in `FaceliftPalette.ink`. The five tones
/// are the mockup's (`FACE`): pink, peach, lilac, mint, sky. The same person always gets the
/// same tone (`FaceTone.stableHash` of `FaceTone.key`).
public enum PastelFace {
    public static let tones: [UInt32] = [0xF9A8C9, 0xFFCBA4, 0xCDB4F6, 0xA7EBCB, 0xB5D3FF]

    public static func index(id: String?, name: String) -> Int {
        Int(FaceTone.stableHash(FaceTone.key(id: id, name: name)) % UInt32(tones.count))
    }

    public static func tone(id: String?, name: String) -> UInt32 { tones[index(id: id, name: name)] }

    /// A tone for an opaque key the app already uses for faces ("u:<id>", a username). "u:<id>"
    /// and the bare id, in either case, give the same tone, so a person has one face everywhere
    /// (main's #335 audit finding 199).
    public static func tone(key: String) -> UInt32 {
        var bare = key.lowercased()
        if bare.hasPrefix("u:") { bare.removeFirst(2) }
        return tones[Int(FaceTone.stableHash("u:" + bare) % UInt32(tones.count))]
    }
}

// MARK: - Feed cover chips

/// The dark glass chips on a feed card's cover (`.chip.dk`): "#1 · 9.6" at the top left for one
/// of the owner's top 3 nights, else only the score (never a low rank); the photo count at the
/// top right.
public enum FeedCoverChips {
    /// The rank part ("#1"), only for ranks 1 to 3.
    public static func rank(_ rank: Int?) -> String? {
        guard let rank, (1...3).contains(rank) else { return nil }
        return "#\(rank)"
    }

    /// The score as the card shows it ("9.6"), or the band words while scores are hidden.
    public static func score(_ score: Double, scoresVisible: Bool, band: String) -> String {
        scoresVisible ? String(format: "%.1f", score) : band
    }

    /// The photo count chip's number, or nil with no photos.
    public static func photoCount(_ count: Int) -> String? { count > 0 ? "\(count)" : nil }

    /// What VoiceOver reads for the rank chip ("Number 1, score 9.6").
    public static func spoken(rank: Int?, scoreText: String, scoresVisible: Bool) -> String {
        let score = scoresVisible ? "score \(scoreText)" : scoreText
        if let r = self.rank(rank) { return "Number \(r.dropFirst()), \(score)" }
        return scoresVisible ? "Score \(scoreText)" : scoreText
    }
}

// MARK: - The night page's header

/// The lines under the night page's big title, from "the details" rows the night already has.
public enum NightHeaderLines {
    /// The kicker over the title: the night's day ("Sat, Oct 31").
    public static func kicker(_ rows: [NightDetail]) -> String? {
        rows.first { $0.kind == .when }?.answer
    }

    /// The mono line under the rank chip: "7:30 PM – 2:30 AM · East Village", each part only
    /// when the night has it.
    public static func timesAndPlace(_ rows: [NightDetail]) -> String? {
        func answer(_ kind: NightDetail.Kind) -> String? { rows.first { $0.kind == kind }?.answer }
        var times = answer(.outAt) ?? ""
        if let end = answer(.wrappedAt), !times.isEmpty { times += " \u{2013} " + end }
        let parts = [times, answer(.place) ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// The rank chip's rank ("#1") and the rest of the existing rank line after it ("your #1 of
    /// 24" is split into "your ", "#1" and " of 24"), so the number can carry the gradient.
    public static func splitRank(_ line: String) -> (lead: String, rank: String, rest: String)? {
        guard let hash = line.firstIndex(of: "#") else { return nil }
        var end = line.index(after: hash)
        while end < line.endIndex, line[end].isNumber { end = line.index(after: end) }
        guard end > line.index(after: hash) else { return nil }
        return (String(line[..<hash]), String(line[hash..<end]), String(line[end...]))
    }
}

/// The night page's top bar: the back, share and more circles float over the cover with no bar
/// behind them; as the big title scrolls up toward them a chrome bar (blur and `--chrome`) fades
/// in, fully there before the title's first line reaches the bar, and once the title is gone
/// under the bar its name shows small in the middle. So the big title never runs into the
/// buttons (the #354 screenshot 167-night-page-details).
public enum NightHeaderChrome {
    /// The circles' size and the gap around them, in points.
    public static let button: Double = 44
    public static let gap: Double = 6
    /// The bar's height under the status bar.
    public static var barHeight: Double { button + 2 * gap }
    /// How far before the title reaches the bar the bar starts to fade in.
    public static let fade: Double = 48
    /// The mockup's full-bleed cover (`#nCover`) and how far the title block rises into it.
    public static let coverHeight: Double = 420
    public static let titleOverlap: Double = 176

    public struct State: Equatable {
        /// The bar's chrome, 0 (none) to 1 (solid).
        public let barOpacity: Double
        /// The night's name small in the bar.
        public let showsCompactTitle: Bool
    }

    /// The bar for a title whose top and bottom are `titleMinY` and `titleMaxY` points from the
    /// top of the screen, under a bar whose bottom is `barBottom` points from the top.
    public static func state(titleMinY: Double, titleMaxY: Double, barBottom: Double) -> State {
        let raw = (barBottom + fade - titleMinY) / fade
        let opacity = raw.isFinite ? min(1, max(0, raw)) : 1
        return State(barOpacity: opacity, showsCompactTitle: titleMaxY <= barBottom)
    }

    /// Whether the title shows through behind the buttons: any of it is inside the bar's band
    /// while the bar isn't solid. Never true for `state`'s answers.
    public static func collides(titleMinY: Double, titleMaxY: Double, barBottom: Double) -> Bool {
        let s = state(titleMinY: titleMinY, titleMaxY: titleMaxY, barBottom: barBottom)
        let overlaps = titleMinY < barBottom && titleMaxY > 0
        return overlaps && s.barOpacity < 1
    }

    /// The compact title's room: between the back circle on the left and the share and more
    /// circles on the right, at `width` points wide with `edge` points at each side.
    public static func compactTitleWidth(screenWidth width: Double, edge: Double = 16,
                                         spacing: Double = 10) -> Double {
        // Centered, so it gets the same room each side: the right side's two circles.
        let side = edge + 2 * button + spacing + spacing
        return max(0, width - 2 * side)
    }
}

// MARK: - Profile numbers

/// One number under the profile's header (`#pstats`): "31" over "nights" in mono. Counts of your
/// own nights, spots and streak only: never followers or following (CopyLintTests).
public struct FaceliftProfileStat: Equatable, Identifiable {
    public let value: String
    public let label: String
    public var id: String { label }

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }

    /// Nights and spots once you have any, and the streak from 2 weeks on (as `RankFunCopy.streak`
    /// words it: one week is never a streak).
    public static func own(nights: Int, spots: Int, streakWeeks: Int?) -> [FaceliftProfileStat] {
        var out: [FaceliftProfileStat] = []
        if nights > 0 { out.append(FaceliftProfileStat(value: "\(nights)", label: nights == 1 ? "night" : "nights")) }
        if spots > 0 { out.append(FaceliftProfileStat(value: "\(spots)", label: spots == 1 ? "spot" : "spots")) }
        if let weeks = streakWeeks, RankFunCopy.streak(weeks: weeks) != nil {
            out.append(FaceliftProfileStat(value: "\(weeks)", label: "week streak"))
        }
        return out
    }

    /// What VoiceOver reads: "31 nights".
    public var spoken: String { "\(value) \(label)" }
}

// MARK: - Motion and chips

/// How dark the glass under a photo chip is: rgba(20, 18, 16, opacity) over the photo. 0.78 (the
/// mockup's was 0.66) keeps the pastel "#1" at 4.5:1 even over a white photo.
public enum FaceliftPhotoChip {
    public static let opacity: Double = 0.78
    public static let glass: UInt32 = 0x141210
}

/// The night chip's sheen (`@keyframes sheen`, 3.6 s, starting 1.1 s in): it waits off the chip
/// for the first 62% of each cycle, then crosses from -60 to 320 pt, easing in and out.
public enum FaceliftSheenPath {
    public static let cycle: Double = 3.6
    public static let wait: Double = 1.1
    public static let from: Double = -60
    public static let to: Double = 320

    public static func offset(seconds: Double) -> Double {
        guard seconds.isFinite, seconds >= wait else { return from }
        let t = (seconds - wait).truncatingRemainder(dividingBy: cycle) / cycle
        guard t > 0.62 else { return from }
        let u = (t - 0.62) / 0.38
        // cubic-bezier(.5, 0, .3, 1), close enough: an ease-in-out on u.
        let eased = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
        return from + (to - from) * eased
    }
}

/// The night map's pins pop in one after another (`pop(e, 520 + i * 160, …)`).
public enum FaceliftPinPop {
    public static func delay(number: Int) -> Double { 0.52 + 0.16 * Double(max(0, number - 1)) }
}
