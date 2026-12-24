import Foundation

// A profile's Nights tab (Profile v2; Noah, Dec 23 2026: fewer, bigger photos, so it feels like
// your best nights and not a list). From the top: your #1 as a big photo card, Lately as photo
// cards you swipe, the next few of your ranked nights with one "All nights" row under them, your
// Hall of Fame, and the calendar last. A friend's Nights tab has the same pieces.
//
// Your #1's ••• (or a long press) has two things: Hide from my profile, and Share this night.
// Hidden means hidden for everyone, and nothing on a friend's screen says so; you get one quiet
// line to show it again.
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

/// How Lately is drawn.
public enum LatelyLook: Equatable, Sendable {
    /// Nothing at all: no heading, no placeholder.
    case none
    /// One night: a card as wide as the page, so it never looks like a row with one missing.
    case single
    /// Photo cards you swipe sideways.
    case swipe
    /// Accessibility sizes: full-width cards, one under the other.
    case list
}

/// The ranked nights under Lately, and whether an "All nights" row goes under them.
public struct TopRows: Equatable, Sendable {
    public let nightIds: [String]
    public let hasMore: Bool

    public init(nightIds: [String], hasMore: Bool) {
        self.nightIds = nightIds
        self.hasMore = hasMore
    }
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

    public static func latelyLook(count: Int, accessibilitySize: Bool) -> LatelyLook {
        if count <= 0 { return .none }
        if count == 1 { return .single }
        return accessibilitySize ? .list : .swipe
    }

    /// The ranked nights shown under Lately: with the #1 above them, your top 5.
    public static let topRowsLimit = 4

    /// The next nights in the ranking after the #1, in ranking order.
    ///
    /// - The first ranked night is never one of them: it's the big card (`topId`), or it's hidden
    ///   (`topId` nil), and a hidden night isn't put first here instead.
    /// - None when Lately already shows every other night (a new account): nothing is shown twice.
    /// - `landed`, a night just logged, is always one of them unless it's already the big card or
    ///   on a Lately that stands alone, so the page has a place to scroll to.
    public static func topRows(rankedIds: [String], topId: String?, lately: [String], landed: String? = nil,
                               limit: Int = topRowsLimit) -> TopRows {
        guard let lead = (topId ?? rankedIds.first)?.lowercased() else { return TopRows(nightIds: [], hasMore: false) }
        let onLately = Set(lately.map { $0.lowercased() })
        let rest = rankedIds.filter { $0.lowercased() != lead }
        var shown = Set<String>()
        if !rest.allSatisfy({ onLately.contains($0.lowercased()) }) {
            shown = Set(rest.prefix(max(0, limit)).map { $0.lowercased() })
        }
        if let landed = landed?.lowercased(), landed != topId?.lowercased(),
           !(shown.isEmpty && onLately.contains(landed)) {
            shown.insert(landed)
        }
        let rows = rankedIds.filter { shown.contains($0.lowercased()) }
        let hasMore = !rows.isEmpty && rest.contains { !shown.contains($0.lowercased()) }
        return TopRows(nightIds: rows, hasMore: hasMore)
    }

    // MARK: Copy

    public static let rankLabel = "#1 all time"

    /// "Aug 2026" from a stored "2026-08-15". Nil when it isn't a stored day.
    public static func monthYear(_ day: String, locale: Locale = .current) -> String? {
        guard let date = storedDay(day) else { return nil }
        return DateLabelFormatters.shared.string(date, "MMM yyyy", locale: locale, calendar: storedDayCalendar())
    }

    /// "Dec 12" from a stored "2026-12-12". Nil when it isn't a stored day.
    public static func shortDay(_ day: String, locale: Locale = .current) -> String? {
        guard storedDay(day) != nil else { return nil }
        return formatDateLabel(day, locale: locale)
    }

    /// The line under the #1's title: "Aug 2026 · 2 stops · West Village". Nil with nothing to say.
    public static func topDetail(day: String, detail: String?, locale: Locale = .current) -> String? {
        let line = [monthYear(day, locale: locale), detail].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// The line under a Lately night's title: "Dec 12 · 3 stops", "Dec 12 · With you".
    public static func latelyLine(day: String, detail: String?, locale: Locale = .current) -> String? {
        let line = [shortDay(day, locale: locale), detail].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// "Aug 2026 · 2 stops" with each part on its own line, for big text, so no dot is left
    /// hanging at a line's end.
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

    public static let latelyHeading = "Lately"
    /// Over the next few ranked nights.
    public static let topRowsHeading = "Top nights"
    public static let allNights = "All nights"

    /// Over the calendar: "Your year", or "Sam's year" on a friend's profile.
    public static func calendarHeading(friendFirstName: String? = nil) -> String {
        guard let name = friendFirstName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "Your year"
        }
        return "\(name)'s year"
    }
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
