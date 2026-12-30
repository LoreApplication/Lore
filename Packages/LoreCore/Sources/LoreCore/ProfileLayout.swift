import Foundation

// The nights-first Profile (approved redesign, Dec 12): the words and small decisions the
// header, stats strip, #1 hero, tab bar and night cards draw, kept apart from the views so
// they can be tested.

// MARK: - Tabs

/// The tabs under the #1 hero. Your own Profile has all four; a friend's has no Stats.
public enum ProfileTab: String, CaseIterable, Identifiable, Equatable {
    case nights, spots, map, stats

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nights: return "Nights"
        case .spots: return "Spots"
        case .map: return "Map"
        case .stats: return "Stats"
        }
    }

    /// The tabs on your own Profile.
    public static let own: [ProfileTab] = [.nights, .spots, .map, .stats]
    /// The tabs on a friend's profile.
    public static let friend: [ProfileTab] = [.nights, .spots, .map]

    /// What VoiceOver reads for a tab: "Nights, 24", or just "Map".
    public func accessibilityLabel(count: Int?) -> String {
        count.map { "\(title), \($0)" } ?? title
    }
}

/// The tab bar's rows at accessibility sizes, where one row of tabs ran off the page
/// ("Nights 24 Spots 61 M…"): two tabs to a row, in order. Your own four tabs make two rows
/// of two; a friend's three make a row of two and a row with Map. Any width under 1 is one
/// tab to a row.
public func profileTabRows(_ tabs: [ProfileTab], perRow: Int = 2) -> [[ProfileTab]] {
    let n = max(1, perRow)
    return stride(from: 0, to: tabs.count, by: n).map { Array(tabs[$0..<min($0 + n, tabs.count)]) }
}

// MARK: - Nights list

/// How the list under the hero is sorted. The hero is always the #1 night.
public enum ProfileNightsOrder: String, CaseIterable, Identifiable, Equatable {
    case best, newest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .best: return "Best first"
        case .newest: return "Newest first"
        }
    }
}

/// The nights in the list under the hero: every ranked night but #1 (the hero shows it).
/// Best first keeps the ranking; newest first sorts by the stored date, newest on top, and
/// keeps the ranking's order between nights on the same day.
public func profileListNightIds(rankedIds: [String], dates: [String: String],
                                order: ProfileNightsOrder) -> [String] {
    let rest = Array(rankedIds.dropFirst())
    switch order {
    case .best:
        return rest
    case .newest:
        return rest.enumerated().sorted { a, b in
            let da = dates[a.element] ?? "", db = dates[b.element] ?? ""
            return da != db ? da > db : a.offset < b.offset
        }.map(\.element)
    }
}

/// The line over the list: "Your #1 is up top · 23 more". Nil with no nights.
public func profileListMeta(nightCount: Int) -> String? {
    switch nightCount {
    case ..<1: return nil
    case 1: return "Your #1 is up top"
    default: return "Your #1 is up top · \(nightCount - 1) more"
    }
}

// MARK: - Stats strip

/// One cell of the one-line stats strip under the header.
public struct ProfileStatCell: Equatable {
    public let value: String
    public let label: String
    /// The streak cell draws a flame before its number.
    public let flame: Bool
    /// What VoiceOver reads for the cell.
    public let accessibilityLabel: String

    public init(value: String, label: String, flame: Bool = false, accessibilityLabel: String) {
        self.value = value
        self.label = label
        self.flame = flame
        self.accessibilityLabel = accessibilityLabel
    }
}

/// "5-week streak", as the recap and Year in Review write it. Your profile shows it from 1 week.
public func profileStreakLine(weeks: Int) -> String { "\(weeks)-week streak" }

/// Nights, Spots, Best night and Week streak. The best night's number shows only once night
/// scores are unlocked; until then, and with no scored night, it is an em dash.
public func profileStatsStrip(nightCount: Int, spotCount: Int, best: Double?, scoresVisible: Bool,
                              currentStreak: Int?) -> [ProfileStatCell] {
    let bestText = scoresVisible ? best.map { String(format: "%.1f", $0) } : nil
    let streak = currentStreak.flatMap { $0 > 0 ? $0 : nil }
    return [
        ProfileStatCell(value: "\(nightCount)", label: nightCount == 1 ? "Night" : "Nights",
                        accessibilityLabel: "\(nightCount) \(nightCount == 1 ? "night" : "nights")"),
        ProfileStatCell(value: "\(spotCount)", label: spotCount == 1 ? "Spot" : "Spots",
                        accessibilityLabel: "\(spotCount) \(spotCount == 1 ? "spot" : "spots")"),
        ProfileStatCell(value: bestText ?? "—", label: "Best night",
                        accessibilityLabel: bestText.map { "Best night, score \($0)" } ?? "Best night, none yet"),
        ProfileStatCell(value: streak.map { "\($0)" } ?? "—", label: "Week streak", flame: true,
                        accessibilityLabel: streak.map { profileStreakLine(weeks: $0) } ?? "No week streak yet"),
    ]
}

/// The line under a friend's name: "31 nights · 74 spots · 9.6 best". "20+ nights" while
/// more of their nights are still to load. Nil when none of their nights are loaded.
public func friendSummaryLine(nights: Int, moreToLoad: Bool, spots: Int, best: Double?,
                              scoresVisible: Bool) -> String? {
    guard nights > 0 else { return nil }
    var parts = ["\(nights)\(moreToLoad ? "+" : "") \(nights == 1 && !moreToLoad ? "night" : "nights")"]
    if spots > 0 { parts.append("\(spots) \(spots == 1 ? "spot" : "spots")") }
    if scoresVisible, let best { parts.append("\(String(format: "%.1f", best)) best") }
    return parts.joined(separator: " · ")
}

// MARK: - #1 hero

/// "of 24" after "#1 night" on the hero's chip. Nil when the total isn't known, or is 1.
public func heroChipTotal(_ total: Int?) -> String? {
    guard let total, total > 1 else { return nil }
    return "of \(total)"
}

/// The two lines under the hero ticket's perforation: "Dec 6" and "2026". A date that isn't
/// stored as yyyy-MM-dd comes back whole on the first line.
public func heroTicketDate(_ stored: String, locale: Locale = .current) -> (day: String, year: String?) {
    let full = formatShareCardDate(stored, locale: locale)
    guard full != stored, let comma = full.range(of: ", ", options: .backwards) else { return (full, nil) }
    return (String(full[..<comma.lowerBound]), String(full[comma.upperBound...]))
}

/// The number on a score ticket or stub: "9.4" once scores are unlocked. Locked, it is nil and
/// the ticket shows the band's label instead.
public func ticketScoreText(_ score: Double?, scoresVisible: Bool) -> String? {
    guard scoresVisible, let score else { return nil }
    return String(format: "%.1f", score)
}

/// What VoiceOver reads for a ticket or stub: "Score 9.4", or the band label while scores are
/// locked ("Loved it").
public func ticketAccessibilityLabel(score: Double?, scoresVisible: Bool, bandLabel: String) -> String {
    ticketScoreText(score, scoresVisible: scoresVisible).map { "Score \($0)" } ?? bandLabel
}

// MARK: - Night card

/// The photo thumbs on a night card: at most `limit`, and "+N" on the last one for the rest.
public struct NightThumbs: Equatable {
    public let shown: Int
    /// The count on the last thumb, or 0 for none.
    public let more: Int

    public init(photoCount: Int, limit: Int = 4) {
        let count = max(0, photoCount)
        shown = min(count, limit)
        more = count > limit ? count - limit : 0
    }
}

/// One stop on a route line: the name, with a star when it was the night's highlight.
public struct RouteStop: Equatable {
    public let name: String
    public let starred: Bool

    public init(name: String, starred: Bool) {
        self.name = name
        self.starred = starred
    }
}

/// What VoiceOver reads for a route line: "8 PM, Los Tacos No. 1, then High Line, then Dante,
/// the highlight, then Lucien."
public func routeSpokenLabel(start: String?, stops: [RouteStop]) -> String {
    guard !stops.isEmpty else { return "" }
    let names = stops.map { $0.starred ? "\($0.name), the highlight" : $0.name }
    var line = names.joined(separator: ", then ")
    if let start { line = "\(start), " + line }
    return line + "."
}

/// "8 PM", "7:30 PM", "12:15 AM" from minutes after midnight (past 24 h wraps).
public func routeStartTime(_ minutes: Int) -> String {
    let h24 = ((minutes / 60) % 24 + 24) % 24
    let m = ((minutes % 60) + 60) % 60
    let ampm = h24 < 12 ? "AM" : "PM"
    var h12 = h24 % 12
    if h12 == 0 { h12 = 12 }
    return m == 0 ? "\(h12) \(ampm)" : String(format: "%d:%02d %@", h12, m, ampm)
}

// MARK: - Tagged nights on a friend's profile

/// The strip under a friend's night you were tagged on.
public enum TaggedNightStrip: Equatable {
    /// "You're on this night." with "I was there →".
    case rankIt
    /// "You ranked it #2 · 9.1" with "Compare your ranks →". Rank and score are nil when this
    /// phone doesn't have your copy loaded (or scores are locked, for the score).
    case ranked(rank: Int?, score: String?)

    public var lead: String {
        switch self {
        case .rankIt:
            return "You\u{2019}re on this night."
        case .ranked(let rank, let score):
            let detail = [rank.map { "#\($0)" }, score].compactMap { $0 }.joined(separator: " · ")
            return detail.isEmpty ? "You ranked it." : "You ranked it \(detail)"
        }
    }

    public var action: String {
        switch self {
        case .rankIt: return NightAskRules.wasThere
        case .ranked: return "Compare your ranks"
        }
    }
}

/// The strip for a friend's night, given your copy of it (from `RankedCopies`) and, when this
/// phone has that copy, its place in your ranking and its score.
public func taggedNightStrip(copyId: String?, rankedIds: [String], score: Double?,
                             scoresVisible: Bool) -> TaggedNightStrip {
    guard let copyId else { return .rankIt }
    let key = copyId.lowercased()
    let rank = rankedIds.firstIndex { $0.lowercased() == key }.map { $0 + 1 }
    return .ranked(rank: rank, score: ticketScoreText(score, scoresVisible: scoresVisible))
}
