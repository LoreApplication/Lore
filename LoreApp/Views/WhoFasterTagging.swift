import SwiftUI
import LoreCore

// Faster tagging on "Who was there?" (growth canvas, artboard F1), in the app's current look:
//   * Contacts whose number matched a Lore account are among the faces, one tap to tag
//     (`WhoContactBook`). Save writes the tag; the usual tag push goes out from the server.
//   * "Not on Lore yet": everyone on the night who isn't on Lore, each with a one-tap Text that
//     opens Messages with their invite written (`pendingInviteAction`, their own claim token).
//   * The line "Anyone you tag by number gets the night when they join.", hidden until sign-up
//     verifies phone numbers (`whoShowsByNumberLine`).
// The order and copy are pure (WhoFasterTagging.swift in LoreCore).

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
            // Their spot first: it waits for the night to reach the server, and the preview is read there.
            let token = await tokenMaker.token(for: person)
            if let wait = tokenMaker.holdUp(for: person) {
                busy = nil
                note = WhoRowNote(rowId: person.key, text: wait)
                return
            }
            let shown = await InvitePreviewLoader.resolved(preview, nightId: tokenMaker.nightId)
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
/// tagged; Jake and Maya are faces to tap; Dev has a number to text; Leo's invite went out.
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
