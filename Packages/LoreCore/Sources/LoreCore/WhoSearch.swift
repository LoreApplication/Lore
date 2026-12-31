import Foundation

// MARK: - Who was there: one search for everyone
//
// "Who was there?" has one search field. As you type it looks in three places at once: people
// you follow on Lore, people you've had on a night before (including names of people who aren't
// on Lore), and your phone's contacts (only when Lore already has Contacts access). Results are
// grouped "On Lore", "From your nights" and "Your contacts", in that order. Before you type,
// one-tap faces show (`whoOpeningFaces`). A name that matches nothing can be added as it is ("+ Add 'Theo'").
// Everything here is pure: the app hands in what it already has and draws the result.

/// A name or handle as search compares it: single-spaced, lowercased, accents and width
/// ignored ("Zoë" and "zoe" are the same).
public func whoFold(_ s: String) -> String {
    whoSpaced(s).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .lowercased()
}

/// How a name matched what was typed. Lower is better.
public enum WhoMatch: Int, Comparable {
    /// The start of the first name (or of the whole name, for a query with a space in it).
    case firstName = 0
    /// The start of the last name.
    case lastName = 1
    /// The start of the Lore handle (username).
    case handle = 2

    public static func < (a: WhoMatch, b: WhoMatch) -> Bool { a.rawValue < b.rawValue }
}

/// Whether `name` (or `handle`) matches what was typed: the start of the first name, the start
/// of the last name, or the start of the handle. Case and accents are ignored. A query that
/// starts with "@" only matches handles; a query with a space matches the start of the whole
/// name ("jess t" finds "Jess Tran").
public func whoMatch(_ query: String, name: String, handle: String? = nil) -> WhoMatch? {
    let raw = whoFold(query)
    let handleOnly = raw.hasPrefix("@")
    let q = handleOnly ? String(raw.dropFirst()).trimmingCharacters(in: .whitespaces) : raw
    guard !q.isEmpty else { return nil }
    if !handleOnly {
        let n = whoFold(name)
        let words = n.split(separator: " ")
        if q.contains(" ") {
            if n.hasPrefix(q) { return .firstName }
        } else if let first = words.first {
            if first.hasPrefix(q) { return .firstName }
            if words.count > 1, let last = words.last, last.hasPrefix(q) { return .lastName }
        }
    }
    if let handle {
        var h = whoFold(handle)
        if h.hasPrefix("@") { h.removeFirst() }
        if !h.isEmpty, !q.contains(" "), h.hasPrefix(q) { return .handle }
    }
    return nil
}

// MARK: People from your past nights

/// Someone who was on your nights before: a Lore account that was tagged, or a name from a
/// night's "with" text (people who aren't on Lore). `nights` is how many of your nights they
/// were on; `lastDate` the latest one's date ("yyyy-MM-dd").
public struct WhoPastPerson: Identifiable, Equatable {
    public let name: String
    public let friend: SBFriend?
    public let nights: Int
    public let lastDate: String

    public init(name: String, friend: SBFriend?, nights: Int, lastDate: String) {
        self.name = name
        self.friend = friend
        self.nights = nights
        self.lastDate = lastDate
    }

    /// The same id as their circle (`WhoIcon`).
    public var id: String { icon.id }

    public var icon: WhoIcon {
        if let friend { return WhoIcon(lore: friend) }
        return WhoIcon(pending: name)
    }
}

/// Everyone on your nights so far, most nights first, then the most recent, then by name.
/// Tagged accounts count by account; other names by name (case and spacing ignored). A name in
/// a night's text that is a tagged account's name is that account, and the "2 more" that a long
/// list of names is shortened to is never a person. `excludingNight` leaves out the night being
/// edited.
public func whoPastPeople(evenings: [Evening], nightTags: [String: [NightTag]],
                          excludingNight: String? = nil) -> [WhoPastPerson] {
    struct Tally { var name: String; var friend: SBFriend?; var nights: Int; var lastDate: String }
    var tally: [String: Tally] = [:]

    func bump(_ id: String, name: String, friend: SBFriend?, date: String) {
        if var t = tally[id] {
            t.nights += 1
            let newer = date >= t.lastDate
            if newer {
                t.lastDate = date
                // The latest night's record: a newer photo or display name.
                if let friend { t.friend = friend; t.name = name }
            }
            if friend == nil {
                // One name, spelled several ways ("theo", "Théo"): a spelling with capitals
                // wins over one without, then the latest night's.
                let capsNew = name.contains(where: \.isUppercase), capsOld = t.name.contains(where: \.isUppercase)
                if capsNew != capsOld ? capsNew : newer { t.name = name }
            }
            tally[id] = t
        } else {
            tally[id] = Tally(name: name, friend: friend, nights: 1, lastDate: date)
        }
    }

    for e in evenings where e.id != excludingNight {
        var seenFriends = Set<String>()
        let friends = (nightTags[e.id] ?? []).map(\.friend).filter { seenFriends.insert($0.id).inserted }
        // Names compare as `nameOnlyKey` (case, accents and spacing ignored), so "Theo" and
        // "théo" on two nights are one person.
        var taken = Set(friends.map { nameOnlyKey(whoName(of: $0)) })
        taken.formUnion(friends.map { nameOnlyKey($0.username) })
        for f in friends { bump("lore:" + f.id, name: whoName(of: f), friend: f, date: e.date) }
        var seenNames = Set<String>()
        for name in personNames(e.person) {
            let clean = whoSpaced(name)
            let k = nameOnlyKey(clean)
            guard !taken.contains(k), isPersonName(clean), seenNames.insert(k).inserted else { continue }
            bump("name:" + k, name: clean, friend: nil, date: e.date)
        }
    }
    return tally.values
        .map { WhoPastPerson(name: $0.name, friend: $0.friend, nights: $0.nights, lastDate: $0.lastDate) }
        .sorted { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            if a.lastDate != b.lastDate { return a.lastDate > b.lastDate }
            return whoFold(a.name) < whoFold(b.name)
        }
}

/// A piece of a night's "with" text that names someone: has a letter, isn't the "3 more" a
/// long list is shortened to, and isn't a sentence.
func isPersonName(_ s: String) -> Bool {
    guard s.contains(where: { $0.isLetter }), s.count <= 40 else { return false }
    let words = s.split(separator: " ")
    if words.count == 2, Int(words[0]) != nil, words[1].lowercased() == "more" { return false }
    return true
}

/// The people a night's "with" line names, each once: "Sam, Nia and 2 more" is Sam and Nia.
public func namedPeople(fromWithText text: String) -> [String] {
    peopleNames(fromWithText: text).filter(isPersonName)
}

/// The faces shown before you type: the people you go out with most who aren't on this night
/// yet. A name that is also a tagged account's name shows once, as the account.
public func whoFrequentFaces(_ past: [WhoPastPerson], onNight: WhoPeople, limit: Int = 6) -> [WhoPastPerson] {
    let accountNames = Set(past.compactMap { $0.friend.map { whoKey(whoName(of: $0)) } })
    let taggedIds = Set(onNight.tagged.map(\.id))
    return Array(past.filter { p in
        if let f = p.friend { return !taggedIds.contains(f.id) }
        return !accountNames.contains(whoKey(p.name)) && !onNight.contains(name: p.name)
    }.prefix(limit))
}

// MARK: The search

/// A card from the phone's contacts, as search sees it (only when Lore already has access).
public struct WhoContact: Identifiable, Equatable {
    public let id: String
    public let name: String
    /// The number an invite text goes to.
    public let phone: String
    /// Every number on the card.
    public let allPhones: [String]

    public init(id: String, name: String, phone: String, allPhones: [String]? = nil) {
        self.id = id
        self.name = name
        self.phone = phone
        self.allPhones = allPhones ?? [phone]
    }
}

/// What the search field shows, in groups.
public struct WhoSearchResults: Equatable {
    /// People on Lore: people you follow, and accounts you've tagged before.
    public var onLore: [SBFriend] = []
    /// Cards from your contacts. They may or may not be on Lore; picking one checks.
    public var contacts: [WhoContact] = []
    /// Names from your past nights who aren't on Lore.
    public var recent: [WhoPastPerson] = []
    /// "Add 'Theo' as just a name", the last resort: the typed name, tidied (`whoAddableName`).
    public var addName: String?
    /// Your own name-only person with exactly the typed name ("theo" finds your Theo): Return
    /// adds them, so a second Theo is never made.
    public var exactRecent: WhoPastPerson?

    public init(onLore: [SBFriend] = [], contacts: [WhoContact] = [], recent: [WhoPastPerson] = [],
                addName: String? = nil) {
        self.onLore = onLore
        self.contacts = contacts
        self.recent = recent
        self.addName = addName
    }

    public var isEmpty: Bool { onLore.isEmpty && contacts.isEmpty && recent.isEmpty }
}

/// `whoSearch` over cards that haven't been indexed.
public func whoSearch(_ query: String, friends: [SBFriend], past: [WhoPastPerson], contacts: [WhoContact],
                      onNight: WhoPeople, addedPhones: [String] = [], limit: Int = 4) -> WhoSearchResults {
    whoSearch(query, friends: friends, past: past, index: WhoContactIndex(contacts), onNight: onNight,
              addedPhones: addedPhones, limit: limit, contactLimit: limit)
}

/// Searches people you follow, people from your past nights and your contacts together.
/// Each group is best first: a first-name match before a last-name match before a handle
/// match, then the people you've been out with most, then the most recent, then by name.
/// Anyone already on the night is left out, as is a card whose number is already on it.
/// A contact with exactly the name of a Lore result shows once, as the Lore account, and so does a
/// card whose number is on Lore (`accounts`, by card id), found by the name on the card or their own.
/// Blocked accounts never show.
public func whoSearch(_ query: String, friends: [SBFriend], past: [WhoPastPerson], index: WhoContactIndex,
                      accounts: [String: SBFriend] = [:], onNight: WhoPeople, addedPhones: [String] = [],
                      blockedIds: Set<String> = [], limit: Int = 4, contactLimit: Int = 20) -> WhoSearchResults {
    guard !whoFold(query).isEmpty else { return WhoSearchResults() }

    var history: [String: WhoPastPerson] = [:]
    for p in past { if let f = p.friend { history[f.id] = p } }

    // Cards that match. One whose number is on Lore stands for the account.
    let found = index.matches(query)
    var byCard: [String: WhoMatch] = [:]
    for hit in found {
        guard let account = accounts[hit.entry.contact.id] else { continue }
        byCard[account.id] = min(byCard[account.id] ?? hit.match, hit.match)
    }

    // On Lore: people you follow, then accounts from past nights you don't follow (tagging
    // doesn't need a follow), then your contacts' accounts. One entry per account.
    let blocked = Set(blockedIds.map { $0.lowercased() })
    var seen = Set(onNight.tagged.map(\.id))
    var pool: [SBFriend] = []
    for f in friends + past.compactMap(\.friend) + Array(accounts.values)
    where !blocked.contains(f.id.lowercased()) && seen.insert(f.id).inserted { pool.append(f) }
    let onLore = pool.compactMap { f -> (SBFriend, WhoMatch)? in
        let own = whoMatch(query, name: whoName(of: f), handle: f.username)
        return [own, byCard[f.id]].compactMap { $0 }.min().map { (f, $0) }
    }
    .sorted { a, b in
        if a.1 != b.1 { return a.1 < b.1 }
        let ha = history[a.0.id], hb = history[b.0.id]
        if (ha?.nights ?? 0) != (hb?.nights ?? 0) { return (ha?.nights ?? 0) > (hb?.nights ?? 0) }
        if (ha?.lastDate ?? "") != (hb?.lastDate ?? "") { return (ha?.lastDate ?? "") > (hb?.lastDate ?? "") }
        let na = whoFold(whoName(of: a.0)), nb = whoFold(whoName(of: b.0))
        return na != nb ? na < nb : a.0.id < b.0.id
    }
    .prefix(limit).map(\.0)
    let loreNames = Set(onLore.map { whoFold(whoName(of: $0)) })

    // The name ruled out nearly every card already, so few have their numbers compared.
    var seenCards = Set<String>()
    var cards: [WhoContact] = []
    for hit in found where cards.count < contactLimit {
        let c = hit.entry.contact
        guard accounts[c.id] == nil, !onNight.contains(name: c.name), !loreNames.contains(hit.entry.name),
              !c.allPhones.contains(where: { n in addedPhones.contains { PhoneNumber.same($0, n) } }),
              seenCards.insert(c.id).inserted else { continue }
        cards.append(c)
    }

    let recent = past.filter { p in
        p.friend == nil && !onNight.contains(name: p.name) && !loreNames.contains(whoFold(p.name))
            && whoMatch(query, name: p.name) != nil
    }
    .sorted { a, b in
        let ma = whoMatch(query, name: a.name)!, mb = whoMatch(query, name: b.name)!
        if ma != mb { return ma < mb }
        if a.nights != b.nights { return a.nights > b.nights }
        if a.lastDate != b.lastDate { return a.lastDate > b.lastDate }
        return whoFold(a.name) < whoFold(b.name)
    }
    .prefix(limit)

    var results = WhoSearchResults(onLore: Array(onLore), contacts: cards, recent: Array(recent))
    let typed = nameOnlyKey(query)
    results.exactRecent = results.recent.first { nameOnlyKey($0.name) == typed }
    results.addName = whoAddableName(query, results: results, past: past, onNight: onNight)
    return results
}

/// When "Add 'Theo' as just a name" shows: the last resort, under every result. Never while one
/// of your own name-only people has exactly that name (they're reused: one Theo per name in
/// your nights), nor while any result has exactly that name. With other results it waits for 3
/// letters, so "je" doesn't offer "Je".
public func whoAddableName(_ query: String, results: WhoSearchResults, past: [WhoPastPerson],
                           onNight: WhoPeople) -> String? {
    guard let name = whoNameToAdd(query, onNight: onNight) else { return nil }
    let k = nameOnlyKey(name)
    if past.contains(where: { $0.friend == nil && nameOnlyKey($0.name) == k }) { return nil }
    if results.isEmpty { return name }
    guard name.filter(\.isLetter).count >= 3 else { return nil }
    let exact = results.onLore.contains { nameOnlyKey(whoName(of: $0)) == k }
        || results.contacts.contains { nameOnlyKey($0.name) == k }
        || results.recent.contains { nameOnlyKey($0.name) == k }
    return exact ? nil : name
}

/// The name "+ Add" puts on the night, from what was typed: tidied, and capitalized when it was
/// typed all in lowercase ("theo" adds "Theo"). Nil for a handle ("@theo"), something with no
/// letters, a name over 80 characters, or someone already on the night.
public func whoNameToAdd(_ typed: String, onNight: WhoPeople) -> String? {
    let t = whoSpaced(typed)
    guard !t.hasPrefix("@"), t.contains(where: { $0.isLetter }), t.count <= 80,
          !onNight.contains(name: t) else { return nil }
    if t.contains(where: { $0.isUppercase }) { return t }
    return t.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
}

/// The last-resort row's title: "Add “Theo” as just a name".
public func whoAddTitle(_ name: String) -> String { "Add “\(name)” as just a name" }

// MARK: - The text that sends someone the night

/// The first name the night's text is signed with: the first word of your display name, or
/// "A friend" when you have none.
public func inviteSenderFirstName(_ displayName: String?) -> String {
    whoSpaced(displayName ?? "").split(separator: " ").first.map(String.init) ?? "A friend"
}

/// Whether a night's title is one Lore used to make up when none was typed ("Noah's Friday night").
/// New nights are named by the person; this still recognizes names already stored. The text then
/// says "a night" instead of repeating it.
public func isAutoNightTitle(_ title: String) -> Bool {
    let t = whoSpaced(title)
    let pattern = #"^(?:.+'s?|Your) (?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|night) night$"#
    return t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

/// What a text calls a night: its title, "Friday night" for one Lore made up ("Noah's Friday night"),
/// "a night" with none.
public func invitedNightName(_ title: String) -> String {
    let t = whoSpaced(title)
    guard isAutoNightTitle(t) else { return t.isEmpty ? "a night" : t }
    let day = t.split(separator: " ").suffix(2).joined(separator: " ")
    return day.lowercased() == "night night" ? "a night" : day
}

/// The text someone gets when you add them to a night: the night first, never a favor (Noah, Dec 29 2026):
///
///     Noah added you to WV Holiday Bar Crawl. 12 photos, and you were there.
///     Dante → Bar Pisellino → Employees Only
///     Your spot is saved: <link>
///
/// - nightTitle: a blank one, or one Lore made up, reads "a night you were at".
/// - photos: how many they'll see once they join; nil or 0 says nothing about photos.
/// - holdsSpot: the link carries a claim token, so the night is theirs when they join. Without one
///   nothing is promised.
///
/// It never says they're in the photos. With no display name it's signed "A friend".
///
/// With `oneButton` (`LaunchFlags.inviteIsTheNight`) it is one line in your own words, and the link:
///
///     I put WV Holiday Bar Crawl on Lore. You were there, so it's yours too.
///     <link>
///
/// A title Lore made up reads "Friday night", and none (Only me, or not known) "a night". Without a spot
/// it doesn't say the night is theirs.
public func nightInviteMessage(senderName: String?, nightTitle: String, photos: Int? = nil, route: String? = nil,
                               link: String, holdsSpot: Bool,
                               oneButton: Bool = LaunchFlags.inviteIsTheNight) -> String {
    let title = whoSpaced(nightTitle)
    if oneButton {
        return "I put \(invitedNightName(title)) on Lore. " + (holdsSpot ? "You were there, so it's yours too." : "You were there.")
            + "\n" + link
    }
    let named = !title.isEmpty && !isAutoNightTitle(title)
    let count = photos.flatMap { $0 > 0 ? "\($0) photo\($0 == 1 ? "" : "s")" : nil }
    var night = "\(inviteSenderFirstName(senderName)) added you to "
    switch (named, count) {
    case (true, let count?):
        // A title that ends its own sentence ("Who's counting?") doesn't get another full stop.
        night += title + (title.last.map { ".!?…".contains($0) } == true ? "" : ".") + " \(count), and you were there."
    case (true, nil): night += "\(title), a night you were at."
    case (false, let count?): night += "a night you were at. It has \(count)."
    case (false, nil): night += "a night you were at."
    }
    return [night, route, (holdsSpot ? "Your spot is saved: " : "It's on Lore: ") + link]
        .compactMap { $0 }.joined(separator: "\n")
}
