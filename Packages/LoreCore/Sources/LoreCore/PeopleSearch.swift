import Foundation

// Explore v1's search (mockups/people-search, "Search: one screen, people first"): people first
// (real name or username), then your nights, then places. Before typing it shows Recent and
// People you may know. The server finds people (`public_profiles`, username or display name);
// this file ranks them, finds your nights and places on the phone, marks the matched letters,
// and keeps the Recent list.

/// A person in search: a `public_profiles` row, or a suggested follow.
public struct SearchPerson: Equatable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String?
    public let avatarURL: String?
    /// The line under the handle: "4 mutual friends", "Out with Sam and Jess 2×". Nil for none.
    public let reason: String?

    public init(id: String, username: String, displayName: String? = nil, avatarURL: String? = nil,
                reason: String? = nil) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.reason = reason
    }

    /// The serif name: the display name, else the username.
    public var name: String {
        let d = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return d.isEmpty ? username : d
    }

    public var initial: String { String(name.first(where: { $0.isLetter || $0.isNumber }) ?? "?").uppercased() }
}

public enum PeopleSearch {
    /// People rows shown before "See all N people".
    public static let peopleShown = 3
    /// The fewest letters that start a people search on the server.
    public static let minimumQueryLength = 2

    /// "No results …" shows only for a query that was searched: under `minimumQueryLength` no
    /// search ran, so nothing is known about who is on Lore. `found` counts every row shown.
    public static func showsNoResults(query: String, found: Int) -> Bool {
        found == 0 && query.count >= minimumQueryLength
    }

    /// Lowercased with accents folded ("Jérémy" → "jeremy"), whitespace runs collapsed.
    public static func folded(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The query as typed, trimmed, with a leading "@" dropped ("@sam" finds sam).
    public static func cleaned(_ query: String) -> String {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        while q.hasPrefix("@") { q.removeFirst() }
        return q.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How well `person` matches `query`, best first, or nil for no match:
    /// 0 the exact username, 1 the username starts with it, 2 the display name or one of its
    /// words starts with it, 3 the username contains it, 4 the display name contains it.
    public static func matchTier(_ person: SearchPerson, query: String) -> Int? {
        let q = folded(cleaned(query))
        guard !q.isEmpty else { return nil }
        let user = folded(person.username)
        let display = folded(person.displayName ?? "")
        if user == q { return 0 }
        if user.hasPrefix(q) { return 1 }
        if !display.isEmpty {
            if display.hasPrefix(q) { return 2 }
            let words = display.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
            if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
        }
        if user.contains(q) { return 3 }
        if display.contains(q) { return 4 }
        return nil
    }

    /// The people that match, best match first; people you follow first within a tier, then
    /// by name. Duplicates (same id) and `excluding` (you, blocked accounts) are dropped.
    public static func rank(_ people: [SearchPerson], query: String, following: Set<String> = [],
                            excluding: Set<String> = []) -> [SearchPerson] {
        let skip = Set(excluding.map { $0.lowercased() })
        let follow = Set(following.map { $0.lowercased() })
        var seen = Set<String>()
        let scored: [(SearchPerson, Int, Int)] = people.enumerated().compactMap { i, p in
            let key = p.id.lowercased()
            guard !skip.contains(key), seen.insert(key).inserted, let tier = matchTier(p, query: query) else { return nil }
            return (p, tier, i)
        }
        return scored.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            let fa = follow.contains(a.0.id.lowercased()), fb = follow.contains(b.0.id.lowercased())
            if fa != fb { return fa }
            let na = folded(a.0.name), nb = folded(b.0.name)
            return na != nb ? na < nb : a.2 < b.2
        }.map(\.0)
    }

    /// Where `query` appears in `text` (case and accents ignored), for drawing the matched
    /// letters in the accent. Nil when it doesn't.
    public static func highlight(in text: String, query: String) -> Range<String.Index>? {
        let q = cleaned(query)
        guard !q.isEmpty else { return nil }
        return text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
    }

    /// The server's filter: username or display name containing `query`, for PostgREST's
    /// `or=(…)`. ILIKE wildcards (`%`, `_`) and its escape (`\`) are escaped to match themselves,
    /// and `*` is dropped (PostgREST turns every `*` into `%` and can't escape one). Each value
    /// is double-quoted, with `"` and `\` escaped, so commas, dots and parentheses typed in a
    /// name can't break the list. Nil when nothing is left to search for.
    public static func serverFilter(_ query: String) -> String? {
        let typed = cleaned(query).filter { $0 != "*" }
        guard !typed.isEmpty else { return nil }
        var ilike = ""
        for ch in typed {
            if ch == "\\" || ch == "%" || ch == "_" { ilike.append("\\") }
            ilike.append(ch)
        }
        var quoted = ""
        for ch in "*\(ilike)*" {
            if ch == "\\" || ch == "\"" { quoted.append("\\") }
            quoted.append(ch)
        }
        return "(username.ilike.\"\(quoted)\",display_name.ilike.\"\(quoted)\")"
    }
}

// MARK: - Your nights and places, on the phone

/// One of your nights, as search reads it.
public struct SearchNight: Equatable, Identifiable {
    public let id: String
    public let title: String
    public let person: String
    public let date: String
    public let stopNames: [String]
    public let stopAreas: [String]

    public init(id: String, title: String, person: String, date: String, stopNames: [String],
                stopAreas: [String] = []) {
        self.id = id
        self.title = title
        self.person = person
        self.date = date
        self.stopNames = stopNames
        self.stopAreas = stopAreas
    }
}

/// One place you've been, as search reads it.
public struct SearchPlace: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let category: String
    public let area: String?
    public let coordinate: ExploreCoordinate?

    public init(id: String, name: String, category: String, area: String? = nil,
                coordinate: ExploreCoordinate? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.area = area
        self.coordinate = coordinate
    }

    /// "Dinner · East Village", plus "· shows on the map" when it has a place to go to.
    public var metaLine: String {
        var parts = [category]
        if let area, !area.isEmpty { parts.append(area) }
        if coordinate?.isValid == true { parts.append("shows on the map") }
        return parts.joined(separator: " · ")
    }
}

public enum LocalSearch {
    /// Your nights matching `query` in the title, who you were with, or a stop's name or area,
    /// in the order given (your ranking). Titles that match come first.
    public static func nights(_ nights: [SearchNight], query: String, limit: Int = 5) -> [SearchNight] {
        let q = PeopleSearch.folded(PeopleSearch.cleaned(query))
        guard !q.isEmpty else { return [] }
        func has(_ s: String) -> Bool { PeopleSearch.folded(s).contains(q) }
        let titled = nights.filter { has($0.title) }
        let ids = Set(titled.map(\.id))
        let rest = nights.filter { n in
            !ids.contains(n.id) && (has(n.person) || n.stopNames.contains(where: has) || n.stopAreas.contains(where: has))
        }
        return Array((titled + rest).prefix(max(limit, 0)))
    }

    /// Places matching `query` by name, area or category, one per name (the first given wins),
    /// names that start with it first.
    public static func places(_ places: [SearchPlace], query: String, limit: Int = 5) -> [SearchPlace] {
        let q = PeopleSearch.folded(PeopleSearch.cleaned(query))
        guard !q.isEmpty else { return [] }
        var seen = Set<String>()
        let hits = places.enumerated().filter { _, p in
            let name = PeopleSearch.folded(p.name)
            let hit = name.contains(q) || PeopleSearch.folded(p.area ?? "").contains(q)
                || PeopleSearch.folded(p.category).contains(q)
            return hit && seen.insert(name).inserted
        }
        return Array(hits.sorted { a, b in
            let pa = PeopleSearch.folded(a.element.name).hasPrefix(q)
            let pb = PeopleSearch.folded(b.element.name).hasPrefix(q)
            return pa != pb ? pa : a.offset < b.offset
        }.map(\.element).prefix(max(limit, 0)))
    }
}

extension LocalSearch {
    /// The places Explore already has: where friends in the area have been, what's popular there, and
    /// Lore's picks. With yours in front of them, a name on two lists shows once, as yours.
    public static func explorePlaces(friends: [ExploreFriendPlace], popular: [ExploreServerModules.HotPlace],
                                     picks: [NightRecommendation], venues: [PickVenue] = ExplorePicks.newYork) -> [SearchPlace] {
        let been = friends.map { place in
            SearchPlace(id: "friend:" + place.id, name: place.name, category: ExplorePlaceType.other.label,
                        area: place.place.area, coordinate: place.coordinate)
        }
        let hot = popular.map { place in
            SearchPlace(id: "popular:" + place.id, name: place.name, category: ExplorePlaceType.from(category: place.category).label,
                        area: place.area, coordinate: place.coordinate)
        }
        let spots = venues.map { venue in
            SearchPlace(id: "venue:" + venue.name, name: venue.name, category: venue.kind.placeType.label,
                        area: venue.neighborhood, coordinate: venue.coordinate)
        }
        // These have no spot here: Explore looks one up when it's opened.
        let picked = picks.map {
            SearchPlace(id: "pick:" + $0.id, name: $0.name, category: $0.category.label, area: $0.neighborhood)
        }
        return been + hot + spots + picked
    }
}

// MARK: - Recent

/// One Recent row: a person you opened, a query you searched, or a place you went to.
public enum RecentSearch: Codable, Equatable, Identifiable {
    case person(id: String, username: String, displayName: String?, avatarURL: String?)
    case query(String)
    case place(name: String, meta: String, latitude: Double?, longitude: Double?)

    public var id: String {
        switch self {
        case .person(let id, _, _, _): return "person:" + id.lowercased()
        case .query(let q): return "query:" + PeopleSearch.folded(q)
        case .place(let name, _, _, _): return "place:" + PeopleSearch.folded(name)
        }
    }

    public var isPlace: Bool {
        if case .place = self { return true }
        return false
    }
}

/// The Recent list, kept on this phone: newest first, no duplicates, at most `limit`.
/// One "Clear" empties it (no × per row).
public enum RecentSearches {
    public static let limit = 8

    /// `list` with `item` moved (or added) to the top.
    public static func adding(_ item: RecentSearch, to list: [RecentSearch], limit: Int = limit) -> [RecentSearch] {
        if case .query(let q) = item, PeopleSearch.cleaned(q).count < PeopleSearch.minimumQueryLength { return list }
        var out = [item]
        out.append(contentsOf: list.filter { $0.id != item.id })
        return Array(out.prefix(max(limit, 0)))
    }

    /// `list` without anyone in `blocked` (a block takes a person out of Recent too).
    public static func removingBlocked(_ list: [RecentSearch], blocked: Set<String>) -> [RecentSearch] {
        let b = Set(blocked.map { $0.lowercased() })
        return list.filter {
            if case .person(let id, _, _, _) = $0 { return !b.contains(id.lowercased()) }
            return true
        }
    }

    public static func encode(_ list: [RecentSearch]) -> Data? { try? JSONEncoder().encode(list) }

    public static func decode(_ data: Data?) -> [RecentSearch] {
        guard let data, let list = try? JSONDecoder().decode([RecentSearch].self, from: data) else { return [] }
        return list
    }
}
