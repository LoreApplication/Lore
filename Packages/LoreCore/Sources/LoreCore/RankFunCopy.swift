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

    public static let gutHint = "Quick gut take. Then a couple of face-offs."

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

    /// Showdown B: the best stop of the night, across categories. Ranks don't change.
    public static let bestStopKicker = "Best of the night"
    public static let bestStopTitle = "Which stop made the night?"
    public static let bestStopSub = "Pick one. Your ranks stay as they are."
    /// The winner's chip, and the line on its row on Saved.
    public static let bestStopTag = "Best of the night"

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

    /// "dinner spots", "club spot".
    public static func spotNoun(_ c: Category, count: Int) -> String {
        "\(c.label.lowercased()) spot\(count == 1 ? "" : "s")"
    }

    /// "#2", or "~#12" for an estimate.
    public static func rankText(_ p: SpotPlacement) -> String { "\(p.estimated ? "~" : "")#\(p.position)" }

    /// The climb's headline: "New #1!" for a new #1, else "Dante lands" (the rank follows in accent).
    public static func landsTitle(name: String, _ p: SpotPlacement) -> String {
        p.isNewNumberOne ? "New #1!" : "\(displayName(name)) lands"
    }

    public static func landsSub(name: String, _ p: SpotPlacement) -> String {
        if p.firstInList { return "Your first \(spotNoun(p.category, count: 1))" }
        if p.isNewNumberOne { return "\(displayName(name)) tops your \(p.total) \(spotNoun(p.category, count: p.total))." }
        return "of your \(p.total) \(spotNoun(p.category, count: p.total))"
    }

    /// The pill on the new row: "~#12", "New #1", "Top 3", or none.
    public static func pill(_ p: SpotPlacement) -> String? {
        if p.estimated { return rankText(p) }
        if p.isNewNumberOne { return "New #1" }
        if p.position <= 3 && !p.firstInList && p.total > 3 { return "Top 3" }
        return nil
    }

    /// "Beat Los Tacos No. 1 and Smalls" from the (up to two) spots right below it.
    public static func beatLine(_ names: [String]) -> String? {
        let n = names.prefix(2).map { displayName($0) }
        switch n.count {
        case 0: return nil
        case 1: return "Beat \(n[0])"
        default: return "Beat \(n[0]) and \(n[1])"
        }
    }

    public static func placedLine(faceOffs: Int) -> String {
        switch faceOffs {
        case 0: return "Placed from your gut take"
        case 1: return "Placed after 1 face-off"
        default: return "Placed after \(faceOffs) face-offs"
        }
    }

    public static let sharpen = "We'll sharpen this as you log more"

    /// Under the climb: what comes next. Nil name: the night.
    public static func nextLine(_ name: String?) -> String {
        name.map { "Next: \(displayName($0))" } ?? "Next: the night"
    }

    public static let autoAdvanceHint = "Moves on by itself. Tap anywhere to skip."

    /// The first log's reveal: nothing to compare against yet, so it celebrates the start.
    public static let firstLogTitle = "Your first #1!"
    public static let firstLogSub = "Your lists start tonight. Every night you log climbs from here."

    /// A climb screen is worth showing only when there's something to climb past: not on the
    /// first log (the reveal celebrates instead), and not for a spot alone in its list.
    public static func showsClimb(_ p: SpotPlacement, firstLog: Bool) -> Bool {
        !firstLog && p.total > 1
    }

    /// Beside the big "#2" on the Saved reveal.
    public static func savedRankSub(total: Int) -> String { total <= 1 ? "Your first night" : "of your nights" }

    /// "3-week streak", only from 2 weeks in a row.
    public static func streak(weeks: Int) -> String? { weeks >= 2 ? "\(weeks)-week streak" : nil }
    public static let streakSub = "A night logged every week"

    /// A row of tonight's spots on the Saved reveal. `firstInList` there means the list was empty
    /// before tonight: "Your first" only while it is the list's only spot.
    public static func savedSpotLine(_ p: SpotPlacement) -> String {
        let noun = spotNoun(p.category, count: p.total)
        if p.firstInList && p.total == 1 { return "Your first \(spotNoun(p.category, count: 1))\(dot)\(spotBand(p.bucket))" }
        if p.isNewNumberOne { return "of \(p.total) \(noun)" }
        return "\(rankText(p)) of \(p.total) \(noun)\(dot)\(spotBand(p.bucket))"
    }

    /// "Sat, Dec 12 · 3 stops" above the night's title. A date that isn't yyyy-MM-dd is shown as is.
    public static func savedDateLine(date: String, stopCount: Int, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        var day = date
        let parts = date.split(separator: "-").compactMap { Int($0) }
        if date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil, parts.count == 3 {
            var comps = DateComponents()
            comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
            let calendar = storedDayCalendar()
            if let d = calendar.date(from: comps) {
                let f = DateFormatter()
                f.locale = locale
                f.calendar = calendar
                f.timeZone = calendar.timeZone
                f.dateFormat = "EEE, MMM d"
                day = f.string(from: d)
            }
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
