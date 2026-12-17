import SwiftUI
import LoreCore

// Profile v2's People tab as one simple ranked list (PeopleList.swift in LoreCore; Noah, Dec 17).
//
// - Your profile (`OwnPeopleSection`): friends on Lore, "Ben · 12 nights", a tap opens their
//   profile; a private account you don't follow has a small lock and a tap only says "Private
//   account". Then "Not on Lore yet" (only you see it): each name with its nights and Invite, which
//   opens the night invite text ("Send the night to …", `BatchInviteView`). Nobody yet: "Your
//   people show up here" and "Log a night".
// - Someone else's profile (`FriendPeopleSection`): `circle` as it is, Lore users only, you as
//   "You", and the private ones as one locked "+3 private" row.

// MARK: - Loading your own people

/// Your own People. `own_people` when the server has it; until then (or offline) your `circle`,
/// so the tab keeps what it showed before. Never an error on screen.
@MainActor
final class OwnPeopleModel: ObservableObject {
    @Published private(set) var sections = OwnPeopleSections(onLore: [], notOnLore: [])
    @Published private(set) var loaded = false

    let userId: String
    private let isFixture: Bool
    private let fetchOwn: () async throws -> OwnPeople?
    private let fetchCircle: (String) async throws -> CirclePayload?

    init(userId: String, fixture: OwnPeople? = nil,
         fetchOwn: @escaping () async throws -> OwnPeople? = { try await SupabaseAPI.shared.fetchOwnPeople() },
         fetchCircle: @escaping (String) async throws -> CirclePayload? = { try await SupabaseAPI.shared.fetchCircle(userId: $0) }) {
        self.userId = userId
        self.fetchOwn = fetchOwn
        self.fetchCircle = fetchCircle
        isFixture = fixture != nil
        if let fixture {
            sections = PeopleList.sections(own: fixture)
            loaded = true
        }
    }

    /// Loads, or loads again (your Profile reloads each time you come back to it).
    func load() async {
        guard !isFixture else { return }
        let people: OwnPeople
        if let own = try? await fetchOwn() {
            people = own
        } else {
            // `own_people` isn't on the server yet, or failed: your circle's Lore users.
            let circle = (try? await fetchCircle(userId)) ?? .empty
            people = Self.fromCircle(circle)
        }
        guard !Task.isCancelled else { return }
        sections = PeopleList.sections(own: people)
        loaded = true
    }

    /// Your circle as `own_people` would put it: Lore users only.
    static func fromCircle(_ circle: CirclePayload) -> OwnPeople {
        OwnPeople(userId: circle.userId, lore: circle.members.map {
            OwnLorePerson(userId: $0.userId, username: $0.username, displayName: $0.displayName,
                          avatarUrl: $0.avatarUrl, nightsTogether: $0.nightsTogether, lastNightAt: $0.lastNightAt)
        }, notOnLore: [])
    }
}

/// An invite on its way: who, and the night it is about.
struct PeopleInvite: Identifiable {
    let row: PeopleRow
    let nightId: String?
    let nightTitle: String
    var id: String { row.id }
}

// MARK: - Your profile

struct OwnPeopleSection: View {
    @ObservedObject var model: OwnPeopleModel
    /// Your nights, for the night an invite is about.
    let nights: [Evening]
    let onOpenProfile: (FriendRef) -> Void
    let onLogNight: () -> Void

    @State private var invite: PeopleInvite?
    @State private var privateRow: PeopleRow?

    var body: some View {
        if !model.loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
        } else if model.sections.isEmpty {
            PeopleEmptyState(onLogNight: onLogNight)
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                if !model.sections.onLore.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        PeopleSectionHeading(title: PeopleListCopy.heading(isOwn: true, firstName: ""),
                                             note: PeopleListCopy.ownSubheading, showsLock: false)
                        PeopleRows(rows: model.sections.onLore, onTap: tap)
                    }
                }
                if !model.sections.notOnLore.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        PeopleSectionHeading(title: PeopleListCopy.notOnLoreHeading,
                                             note: PeopleListCopy.notOnLoreNote, showsLock: true)
                        PeopleRows(rows: model.sections.notOnLore, onTap: tap)
                    }
                }
            }
            .sheet(item: $invite) { invite in
                PeopleInviteSheet(invite: invite)
            }
            .alert(PeopleListCopy.privateTitle, isPresented: Binding(get: { privateRow != nil },
                                                                     set: { if !$0 { privateRow = nil } })) {
                Button("OK", role: .cancel) { privateRow = nil }
            } message: {
                Text(PeopleListCopy.privateMessage)
            }
        }
    }

    private func tap(_ row: PeopleRow) {
        switch row.kind {
        case .lore:
            if let id = row.userId {
                onOpenProfile(FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl))
            }
        case .privateAccount:
            privateRow = row
        case .notOnLore:
            invite = inviteFor(row)
        case .you:
            break
        }
    }

    /// The night the server named for their invite, else your newest night that names them.
    private func inviteFor(_ row: PeopleRow) -> PeopleInvite {
        if let id = row.inviteNightId, let night = nights.first(where: { $0.id.lowercased() == id.lowercased() }) {
            return PeopleInvite(row: row, nightId: night.id, nightTitle: night.title)
        }
        let found = PeopleList.latestNight(naming: row.name,
                                           in: nights.map { (id: $0.id, date: $0.date, title: $0.title, person: $0.person) })
        return PeopleInvite(row: row, nightId: found?.id ?? row.inviteNightId, nightTitle: found?.title ?? "")
    }
}

/// "Your people  From your logged nights", or "Not on Lore yet  🔒 Only you see this". Stacked
/// when they don't fit side by side.
struct PeopleSectionHeading: View {
    let title: String
    let note: String?
    let showsLock: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                titleText
                Spacer(minLength: Theme.spaceSM)
                noteText
            }
            VStack(alignment: .leading, spacing: 2) {
                titleText
                noteText
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var noteText: some View {
        if let note {
            HStack(spacing: Theme.spaceXS) {
                if showsLock {
                    Image(systemName: "lock").font(Theme.caption).accessibilityHidden(true)
                }
                Text(note).font(Theme.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(Theme.textSecondary)
        }
    }
}

/// Rows with a hairline between them.
struct PeopleRows: View {
    let rows: [PeopleRow]
    let onTap: (PeopleRow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                PeopleRowView(row: row, onTap: { onTap(row) })
            }
        }
    }
}

/// One person: their face (a lock on a private account, a dashed face for someone not on Lore),
/// "Ben · 12 nights", and a chevron (profile) or Invite.
struct PeopleRowView: View {
    let row: PeopleRow
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 40

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Theme.spaceMD) {
                avatar
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    line
                    if row.kind == .notOnLore && typeSize.isAccessibilitySize { inviteLabel }
                }
                Spacer(minLength: 0)
                if row.kind == .notOnLore {
                    if !typeSize.isAccessibilitySize { inviteLabel }
                } else if row.kind == .lore || row.kind == .you {
                    Image(systemName: "chevron.right")
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, Theme.spaceSM)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleListCopy.accessibilityLabel(row))
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
    }

    private var side: CGFloat { min(face, 64) }

    /// "Ben · 12 nights" (and "Mutual" on someone else's list).
    private var line: some View {
        let nameColor: Color
        switch row.kind {
        case .notOnLore: nameColor = Theme.textSecondary
        case .you: nameColor = Theme.accent
        default: nameColor = Theme.text
        }
        var text = Text(row.name).font(Theme.body.weight(.semibold)).foregroundColor(nameColor)
        let detail = Text(" · " + PeopleListCopy.detail(row)).font(Theme.meta).foregroundColor(Theme.textSecondary)
        text = text + detail
        if row.isMutual {
            let mutual = Text(" · Mutual").font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
            text = text + mutual
        }
        return text.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var avatar: some View {
        if row.kind == .notOnLore {
            Text(row.initial)
                .font(Theme.body.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: side, height: side)
                .overlay(Circle().strokeBorder(Theme.fieldBorder, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
                .accessibilityHidden(true)
        } else {
            AvatarView(url: row.avatarUrl, initial: row.initial, size: side,
                       bg: personFaceColor("u:" + (row.userId ?? row.id).lowercased()))
                .overlay(alignment: .bottomTrailing) {
                    if row.kind == .privateAccount { PeopleLockBadge(size: side * 0.42).offset(x: 3, y: 3) }
                }
                .accessibilityHidden(true)
        }
    }

    private var inviteLabel: some View {
        Text("Invite")
            .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
            .padding(.horizontal, Theme.spaceMD)
            .frame(minHeight: 36)
            .background(Theme.accentWash)
            .clipShape(Capsule())
            .fixedSize()
    }

    private var hint: String {
        switch row.kind {
        case .lore: return "Opens their profile"
        case .you: return "Opens your profile"
        case .privateAccount: return "Their profile is private"
        case .notOnLore: return "Opens the night invite text"
        }
    }
}

/// The small lock on a private account's face.
struct PeopleLockBadge: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundColor(Theme.background)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.text))
            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
            .accessibilityHidden(true)
    }
}

/// A brand-new account: one clear next step.
struct PeopleEmptyState: View {
    let onLogNight: () -> Void

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            Image(systemName: "person.2").font(Theme.display).foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            Text(PeopleListCopy.emptyTitle)
                .font(Theme.title).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(PeopleListCopy.emptyBody)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: PeopleListCopy.emptyAction, action: onLogNight)
                .padding(.top, Theme.spaceXS)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spaceXL)
    }
}

/// Invite: the night invite text for one person, as after saving a night ("Send the night to …").
struct PeopleInviteSheet: View {
    let invite: PeopleInvite
    @Environment(\.dismiss) private var dismiss
    @State private var tokenMaker: PendingTokenMaker

    init(invite: PeopleInvite) {
        self.invite = invite
        _tokenMaker = State(initialValue: PendingTokenMaker(nightId: invite.nightId))
    }

    var body: some View {
        BatchInviteView(invitees: [PendingPerson(name: invite.row.name, token: invite.row.inviteToken)],
                        nightTitle: invite.nightTitle, tokenMaker: tokenMaker, onDone: { dismiss() })
            .padding(Theme.pageEdge)
            .background(Theme.background.ignoresSafeArea())
            .presentationDetents([.medium, .large])
    }
}

// MARK: - Someone else's profile

/// Their people from `circle`: Lore users only, you as "You", and one locked "+3 private" row.
/// Nothing at all when there is nobody to show.
struct FriendPeopleSection: View {
    let circle: CirclePayload
    let loaded: Bool
    let ownerFirstName: String
    let myId: String?
    let onOpenProfile: (FriendRef) -> Void
    let onOpenOwnProfile: () -> Void

    var body: some View {
        let list = PeopleList.friend(circle: circle, myId: myId)
        if !loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
        } else if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                PeopleSectionHeading(title: PeopleListCopy.heading(isOwn: false, firstName: ownerFirstName),
                                     note: nil, showsLock: false)
                VStack(alignment: .leading, spacing: 0) {
                    PeopleRows(rows: list.rows) { row in
                        switch row.kind {
                        case .you: onOpenOwnProfile()
                        default:
                            if let id = row.userId {
                                onOpenProfile(FriendRef(id: id, username: row.username, displayName: row.name,
                                                        avatarURL: row.avatarUrl))
                            }
                        }
                    }
                    if list.privateCount > 0 {
                        if !list.rows.isEmpty { Rectangle().fill(Theme.border).frame(height: 1) }
                        privateRow(list.privateCount)
                    }
                }
            }
        }
    }

    /// "+3 private": no faces, no names.
    private func privateRow(_ n: Int) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Image(systemName: "lock.fill")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.surface))
            Text(PeopleListCopy.privateRow(n))
                .font(Theme.body.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.spaceSM)
        .frame(minHeight: 56)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleListCopy.privateRowLabel(n))
    }
}
