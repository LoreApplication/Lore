import Foundation

// The simplified night page (round 3): the title, one grey meta line, the people line with its
// faces, one verdict line when everyone has ranked, the route with one meta line per stop, and one
// ••• that holds everything secondary. Mockup: cards-v2/round3/night-before-after.png.

// MARK: - Meta line

/// " · " between the parts of a grey line, with a no-break space before the dot, so a line
/// that wraps never starts with "·".
public let nightMetaSeparator = "\u{00A0}· "

/// "Sat, Oct 31" for a stored yyyy-MM-dd date, in `locale`'s language. Anything else comes back
/// unchanged. Read and shown in the Gregorian calendar, like `formatDateLabel`.
public func formatDateLabelWeekday(_ s: String, locale: Locale = .current) -> String {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return s }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return s }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    let calendar = storedDayCalendar()
    guard let date = calendar.date(from: comps) else { return s }
    let f = DateFormatter()
    f.locale = locale
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.setLocalizedDateFormatFromTemplate("EEEMMMd")
    return f.string(from: date)
}

/// The grey line under the night's title: "Sat, Oct 31 · 4 stops", then the night's place in
/// your ranked nights. `rank` is set only when the night is ranked; it is "your #1 of 24" for
/// your best night (drawn in the accent) and "#5 of 24" for the rest (grey).
public struct NightPageMeta: Equatable {
    public let lead: String
    public let rank: String?
    public let isFirst: Bool

    public var full: String { [lead, rank].compactMap { $0 }.joined(separator: nightMetaSeparator) }
}

/// `position` is 1-based; nil when the night isn't ranked.
public func nightPageMeta(date: String, stopCount: Int, position: Int?, total: Int,
                          locale: Locale = .current) -> NightPageMeta {
    var lead: [String] = []
    let day = date.isEmpty ? "" : formatDateLabelWeekday(date, locale: locale)
    if !day.isEmpty { lead.append(day) }
    if stopCount > 0 { lead.append(countWord(stopCount, "stop")) }
    var rank: String? = nil
    var isFirst = false
    if let position, position >= 1, total >= position {
        isFirst = position == 1
        rank = isFirst ? "your #1 of \(total)" : "#\(position) of \(total)"
    }
    return NightPageMeta(lead: lead.joined(separator: nightMetaSeparator), rank: rank, isFirst: isFirst)
}

/// One stop's grey line: "11:45 PM · Club · Gowanus". The time leads when the stop has one; the
/// subtype ("Cocktail bar") stands in for the category when there is one. No icons.
public func nightStopMeta(timeMinutes: Int?, category: Category, subtype: String?, area: String?) -> String {
    let kind = subtype?.trimmingCharacters(in: .whitespacesAndNewlines)
    let place = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return [timeMinutes.map(routeStartTime) ?? "",
            (kind?.isEmpty == false ? kind! : category.label),
            place].filter { !$0.isEmpty }.joined(separator: nightMetaSeparator)
}

// MARK: - People line

/// Who the night was with, as the people line shows them: "You" first, then each person once.
public struct NightPeople: Equatable {
    /// "You", then first names: tagged Lore accounts first, then names from the "with" text.
    public let names: [String]
    /// Which of `names` are Lore accounts (tagged), by index. "You" is index 0.
    public let taggedCount: Int
    /// People counted in the "with" text without a name ("+3", "2 more").
    public let extra: Int

    /// "You, Sam, Ben and Maya", "You and Sam", "You, Jess, Theo and 3 more". Nil when you were
    /// the only one there, so a solo night shows no people line.
    public var line: String? {
        let others = names.count - 1
        guard others > 0 || extra > 0 else { return nil }
        var items = names
        // "2 more" never breaks between the number and the word.
        if extra > 0 { items.append("\(extra)\u{00A0}more") }
        return joinedNames(items)
    }
}

/// `tagged`: the display name (or username) of each Lore account tagged on the night. `withText`:
/// the night's free-text "with" line. A typed name that is a tagged person's first name, full
/// name or username is that person, so nobody shows twice.
public func nightPeople(tagged: [(name: String, username: String)], withText: String) -> NightPeople {
    var names = ["You"]
    var seen: Set<String> = ["you"]
    var known: Set<String> = []
    for t in tagged {
        let shown = firstWord(t.name.isEmpty ? t.username : t.name)
        guard !shown.isEmpty else { continue }
        for k in [shown, t.name, t.username] where !k.isEmpty { known.insert(k.lowercased()) }
        if seen.insert(shown.lowercased()).inserted { names.append(shown) }
    }
    let taggedCount = names.count - 1
    for typed in peopleNames(fromWithText: withText) {
        let key = typed.lowercased()
        // "2 more" is a count (`extra`), not a name.
        guard typed.range(of: #"^\d+\s+(more|others?)$"#, options: [.regularExpression, .caseInsensitive]) == nil,
              !known.contains(key), !known.contains(firstWord(typed).lowercased()) else { continue }
        if seen.insert(key).inserted { names.append(typed) }
    }
    return NightPeople(names: names, taggedCount: taggedCount, extra: unnamedCount(in: withText))
}

/// "+3" and "2 more" in a "with" line: people counted but not named.
func unnamedCount(in text: String) -> Int {
    var total = 0
    for pattern in [#"\+\s*(\d+)"#, #"(\d+)\s+(?:more|others?)\b"#] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            total += Int(ns.substring(with: m.range(at: 1))) ?? 0
        }
    }
    return total
}

/// "A", "A and B", "A, B and C".
public func joinedNames(_ names: [String]) -> String {
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: - Verdict line

/// The one verdict line under the people line: "Top 3 for all four of you", "#1 for both of
/// you", "All three of you loved it". Nil unless you and at least one friend have all ranked the
/// night and none of them kept theirs private, and the ranks say something worth a line.
public func nightVerdictLine(_ sides: [CompareSide]) -> String? {
    guard sides.count >= 2, sides.contains(where: \.isMe),
          sides.allSatisfy({ !$0.isAnonymous && $0.hasRanked }) else { return nil }
    let group = sides.count == 2 ? "both of you" : "all \(numberWord(sides.count)) of you"
    let positions = sides.compactMap(\.position)
    if positions.count == sides.count {
        if positions.allSatisfy({ $0 == 1 }) { return "#1 for \(group)" }
        if positions.allSatisfy({ $0 <= 3 }) { return "Top 3 for \(group)" }
    }
    if sides.allSatisfy({ $0.bucket == .loved }) {
        return sides.count == 2 ? "You both loved it" : "All \(numberWord(sides.count)) of you loved it"
    }
    return nil
}

/// "two" to "twelve", then digits.
public func numberWord(_ n: Int) -> String {
    let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                 "ten", "eleven", "twelve"]
    return words.indices.contains(n) ? words[n] : "\(n)"
}

// MARK: - The ••• menu

/// Everything secondary on the night page, in the order the ••• lists it.
public enum NightPageMenuItem: String, Equatable, CaseIterable {
    case addStop, addPhotos, setCover, rerank, editDetails

    public var title: String {
        switch self {
        case .addStop: return "Add a stop"
        case .addPhotos: return "Add photos"
        case .setCover: return "Set cover"
        case .rerank: return "Re-rank"
        case .editDetails: return "Edit details"
        }
    }
}

/// `onServer`: the night has a server row (photos and covers need one). `photoCount`: its saved
/// photos. `coversAvailable`: false while the cover column isn't there yet. `rerankEnabled`: the
/// ranking config allows re-ranking.
public func nightPageMenuItems(onServer: Bool, photoCount: Int, coversAvailable: Bool,
                               rerankEnabled: Bool) -> [NightPageMenuItem] {
    var out: [NightPageMenuItem] = [.addStop]
    if onServer { out.append(.addPhotos) }
    if onServer && coversAvailable && photoCount > 0 { out.append(.setCover) }
    if rerankEnabled { out.append(.rerank) }
    out.append(.editDetails)
    return out
}

/// What the comments row under "Comments" says: "Add a comment" with none yet, else
/// "See all 5 comments" once there are more than the ones shown.
public func nightCommentsLink(total: Int, shown: Int) -> String {
    if total <= 0 { return "Add a comment" }
    return total > shown ? "See all \(countWord(total, "comment"))" : "Add a comment"
}
