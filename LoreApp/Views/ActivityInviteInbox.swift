import SwiftUI
import LoreCore

// The invite inbox on Activity (Launch 1.1, Noah): everyone you tagged on a night who isn't on
// Lore yet and has no invite out, with Invite for one person and Invite all. Gone when there is
// nobody to invite. The logic is LoreCore's `InviteInbox`; the people are `own_people`'s "not on
// Lore yet" names (the same query the People tab reads), and an invite is the one the People tab
// and "Send the night" send (`BatchInviteView`: a text each, their own claim link for their own
// night). Nothing new on the server, and nothing is sent unless you tap.
//
// docs/emotion-guardrails.md, Activity: names, never a count and never "waiting". No push.

// MARK: - The model

@MainActor
final class InviteInboxModel: ObservableObject {
    @Published private(set) var entries: [InviteInboxEntry] = []

    private let fetchOwn: () async throws -> OwnPeople?
    private let hidden: () -> Set<String>
    private let nights: () -> [InviteInbox.NightRef]
    /// People an invite went out to in this session. The server may not know it yet (no claim row
    /// when a night isn't on the server), so a reload keeps them out too.
    private var sentNames: [String] = []

    init(entries: [InviteInboxEntry] = [],
         fetchOwn: @escaping () async throws -> OwnPeople? = { try await SupabaseAPI.shared.fetchOwnPeople() },
         hidden: @escaping () -> Set<String> = { HiddenPeopleStore(userId: SupabaseAPI.shared.userId).hidden() },
         nights: @escaping () -> [InviteInbox.NightRef] = { [] }) {
        self.entries = entries
        self.fetchOwn = fetchOwn
        self.hidden = hidden
        self.nights = nights
    }

    /// Who to invite, fresh. A failed read (offline, or `own_people` not on the server yet) keeps
    /// what is shown.
    func load() async {
        guard let own = try? await fetchOwn() else { return }
        let sections = PeopleList.sections(own: own, hidden: hidden())
        entries = InviteInbox.removing(InviteInbox.entries(sections: sections, nights: nights()), names: sentNames)
    }

    /// Their invite went out: they leave the list at once.
    func markSent(_ name: String) {
        sentNames.append(name)
        entries = InviteInbox.removing(entries, names: [name])
    }
}

/// Who a sheet is for: one person (a row's Invite) or everyone (Invite all).
struct InviteInboxDraft: Identifiable {
    let id = UUID()
    let entries: [InviteInboxEntry]
}

// MARK: - The section

struct InviteInboxSection: View {
    @StateObject private var model: InviteInboxModel
    var loads = true

    @State private var draft: InviteInboxDraft?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The live section: its model is made on the main actor, in this initializer's body.
    @MainActor
    init(loads: Bool = true, nights: @escaping () -> [InviteInbox.NightRef] = { [] }) {
        self.init(model: InviteInboxModel(nights: nights), loads: loads)
    }

    /// Tests and screenshots pass their own model.
    @MainActor
    init(model: @autoclosure @escaping () -> InviteInboxModel, loads: Bool = true) {
        _model = StateObject(wrappedValue: model())
        self.loads = loads
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !InviteInbox.isHidden(model.entries) {
                card
            }
        }
        .padding(.horizontal, Facelift.Space.pageEdge)
        .padding(.top, InviteInbox.isHidden(model.entries) ? 0 : 18)
        // The rows settle in as they load; at once where motion is held still (`MotionEnv`).
        .animation(MotionEnv.still ? nil : Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion),
                   value: model.entries.map(\.id))
        .task { if loads { await model.load() } }
        .sheet(item: $draft) { draft in
            InviteInboxSheet(draft: draft, onSent: { name in Task { @MainActor in model.markSent(name) } },
                             onDone: { self.draft = nil })
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ForEach(Array(InviteInbox.shown(model.entries, expanded: expanded).enumerated()), id: \.element.id) { i, entry in
                if i > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) }
                InviteInboxRow(entry: entry, onInvite: { draft = InviteInboxDraft(entries: [entry]) })
                    .transition(.opacity)
            }
            moreButton
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Facelift.Colors.card))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
    }

    /// The heading, the quiet line under it, and Invite all (two or more people).
    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Facelift.Space.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Facelift.Space.md))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(InviteInbox.heading)
                    .font(.system(size: 17, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(InviteInbox.note)
                    .font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
            }
            if typeSize.isAccessibilitySize == false { Spacer(minLength: 0) }
            if InviteInbox.offersInviteAll(model.entries) {
                WhoAddButton(title: InviteInbox.inviteAllTitle, done: false, minWidth: 88,
                             label: InviteInbox.inviteAllLabel(model.entries),
                             action: { draft = InviteInboxDraft(entries: model.entries) })
                    .accessibilityIdentifier("inviteInbox.all")
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var moreButton: some View {
        if InviteInbox.hasMore(model.entries, expanded: false) {
            Button { expanded.toggle() } label: {
                Text(expanded ? InviteInbox.lessTitle : InviteInbox.moreTitle)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("inviteInbox.more")
        }
    }
}

// MARK: - One person

struct InviteInboxRow: View {
    let entry: InviteInboxEntry
    let onInvite: () -> Void
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 40
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Facelift.Space.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Facelift.Space.md))
        return layout {
            who
            if typeSize.isAccessibilitySize == false { Spacer(minLength: 0) }
            WhoAddButton(title: InviteInbox.inviteTitle, done: false, minWidth: 88,
                         label: InviteInbox.inviteLabel(entry), action: onInvite)
                .accessibilityIdentifier("inviteInbox.invite")
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var who: some View {
        HStack(alignment: .center, spacing: Facelift.Space.md) {
            MatteFace(id: nil, name: entry.name, size: min(face, 60))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(InviteInbox.detail(entry))
                    .font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - The invite

/// The invite itself is `BatchInviteView`, as from the People tab: a text to each person with a
/// number, the share sheet for a name on its own, one after another. Each carries that person's
/// own claim token for their own night. Skip is always fine.
struct InviteInboxSheet: View {
    let draft: InviteInboxDraft
    let onSent: (String) -> Void
    let onDone: () -> Void
    @State private var tokenMaker = PendingTokenMaker(nightId: nil)

    private var invitees: [PendingPerson] {
        draft.entries.map { PendingPerson(name: $0.name, token: $0.token, nightId: $0.nightId, nightTitle: $0.nightTitle) }
    }

    var body: some View {
        BatchInviteView(invitees: invitees, tokenMaker: tokenMaker, onDone: onDone,
                        titleOverride: InviteInbox.sheetTitle(draft.entries.map(\.name)), onSent: onSent)
            .padding(Theme.pageEdge)
            .background(Theme.background.ignoresSafeArea())
            .presentationDetents([.medium, .large])
    }
}
