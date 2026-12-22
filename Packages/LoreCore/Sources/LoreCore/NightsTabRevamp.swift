import Foundation

// The Nights tab on your profile (Launch 1.1, Option A): one header over the list (what you're
// looking at, how many, the sort and search), a rail of filters built only from what your nights
// already have (the Hall of Fame, your own "Loved it" gut take, photos), and the list itself
// grouped by month when it runs newest first. All of it is your own nights: nothing here compares
// you with anyone, and no filter is offered for a low night (docs/emotion-guardrails.md).

// MARK: - Filters

/// What the list is narrowed to. Each one but `all` is offered only while a night matches it, so
/// a filter never opens an empty list.
public enum NightsTabFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all, hallOfFame, loved, photos

    public var id: String { rawValue }

    /// The pill's label.
    public var title: String {
        switch self {
        case .all: return "All"
        case .hallOfFame: return HallOfFame.title
        case .loved: return "Loved it"
        case .photos: return "Photos"
        }
    }

    /// The heading over the list. The view draws it lowercase (`SpruceTitle.text`); VoiceOver
    /// reads it as written here.
    public var heading: String {
        switch self {
        case .all: return "Every night"
        case .hallOfFame: return HallOfFame.title
        case .loved: return "Loved it"
        case .photos: return "With photos"
        }
    }
}

// MARK: - Nights

/// One of your nights, as the tab's header, filters and sections read it.
public struct NightsTabNight: Equatable, Identifiable, Sendable {
    public let id: String
    /// Stored "yyyy-MM-dd" ("" when the night has none).
    public let date: String
    /// Its place in your ranking, from 1.
    public let rank: Int
    /// Your gut take was "Loved it".
    public let loved: Bool
    public let hallOfFame: Bool
    public let hasPhotos: Bool

    public init(id: String, date: String, rank: Int, loved: Bool = false, hallOfFame: Bool = false,
                hasPhotos: Bool = false) {
        self.id = id
        self.date = date
        self.rank = rank
        self.loved = loved
        self.hallOfFame = hallOfFame
        self.hasPhotos = hasPhotos
    }

    public func matches(_ filter: NightsTabFilter) -> Bool {
        switch filter {
        case .all: return true
        case .hallOfFame: return hallOfFame
        case .loved: return loved
        case .photos: return hasPhotos
        }
    }
}

/// A run of nights under one label: a month ("December 2026") when the list runs newest first,
/// or the whole list with no label when it runs best first.
public struct NightsTabSection: Equatable, Identifiable, Sendable {
    /// "2026-12", "undated", or "all" for the one unlabelled section.
    public let id: String
    /// "December 2026". Nil: no label.
    public let title: String?
    /// "3 nights", beside the label.
    public let countLabel: String?
    public let nightIds: [String]

    public init(id: String, title: String?, countLabel: String?, nightIds: [String]) {
        self.id = id
        self.title = title
        self.countLabel = countLabel
        self.nightIds = nightIds
    }
}

public enum NightsTab {
    /// The label over nights that have no stored date.
    public static let undatedTitle = "No date"

    /// Your nights in ranking order, each id once (the first place it holds).
    ///
    /// - `lovedIds`: nights whose gut take was "Loved it".
    /// - `hallOfFameIds`: matched whatever their case (the server's ids are lowercase).
    /// - `photoCounts`: saved photos by night id.
    public static func nights(rankedIds: [String], dates: [String: String], lovedIds: Set<String> = [],
                              hallOfFameIds: Set<String> = [], photoCounts: [String: Int] = [:]) -> [NightsTabNight] {
        let marked = Set(hallOfFameIds.map { $0.lowercased() })
        var seen = Set<String>()
        var out: [NightsTabNight] = []
        for id in rankedIds where seen.insert(id).inserted {
            out.append(NightsTabNight(id: id, date: dates[id] ?? "", rank: out.count + 1,
                                      loved: lovedIds.contains(id),
                                      hallOfFame: marked.contains(id.lowercased()),
                                      hasPhotos: (photoCounts[id] ?? 0) > 0))
        }
        return out
    }

    // MARK: Filters

    /// The filters to offer, in the rail's order: `all`, then each one a night matches. Empty
    /// with no nights.
    public static func availableFilters(_ nights: [NightsTabNight]) -> [NightsTabFilter] {
        guard !nights.isEmpty else { return [] }
        return NightsTabFilter.allCases.filter { filter in
            filter == .all || nights.contains { $0.matches(filter) }
        }
    }

    /// The rail shows once there is something to narrow to: `all` alone is no choice.
    public static func showsFilters(_ nights: [NightsTabNight]) -> Bool {
        availableFilters(nights).count > 1
    }

    /// The filter in force: the one picked while a night still matches it, else `all`. So taking
    /// your last night out of the Hall of Fame with that filter on shows every night again,
    /// never an empty list.
    public static func resolved(_ picked: NightsTabFilter, nights: [NightsTabNight]) -> NightsTabFilter {
        availableFilters(nights).contains(picked) ? picked : .all
    }

    // MARK: The list

    /// The nights to list: those matching the filter in force, best first (the ranking) or
    /// newest first (by stored date; nights on the same day keep the ranking's order, and
    /// nights with no date go last).
    public static func listed(_ nights: [NightsTabNight], filter: NightsTabFilter,
                              order: ProfileNightsOrder) -> [NightsTabNight] {
        let inForce = resolved(filter, nights: nights)
        let kept = nights.filter { $0.matches(inForce) }
        switch order {
        case .best:
            return kept.sorted { $0.rank < $1.rank }
        case .newest:
            return kept.sorted { a, b in a.date != b.date ? a.date > b.date : a.rank < b.rank }
        }
    }

    /// `listed` nights under their labels. Newest first: one section a month, in the order the
    /// nights come in (so months run newest to oldest), each with its count. Best first: one
    /// section with no label, since a ranking doesn't run by month.
    public static func sections(_ listed: [NightsTabNight], order: ProfileNightsOrder,
                                locale: Locale = .current) -> [NightsTabSection] {
        guard !listed.isEmpty else { return [] }
        guard order == .newest else {
            return [NightsTabSection(id: "all", title: nil, countLabel: nil, nightIds: listed.map(\.id))]
        }
        var keys: [String] = []
        var months: [String: CalendarMonth] = [:]
        var ids: [String: [String]] = [:]
        for night in listed {
            let month = CalendarMonth(storedDay: night.date)
            let key = month.map { String(format: "%04d-%02d", $0.year, $0.month) } ?? "undated"
            if ids[key] == nil {
                keys.append(key)
                if let month { months[key] = month }
            }
            ids[key, default: []].append(night.id)
        }
        return keys.map { key in
            let nightIds = ids[key] ?? []
            return NightsTabSection(id: key, title: months[key]?.title(locale: locale) ?? undatedTitle,
                                    countLabel: nightsLabel(nightIds.count), nightIds: nightIds)
        }
    }

    // MARK: Building the list

    /// The most nights a list of night cards builds all at once.
    public static let builtWholeLimit = 12

    /// Whether a list of `count` nights is built whole, or card by card as it scrolls in.
    ///
    /// A long history has to be lazy: 60 cards at once were 924 accessibility elements (#230). A
    /// short one gains nothing from it and can hang. The list starts under the header, the shelf
    /// and the calendar, so on a big phone (iPhone 15 Pro Max, 3 nights) all of it can sit just
    /// past the bottom of the screen, where the lazy stack kept changing its mind about which
    /// cards to build, each change asking for another layout. `count` is every night, not the
    /// filtered ones, so picking a filter never swaps the list's container.
    public static func buildsWholeList(count: Int) -> Bool {
        count <= builtWholeLimit
    }

    // MARK: Words

    /// "1 night", "24 nights".
    public static func nightsLabel(_ count: Int) -> String {
        count == 1 ? "1 night" : "\(max(0, count)) nights"
    }

    /// The count under the heading: "24 nights", or "3 of 24 nights" while a filter narrows it.
    public static func countLabel(shown: Int, total: Int) -> String {
        guard shown < total else { return nightsLabel(total) }
        return "\(max(0, shown)) of \(nightsLabel(total))"
    }

    /// What VoiceOver reads for a filter pill: "Hall of Fame, 3 nights".
    public static func filterSpoken(_ filter: NightsTabFilter, nights: [NightsTabNight]) -> String {
        "\(filter.title), \(nightsLabel(nights.filter { $0.matches(filter) }.count))"
    }

    // MARK: The calendar

    /// How many nights out fall in `month`, from stored "yyyy-MM-dd" days (one per night).
    public static func nightCount(storedDays: [String], in month: CalendarMonth) -> Int {
        storedDays.filter { CalendarMonth(storedDay: $0) == month }.count
    }

    /// The count beside the calendar's month: "3 nights". Nil for a month with none: a quiet
    /// month is never counted out loud.
    public static func monthCountLabel(_ count: Int) -> String? {
        count > 0 ? nightsLabel(count) : nil
    }

    /// What VoiceOver reads for the calendar's heading: "December 2026, 3 nights".
    public static func monthSpoken(title: String, nightCount: Int) -> String {
        monthCountLabel(nightCount).map { "\(title), \($0)" } ?? title
    }

    /// A second night on the same calendar day is marked "+1" under the date (three nights "+2").
    /// Nil for a day with one night or none.
    public static func extraNightsMark(nightsOnDay: Int) -> String? {
        nightsOnDay > 1 ? "+\(nightsOnDay - 1)" : nil
    }

    // MARK: The card

    /// The card's line under the title, in order: who you were with, the date, then where most
    /// of the night was. Empty parts are left out.
    public static func cardMetaParts(with: String?, dateLabel: String, area: String?) -> [String] {
        [with, dateLabel, area].compactMap { part in
            let trimmed = part?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// What VoiceOver adds to a Hall of Fame night's card.
    public static let hallOfFameSpoken = "In your \(HallOfFame.title)"
}
