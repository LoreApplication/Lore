import Foundation

// Profile v2's shelf (mockups 4A, 4B, 4E and 5A, Dec 17; kept simple on Noah's call): under the
// profile's buttons, one row with your #1 night ("#1 all time · Aug 2026") and Lately (your last
// few nights). Your #1's ••• (or a long press) has two things: Hide from my profile, and Share
// this night. Hidden means hidden for everyone, and nothing on a friend's screen says so; you
// get one quiet line in its place to show it again.
//
// Pure logic and copy only; the views are in LoreApp/Views/ProfileShelf.swift.

/// One night that could go on Lately.
public struct ShelfCandidate: Equatable, Sendable {
    public let id: String
    /// Stored "yyyy-MM-dd".
    public let day: String
    /// One of the owner's "Only me" nights. Never on Lately.
    public let isPrivate: Bool

    public init(id: String, day: String, isPrivate: Bool = false) {
        self.id = id
        self.day = day
        self.isPrivate = isPrivate
    }
}

/// How the shelf is drawn.
public enum ShelfLayout: Equatable, Sendable {
    /// Nothing at all: no card, no heading, no placeholder.
    case none
    /// The #1 alone, as the small dated card (4A).
    case card
    /// "Top night" and "Lately" (or Lately alone) in one row (5A).
    case row
}

public enum ProfileShelf {
    /// Lately shows this many nights at most.
    public static let latelyLimit = 3

    // MARK: Logic

    /// Lately: the newest nights (by day, ties keep their order), without the #1 on the card and
    /// without private nights, at most `limit`.
    public static func lately(_ nights: [ShelfCandidate], excluding topId: String?,
                              limit: Int = latelyLimit) -> [String] {
        var seen = Set<String>()
        if let topId { seen.insert(topId.lowercased()) }
        let sorted = nights.enumerated().sorted { a, b in
            a.element.day != b.element.day ? a.element.day > b.element.day : a.offset < b.offset
        }
        var out: [String] = []
        for night in sorted.map(\.element) where !night.isPrivate {
            guard out.count < limit else { break }
            if seen.insert(night.id.lowercased()).inserted { out.append(night.id) }
        }
        return out
    }

    public static func layout(hasTop: Bool, latelyCount: Int) -> ShelfLayout {
        switch (hasTop, latelyCount > 0) {
        case (false, false): return .none
        case (true, false): return .card
        default: return .row
        }
    }

    // MARK: Copy

    public static let rankLabel = "#1 all time"

    /// "Aug 2026" from a stored "2026-08-15". Nil when it isn't a stored day.
    public static func monthYear(_ day: String, locale: Locale = .current) -> String? {
        guard let date = storedDay(day) else { return nil }
        let calendar = storedDayCalendar()
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "MMM yyyy"
        return f.string(from: date)
    }

    /// "Dec 12" from a stored "2026-12-12". Nil when it isn't a stored day.
    public static func shortDay(_ day: String, locale: Locale = .current) -> String? {
        guard storedDay(day) != nil else { return nil }
        return formatDateLabel(day, locale: locale)
    }

    /// "#1 all time · Aug 2026", or just "#1 all time" without a date.
    public static func cardLabel(day: String, locale: Locale = .current) -> String {
        [rankLabel, monthYear(day, locale: locale)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "#1 all time · Aug 2026" or "2 stops · West Village" with each part on its own line, where one
    /// line is too narrow for both (a tile, or big text), so no dot is left hanging at its end.
    public static func stacked(_ line: String) -> String {
        line.replacingOccurrences(of: " · ", with: "\n")
    }

    /// "2 stops · West Village", "1 stop", or just the area. Nil when there's neither.
    public static func stopsLine(stops: Int, area: String?) -> String? {
        let place = area?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [stops > 0 ? countWord(stops, "stop") : nil, place?.isEmpty == false ? place : nil]
        let line = parts.compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// The line under a Lately night: "With you" when the person looking was there, else its stops.
    public static func latelyDetail(stops: Int, withYou: Bool) -> String? {
        withYou ? "With you" : stopsLine(stops: stops, area: nil)
    }

    /// VoiceOver for the card: "#1 all time, Aug 2026: Dante, then Employees Only".
    public static func topAccessibilityLabel(day: String, title: String, locale: Locale = .current) -> String {
        let when = [rankLabel, monthYear(day, locale: locale)].compactMap { $0 }.joined(separator: ", ")
        return "\(when): \(title)"
    }

    /// VoiceOver for a Lately night: "Lately, Dec 12: WV Holiday Bar Crawl, with you".
    public static func latelyAccessibilityLabel(day: String, title: String, withYou: Bool,
                                                locale: Locale = .current) -> String {
        let when = shortDay(day, locale: locale).map { "Lately, \($0)" } ?? "Lately"
        return "\(when): \(title)" + (withYou ? ", with you" : "")
    }

    public static let topHeading = "Top night"
    public static let latelyHeading = "Lately"
    /// The heading at accessibility sizes, where the row becomes a list.
    public static let listHeading = "Top night and lately"
    public static let hide = "Hide from my profile"
    public static let share = "Share this night"
    public static let menuLabel = "Options for your top night"
    /// The owner's own line in the card's place while it's hidden (right after Hide it's the
    /// Undo). Friends see nothing at all.
    public static let hiddenLine = "Your #1 night is hidden"
    public static let showAgain = "Show it"
    public static let saveFailed = "Couldn't save. Check your connection and try again."

    // MARK: Helpers

    private static func storedDay(_ day: String) -> Date? {
        guard day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
        let calendar = storedDayCalendar()
        guard let date = calendar.date(from: comps),
              calendar.component(.day, from: date) == parts[2] else { return nil }
        return date
    }
}

// MARK: - A friend's #1 from the server

/// `profile_shelf(p_user)`'s answer: the owner's #1 night when they show it and the caller may
/// see it (supabase/migrations/20261217160000_profile_shelf.sql). The server already applied
/// every rule (hidden, private nights and accounts, blocks), so nil means no card and nothing
/// else: never another night in its place.
public struct ShelfTopNight: Equatable, Sendable {
    public let id: String
    public let title: String
    /// Stored "yyyy-MM-dd".
    public let day: String
    public let stops: Int
    public let area: String?

    public init(id: String, title: String, day: String, stops: Int, area: String?) {
        self.id = id
        self.title = title
        self.day = day
        self.stops = stops
        self.area = area
    }
}

private struct ProfileShelfRow: Decodable {
    let show_top_night: Bool?
    let top_night_id: String?
    let top_night_title: String?
    let top_night_date: String?
    let top_night_stops: Int?
    let top_night_area: String?
}

/// Reads `profile_shelf`'s reply (a set of rows, one object, or null) into the #1 to show, or nil.
public func shelfTopNight(fromRPCBody data: Data) -> ShelfTopNight? {
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let decoder = JSONDecoder()
    let row: ProfileShelfRow?
    if text.hasPrefix("[") {
        row = (try? decoder.decode([ProfileShelfRow].self, from: data))?.first
    } else if text.hasPrefix("{") {
        row = try? decoder.decode(ProfileShelfRow.self, from: data)
    } else {
        row = nil
    }
    // show_top_night is the owner's own setting: the server sends null to everyone else, and a
    // night only when it may be shown. So null is fine; only an explicit false means no card.
    guard let row, row.show_top_night != false, let id = row.top_night_id, !id.isEmpty else { return nil }
    return ShelfTopNight(id: id, title: row.top_night_title ?? "", day: row.top_night_date ?? "",
                         stops: max(0, row.top_night_stops ?? 0), area: row.top_night_area)
}
