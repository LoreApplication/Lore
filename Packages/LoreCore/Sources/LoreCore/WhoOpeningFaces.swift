import Foundation

// MARK: - Who was there: the right people already showing, and your contacts in the search
//
// "Who was there?" opens with faces, one tap each: friends who joined your plan for the night, the
// people you usually go out with, friends whose own night overlaps this one, then contacts who are
// on Lore. A new account with no history starts from its contacts on Lore. Search is the backup.
//
// Lore asks for contacts here with one row, and only while access is missing and the list is thin
// (`WhoContactsRow`). Never a pop-up of its own. Everything here is pure.

/// One face to tap.
public struct WhoFaceSuggestion: Identifiable, Equatable {
    public let person: WhoPastPerson
    /// The quiet line under the name, when there's a reason worth saying: "at Smalls too", "@samk".
    public let caption: String?

    public init(person: WhoPastPerson, caption: String? = nil) {
        self.person = person
        self.caption = caption
    }

    init(friend: SBFriend, caption: String? = nil) {
        self.init(person: WhoPastPerson(name: whoName(of: friend), friend: friend, nights: 0, lastDate: ""),
                  caption: caption)
    }

    public var id: String { person.id }

    /// What VoiceOver reads: "Jake, on Lore, at Smalls too, add", then "…, added. Remove".
    public func label(added: Bool) -> String {
        let lore = person.friend == nil ? "not on Lore yet" : "on Lore"
        return [person.name, lore, caption, added ? "added. Remove" : "add"].compactMap { $0 }.joined(separator: ", ")
    }

    /// Whether this person is on the night.
    public func isOn(_ people: WhoPeople) -> Bool {
        if let f = person.friend { return people.tagged.contains { $0.id.lowercased() == f.id.lowercased() } }
        return people.pending.contains { whoKey($0) == whoKey(person.name) }
    }
}

extension OverlapFriendSuggestion {
    /// The account to tag.
    public var friend: SBFriend {
        SBFriend(id: friendId, username: firstName.lowercased(), displayName: name, avatarUrl: avatarUrl)
    }
}

extension WhoPeople {
    /// A tap on a face: on the night, or off it again.
    public mutating func toggle(_ face: WhoFaceSuggestion) {
        let on = face.isOn(self)
        if let friend = face.person.friend {
            if on { untag(id: friend.id) } else { tag(friend) }
        } else if on {
            removePending(face.person.name)
        } else {
            addPending(face.person.name)
        }
    }
}

/// How many faces "Who was there?" opens with: two rows on a phone.
public let whoOpeningFaceLimit = 8

/// The faces, best first. Who is already on the night doesn't change them, so a face stays where it
/// is when it's tapped. One face a person; a name that is also an account's name shows once, as the
/// account. Blocked people never show.
/// - planJoiners: every one shows, past `limit` too: the ones you don't follow aren't pre-picked, so
///   this is where you add them.
/// - usual: `UsualPeople.people`; anyone else on two or more of your nights fills in after them.
/// - contactsOnLore: already in order (`whoContactsOnLore`). Each says its @username: it's there because
///   of a number, and anyone can type a number.
public func whoOpeningFaces(planJoiners: [SBFriend] = [], usual: [WhoPastPerson], overlap: [OverlapFriendSuggestion],
                            contactsOnLore: [SBFriend], past: [WhoPastPerson], blockedIds: Set<String> = [],
                            usualLimit: Int = 4, limit: Int = whoOpeningFaceLimit) -> [WhoFaceSuggestion] {
    let blocked = Set(blockedIds.map { $0.lowercased() })
    func shows(_ p: WhoPastPerson) -> Bool { p.friend.map { !blocked.contains($0.id.lowercased()) } ?? true }
    // Someone usual who was also at one of the night's stops keeps their place and says so.
    var places: [String: String] = [:]
    for o in overlap { places[o.friendId.lowercased()] = "at \(o.placeName) too" }

    var usualSeen = Set<String>()
    let often = (usual + past.filter { $0.nights >= UsualPeople.minNights })
        .filter { shows($0) && usualSeen.insert($0.id).inserted }
        .prefix(max(0, usualLimit))

    var all: [WhoFaceSuggestion] = planJoiners.map { WhoFaceSuggestion(friend: $0, caption: PlanCopy.joinedYourPlan) }
    all += often.map { p in
        WhoFaceSuggestion(person: p, caption: p.friend.flatMap { places[$0.id.lowercased()] })
    }
    all += overlap.map { WhoFaceSuggestion(friend: $0.friend, caption: places[$0.friendId.lowercased()]) }
    all += contactsOnLore.map { WhoFaceSuggestion(friend: $0, caption: "@\($0.username)") }
    all += past.map { WhoFaceSuggestion(person: $0) }

    let accountNames = Set(all.compactMap { $0.person.friend.map { whoKey(whoName(of: $0)) } })
    var seen = Set<String>()
    let faces = all.filter { face in
        guard shows(face.person), seen.insert(face.id.lowercased()).inserted else { return false }
        return face.person.friend != nil || !accountNames.contains(whoKey(face.person.name))
    }
    return Array(faces.prefix(max(0, limit, planJoiners.count)))
}

/// The faces with everyone else on the night after them, so each person on it shows, lit, exactly
/// once, and one tap takes them off.
public func whoFacesWithNight(_ faces: [WhoFaceSuggestion], people: WhoPeople) -> [WhoFaceSuggestion] {
    let taggedNames = Set(people.tagged.map { whoKey(whoName(of: $0)) })
    let kept = faces.filter { $0.person.friend != nil || !taggedNames.contains(whoKey($0.person.name)) }
    let shown = Set(kept.map { $0.id.lowercased() })
    let extra = people.tagged.map { WhoFaceSuggestion(friend: $0) }
        + people.pending.map { WhoFaceSuggestion(person: WhoPastPerson(name: $0, friend: nil, nights: 0, lastDate: "")) }
    return kept + extra.filter { !shown.contains($0.id.lowercased()) }
}

/// The faces still to add, for a screen that shows the night's people somewhere else.
public func whoFacesToAdd(_ faces: [WhoFaceSuggestion], people: WhoPeople) -> [WhoFaceSuggestion] {
    faces.filter { face in
        !face.isOn(people) && (face.person.friend != nil || !people.contains(name: face.person.name))
    }
}

// MARK: - The contacts row

/// The one row about contacts on "Who was there?".
public enum WhoContactsRow: Equatable {
    /// Not asked yet: a tap has iOS ask.
    case ask
    /// Refused: a tap opens Lore's page in Settings.
    case settings
    /// iOS 18's limited access: a tap picks more contacts for Lore to see.
    case addMore

    public enum Access: Equatable { case on, limited, notAsked, refused }

    /// Fewer people than this on screen is a thin list.
    public static let thin = 3

    /// The row to show, or nil. While access is missing it shows only on a thin list. `searching`:
    /// on the search, where someone may be looking for a contact Lore can't see.
    public static func row(access: Access, showing: Int, searching: Bool) -> WhoContactsRow? {
        switch access {
        case .on: return nil
        case .limited: return searching ? .addMore : nil
        case .notAsked: return showing < thin ? .ask : nil
        case .refused: return showing < thin ? .settings : nil
        }
    }

    public var title: String {
        switch self {
        case .ask: return "Search your contacts too"
        case .settings: return "Turn on contacts in Settings"
        case .addMore: return "Add more contacts"
        }
    }
}

// MARK: - Contacts, ready to search

/// Your contacts with their names folded once, so typing stays quick with 1,000 of them or more.
/// Build it off the main thread; searching it only compares prefixes in memory.
public struct WhoContactIndex {
    struct Entry {
        let contact: WhoContact
        let name: String
        let first: String
        let last: String?
    }

    /// By folded name, so matches come out in order.
    let entries: [Entry]

    public init(_ contacts: [WhoContact] = []) {
        let folded = contacts.map { c -> Entry in
            let name = whoFold(c.name)
            let words = name.split(separator: " ").map(String.init)
            return Entry(contact: c, name: name, first: words.first ?? "", last: words.count > 1 ? words.last : nil)
        }
        entries = folded.sorted { a, b in a.name != b.name ? a.name < b.name : a.contact.id < b.contact.id }
    }

    public var contacts: [WhoContact] { entries.map(\.contact) }
    public var count: Int { entries.count }

    /// The cards whose name matches, as `whoMatch` decides it: first names, then last names, each
    /// by name.
    func matches(_ query: String) -> [(entry: Entry, match: WhoMatch)] {
        let q = whoFold(query)
        guard !q.isEmpty, !q.hasPrefix("@") else { return [] }
        let whole = q.contains(" ")
        var first: [(entry: Entry, match: WhoMatch)] = []
        var last: [(entry: Entry, match: WhoMatch)] = []
        for e in entries {
            if whole {
                if e.name.hasPrefix(q) { first.append((entry: e, match: .firstName)) }
            } else if e.first.hasPrefix(q) {
                first.append((entry: e, match: .firstName))
            } else if let l = e.last, l.hasPrefix(q) {
                last.append((entry: e, match: .lastName))
            }
        }
        return first + last
    }
}

// MARK: - Editing the people on a night already saved

/// The names on the night before that aren't any more: taken off, or matched to an account. Their
/// invite rows go, so a link sent for that name no longer adds anyone.
public func whoNamesGone(before: WhoPeople, after: WhoPeople) -> [String] {
    let now = Set(after.pending.map(whoKey))
    return before.pending.filter { !now.contains(whoKey($0)) }
}

/// Names that reached the night while the screen was open (another phone, a sync) stay on it.
/// `current` is the night's "with" text now.
public func whoKeepingArrivals(_ edited: WhoPeople, opened: WhoPeople, current: String) -> WhoPeople {
    var out = edited
    for name in WhoPeople(person: current, tagged: opened.tagged + edited.tagged).pending
    where !opened.contains(name: name) {
        out.addPending(name)
    }
    return out
}

/// Matching a name on an old night to a friend or contact.
public enum WhoMatchCopy {
    public static func title(_ name: String) -> String { "Who is \(whoSpaced(name))?" }
    public static let sub = "Pick a friend or a contact to take this name's place on the night."
    /// Under the faces on Edit night, while someone there is only a name.
    public static let hint = "Tap a name to match it to a friend or contact."
}
