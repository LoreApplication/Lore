import SwiftUI
import UIKit
@preconcurrency import Contacts
import ContactsUI
import LoreCore

// "From contacts" on "Who was there?": add people you aren't connected with on Lore yet.
// The decisions are pure and live in LoreCore (`contactPickOutcome`, `applyingContactPicks`,
// `contactInviteAction`); this file reads the picked cards, matches their numbers, and draws
// their rows.

// MARK: - A picked contact

/// One card picked in the system contact picker. Kept in memory for this screen only. Its numbers go
/// to `match_contacts`, normalized, and aren't stored. Someone not on Lore is added to the night by
/// name, with a hash of their number (`pending_night_tags`).
struct PickedContact: Identifiable, Hashable {
    let id: String
    /// What the night calls them: nickname, else first name (`contactShortName`). Can be "".
    let name: String
    let fullName: String
    /// Every number on the card, as written there.
    let phones: [String]
    /// The number an invite text goes to: a mobile one when the card has one.
    let textPhone: String?

    init(id: String, nickname: String = "", givenName: String = "", fullName: String = "",
         phones: [String], textPhone: String? = nil) {
        self.id = id
        self.name = contactShortName(nickname: nickname, givenName: givenName, fullName: fullName)
        self.fullName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.phones = phones
        self.textPhone = textPhone ?? phones.first
    }

    /// Reads a card from the picker. The picker decides which keys it fills, and reading an
    /// unfetched key throws an Objective-C exception, so each one is checked first.
    init(_ contact: CNContact) {
        let nickname = contact.isKeyAvailable(CNContactNicknameKey) ? contact.nickname : ""
        let given = contact.isKeyAvailable(CNContactGivenNameKey) ? contact.givenName : ""
        let full = contact.areKeysAvailable([CNContactFormatter.descriptorForRequiredKeys(for: .fullName)])
            ? (CNContactFormatter.string(from: contact, style: .fullName) ?? "") : ""
        let numbers = contact.isKeyAvailable(CNContactPhoneNumbersKey) ? contact.phoneNumbers : []
        let mobileLabels: Set<String> = [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone]
        let best = numbers.first { mobileLabels.contains($0.label ?? "") } ?? numbers.first
        self.init(id: contact.identifier, nickname: nickname, givenName: given, fullName: full,
                  phones: numbers.map { $0.value.stringValue }, textPhone: best?.value.stringValue)
    }

    /// The row's title: the full name, else the short name, else the number.
    var title: String {
        if !fullName.isEmpty { return fullName }
        if !name.isEmpty { return name }
        return textPhone ?? ""
    }

    /// The same shape Find Friends matches, so both normalize numbers the same way.
    var deviceContact: DeviceContact {
        DeviceContact(id: id, name: title, phone: textPhone ?? "", allPhones: phones)
    }
}

/// A picked contact and what happens to them.
struct ContactPickResult: Identifiable {
    let contact: PickedContact
    let outcome: ContactPickOutcome
    var id: String { contact.id }

    /// Their Lore account, when they have one.
    var account: SBFriend? {
        switch outcome {
        case .tag(let friend, _), .follow(let friend, _): return friend
        case .invite: return nil
        }
    }
}

// MARK: - Matching

enum ContactPickResolver {
    typealias Matcher = ([String]) async throws -> [SBProfile]

    /// The numbers sent to `match_contacts`: only the picked cards', normalized exactly as
    /// Find Friends does (`ContactSync.normalizedPhones`).
    static func phones(of picks: [PickedContact]) -> [String] {
        ContactSync.normalizedPhones(of: picks.map(\.deviceContact))
    }

    /// The picked cards minus your own: any card with your number on it, matched the way Find
    /// Friends leaves your card out of its invite list (`ContactSync.invitableContacts`), so
    /// you are never offered an invite to yourself. `match_contacts` never returns you either.
    static func notMine(_ picks: [PickedContact], myPhone: String?) -> [PickedContact] {
        guard let myPhone, !myPhone.trimmingCharacters(in: .whitespaces).isEmpty else { return picks }
        let keep = Set(ContactSync.contacts(picks.map(\.deviceContact), notMatching: [myPhone]).map(\.id))
        return picks.filter { keep.contains($0.id) }
    }

    /// Matches the picked cards against Lore accounts and decides what each one becomes.
    /// `followed` is who you can tag today (`fetchTaggableFriends`); your own card (`myPhone`)
    /// is left out. Throws when matching fails; the caller then adds everyone by name
    /// (`unmatched`).
    static func resolve(_ picks: [PickedContact], followed: [SBFriend], myPhone: String? = nil,
                        match: Matcher = { try await SupabaseAPI.shared.matchContacts(phones: $0) })
        async throws -> [ContactPickResult] {
        let kept = notMine(picks, myPhone: myPhone)
        let numbers = phones(of: kept)
        let matches = numbers.isEmpty ? [] : try await match(numbers)
        let followedIds = Set(followed.map(\.id))
        return kept.map { pick in
            // Someone you follow keeps the record their chip already shows.
            let account = self.account(for: pick, in: matches, picks: kept).map { found in
                followed.first { $0.id == found.id }
                    ?? SBFriend(id: found.id, username: found.username, displayName: found.displayName,
                                avatarUrl: found.avatarUrl)
            }
            return ContactPickResult(contact: pick,
                                     outcome: contactPickOutcome(name: pick.name, account: account,
                                                                 followedIds: followedIds))
        }
    }

    /// Everyone but you added by name, with an invite offered: used when matching failed.
    static func unmatched(_ picks: [PickedContact], myPhone: String? = nil) -> [ContactPickResult] {
        notMine(picks, myPhone: myPhone).map { ContactPickResult(contact: $0, outcome: .invite(name: $0.name)) }
    }

    /// The account one of this card's numbers found. `matchedPhone` is the number we sent
    /// that matched (BB-16). A server too old to say only answers safely when one card was sent.
    static func account(for pick: PickedContact, in matches: [SBProfile],
                        picks: [PickedContact]) -> SBProfile? {
        let mine = Set(pick.phones.flatMap(ContactSync.normalizeVariants))
        guard !mine.isEmpty else { return nil }
        if let found = matches.first(where: { profile in
            guard let sent = profile.matchedPhone else { return false }
            return mine.contains(sent) || !mine.isDisjoint(with: ContactSync.normalizeVariants(sent))
        }) {
            return found
        }
        let sentCards = picks.filter { !$0.phones.flatMap(ContactSync.normalizeVariants).isEmpty }
        guard sentCards.count == 1, sentCards[0].id == pick.id else { return nil }
        return matches.first { $0.matchedPhone == nil }
    }
}

// MARK: - The system contact picker

/// Presents `CNContactPickerViewController`, which lets someone pick one or more cards. It
/// runs out of process, so Lore needs no Contacts permission and only sees the cards picked.
/// Placed in a `.background`: it presents the picker from its own (empty) view controller,
/// because the picker shows blank when it is itself the content of a SwiftUI sheet.
struct ContactPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: ([PickedContact]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        let coordinator = context.coordinator
        let presented = $isPresented
        coordinator.onPick = onPick
        coordinator.onClose = { presented.wrappedValue = false }
        guard isPresented, !coordinator.showing else { return }
        coordinator.showing = true
        DispatchQueue.main.async {
            guard host.viewIfLoaded?.window != nil, host.presentedViewController == nil else {
                coordinator.showing = false
                presented.wrappedValue = false
                return
            }
            let picker = CNContactPickerViewController()
            picker.delegate = coordinator
            picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
            host.present(picker, animated: true)
        }
    }

    final class Coordinator: NSObject, CNContactPickerDelegate {
        var showing = false
        var onPick: ([PickedContact]) -> Void = { _ in }
        var onClose: () -> Void = {}

        /// Implementing the plural form is what lets the picker take more than one card.
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            showing = false
            onClose()
            onPick(contacts.map { PickedContact($0) })
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            showing = false
            onClose()
        }
    }
}

// MARK: - Invites

/// An invite on its way out from "Who was there?". One `.sheet(item:)` shows it, so the sheet
/// can never open without its text (the BB-41 Share bug).
struct WhoInviteDraft: Identifiable {
    let id = UUID()
    /// The person it is for (their `whoKey`), or the pending row's token on Edit Night.
    let rowId: String
    let recipients: [String]
    let message: String
    /// Messages when the phone can text and it's for a contact; else the share sheet.
    let viaMessages: Bool
}

/// A line under the row it belongs to, so it shows where the tap was.
struct WhoRowNote: Equatable {
    let rowId: String
    let text: String
    var blocking = true
}

// MARK: - A picked contact's row

/// One picked contact under "From your contacts": who they are, and Follow or Invite. Stacked,
/// not side by side, so a long name and the action both fit at accessibility text sizes.
struct ContactPickRow: View {
    let result: ContactPickResult
    var followState: FollowState = .none
    var followBusy = false
    var inviteBusy = false
    var invited = false
    var note: String? = nil
    var noteBlocking = true
    var onFollow: () -> Void = {}
    var onInvite: () -> Void = {}
    /// Grows with the text, capped so the name keeps most of the row: the same size as a search
    /// result's circle (36 pt, at most 64), so at XL the initial isn't a dot beside huge text.
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 36
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At standard sizes the 44 pt tap area is much taller than its pill or text, so it reaches
    /// into the card's bottom padding: the space under the button matches the space above the name.
    private var tapOverflow: CGFloat { typeSize.isAccessibilitySize ? 0 : -Theme.spaceSM }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                avatar.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(caption).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            action
            if let note {
                Text(note).font(Theme.caption)
                    .foregroundColor(noteBlocking ? Theme.accent : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
    }

    private var title: String { result.account?.shownName ?? result.contact.title }

    /// A Lore account's circle, drawn as on the rest of the screen (`PersonCircle`).
    static func loreIcon(_ result: ContactPickResult) -> WhoIcon? {
        result.account.map { WhoIcon(lore: $0) }
    }

    private var caption: String {
        switch result.outcome {
        case .tag(let friend, _):
            return "On Lore as @\(friend.username). Tagged on this night."
        case .follow(let friend, _):
            return "On Lore as @\(friend.username). Follow them to tag them. Their name is on the night for now."
        case .invite:
            return invited ? "Invite sent. Their name is on the night."
                           : "Not on Lore yet. Their name is on the night."
        }
    }

    @ViewBuilder private var avatar: some View {
        let size = min(avatarSize, 64)
        if let icon = Self.loreIcon(result) {
            // The same circle as everywhere else on "Who was there?": their photo, else their
            // initial in accent on the accent wash. (It was FriendAvatar's grey circle with a
            // white initial, 1.6:1: CI who-contacts.)
            PersonCircle(icon: icon, size: size, showsBadge: false)
        } else {
            // Not a Lore avatar: this person isn't on Lore yet.
            Text(String(result.contact.title.first(where: { $0.isLetter }) ?? "#").uppercased())
                .font(.system(size: size * 0.45, weight: .bold, design: .serif))
                .foregroundColor(Theme.accent)
                .frame(width: size, height: size)
                .background(Theme.accentWash).clipShape(Circle())
        }
    }

    @ViewBuilder private var action: some View {
        switch result.outcome {
        case .tag(_, following: true):
            EmptyView()
        case .tag, .follow:
            if followState == .none {
                // Outlined, not filled: on "Who was there?" the accent is Save's alone.
                Button(action: onFollow) {
                    Group {
                        if followBusy {
                            ProgressView()
                        } else {
                            Text("Follow").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                        }
                    }
                    .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceXS)
                    .overlay(Capsule().stroke(Theme.fieldBorder, lineWidth: 1))
                    .minTapTarget(alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.bottom, tapOverflow)
                .disabled(followBusy)
                .accessibilityLabel("Follow \(title)")
            } else {
                Text(followState == .requested ? "Requested" : "Following")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            }
        case .invite(let name):
            if inviteBusy {
                ProgressView().minTapTarget(alignment: .leading)
            } else if !invited {
                TextLinkButton(title: contactInviteTitle(name), action: onInvite)
                    .padding(.bottom, tapOverflow)
            }
        }
    }
}
