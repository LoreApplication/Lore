import SwiftUI
import LoreCore

// Faster tagging on "Who was there?" (growth canvas, artboard F1), in the app's current look:
//   * "On Lore · from your contacts": contacts whose number matched a Lore account, one tap to
//     tag. Read only when Lore already has Contacts access (this screen never asks), matched with
//     `match_contacts` exactly as Find Friends does. Save writes the tag; the usual tag push goes
//     out from the server.
//   * "Not on Lore yet": everyone on the night who isn't on Lore, each with a one-tap Text that
//     opens Messages with their invite written (`pendingInviteAction`, their own claim token).
//   * The line "Anyone you tag by number gets the night when they join.", hidden until sign-up
//     verifies phone numbers (`whoShowsByNumberLine`).
// The order and copy are pure (WhoFasterTagging.swift in LoreCore).

// MARK: - Matching your contacts

enum ContactsOnLore {
    typealias Matcher = ([String]) async throws -> [SBProfile]

    /// Your contacts' accounts on Lore. Someone you follow keeps the record their chip shows.
    /// Empty without contacts (nothing is sent) or when matching fails.
    static func accounts(for contacts: [WhoContact], followed: [SBFriend],
                         match: Matcher = { try await SupabaseAPI.shared.matchContacts(phones: $0) }) async -> [SBFriend] {
        let cards = contacts.map { DeviceContact(id: $0.id, name: $0.name, phone: $0.phone, allPhones: $0.allPhones) }
        let phones = ContactSync.normalizedPhones(of: cards)
        guard !phones.isEmpty, let matches = try? await match(phones) else { return [] }
        return matches.map { found in
            followed.first { $0.id == found.id }
                ?? SBFriend(id: found.id, username: found.username, displayName: found.displayName,
                            avatarUrl: found.avatarUrl)
        }
    }
}

// MARK: - On Lore · from your contacts

/// One contact who is on Lore: their circle, name and handle, and Tag (Tagged once on the night;
/// a second tap takes them off, with Undo). Side by side, or stacked at accessibility sizes.
struct WhoContactOnLoreRow: View {
    let friend: SBFriend
    let tagged: Bool
    let onTap: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 36

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                who
                Spacer(minLength: Theme.spaceSM)
                button
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                who
                button
            }
        }
        .padding(.vertical, Theme.spaceXS)
        .frame(minHeight: 44)
    }

    private var who: some View {
        HStack(spacing: Theme.spaceMD) {
            PersonCircle(icon: WhoIcon(lore: friend), size: min(circle, 64), showsBadge: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(whoName(of: friend)).font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("@\(friend.username)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Outlined like Follow: on "Who was there?" the accent is Save's alone.
    private var button: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                if tagged {
                    Image(systemName: "checkmark").font(Theme.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                Text(whoTagButtonTitle(tagged: tagged)).font(Theme.caption).fontWeight(.semibold)
                    .fixedSize()
            }
            .foregroundColor(tagged ? Theme.textSecondary : Theme.text)
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceXS)
            .background(Capsule().fill(tagged ? Theme.surface : Color.clear))
            .overlay(Capsule().stroke(tagged ? Theme.border : Theme.fieldBorder, lineWidth: 1))
            .minTapTarget(alignment: .trailing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(whoTagButtonLabel(name: whoName(of: friend), tagged: tagged))
        .accessibilityAddTraits(tagged ? .isSelected : [])
    }
}

/// The section: the heading, then a row per contact on Lore (`whoContactsOnLore`).
struct WhoContactsOnLoreSection: View {
    let accounts: [SBFriend]
    let taggedIds: Set<String>
    let onTag: (SBFriend) -> Void
    let onUntag: (SBFriend) -> Void

    var body: some View {
        if !accounts.isEmpty {
            WhoResultGroup(title: whoContactsOnLoreTitle) {
                ForEach(accounts) { friend in
                    let tagged = taggedIds.contains(friend.id)
                    WhoContactOnLoreRow(friend: friend, tagged: tagged) {
                        tagged ? onUntag(friend) : onTag(friend)
                    }
                }
            }
        }
    }
}

// MARK: - Not on Lore yet

/// Everyone on the night who isn't on Lore yet, each with a one-tap Text: Messages opens with
/// their invite written and their number filled in (a name on its own: Messages with nobody
/// filled in; a phone that can't text: the share sheet). One message per person, because each
/// link carries that person's own claim token. Once it's sent they show the paper plane and
/// aren't offered again after Save.
struct WhoNotOnLoreSection: View {
    let people: [PendingPerson]
    var nightTitle: String = ""
    let tokenMaker: PendingTokenMaker
    /// The night's title, date and stops (`BatchInviteView.preview`); its privacy is read from
    /// the server before the text goes out, and a private night shows nothing.
    var preview: InviteNightPreview? = nil
    /// Their invite went out: the person, with the token their link carries.
    let onSent: (PendingPerson, String?) -> Void

    @State private var code: String? = SupabaseAPI.shared.myInviteCode
    @State private var sender: String?
    @State private var askedSender = false
    @State private var busy: String?
    @State private var compose: WhoInviteDraft?
    @State private var share: ShareDraft?
    @State private var sentToken: [String: String] = [:]
    @State private var note: WhoRowNote?

    var body: some View {
        if !people.isEmpty {
            WhoResultGroup(title: whoNotOnLoreTitle, note: whoNotOnLoreNote()) {
                ForEach(people, id: \.key) { person in
                    VStack(alignment: .leading, spacing: 0) {
                        WhoNotOnLoreRow(person: person, busy: busy == person.key) { text(person) }
                        if let note, note.rowId == person.key {
                            Text(note.text).font(Theme.caption).foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .sheet(item: $compose) { draft in
                MessageComposer(recipients: draft.recipients, message: draft.message) { outcome in
                    compose = nil
                    finished(draft.rowId, outcome)
                }
                .ignoresSafeArea()
            }
            .sheet(item: $share) { draft in
                ShareSheet(items: [draft.text]) { sent in
                    share = nil
                    if sent, let name = draft.inviteeName { finished(whoKey(name), .sent) }
                }
            }
        }
    }

    private func text(_ person: PendingPerson) {
        guard busy == nil else { return }
        busy = person.key
        note = nil
        Task { @MainActor in
            if code == nil { code = await SupabaseAPI.shared.fetchMyInviteCode() }
            if !askedSender {
                askedSender = true
                sender = await InviteSender.displayName()
            }
            let shown = await InvitePreviewLoader.resolved(preview, nightId: tokenMaker.nightId)
            let token = await tokenMaker.token(for: person)
            if let token { sentToken[person.key] = token }
            busy = nil
            switch pendingInviteAction(code: code, senderName: sender, nightTitle: nightTitle,
                                       preview: shown, claimToken: token) {
            case .failed(let line):
                note = WhoRowNote(rowId: person.key, text: line)
            case .share(let message):
                switch Self.route(phone: person.phone, canText: MessageComposer.canSendText) {
                case .messages(let recipients):
                    compose = WhoInviteDraft(rowId: person.key, recipients: recipients, message: message,
                                             viaMessages: true)
                case .shareSheet:
                    share = ShareDraft(text: message, inviteeName: person.name)
                }
            }
        }
    }

    private func finished(_ key: String, _ outcome: MessageComposer.Outcome) {
        switch outcome {
        case .sent:
            if let person = people.first(where: { $0.key == key }) { onSent(person, sentToken[key]) }
        case .failed:
            note = WhoRowNote(rowId: key, text: "Couldn't send the text. Try again.")
        case .cancelled:
            break
        }
    }

    enum Route: Equatable {
        /// Messages, with their number when there is one.
        case messages([String])
        case shareSheet
    }

    /// Where Text goes: Messages when the phone can text (with their number, or nobody filled in
    /// for a name on its own), else the share sheet.
    static func route(phone: String?, canText: Bool) -> Route {
        guard canText else { return .shareSheet }
        return .messages(phone.map { [$0] } ?? [])
    }
}

/// One person not on Lore yet: their circle (paper plane once invited, clock until then), their
/// name, their number (or "Invite sent", or "Gets a link to share"), and Text.
struct WhoNotOnLoreRow: View {
    let person: PendingPerson
    var busy = false
    let onText: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 36

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                who
                Spacer(minLength: Theme.spaceSM)
                button
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                who
                button
            }
        }
        .padding(.vertical, Theme.spaceXS)
        .frame(minHeight: 44)
    }

    private var who: some View {
        HStack(spacing: Theme.spaceMD) {
            PersonCircle(icon: WhoIcon(pending: person.name, invited: person.invited), size: min(circle, 64))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if BatchInviteView.captionIsNumber(person, result: nil) {
                    PhoneNumberText(number: BatchInviteView.caption(person, result: nil))
                } else {
                    Text(BatchInviteView.caption(person, result: nil)).font(Theme.caption)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var button: some View {
        Button(action: onText) {
            Group {
                if busy {
                    ProgressView()
                } else {
                    Text(whoTextButtonTitle(invited: person.invited))
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize()
                }
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceXS)
            .overlay(Capsule().stroke(Theme.fieldBorder, lineWidth: 1))
            .minTapTarget(alignment: .trailing)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(whoTextButtonLabel(name: person.name, invited: person.invited))
    }
}

#if DEBUG
// MARK: - Screenshots (`who-faster`, `who-faster-dark`)

/// "Who was there?" with faster tagging, on made-up people only (no network: the contacts on
/// Lore and the people you follow are handed in, so nothing is matched or fetched). Jess is
/// tagged; Jake and Maya are one tap away; Dev has a number to text; Leo's invite went out.
struct FasterTaggingShot: View {
    static let jess = SBFriend(id: "0de00000-0000-4000-8000-0000000000b3", username: "jessr",
                               displayName: "Jess Rivera", avatarUrl: nil)
    static let jake = SBFriend(id: "0de00000-0000-4000-8000-0000000000f2", username: "jake",
                               displayName: "Jake", avatarUrl: nil)
    static let maya = SBFriend(id: "0de00000-0000-4000-8000-0000000000d3", username: "mayaf",
                               displayName: "Maya Fields", avatarUrl: nil)
    static let pending = [PendingPerson(name: "Dev", phone: "(555) 201-0102"),
                          PendingPerson(name: "Leo", phone: "(555) 201-0103", invited: true)]

    @State private var person: String
    @State private var tagged: [SBFriend]

    init() {
        var people = WhoPeople(person: "", tagged: [Self.jess])
        for p in Self.pending { people.addPending(p.name) }
        _person = State(initialValue: people.person)
        _tagged = State(initialValue: people.tagged)
    }

    var body: some View {
        WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                        nightTitle: "WV Holiday Bar Crawl", pendingPeople: Self.pending,
                        friends: [Self.jess, Self.jake],
                        contactsOnLore: [Self.maya, Self.jake, Self.jess])
            .padding(18)
    }
}
#endif
