import SwiftUI
import LoreCore

// Profile v2's People tab: loading your own people, the list (the web's List view, and what
// VoiceOver and large text open on), Invite, the empty state, and the two sections that put the
// web (PeopleWebView.swift) on your profile and a friend's.
//
// - Your list: friends on Lore, "Ben · 12 nights", a tap opens their profile; a private account
//   you don't follow has a lock and a tap says only "Private account". Then "Not on Lore yet"
//   (only you see it): each name with its nights and Invite, which opens the night invite text
//   ("Send the night to …", `BatchInviteView`). Nobody yet: "Your people show up here" and
//   "Log a night".
// - Then the people you follow you haven't logged a night with: "Dana · No nights yet", on the
//   web's outer ring at the smallest size. Their card says "No nights together yet" and the name
//   opens their profile. Nobody at all: the web with just you, and "Your people show up here".
// - A friend's list: `circle` as it is, Lore users only, you as "You", and the private ones as
//   one locked "+3 private" row.

// MARK: - Loading your own people

/// Your own People. `own_people` when the server has it; until then (or offline) your `circle`,
/// so the tab keeps what it showed before. Plus the people you follow, who join the web with no
/// nights yet. Never an error on screen.
@MainActor
final class OwnPeopleModel: ObservableObject {
    /// The people you logged nights with. Follows are not in here: Profile opens on Nights until
    /// this has someone (`ownProfileOpening`).
    @Published private(set) var sections = OwnPeopleSections(onLore: [], notOnLore: [])
    /// The people you follow (as `own_people` rows with no nights).
    @Published private(set) var follows: [OwnLorePerson] = []
    @Published private(set) var loaded = false

    let userId: String
    let isFixture: Bool
    private let fetchOwn: () async throws -> OwnPeople?
    private let fetchCircle: (String) async throws -> CirclePayload?
    /// The people this account hid from its people (Settings > Hidden from your people). v1's
    /// "Your people" left them out; v2's People tab showed them all again.
    private let hidden: () -> Set<String>
    /// The last people loaded, so an unhide in Settings shows without asking the server again.
    private var lastPeople: OwnPeople?
    /// `hidden` as of the last load or change. Someone you hid but still follow stays out of the
    /// follows too.
    private var hiddenNow: Set<String> = []
    private let fetchFollows: () async throws -> [OwnLorePerson]

    init(userId: String, fixture: OwnPeople? = nil, fixtureFollows: [OwnLorePerson] = [],
         fetchOwn: @escaping () async throws -> OwnPeople? = { try await SupabaseAPI.shared.fetchOwnPeople() },
         fetchCircle: @escaping (String) async throws -> CirclePayload? = { try await SupabaseAPI.shared.fetchCircle(userId: $0) },
         fetchFollows: @escaping () async throws -> [OwnLorePerson] = { try await OwnPeopleModel.following() },
         hidden: (() -> Set<String>)? = nil) {
        self.userId = userId
        self.fetchOwn = fetchOwn
        self.fetchCircle = fetchCircle
        self.fetchFollows = fetchFollows
        self.hidden = hidden ?? { HiddenPeopleStore(userId: userId).hidden() }
        isFixture = fixture != nil
        if let fixture {
            sections = PeopleList.sections(own: fixture)
            follows = fixtureFollows
            loaded = true
        }
    }

    /// Someone was hidden or unhidden: the same people, filtered again.
    func hiddenChanged() {
        guard !isFixture, let lastPeople else { return }
        hiddenNow = hidden()
        sections = PeopleList.sections(own: lastPeople, hidden: hiddenNow)
    }

    /// What the People tab shows: your people with nights, then the people you follow who aren't
    /// in it yet (no nights), then "Not on Lore yet". Nobody you hid.
    var shown: OwnPeopleSections {
        PeopleList.addingFollows(follows, to: sections, myId: userId, hidden: hiddenNow)
    }

    /// Someone you logged a night with. Follows never count.
    var hasNightPeople: Bool { sections.hasNightPeople }

    /// The people you follow, as the Following screen loads them.
    static func following() async throws -> [OwnLorePerson] {
        try await SupabaseAPI.shared.fetchTaggableFriends().map {
            OwnLorePerson(userId: $0.id, username: $0.username, displayName: $0.displayName,
                          avatarUrl: $0.avatarUrl, nightsTogether: 0, iFollow: true)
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
            do {
                people = Self.fromCircle(try await fetchCircle(userId) ?? .empty)
            } catch {
                // Both failed (offline): keep what is on screen. Replacing it with nothing turned
                // your people into "Your people show up here" every time Profile came back offline.
                if loaded { return }
                people = Self.fromCircle(.empty)
            }
        }
        // Who you follow: they show up even before you log a night with them. Offline: nobody.
        let followed = (try? await fetchFollows()) ?? []
        guard !Task.isCancelled else { return }
        lastPeople = people
        hiddenNow = hidden()
        sections = PeopleList.sections(own: people, hidden: hiddenNow)
        follows = followed
        loaded = true
    }

    /// Your circle as `own_people` would put it: Lore users only.
    nonisolated static func fromCircle(_ circle: CirclePayload) -> OwnPeople {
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

/// Your People tab: the web (or the list), "Not on Lore yet" with Invite, and, with nobody yet,
/// the web with just you and "Your people show up here".
struct OwnPeopleSection: View {
    @ObservedObject var model: OwnPeopleModel
    let me: CircleOwner
    /// Your nights, for the night an invite is about.
    let nights: [Evening]
    /// Who you tagged on each of your nights, and each night's photos (cover first): a face with
    /// no profile photo shows your latest night together that has one.
    var nightTags: [String: [NightTag]] = [:]
    var photosByNight: [String: [String]] = [:]
    var initialMode: PeopleViewMode? = nil
    var initialSelection: String? = nil
    /// Your profile's web tier (PeopleWebTiers.swift): nil draws People as before.
    var tier: WebTier? = nil
    let onOpenProfile: (FriendRef) -> Void
    let onLogNight: () -> Void

    @State private var invite: PeopleInvite?
    @State private var pair: CirclePair?
    @State private var showsPrivate = false

    var body: some View {
        Group {
            if !model.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
            } else if tier == .twoOfYou, let closest = PeopleList.ranked(PeopleWeb.tierPeople(model.shown.all)).first {
                // Two of you: one small card, "You and Sam, 9 nights together".
                VStack(alignment: .leading, spacing: 0) {
                    WebSectionHeading(title: PeopleListCopy.heading(isOwn: true, firstName: me.firstName))
                    PeoplePairCard(row: closest, owner: me) { seeNights(closest) }
                }
            } else {
                PeopleTabView(isOwn: true, owner: me, people: model.shown.all,
                              initialMode: initialMode, initialSelection: initialSelection,
                              faceNights: faceNights, loggedNights: nights.count,
                              freezesOrbit: model.isFixture,
                              loadLastNightTitle: titleLoader, onLogNight: onLogNight, tier: tier,
                              onOpen: open, onSeeNights: seeNights, onInvite: { invite = inviteFor($0) }) {
                    list
                }
            }
        }
        .sheet(item: $invite) { invite in
            PeopleInviteSheet(invite: invite)
        }
        .sheet(item: $pair) { pair in
            CircleNightsSheet(pair: pair)
        }
        .alert(PeopleListCopy.privateTitle, isPresented: $showsPrivate) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Your nights by who you tagged on them, from what's on this phone: nothing to load.
    private var faceNights: [String: [PeopleNightPhoto]] {
        PeopleFacePhoto.nightsByPerson(nights.map { ev in
            (id: ev.id, date: ev.date, title: ev.title, tagged: (nightTags[ev.id] ?? []).map(\.friend.id))
        }, photos: photosByNight)
    }

    /// The card's "last: <night>" when the server didn't send it. Screenshots load nothing.
    private var titleLoader: ((PeopleRow) async -> String?)? {
        guard !model.isFixture else { return nil }
        let myId = me.id
        return { row in await Self.lastNightTitle(me: myId, other: row.userId) }
    }

    /// Friends on Lore, the people you follow ("No nights yet"), then "Not on Lore yet · Only you
    /// see this". Nobody: "Your people show up here".
    private var list: some View {
        let shown = model.shown
        return VStack(alignment: .leading, spacing: Theme.spaceXL) {
            if shown.isEmpty {
                PeopleEmptyState(onLogNight: onLogNight)
            }
            if !shown.lore.isEmpty {
                PeopleRows(rows: shown.lore, onTap: tap)
            }
            if !shown.notOnLore.isEmpty {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    PeopleSectionHeading(title: PeopleListCopy.notOnLoreHeading,
                                         note: PeopleListCopy.notOnLoreNote, showsLock: true)
                    PeopleRows(rows: shown.notOnLore, onTap: tap)
                }
            }
        }
    }

    private func tap(_ row: PeopleRow) {
        switch row.kind {
        case .lore: open(row)
        case .privateAccount: showsPrivate = true
        case .notOnLore: invite = inviteFor(row)
        case .you: break
        }
    }

    private func open(_ row: PeopleRow) {
        guard row.kind == .lore, let id = row.userId else { return }
        onOpenProfile(FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl))
    }

    private func seeNights(_ row: PeopleRow) {
        guard let id = row.userId, !row.hasNoNights else { return }
        pair = CirclePair(a: me.id, b: id, title: "You and \(row.firstName)")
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

    /// The title of the newest night you shared with them, for the card.
    static func lastNightTitle(me: String, other: String?) async -> String? {
        guard let other, let ids = try? await SupabaseAPI.shared.fetchNightsTogether(me, other),
              let first = ids.first,
              let brief = try? await SupabaseAPI.shared.fetchNightBriefs(ids: [first]).first else { return nil }
        return brief.title.isEmpty ? nil : brief.title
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
                .overlay(alignment: .bottomTrailing) {
                    PeopleLockBadge(size: side * 0.42, outlined: true).offset(x: 3, y: 3)
                }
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

/// The small lock: solid on a private account, outlined on someone not on Lore yet.
struct PeopleLockBadge: View {
    let size: CGFloat
    var outlined: Bool = false

    var body: some View {
        Image(systemName: outlined ? "lock" : "lock.fill")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundColor(outlined ? Theme.textSecondary : Theme.background)
            .frame(width: size, height: size)
            .background(Circle().fill(outlined ? Theme.background : Theme.text))
            .overlay(Circle().stroke(outlined ? Theme.textSecondary : Theme.background, lineWidth: outlined ? 1.2 : 2))
            .accessibilityHidden(true)
    }
}

/// A brand-new account: one clear next step. Under the web (just you in the middle), without the
/// icon.
struct PeopleEmptyState: View {
    var showsIcon = true
    let onLogNight: () -> Void

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            if showsIcon {
                Image(systemName: "person.2").font(Theme.display).foregroundColor(Theme.accent)
                    .accessibilityHidden(true)
            }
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

/// Their People tab from `circle`: Lore users only, you as "You", and the private ones as one
/// locked "+3 private". Nothing at all when there is nobody to show.
struct FriendPeopleSection: View {
    let circle: CirclePayload
    let loaded: Bool
    let owner: CircleOwner
    let myId: String?
    /// Their nights you can open: who they tagged and the photos, for faces with no profile
    /// photo (never a night you can't open), and how many they've logged.
    var posts: [FeedPost] = []
    var initialMode: PeopleViewMode? = nil
    var initialSelection: String? = nil
    /// Screenshot screens: the web stays still.
    var isPreview = false
    let onOpenProfile: (FriendRef) -> Void
    let onOpenOwnProfile: () -> Void

    @State private var pair: CirclePair?

    /// Their posted nights by who was tagged on them (you included).
    private var faceNights: [String: [PeopleNightPhoto]] {
        PeopleFacePhoto.nightsByPerson(posts.map { post in
            (id: post.nightId ?? post.id, date: post.nightDate ?? "", title: post.title, tagged: post.tagged.map(\.id))
        }, photos: Dictionary(posts.map { ($0.nightId ?? $0.id, $0.photosCoverFirst) }, uniquingKeysWith: { a, _ in a }))
    }

    var body: some View {
        let list = PeopleList.friend(circle: circle, myId: myId)
        Group {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
            } else if !list.isEmpty {
                PeopleTabView(isOwn: false, owner: owner, people: list.rows, privateCount: list.privateCount,
                              initialMode: initialMode, initialSelection: initialSelection,
                              faceNights: faceNights, loggedNights: posts.count, freezesOrbit: isPreview,
                              onOpen: open, onSeeNights: seeNights, onInvite: { _ in }) {
                    VStack(alignment: .leading, spacing: 0) {
                        PeopleRows(rows: list.rows, onTap: open)
                        if list.privateCount > 0 {
                            if !list.rows.isEmpty { Rectangle().fill(Theme.border).frame(height: 1) }
                            privateRow(list.privateCount)
                        }
                    }
                }
            }
        }
        .sheet(item: $pair) { pair in
            CircleNightsSheet(pair: pair)
        }
    }

    private func open(_ row: PeopleRow) {
        switch row.kind {
        case .you: onOpenOwnProfile()
        default:
            if let id = row.userId {
                onOpenProfile(FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl))
            }
        }
    }

    private func seeNights(_ row: PeopleRow) {
        guard let id = row.userId else { return }
        pair = row.kind == .you
            ? CirclePair(a: id, b: owner.id, title: "You and \(owner.firstName)")
            : CirclePair(a: owner.id, b: id, title: ProfileV2Copy.pairTitle(owner.firstName, row.firstName))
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
