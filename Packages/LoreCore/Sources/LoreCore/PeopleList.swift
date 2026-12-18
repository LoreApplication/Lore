import Foundation

// Profile v2's People tab, as a list: the web's List view, and what VoiceOver and large text use
// (the web itself is PeopleWeb.swift).
//
// Your own profile (`own_people`):
// - Friends on Lore, most nights together first: "Ben · 12 nights". A tap opens their profile.
//   One night together is enough. A private account you don't follow has a small lock, and a tap
//   only says "Private account".
// - "Not on Lore yet" (only you see this): the names you typed or invited, each with its nights
//   and Invite, which opens the night invite text.
// - Nobody yet: "Your people show up here" and "Log a night".
//
// Someone else's profile (`circle`, unchanged): Lore users only, you as "You", and the private
// ones as one locked "+3 private" row.
//
// The server decides who may be shown; this only orders and words it.

/// What a row is.
public enum PeopleRowKind: Equatable, Hashable, Sendable {
    /// On Lore: a tap opens their profile.
    case lore
    /// A private account you don't follow: a small lock, and a tap says "Private account".
    case privateAccount
    /// A name you typed or invited: Invite. Your own profile only.
    case notOnLore
    /// You, on someone else's list: a tap goes to your own profile.
    case you
}

/// One row in the People list.
public struct PeopleRow: Equatable, Hashable, Identifiable, Sendable {
    /// The account id, or "name:<whoKey>" for someone not on Lore.
    public let id: String
    /// The account id (nil for someone not on Lore).
    public let userId: String?
    public let username: String
    /// "Ben Wilson", "Leo" or "You".
    public let name: String
    public let avatarUrl: String?
    public let kind: PeopleRowKind
    public let nightsTogether: Int
    /// "yyyy-MM-dd" of the latest shared night, for ties and the card.
    public let lastNightAt: String?
    /// The latest shared night's title, when known (the web's card: "last: WV Holiday Bar Crawl").
    public let lastNightTitle: String?
    /// Someone else's list: also in your own circle.
    public let isMutual: Bool
    /// Not on Lore: an invite is out already.
    public let invited: Bool
    public let inviteToken: String?
    public let inviteNightId: String?

    public init(id: String, userId: String?, username: String = "", name: String, avatarUrl: String? = nil,
                kind: PeopleRowKind, nightsTogether: Int, lastNightAt: String? = nil, lastNightTitle: String? = nil,
                isMutual: Bool = false, invited: Bool = false, inviteToken: String? = nil,
                inviteNightId: String? = nil) {
        self.id = id
        self.userId = userId
        self.username = username
        self.name = name
        self.avatarUrl = avatarUrl
        self.kind = kind
        self.nightsTogether = max(0, nightsTogether)
        self.lastNightAt = lastNightAt
        let title = lastNightTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.lastNightTitle = (title?.isEmpty ?? true) ? nil : title
        self.isMutual = isMutual
        self.invited = invited
        self.inviteToken = inviteToken
        self.inviteNightId = inviteNightId
    }

    public var initial: String { name.first.map { String($0).uppercased() } ?? "?" }
}

/// Your own People tab: friends on Lore, then the people not on Lore yet.
public struct OwnPeopleSections: Equatable, Sendable {
    public let onLore: [PeopleRow]
    public let notOnLore: [PeopleRow]

    public init(onLore: [PeopleRow], notOnLore: [PeopleRow]) {
        self.onLore = onLore
        self.notOnLore = notOnLore
    }

    public var isEmpty: Bool { onLore.isEmpty && notOnLore.isEmpty }

    /// Everyone, for the web: friends on Lore, then the names.
    public var all: [PeopleRow] { onLore + notOnLore }
}

/// Someone else's People tab: Lore users, and how many more are private.
public struct FriendPeopleList: Equatable, Sendable {
    public let rows: [PeopleRow]
    public let privateCount: Int

    public init(rows: [PeopleRow], privateCount: Int) {
        self.rows = rows
        self.privateCount = max(0, privateCount)
    }

    public var isEmpty: Bool { rows.isEmpty && privateCount == 0 }
}

public enum PeopleList {
    /// Your own list from `own_people`. Nobody with no nights together; each person once.
    /// People you hid from your people (`HiddenPeopleStore`, Settings > Hidden from your people)
    /// are left out, as v1's "Your people" left them out: its ids are "u:<account id>" and
    /// "n:<name, lowercased>".
    public static func sections(own: OwnPeople, hidden: Set<String> = []) -> OwnPeopleSections {
        let hiddenKeys = Set(hidden.map { $0.lowercased() })
        let hiddenAccounts = Set(hiddenKeys.filter { $0.hasPrefix("u:") }.map { String($0.dropFirst(2)) })
        let hiddenNames = Set(hiddenKeys.filter { $0.hasPrefix("n:") }.map { whoKey(String($0.dropFirst(2))) })
        let accounts = own.lore.filter { !hiddenAccounts.contains($0.userId.lowercased()) }.map { p in
            PeopleRow(id: p.userId, userId: p.userId, username: p.username,
                      name: p.shownName.isEmpty ? "Someone" : p.shownName, avatarUrl: p.avatarUrl,
                      kind: p.isPrivate && !p.iFollow ? .privateAccount : .lore,
                      nightsTogether: p.nightsTogether, lastNightAt: p.lastNightAt, lastNightTitle: p.lastNightTitle)
        }
        let names = own.notOnLore.filter { !hiddenNames.contains(whoKey($0.name)) }.map { p in
            PeopleRow(id: "name:" + whoKey(p.name), userId: nil, name: p.name, kind: .notOnLore,
                      nightsTogether: p.nightsTogether, lastNightAt: p.lastNightAt, invited: p.canResend,
                      inviteToken: p.inviteToken, inviteNightId: p.inviteNightId)
        }
        return OwnPeopleSections(onLore: ranked(accounts), notOnLore: ranked(names))
    }

    /// Someone's list from `circle`: Lore users only, you as "You".
    public static func friend(circle: CirclePayload, myId: String?) -> FriendPeopleList {
        let me = myId?.lowercased()
        let rows = circle.members.map { m -> PeopleRow in
            let isMe = me != nil && m.userId.lowercased() == me
            return PeopleRow(id: m.userId, userId: m.userId, username: m.username,
                             name: isMe ? "You" : m.shownName, avatarUrl: m.avatarUrl,
                             kind: isMe ? .you : .lore, nightsTogether: m.nightsTogether,
                             lastNightAt: m.lastNightAt, isMutual: !isMe && m.isMutual)
        }
        return FriendPeopleList(rows: ranked(rows), privateCount: circle.privateCount)
    }

    /// Most nights together first, then the latest night, then name. At least one night; each
    /// person once.
    public static func ranked(_ rows: [PeopleRow]) -> [PeopleRow] {
        var seen = Set<String>()
        return rows
            .filter { $0.nightsTogether >= 1 && seen.insert($0.id.lowercased()).inserted }
            .sorted { a, b in
                if a.nightsTogether != b.nightsTogether { return a.nightsTogether > b.nightsTogether }
                let la = a.lastNightAt ?? "", lb = b.lastNightAt ?? ""
                if la != lb { return la > lb }
                let na = a.name.lowercased(), nb = b.name.lowercased()
                return na != nb ? na < nb : a.id < b.id
            }
    }

    /// The newest of your nights whose "who was there" names this person (`personNames`, compared
    /// as `whoKey`): what Invite sends them when the server named no night.
    public static func latestNight(naming name: String,
                                   in nights: [(id: String, date: String, title: String, person: String)])
        -> (id: String, title: String)? {
        let key = whoKey(name)
        guard !key.isEmpty else { return nil }
        let match = nights
            .filter { night in personNames(night.person).contains { whoKey($0) == key } }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }
            .first
        return match.map { (id: $0.id, title: $0.title) }
    }
}

// MARK: - Words

public enum PeopleListCopy {
    /// "Your people" or "Ben’s people".
    public static func heading(isOwn: Bool, firstName: String) -> String {
        isOwn ? "Your people" : "\(firstName)\u{2019}s people"
    }

    /// Beside your own heading.
    public static let ownSubheading = "From your logged nights"

    /// The second section on your own profile, and the line beside it.
    public static let notOnLoreHeading = "Not on Lore yet"
    public static let notOnLoreNote = "Only you see this"

    /// "1 night", "12 nights": after the name ("Ben · 12 nights").
    public static func nights(_ n: Int) -> String { n == 1 ? "1 night" : "\(n) nights" }

    /// What follows the name on a row: "12 nights", or "3 nights · invited" for someone not on
    /// Lore whose invite is out.
    public static func detail(_ row: PeopleRow) -> String {
        row.kind == .notOnLore && row.invited ? "\(nights(row.nightsTogether)) · invited" : nights(row.nightsTogether)
    }

    /// What VoiceOver reads for a row: "Jake, 12 nights together", "Jake, private account",
    /// "Leo, not on Lore yet, invite", "You, 12 nights together", adding ", mutual" when it shows.
    public static func accessibilityLabel(_ row: PeopleRow) -> String {
        switch row.kind {
        case .privateAccount: return "\(row.name), private account"
        case .notOnLore: return "\(row.name), not on Lore yet, invite"
        case .you: return "You, \(nightsTogether(row.nightsTogether))"
        case .lore: return "\(row.name), \(nightsTogether(row.nightsTogether))" + (row.isMutual ? ", mutual" : "")
        }
    }

    /// "1 night together", "12 nights together".
    public static func nightsTogether(_ n: Int) -> String { "\(nights(n)) together" }

    /// A tap on a private account: this, and nothing more.
    public static let privateTitle = "Private account"

    /// On someone else's profile, the private people as one row: "+3 private".
    public static func privateRow(_ n: Int) -> String { "+\(n) private" }
    public static func privateRowLabel(_ n: Int) -> String {
        n == 1 ? "1 private person" : "\(n) private people"
    }

    // Nobody yet ("People-Empty").
    public static let emptyTitle = "Your people show up here"
    public static let emptyBody = "Log a night and add who was there. Friends on Lore land here right away, and you can invite anyone who isn\u{2019}t."
    public static let emptyAction = "Log a night"
}
