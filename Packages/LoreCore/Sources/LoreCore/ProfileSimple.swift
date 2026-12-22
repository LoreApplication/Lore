import Foundation

// The simplified Profile and feed card (round 3, Dec 13): the header's one line, "Your people",
// the hidden-people list, the Places unlock, the one meta line on a night row, the hero card's
// cache key and the feed card's ••• menu. Kept apart from the views so they can be tested.

// MARK: - Header line

/// "8 nights · 9 people · 6 badges" under your name. `badges` is its own part because it is a
/// button (it opens the badge sheet). People and badges are left out at 0.
public struct ProfileHeaderLine: Equatable {
    /// "8 nights · 9 people", the plain part.
    public let lead: String
    /// "6 badges", or nil with none.
    public let badges: String?

    public init(lead: String, badges: String?) {
        self.lead = lead
        self.badges = badges
    }

    /// The whole line, as VoiceOver and a one-piece label read it.
    public var full: String {
        [lead, badges].compactMap { $0 }.joined(separator: ProfileHeaderLine.separator)
    }

    public static let separator = " · "
}

/// "1 night", "3 nights".
public func countWord(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? singular : (plural ?? singular + "s"))"
}

public func profileHeaderLine(nights: Int, people: Int, badges: Int) -> ProfileHeaderLine {
    var lead = [countWord(max(0, nights), "night")]
    if people > 0 { lead.append(countWord(people, "person", "people")) }
    return ProfileHeaderLine(lead: lead.joined(separator: ProfileHeaderLine.separator),
                             badges: badges > 0 ? countWord(badges, "badge") : nil)
}

// MARK: - Your people

/// One of your nights, as "Your people" reads it: who you tagged (Lore accounts), and the
/// night's free-text "with" line ("Jess, Theo +3"), which also names people with no account.
public struct PeopleNight: Equatable {
    public struct Tagged: Equatable {
        public let userId: String
        public let username: String
        public let displayName: String?

        public init(userId: String, username: String, displayName: String?) {
            self.userId = userId
            self.username = username
            self.displayName = displayName
        }
    }

    public let nightId: String
    /// Stored "yyyy-MM-dd".
    public let date: String
    public let tagged: [Tagged]
    public let withText: String

    public init(nightId: String, date: String, tagged: [Tagged], withText: String) {
        self.nightId = nightId
        self.date = date
        self.tagged = tagged
        self.withText = withText
    }
}

/// Someone you go out with.
public struct ProfilePerson: Equatable, Identifiable {
    /// "u:<user id>" for a Lore account, "n:<name>" for a name from the "with" line. What
    /// "Hide from my people" stores.
    public let id: String
    /// The name to show: their first name.
    public let name: String
    /// Their Lore account, if they have one.
    public let userId: String?
    public let username: String?
    /// Your nights with them, newest first.
    public let nightIds: [String]
    /// The newest of those nights' dates ("yyyy-MM-dd").
    public let lastDate: String

    public var nights: Int { nightIds.count }
    public var initial: String { String(name.prefix(1)).uppercased() }
    /// "3 nights" under their face.
    public var nightsLabel: String { countWord(nights, "night") }

    public init(id: String, name: String, userId: String?, username: String?, nightIds: [String],
                lastDate: String) {
        self.id = id
        self.name = name
        self.userId = userId
        self.username = username
        self.nightIds = nightIds
        self.lastDate = lastDate
    }
}

/// The names in a night's "with" line: "Jess, Theo +3" is Jess and Theo; "Sam & Nia",
/// "Sam and Nia" and "you, Kemi" (you're left out) work too. "+3" counts people with no name,
/// so they are left out.
public func peopleNames(fromWithText text: String) -> [String] {
    var s = text.replacingOccurrences(of: #"\+\s*\d+(\s+(more|others?)\b)?"#, with: ",",
                                      options: [.regularExpression, .caseInsensitive])
    for sep in ["&", " and ", ";", "/", "\n"] {
        s = s.replacingOccurrences(of: sep, with: ",", options: .caseInsensitive)
    }
    var seen = Set<String>()
    var out: [String] = []
    for part in s.split(separator: ",") {
        let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = name.lowercased()
        guard !name.isEmpty, !["you", "me", "myself"].contains(key),
              name.range(of: #"^\d+$"#, options: .regularExpression) == nil,
              seen.insert(key).inserted else { continue }
        out.append(name)
    }
    return out
}

/// The first word of a name: what a face shows.
public func firstWord(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.split(separator: " ").first.map(String.init) ?? trimmed
}

/// "Your people", built only from your nights: everyone you tagged and everyone named in a
/// night's "with" line, counted once per night. A name in the "with" line that is the first
/// name, display name or username of exactly one person you tagged is that person. Ordered by
/// nights together, then the newest night together, then name. People in `hidden` (by
/// `ProfilePerson.id`) are left out.
public func profilePeople(_ nights: [PeopleNight], hidden: Set<String> = []) -> [ProfilePerson] {
    // Everyone tagged on any night, and the names that point at them.
    var taggedInfo: [String: PeopleNight.Tagged] = [:]
    for night in nights {
        for t in night.tagged where taggedInfo[t.userId.lowercased()] == nil {
            taggedInfo[t.userId.lowercased()] = t
        }
    }
    var aliases: [String: Set<String>] = [:]
    for (id, t) in taggedInfo {
        var names: Set<String> = [t.username.lowercased()]
        if let display = t.displayName, !display.isEmpty {
            names.insert(display.lowercased())
            names.insert(firstWord(display).lowercased())
        }
        for name in names where !name.isEmpty { aliases[name, default: []].insert(id) }
    }

    struct Acc { var name: String; var userId: String?; var username: String?; var nights: [(id: String, date: String)] }
    var people: [String: Acc] = [:]
    for night in nights {
        var keys: [String] = []
        for t in night.tagged {
            let id = t.userId.lowercased()
            let name = firstWord(t.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? t.username)
            keys.append("u:" + id)
            if people["u:" + id] == nil {
                people["u:" + id] = Acc(name: name, userId: t.userId, username: t.username, nights: [])
            }
        }
        for name in peopleNames(fromWithText: night.withText) {
            let lower = name.lowercased()
            if let ids = aliases[lower], ids.count == 1, let id = ids.first {
                let key = "u:" + id
                keys.append(key)
                if people[key] == nil, let t = taggedInfo[id] {
                    people[key] = Acc(name: firstWord(t.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? t.username),
                                      userId: t.userId, username: t.username, nights: [])
                }
            } else {
                let key = "n:" + lower
                keys.append(key)
                if people[key] == nil { people[key] = Acc(name: name, userId: nil, username: nil, nights: []) }
            }
        }
        var counted = Set<String>()
        for key in keys where counted.insert(key).inserted {
            people[key]?.nights.append((id: night.nightId, date: night.date))
        }
    }

    let hiddenKeys = Set(hidden.map { $0.lowercased() })
    return people.compactMap { key, acc -> ProfilePerson? in
        guard !hiddenKeys.contains(key), !acc.nights.isEmpty else { return nil }
        let newestFirst = acc.nights.enumerated().sorted { a, b in
            a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset
        }.map { $0.element }
        return ProfilePerson(id: key, name: acc.name, userId: acc.userId, username: acc.username,
                             nightIds: newestFirst.map { $0.id }, lastDate: newestFirst.first?.date ?? "")
    }
    .sorted { a, b in
        if a.nights != b.nights { return a.nights > b.nights }
        if a.lastDate != b.lastDate { return a.lastDate > b.lastDate }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}

/// The people you hid from "Your people", kept on this phone per signed-in user until there is
/// a server field for it. Hiding tells no one. Each hide also keeps the name shown at the time,
/// so Settings → Hidden from your people can name someone who no longer appears on any night.
public struct HiddenPeopleStore {
    public let defaults: UserDefaults
    public let userId: String?

    /// Posted after every hide and unhide, so Profile and Settings agree.
    public static let didChange = Notification.Name("HiddenPeopleStore.didChange")

    public init(defaults: UserDefaults = .standard, userId: String?) {
        self.defaults = defaults
        self.userId = userId
    }

    private var key: String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "profile.hiddenPeople.\(userId.lowercased())"
    }

    private var namesKey: String? { key.map { $0 + ".names" } }

    public func hidden() -> Set<String> {
        guard let key else { return [] }
        return Set(defaults.stringArray(forKey: key) ?? [])
    }

    /// The names kept at hide time, by person id (lowercased).
    public func names() -> [String: String] {
        guard let namesKey else { return [:] }
        return (defaults.dictionary(forKey: namesKey) as? [String: String]) ?? [:]
    }

    public func hide(_ personId: String, name: String? = nil) {
        guard let key, let namesKey else { return }
        let id = personId.lowercased()
        var all = hidden()
        all.insert(id)
        defaults.set(all.sorted(), forKey: key)
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            var kept = names()
            kept[id] = name
            defaults.set(kept, forKey: namesKey)
        }
        NotificationCenter.default.post(name: HiddenPeopleStore.didChange, object: nil)
    }

    public func unhide(_ personId: String) {
        guard let key, let namesKey else { return }
        let id = personId.lowercased()
        var all = hidden()
        all.remove(id)
        defaults.set(all.sorted(), forKey: key)
        var kept = names()
        kept[id] = nil
        defaults.set(kept, forKey: namesKey)
        NotificationCenter.default.post(name: HiddenPeopleStore.didChange, object: nil)
    }
}

/// One row in Settings → Privacy → Hidden from your people.
public struct HiddenPersonRow: Equatable, Identifiable {
    /// The `ProfilePerson.id` that was hidden ("u:<user id>" or "n:<name>").
    public let id: String
    public let name: String
    /// "3 nights" with you, or nil when none of your nights name them any more.
    public let detail: String?
    public var initial: String { String(name.prefix(1)).uppercased() }

    public init(id: String, name: String, detail: String?) {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

/// The hidden people as rows, A to Z. The name comes from your nights (`everyone` is "Your
/// people" built with nothing hidden), else the name kept when hiding, else the name in an
/// "n:" id, else "Someone".
public func hiddenPeopleRows(hidden: Set<String>, everyone: [ProfilePerson],
                             keptNames: [String: String] = [:]) -> [HiddenPersonRow] {
    let byId = Dictionary(everyone.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    return hidden.map { raw -> HiddenPersonRow in
        let id = raw.lowercased()
        if let person = byId[id] {
            return HiddenPersonRow(id: id, name: person.name, detail: person.nightsLabel)
        }
        if let kept = keptNames[id] { return HiddenPersonRow(id: id, name: kept, detail: nil) }
        if id.hasPrefix("n:") {
            let name = String(id.dropFirst(2)).capitalized
            if !name.isEmpty { return HiddenPersonRow(id: id, name: name, detail: nil) }
        }
        return HiddenPersonRow(id: id, name: "Someone", detail: nil)
    }
    .sorted { a, b in
        let order = a.name.localizedCaseInsensitiveCompare(b.name)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }
}

// MARK: - Places

/// Places (your map) shows on Profile once you have this many nights. Until then it is hidden,
/// with no locked row.
public let placesUnlockNights = 10

public func placesUnlocked(nightCount: Int) -> Bool {
    nightCount >= placesUnlockNights
}

// MARK: - Night rows

/// The one grey line under a night row's title: "Jess, Theo +3 · Nov 21". Either part can be
/// missing.
public func nightRowMeta(person: String, date: String, locale: Locale = .current) -> String {
    let who = person.trimmingCharacters(in: .whitespacesAndNewlines)
    let day = date.isEmpty ? "" : formatDateLabel(date, locale: locale)
    return [who, day].filter { !$0.isEmpty }.joined(separator: " · ")
}

/// Under a night in "You & Sam": "You ranked it #4 · Dec 5", or just the date when you haven't
/// ranked it.
public func togetherRowMeta(myRank: Int?, date: String, locale: Locale = .current) -> String {
    let day = date.isEmpty ? "" : formatDateLabel(date, locale: locale)
    let ranked = myRank.map { "You ranked it #\($0)" } ?? ""
    return [ranked, day].filter { !$0.isEmpty }.joined(separator: " · ")
}

/// "You & Sam" and "3 nights together".
public func togetherHeading(friendFirstName: String, nights: Int) -> (title: String, detail: String) {
    ("You & \(friendFirstName)", countWord(nights, "night") + " together")
}

// MARK: - #1 night card

/// What the #1 night's card image is cached under: everything drawn on it, so any change draws
/// it again and nothing else does.
public func heroCardCacheKey(nightId: String, title: String, person: String, score: Double?,
                             bandLabel: String?, date: String, stops: [String], photoURLs: [String],
                             dark: Bool) -> String {
    [nightId.lowercased(), title, person, score.map { String(format: "%.1f", $0) } ?? "-",
     bandLabel ?? "-", date, stops.joined(separator: "→"), photoURLs.joined(separator: ","),
     dark ? "dark" : "light"].joined(separator: "|")
}

// MARK: - Feed card

/// The route under a feed card's title: "Noodle Bar → Song Room".
public func feedRouteLine(_ stops: [String]) -> String {
    stops.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " → ")
}

/// What a night's ••• offers, in order. "Try this night" comes first when the night offers it
/// (`TryThisNight.isOffered`); Want to try is gone from every menu.
public enum FeedCardMenuItem: String, Equatable, CaseIterable {
    case tryThisNight, share, report, block
}

/// Try this night first (when offered), then Share always, then Report and Block only on someone
/// else's real night.
public func feedCardMenuItems(canModerate: Bool, canTry: Bool = false) -> [FeedCardMenuItem] {
    (canTry ? [.tryThisNight] : []) + (canModerate ? [.share, .report, .block] : [.share])
}

/// The long-press menu on a comment: Report, then Block, on someone else's only. Empty on your
/// own, on sample content and when logged out, so the row gets no long-press menu at all.
public func moderationMenuItems(canModerate: Bool) -> [FeedCardMenuItem] {
    canModerate ? [.report, .block] : []
}
