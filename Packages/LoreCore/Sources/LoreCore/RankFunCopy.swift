import Foundation

/// The words of the capped, fun ranking inside logging (mockups/rank-fun, R3).
/// Spots: Loved it / Good / Meh. Nights: Great night / Good night / Meh (Ben).
public enum RankFunCopy {
    /// The separator between meta segments ("7:30 PM · Dinner · East Village"): a line may break
    /// before the dot, never after it (a no-break space glues the dot to the next segment), so a
    /// line never ends with "·" at large text.
    public static let dot = " ·\u{00A0}"

    /// Segments joined with `dot`; empty ones are left out. Each segment's own spaces are no-break
    /// spaces, so "11:45 PM" or "East Village" never splits: lines break only before a dot.
    public static func meta(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
            .joined(separator: dot)
    }

    public static func spotBand(_ b: Bucket) -> String {
        switch b {
        case .loved: return "Loved it"
        case .fine: return "Good"
        case .meh: return "Meh"
        }
    }

    public static func nightBand(_ b: Bucket) -> String {
        switch b {
        case .loved: return "Great night"
        case .fine: return "Good night"
        case .meh: return "Meh"
        }
    }

    public static func gutQuestion(_ name: String) -> String { "How was \(displayName(name))?" }

    public static let gutHint = "Quick gut take, then a few face-offs."

    public static let showdownKicker = "Tonight's showdown"

    public static func showdownTitle(_ a: String, _ b: String) -> String { "\(displayName(a)) vs \(displayName(b))" }

    public static func showdownSub(_ b: Bucket) -> String {
        switch b {
        case .loved: return "Both great. Which was better?"
        case .fine: return "Both good. Which was better?"
        case .meh: return "Both meh. Which was better?"
        }
    }

    public static func takesIt(_ name: String) -> String { "\(displayName(name)) takes it" }

    public static let compareQuestion = "Which was better?"
    public static let nightQuestion = "Which night was better?"
    public static let fromSpots = "from your spots" + dot + "tap to change"
    public static let nightGutQuestion = "How was the night?"

    /// The live chip on a face-off: where the stop stands so far. `range` is the insert slots it
    /// can still take in a list of `listCount` others. Shown once it is sure to beat someone.
    public static func liveChip(name: String, range: ClosedRange<Int>, listCount: Int) -> String? {
        guard range.upperBound < listCount else { return nil }
        if range.lowerBound == range.upperBound { return "\(displayName(name))\(dot)#\(range.lowerBound + 1) so far" }
        return "\(displayName(name))\(dot)top \(range.upperBound + 1) so far"
    }

    /// The line over the 2 px bar, and how full the bar is.
    public static func progress(_ step: LogRankStep, stopCount: Int) -> (label: String, fraction: Double) {
        let n = max(1, stopCount)
        switch step {
        case .gut(let i), .compare(let i, _):
            return ("Stop \(i + 1) of \(stopCount)", Double(i + 1) / Double(n))
        case .showdown:
            return ("Tonight's spots", 1)
        case .nightGut, .night:
            return ("The night", 1)
        case .done:
            return ("Saved", 1)
        }
    }

    /// "#2", or "~#12" for an estimate.
    public static func rankText(_ p: SpotPlacement) -> String { rankText(position: p.position, estimated: p.estimated) }

    public static func rankText(position: Int, estimated: Bool) -> String { "\(estimated ? "~" : "")#\(position)" }

    /// "of 24", after a place's rank as it lands. Nil for the last in its list: "#14 of 14" says it came last.
    public static func ofTotal(_ p: SpotPlacement) -> String? { p.position < p.total ? "of \(p.total)" : nil }

    /// VoiceOver, as a place lands: "Dante, #3 of 24 in your bars, below Smalls, above Attaboy".
    public static func landedSpoken(name: String, _ p: SpotPlacement, above: String? = nil, below: String? = nil) -> String {
        let rank = [(p.estimated ? "about " : "") + "#\(p.position)", ofTotal(p), inYourList(p)].compactMap { $0 }
        return [displayName(name), rank.joined(separator: " "), above.map { "below \(displayName($0))" },
                below.map { "above \(displayName($0))" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// "bars", as the Lists tab calls them.
    public static func places(_ c: Category) -> String {
        if let shelf = ListShelfKind.allCases.first(where: { $0.category == c }) { return shelf.plural }
        switch c {
        case .coffee: return "coffee spots"
        case .activity: return "activities"
        default: return "other places"
        }
    }

    /// Under a place's name on the page after ranking, beside its "#1": "in your bars", or "first in
    /// your bars" while it's the only one.
    public static func inYourList(_ p: SpotPlacement) -> String {
        (p.total <= 1 ? "first in your " : "in your ") + places(p.category)
    }

    public static let sharpen = "We'll sharpen this as you log more"

    /// In place of the scores card, on the first reveal only.
    public static let firstLogNext = "Your next night gets ranked against this one."

    /// "3-week streak", only from 2 weeks in a row.
    public static func streak(weeks: Int) -> String? { weeks >= 2 ? "\(weeks)-week streak" : nil }
    public static let streakSub = "A night logged every week"

    /// "Sat, Dec 12 · 3 stops" above the night's title. A date that isn't yyyy-MM-dd is shown as is.
    public static func savedDateLine(date: String, stopCount: Int, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        var day = date
        let calendar = storedDayCalendar()
        if let parts = storedDayParts(date), let d = calendar.date(from: parts) {
            day = DateLabelFormatters.shared.string(d, "EEE, MMM d", locale: locale, calendar: calendar)
        }
        let stops = stopCount == 0 ? "" : "\(stopCount) stop\(stopCount == 1 ? "" : "s")"
        return meta([day, stops])
    }

    /// A blank name reads "this spot".
    static func displayName(_ name: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "this spot" : t
    }
}
