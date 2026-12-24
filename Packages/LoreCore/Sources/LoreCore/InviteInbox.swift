import Foundation

// The invite inbox on Activity (Launch 1.1, Noah): everyone you tagged on a night who isn't on
// Lore yet and hasn't been sent an invite, with Invite for one person at a time.
//
// Nothing new on the server: the people come from `own_people` (the People tab's "Not on Lore
// yet" names; `PeopleList.sections` leaves out the ones you hid), and an invite is the one the
// People tab and "Send the night" already send (`BatchInviteView`, `pendingInviteAction`), so each
// person gets their own claim link for their own night. There is no
// invite for the whole list at once: these are people from contacts too (App Review 5.1.2(v)).
//
// Emotion guardrails (Activity: being seen, never guilt): it names people and says nothing about
// how many there are, and never that anyone is waiting. Quiet and optional; nothing here is a
// push. The section is gone when there is nobody to invite.

/// One person to invite, and the night their invite is about.
public struct InviteInboxEntry: Equatable, Identifiable, Sendable {
    /// "name:<whoKey>", as the People tab's row has it. One entry per person.
    public let id: String
    public let name: String
    public let nightsTogether: Int
    /// The night their invite carries: the one the server named, else your newest night that
    /// names them.
    public let nightId: String?
    public let nightTitle: String
    /// A claim token already made for them, when there is one.
    public let token: String?

    public init(id: String, name: String, nightsTogether: Int, nightId: String?, nightTitle: String,
                token: String? = nil) {
        self.id = id
        self.name = name
        self.nightsTogether = max(0, nightsTogether)
        self.nightId = nightId
        self.nightTitle = nightTitle
        self.token = token
    }

    public var firstName: String { inviteFirstName(name) }
}

public enum InviteInbox {
    /// One of your nights, as `PeopleList.latestNight` reads it.
    public typealias NightRef = (id: String, date: String, title: String, person: String)

    /// The first few show; "More people" opens the rest. Keeps a long list from pushing the
    /// rest of Activity off the screen.
    public static let collapsedLimit = 4

    // MARK: Who

    /// Everyone not on Lore from your People tab with no invite out, in the People tab's order
    /// (most nights together first). Someone you hid stays out (`sections` already left them out),
    /// and so does anyone whose invite is live. Each person once.
    /// `onlyMe`: your Only me nights' ids. An invite names its night, and its link opens it.
    public static func entries(sections: OwnPeopleSections, nights: [NightRef],
                               onlyMe: Set<String> = []) -> [InviteInboxEntry] {
        var seen = Set<String>()
        return sections.notOnLore.compactMap { row -> InviteInboxEntry? in
            guard row.kind == .notOnLore, !row.invited, seen.insert(row.id).inserted else { return nil }
            let night = night(for: row, in: nights, onlyMe: onlyMe)
            return InviteInboxEntry(id: row.id, name: row.name, nightsTogether: row.nightsTogether,
                                    nightId: night.id, nightTitle: night.title, token: token(for: row, nightId: night.id))
        }
    }

    /// The night an invite to `row` is about: the one the server named when it is among your
    /// nights, else your newest night that names them. With neither, the server's id (or none)
    /// and no title, which sends the plain invite.
    public static func night(for row: PeopleRow, in nights: [NightRef],
                             onlyMe: Set<String> = []) -> (id: String?, title: String) {
        let hidden = Set(onlyMe.map { $0.lowercased() })
        let nights = nights.filter { !hidden.contains($0.id.lowercased()) }
        if let id = row.inviteNightId, let match = nights.first(where: { $0.id.lowercased() == id.lowercased() }) {
            return (match.id, match.title)
        }
        let found = PeopleList.latestNight(naming: row.name, in: nights)
        let named = row.inviteNightId.flatMap { hidden.contains($0.lowercased()) ? nil : $0 }
        return (found?.id ?? named, found?.title ?? "")
    }

    /// Their link, when it's for this night. It puts them on the night it was made for, so with
    /// another night's name on the text it added them to the wrong one.
    public static func token(for row: PeopleRow, nightId: String?) -> String? {
        guard let nightId, row.inviteNightId?.lowercased() == nightId.lowercased() else { return nil }
        return row.inviteToken
    }

    /// The same list without the people an invite just went to, so the section can drop them at
    /// once, before the server has been asked again.
    public static func removing(_ entries: [InviteInboxEntry], names: [String]) -> [InviteInboxEntry] {
        let gone = Set(names.map(whoKey))
        return entries.filter { !gone.contains(whoKey($0.name)) }
    }

    // MARK: What shows

    /// Nobody to invite: the section isn't there at all.
    public static func isHidden(_ entries: [InviteInboxEntry]) -> Bool { entries.isEmpty }

    /// The rows to draw: the first `collapsedLimit` until "More people" is tapped.
    public static func shown(_ entries: [InviteInboxEntry], expanded: Bool) -> [InviteInboxEntry] {
        expanded ? entries : Array(entries.prefix(collapsedLimit))
    }

    /// "More people" only when some are folded away.
    public static func hasMore(_ entries: [InviteInboxEntry], expanded: Bool) -> Bool {
        !expanded && entries.count > collapsedLimit
    }

    // MARK: Words

    public static let heading = "Invite your people"
    /// Under the heading: the People tab's own line, "Only you see this" (it is allowlisted there).
    public static let note = PeopleListCopy.notOnLoreNote
    public static let inviteTitle = "Invite"
    public static let moreTitle = "More people"
    public static let lessTitle = "Fewer"

    /// "3 nights together".
    public static func detail(_ entry: InviteInboxEntry) -> String {
        PeopleListCopy.nightsTogether(entry.nightsTogether)
    }

    /// What VoiceOver reads on a row's button: "Invite Maya to Lore".
    public static func inviteLabel(_ entry: InviteInboxEntry) -> String {
        "Invite \(entry.firstName) to Lore"
    }

    /// The sheet's title: "Send the night to Jess".
    public static func sheetTitle(_ name: String) -> String { batchInviteTitle([name]) }
}
