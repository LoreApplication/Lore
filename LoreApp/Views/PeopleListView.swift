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
//   opens their profile. Nobody at all: "Your people show up here".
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
    /// `lastPeople` came from `own_people`, so it has the people not on Lore. Your circle doesn't.
    private var hasEveryone = false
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

    /// Loads, with `other` (the web's tiers) at the same time: your people show as soon as they're in.
    func load(beside other: @escaping @MainActor @Sendable () async -> Void) async {
        async let rest: Void = other()
        await load()
        await rest
    }

    /// Loads, or loads again (your Profile reloads each time you come back to it).
    func load() async {
        guard !isFixture else { return }
        async let asked = followsNow()
        let people: OwnPeople
        if let own = try? await fetchOwn() {
            people = own
            hasEveryone = true
        } else if hasEveryone, let lastPeople {
            // One failed read: your circle has nobody who isn't on Lore, so they and their Invite
            // would go. Without anyone blocked since.
            people = lastPeople.normalized(me: userId, excluded: { SupabaseAPI.shared.isBlocked($0) })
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
        // Who you follow: they show up even before you log a night with them. A failed request keeps
        // the ones that had loaded.
        let followed = await asked ?? follows
        guard !Task.isCancelled else { return }
        lastPeople = people
        hiddenNow = hidden()
        sections = PeopleList.sections(own: people, hidden: hiddenNow)
        follows = followed
        loaded = true
    }

    /// Nil when it couldn't be read.
    private func followsNow() async -> [OwnLorePerson]? { try? await fetchFollows() }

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

/// Your People tab: the web, or the list from its small button, "Not on Lore yet" with Invite, and,
/// with nobody yet, "Your people show up here".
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
    @ObservedObject private var firstSteps = FirstStepsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.loaded {
                ScreenLoading(screen: .people)
            } else if tier != nil, !model.isFixture, firstSteps.showsPeopleSky, !model.hasNightPeople {
                // Nobody on a night yet: the stars to light (FirstStepsViews.swift).
                FirstPeopleSky(owner: me, people: model.shown.followed, onOpen: { open($0) },
                               onLogNight: onLogNight, onReturn: { Task { await model.load() } })
            } else if tier != nil, model.shown.isEmpty {
                // Nobody at all: what to do, not a web of one.
                VStack(alignment: .leading, spacing: 0) {
                    WebSectionHeading(title: PeopleListCopy.heading(isOwn: true, firstName: me.firstName), top: 6)
                    PeopleEmptyState(onLogNight: onLogNight).padding(.horizontal, Theme.pageEdge)
                }
            } else {
                PeopleTabView(isOwn: true, owner: me, people: model.shown.all,
                              initialMode: initialMode, initialSelection: initialSelection,
                              faceNights: faceNights, loggedNights: nights.count,
                              freezesOrbit: model.isFixture,
                              loadLastNightTitle: titleLoader, onLogNight: onLogNight, tier: tier,
                              // The card's "View full profile". A row in the list is a tap on a person.
                              onOpen: { open($0, full: true) }, onSeeNights: seeNights,
                              onInvite: { invite = inviteFor($0) }) {
                    list
                }
            }
        }
        .loaderFades(!model.loaded)
        .sheet(item: $invite) { invite in
            PeopleInviteSheet(invite: invite)
        }
        .sheet(item: $pair) { pair in
            CircleNightsSheet(pair: pair)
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
        return VStack(alignment: .leading, spacing: 0) {
            if shown.isEmpty {
                PeopleEmptyState(onLogNight: onLogNight)
            }
            if !shown.lore.isEmpty {
                PeopleRows(rows: shown.lore, onTap: tap)
            }
            if !shown.notOnLore.isEmpty {
                PeopleSectionHeading(title: PeopleListCopy.notOnLoreHeading,
                                     note: PeopleListCopy.notOnLoreNote, showsLock: true)
                PeopleRows(rows: shown.notOnLore, onTap: tap)
                    .padding(.top, 10)
            }
        }
    }

    private func tap(_ row: PeopleRow) {
        switch row.kind {
        case .lore, .privateAccount: open(row)
        case .notOnLore: invite = inviteFor(row)
        case .you: break
        }
    }

    private func open(_ row: PeopleRow, full: Bool = false) {
        if let ref = Self.profile(of: row, full: full) { onOpenProfile(ref) }
    }

    /// Whose profile a row opens. A private account's too: that's where Follow is.
    static func profile(of row: PeopleRow, full: Bool = false) -> FriendRef? {
        guard row.kind == .lore || row.kind == .privateAccount, let id = row.userId else { return nil }
        return FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl, opensFull: full)
    }

    private func seeNights(_ row: PeopleRow) {
        guard let id = row.userId, !row.hasNoNights else { return }
        pair = CirclePair(a: me.id, b: id, title: "You and \(row.firstName)")
    }

    /// The night the server named for their invite, else your newest night that names them.
    private func inviteFor(_ row: PeopleRow) -> PeopleInvite {
        // Never an Only me night: an invite names its night.
        let night = InviteInbox.night(for: row, in: nights.map { (id: $0.id, date: $0.date, title: $0.title, person: $0.person) },
                                      onlyMe: Set(nights.filter { $0.privacy != nil }.map(\.id)))
        return PeopleInvite(row: row, nightId: night.id, nightTitle: night.title)
    }

    /// The title of the newest night you shared with them, for the card.
    static func lastNightTitle(me: String, other: String?) async -> String? {
        guard let other, let ids = try? await SupabaseAPI.shared.fetchNightsTogether(me, other),
              let first = ids.first,
              let brief = try? await SupabaseAPI.shared.fetchNightBriefs(ids: [first]).first else { return nil }
        return brief.title.isEmpty ? nil : brief.title
    }
}

/// "Not on Lore yet" in Gelasio and "🔒 Only you see this" in DM Mono (`.sech`). Stacked when
/// they don't fit side by side.
struct PeopleSectionHeading: View {
    let title: String
    let note: String?
    let showsLock: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                titleText
                Spacer(minLength: Facelift.Space.sm)
                noteText
            }
            VStack(alignment: .leading, spacing: 2) {
                titleText
                noteText.zIndex(-1)
            }
        }
        .padding(.horizontal, 6).padding(.top, 22)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var titleText: some View {
        Text(title)
            .font(Facelift.Fonts.serifUpright(19, relativeTo: .title3))
            .foregroundColor(Facelift.Colors.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var noteText: some View {
        if let note {
            HStack(spacing: 5) {
                if showsLock {
                    Image(systemName: "lock").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                }
                Text(note).font(Facelift.Fonts.mono(12.5, relativeTo: .caption))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(Facelift.Colors.textSecondary)
            .tabSkyScrim()
        }
    }
}

/// Rows on one card (`.plist`): 28 pt corners, the card colour, a glass edge, a hairline between.
struct PeopleRows: View {
    let rows: [PeopleRow]
    let onTap: (PeopleRow) -> Void
    var trailing: AnyView? = nil

    var body: some View {
        // Lazy for a long list: a friend's can be 200 people.
        NightListStack(count: rows.count, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: 0) {
                    if index > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) }
                    PeopleRowView(row: row, onTap: { onTap(row) })
                }
            }
            if let trailing {
                if !rows.isEmpty { Rectangle().fill(Facelift.Colors.line).frame(height: 1) }
                trailing
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Facelift.Colors.card))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
    }
}

/// One person (`.prow`): their face (a lock on a private account, a dashed face for someone not
/// on Lore), the name, "12 nights" in DM Mono, and a chevron (profile) or Invite (the gradient).
struct PeopleRowView: View {
    let row: PeopleRow
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 44

    var body: some View {
        Button(action: { FaceliftHaptics.play(.open); onTap() }) {
            HStack(spacing: Facelift.Space.md) {
                avatar
                VStack(alignment: .leading, spacing: 2) {
                    nameLine
                    Text(PeopleListCopy.detail(row) + (row.kind == .privateAccount ? " · " + PeopleListCopy.privateTitle : ""))
                        .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if row.kind == .notOnLore && typeSize.isAccessibilitySize { inviteLabel }
                }
                Spacer(minLength: 0)
                if row.kind == .notOnLore {
                    if !typeSize.isAccessibilitySize { inviteLabel }
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold)).foregroundColor(Facelift.Colors.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, Facelift.Space.sm)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleListCopy.accessibilityLabel(row))
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
    }

    private var side: CGFloat { min(face, 64) }

    /// The name, 16 semibold (dim for a private account or someone not on Lore), and Mutual.
    private var nameLine: some View {
        let dim = row.kind == .privateAccount || row.kind == .notOnLore
        return HStack(spacing: Facelift.Space.sm) {
            Group {
                if row.kind == .you {
                    Text("You").foregroundStyle(Facelift.Gradients.text)
                } else {
                    Text(row.name).foregroundColor(dim ? Facelift.Colors.textSecondary : Facelift.Colors.text)
                }
            }
            .font(.system(.body, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            if row.isMutual {
                Text("Mutual")
                    .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2, medium: true))
                    .foregroundColor(Facelift.Colors.ink)
                    .padding(.horizontal, 8).frame(minHeight: 20)
                    .background(Capsule().fill(Facelift.Gradients.pastel))
            }
        }
    }

    private var avatar: some View {
        PeopleFaceImage(row: row, face: row.avatarUrl.map { PeopleFace.avatar($0) } ?? PeopleFace.initial, size: side)
            .overlay(alignment: .bottomTrailing) {
                if row.isLocked {
                    PeopleLockBadge(size: (side * 0.4).rounded(), outlined: row.kind == .notOnLore)
                        .offset(x: 3, y: 3)
                }
            }
            .frame(width: max(side, 44), height: max(side, 44))
            .accessibilityHidden(true)
    }

    private var inviteLabel: some View {
        Text(row.invited ? "invited" : "Invite")
            .font(.system(size: 13, weight: .bold)).foregroundColor(Facelift.Colors.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Capsule().fill(Facelift.Gradients.pastel))
            .fixedSize()
    }

    private var hint: String {
        switch row.kind {
        case .lore, .privateAccount: return "Opens their profile"
        case .you: return "Opens your profile"
        case .notOnLore: return "Opens the night invite text"
        }
    }
}

/// The lock on a face (`.badge`): solid (the text colour, the page colour's lock and ring) on a
/// private account; outlined (the page colour, a thin edge) on someone not on Lore yet.
struct PeopleLockBadge: View {
    let size: CGFloat
    var outlined: Bool = false

    var body: some View {
        Image(systemName: outlined ? "lock" : "lock.fill")
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundColor(outlined ? Facelift.Colors.textSecondary : Facelift.Colors.background)
            .frame(width: size, height: size)
            .background(Circle().fill(outlined ? Facelift.Colors.background : Facelift.Colors.text))
            .overlay(Circle().strokeBorder(outlined ? Facelift.Colors.textSecondary : Color.clear, lineWidth: 1.2))
            .background(Circle().fill(Facelift.Colors.background).padding(outlined ? 0 : -2))
            .accessibilityHidden(true)
    }
}

/// A brand-new account: one clear next step. Under the web (just you in the middle), without the
/// icon.
struct PeopleEmptyState: View {
    var showsIcon = true
    let onLogNight: () -> Void

    var body: some View {
        VStack(spacing: Facelift.Space.md) {
            if showsIcon {
                Image(systemName: "person.2").font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Facelift.Gradients.text)
                    .accessibilityHidden(true)
            }
            Text(PeopleListCopy.emptyTitle)
                .font(Facelift.Fonts.section).foregroundColor(Facelift.Colors.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(PeopleListCopy.emptyBody)
                .font(Facelift.Fonts.meta).foregroundColor(Facelift.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
            Button(PeopleListCopy.emptyAction, action: onLogNight)
                .buttonStyle(.gradientPill)
                .padding(.top, Facelift.Space.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Facelift.Space.xl)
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
        BatchInviteView(invitees: [PendingPerson(name: invite.row.name, token: InviteInbox.token(for: invite.row, nightId: invite.nightId))],
                        nightTitle: invite.nightTitle, tokenMaker: tokenMaker, onDone: { dismiss() })
            .padding(Theme.pageEdge)
            .background(Theme.background.ignoresSafeArea())
            .presentationDetents([.medium, .large])
    }
}

// MARK: - Someone else's profile

/// Their People tab: "Sam's people" with the List button, as yours. The web has the closest; the list has
/// everyone (`profile_people`, or `circle` until that's on the server). Lore users only, you as
/// "You", and the private ones as one locked "+3 private".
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
        }, photos: Dictionary(posts.map { ($0.nightId ?? $0.id, $0.ownPhotosCoverFirst) }, uniquingKeysWith: { a, _ in a }))
    }

    var body: some View {
        let list = PeopleList.friend(circle: circle, myId: myId)
        VStack(alignment: .leading, spacing: 0) {
            if !loaded {
                ScreenLoading(screen: .people)
            } else if !list.isEmpty {
                PeopleTabView(isOwn: false, owner: owner, people: list.rows, privateCount: list.privateCount,
                              initialMode: initialMode, initialSelection: initialSelection,
                              faceNights: faceNights, loggedNights: posts.count, freezesOrbit: isPreview,
                              onOpen: open, onSeeNights: seeNights, onInvite: { _ in }) {
                    PeopleRows(rows: list.rows, onTap: open,
                               trailing: list.privateCount > 0 ? AnyView(privateRow(list.privateCount)) : nil)
                }
            } else {
                ScreenEmpty(screen: .people, line: FriendProfileCopy.noPeople, padding: Theme.spaceXL)
            }
        }
        .loaderFades(!loaded)
        .sheet(item: $pair) { pair in
            CircleNightsSheet(pair: pair)
        }
    }

    private func open(_ row: PeopleRow) {
        switch row.kind {
        case .you: onOpenOwnProfile()
        default:
            if let id = row.userId {
                onOpenProfile(FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl,
                                        opensFull: true))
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
        HStack(spacing: Facelift.Space.md) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .bold)).foregroundColor(Facelift.Colors.textSecondary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Facelift.Colors.fill))
            Text(PeopleListCopy.privateRow(n))
                .font(.system(.body, weight: .semibold)).foregroundColor(Facelift.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Facelift.Space.sm)
        .frame(minHeight: 62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleListCopy.privateRowLabel(n))
    }
}
