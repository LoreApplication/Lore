import Foundation

// The share card's "Night mode" design: the pure parts (contrast maths for the photo background,
// the route, the score ticket, the 0-photo receipt, the date lines). The drawing is in the app's
// ShareCard.swift.

// MARK: - Contrast

/// One sRGB colour, each channel 0...1 (gamma-encoded, as stored in an 8-bit image).
public struct CardRGB: Equatable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// From 0xRRGGBB.
    public init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    public var luminance: Double {
        0.2126 * srgbToLinear(r) + 0.7152 * srgbToLinear(g) + 0.0722 * srgbToLinear(b)
    }

    /// Each channel multiplied by `k` in sRGB and clamped to 0...1: what CSS `brightness(k)`
    /// and the card's darkening do to a pixel.
    public func scaled(by k: Double) -> CardRGB {
        CardRGB(r: min(1, max(0, r * k)), g: min(1, max(0, g * k)), b: min(1, max(0, b * k)))
    }
}

/// An sRGB channel (0...1) in linear light, as WCAG defines it.
public func srgbToLinear(_ c: Double) -> Double {
    c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

/// WCAG contrast ratio between two relative luminances, 1 to 21. The order doesn't matter.
public func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
    let hi = max(l1, l2), lo = min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)
}

/// The `p`th percentile (0...100) of `values`, interpolating between the two nearest ranks
/// (numpy's default, which the mockups' palette.py uses). 0 for no values.
public func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let rank = min(max(p, 0), 100) / 100 * Double(sorted.count - 1)
    let lo = Int(rank.rounded(.down))
    let hi = min(lo + 1, sorted.count - 1)
    let t = rank - Double(lo)
    return sorted[lo] + (sorted[hi] - sorted[lo]) * t
}

/// How dark the share card's blurred photo background has to be. The rule (palette.py, the
/// mockups' source): the brightest 5% of the blurred photo, after darkening, still gives at least
/// 7:1 against the cream title text. The factor is the largest on a 0.02 grid from 1.0 down to
/// 0.1 that passes.
public enum NightBackdropMath {
    /// The card's title ink (#F3EEE6), the lightest text set straight on the background.
    public static let titleInk = CardRGB(hex: 0xF3EEE6)
    /// WCAG AAA for normal text.
    public static let minContrast = 7.0
    /// The percentile of the background's luminance that has to clear `minContrast`.
    public static let percentileChecked = 95.0
    /// The darkest the background gets, even when nothing on the grid passes.
    public static let floorFactor = 0.1

    /// The brightest a background can be and still give `ratio`:1 against text of luminance
    /// `textLuminance`.
    public static func maxBackgroundLuminance(textLuminance: Double, ratio: Double) -> Double {
        (textLuminance + 0.05) / ratio - 0.05
    }

    /// The 95th-percentile luminance of `pixels` once each is multiplied by `factor`.
    public static func luminance95(_ pixels: [CardRGB], factor: Double) -> Double {
        percentile(pixels.map { $0.scaled(by: factor).luminance }, percentileChecked)
    }

    /// The brightness factor (1.0 is unchanged) for a background made of `pixels`. 1.0 for no
    /// pixels.
    public static func brightnessFactor(for pixels: [CardRGB], text: CardRGB = NightBackdropMath.titleInk,
                                        minContrast: Double = NightBackdropMath.minContrast) -> Double {
        guard !pixels.isEmpty else { return 1 }
        let target = maxBackgroundLuminance(textLuminance: text.luminance, ratio: minContrast)
        // The grid: 1.00, 0.98, ... 0.12. Darker always lowers the percentile, so the passing
        // steps are one run at the end: binary search for its first step.
        let steps = 45
        func factor(_ k: Int) -> Double { Double(100 - 2 * k) / 100 }
        func passes(_ k: Int) -> Bool { luminance95(pixels, factor: factor(k)) <= target }
        var lo = 0, hi = steps   // `hi` == steps means "none passed"
        while lo < hi {
            let mid = (lo + hi) / 2
            if passes(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo < steps ? factor(lo) : floorFactor
    }
}

// MARK: - Layout

/// How the share card lays out its photos. The card picks it from the photo count; nobody
/// chooses it. Slot 1 of the picks is always the main photo, drawn as the big polaroid.
public enum CardLayout: CaseIterable, Equatable {
    /// No photos: a paper "night receipt" of the stops.
    case receipt
    /// The main photo alone, large.
    case single
    /// The main photo, with one smaller photo on the right.
    case pair
    /// The main photo, with one smaller photo on each side.
    case trio
    /// The main photo, with three smaller photos around it.
    case quad

    /// The most photos a card holds.
    public static let maxPhotos = 4

    /// The layout for a card with `photoCount` photos. More than `maxPhotos` is drawn as
    /// `maxPhotos`; a negative count as none.
    public static func forPhotoCount(_ photoCount: Int) -> CardLayout {
        switch photoCount {
        case ..<1: return .receipt
        case 1: return .single
        case 2: return .pair
        case 3: return .trio
        default: return .quad
        }
    }

    /// How many photos this layout draws.
    public var photoCount: Int {
        switch self {
        case .receipt: return 0
        case .single: return 1
        case .pair: return 2
        case .trio: return 3
        case .quad: return 4
        }
    }
}

// MARK: - Times and the route

/// "9 PM", "9:15 PM", "12:10 AM" from minutes since midnight. Minutes past 24:00 wrap.
public func clockLabel(_ minutes: Int) -> String {
    let wrapped = ((minutes % 1440) + 1440) % 1440
    let h24 = wrapped / 60
    let m = wrapped % 60
    let ampm = h24 < 12 ? "AM" : "PM"
    var h12 = h24 % 12
    if h12 == 0 { h12 = 12 }
    return m == 0 ? "\(h12) \(ampm)" : String(format: "%d:%02d %@", h12, m, ampm)
}

/// A stop as the share card sees it: its name and, when it was logged, its time.
public struct ShareCardStop: Equatable {
    public let name: String
    public let timeMinutes: Int?

    public init(name: String, timeMinutes: Int? = nil) {
        self.name = name
        self.timeMinutes = timeMinutes
    }

    /// "9:15 PM", or nil when the stop has no time.
    public var timeLabel: String? { timeMinutes.map(clockLabel) }
}

/// "The route" on the card: each stop with its time, joined by arrows, wrapping between stops.
/// A stop with no time shows its name only. Past `maxStops` the rest become "+N more".
public struct ShareRoute: Equatable {
    public struct Item: Equatable {
        public let time: String?
        public let name: String
        /// An arrow follows this stop (every stop but the last shown, unless "+N more" follows).
        public let arrowAfter: Bool
    }

    public static let maxStops = 6

    public let items: [Item]
    /// Stops left off the end ("+2 more"), 0 when all fit.
    public let moreCount: Int

    public init(stops: [ShareCardStop], maxStops: Int = ShareRoute.maxStops) {
        let named = stops.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let shown = Array(named.prefix(max(0, maxStops)))
        let more = named.count - shown.count
        moreCount = more
        items = shown.enumerated().map { i, stop in
            Item(time: stop.timeLabel, name: stop.name.trimmingCharacters(in: .whitespacesAndNewlines),
                 arrowAfter: i < shown.count - 1 || more > 0)
        }
    }

    /// "+2 more", or nil.
    public var moreLabel: String? { moreCount > 0 ? "+\(moreCount) more" : nil }
    public var isEmpty: Bool { items.isEmpty }
}

// MARK: - The score

/// What the score ticket (and the receipt) shows: the number once night scores are unlocked,
/// the band label while they're locked, or a dash when there's neither.
public enum ShareCardScore: Equatable {
    case number(String)
    case label(String)
    case missing

    /// `score` is nil while scores are locked; `bandLabel` then stands in for it.
    public init(score: Double?, bandLabel: String?) {
        if let score {
            self = .number(String(format: "%.1f", score))
        } else if let label = bandLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            self = .label(label)
        } else {
            self = .missing
        }
    }

    public var text: String {
        switch self {
        case .number(let s): return s
        case .label(let s): return s
        case .missing: return "—"
        }
    }

    /// "out of 10" goes under a number only.
    public var showsOutOfTen: Bool {
        if case .number = self { return true }
        return false
    }
}

// MARK: - The ticket's party

/// How many people were out, you included, from the card's "with" text: "" is 1, "Sam" 2,
/// "Sam and Maya" 3, "Ben, Jake & Sam" 4. People counted but not named add up too: "Sam, Nia and
/// 2 more" and "Sam, Nia +2" are 5. "You" and "just me" are you, so they add nobody. Names aren't
/// compared: two friends called Sam are two people.
public func sharePartySize(person: String) -> Int {
    let joiners = #"\s+and\s+|[&+;/\n]"#
    let text = (" " + person + " ").replacingOccurrences(of: joiners, with: " , ",
                                                         options: [.regularExpression, .caseInsensitive])
    let onlyYou: Set<String> = ["you", "me", "myself", "just me", "solo", "alone", "no one", "nobody"]
    var others = 0
    for part in text.split(separator: ",") {
        let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !onlyYou.contains(name.lowercased()) else { continue }
        others += unnamedPeople(name) ?? 1
    }
    return 1 + others
}

/// 2 for "2", "2 more", "2 others" and "2 friends"; nil for a name ("Sam", "50 Cent").
private func unnamedPeople(_ part: String) -> Int? {
    let pattern = #"^[0-9]{1,3}(\s+(more|others?|friends?|people))?$"#
    guard part.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
    return Int(part.prefix(while: { "0123456789".contains($0) }))
}

/// The ticket's line for a party of `partySize`, you included: "Admit one" on your own, "Admit
/// three" for you and two friends, and a number past twelve ("Admit 13").
public func shareAdmitLine(partySize: Int) -> String {
    let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                 "eleven", "twelve"]
    let size = max(1, partySize)
    return "Admit " + (size <= words.count ? words[size - 1] : "\(size)")
}

// MARK: - The 0-photo receipt

/// The paper receipt a card with no photos shows: the stops with their times, how many, who
/// with, the night score circled, and a sign-off.
public struct ShareReceipt: Equatable {
    public struct Row: Equatable {
        public let time: String?
        public let name: String
    }

    public static let maxRows = 6
    public static let thanks = "Thank you. Come again."

    public let rows: [Row]
    /// Stops left off the bottom ("+2 more"), 0 when all fit.
    public let moreCount: Int
    public let stopCount: Int
    /// The "With" line's name, nil when the night has no one.
    public let with: String?
    public let score: ShareCardScore
    /// "Four stops, one night" under the receipt; nil with no stops.
    public let footer: String?

    public init(stops: [ShareCardStop], person: String, score: ShareCardScore,
                maxRows: Int = ShareReceipt.maxRows) {
        let named = stops.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let shown = named.prefix(max(0, maxRows))
        rows = shown.map { Row(time: $0.timeLabel, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        moreCount = named.count - shown.count
        stopCount = named.count
        let who = person.trimmingCharacters(in: .whitespacesAndNewlines)
        with = who.isEmpty ? nil : who
        self.score = score
        footer = ShareReceipt.footerLine(stopCount: named.count)
    }

    public var moreLabel: String? { moreCount > 0 ? "+\(moreCount) more" : nil }

    /// "One stop, one night", "Four stops, one night"; nil for no stops.
    public static func footerLine(stopCount: Int) -> String? {
        guard stopCount > 0 else { return nil }
        let words = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
                     "Eleven", "Twelve"]
        let count = stopCount <= words.count ? words[stopCount - 1] : "\(stopCount)"
        return "\(count) \(stopCount == 1 ? "stop" : "stops"), one night"
    }
}

// MARK: - Dates

private func storedDay(_ s: String) -> Date? {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return nil }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    return storedDayCalendar().date(from: comps)
}

private func formatStoredDay(_ date: Date, _ format: String, locale: Locale) -> String {
    let calendar = storedDayCalendar()
    let f = DateFormatter()
    f.locale = locale   // set before `calendar`: a new locale resets it
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = format
    return f.string(from: date)
}

/// The card's date line with the weekday: "Sun, Dec 6, 2026" for a stored "2026-12-06", in
/// `locale`'s language and the Gregorian calendar. nil for anything that isn't yyyy-MM-dd.
public func formatShareCardDay(_ s: String, locale: Locale = .current) -> String? {
    storedDay(s).map { formatStoredDay($0, "EEE, MMM d, yyyy", locale: locale) }
}

/// The orange date stamp on the main photo, like a film camera's: "12 06 '26" for 2026-12-06.
/// nil for anything that isn't yyyy-MM-dd.
public func shareCardStamp(_ s: String) -> String? {
    storedDay(s).map { formatStoredDay($0, "MM dd ''yy", locale: Locale(identifier: "en_US_POSIX")) }
}
