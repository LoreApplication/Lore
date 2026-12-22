import SwiftUI
import LoreCore

/// E1 (Noah, Dec 17): on a night of yours with nobody on it (`UntaggedNight`), one quiet row,
/// "Who was there? · Add people", on its card in Nights and on its page. A tap opens "Who was
/// there?" for that night. No badge, no count, no reminder; it goes once anyone is added.
struct WhoWasThereAskRow: View {
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 30

    var body: some View {
        Button(action: action) {
            // At accessibility sizes "Add people" goes under the title instead of squeezing it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceMD) {
                    plus
                    title
                    Spacer(minLength: Theme.spaceSM)
                    addPeople
                }
                HStack(alignment: .top, spacing: Theme.spaceMD) {
                    plus
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        addPeople
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(UntaggedNight.title) \(UntaggedNight.action)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("night.addPeople")
    }

    /// A dashed circle with a plus: someone could go here.
    private var plus: some View {
        Image(systemName: "plus")
            .font(Theme.caption.weight(.semibold))
            .foregroundColor(Theme.textSecondary)
            .frame(width: min(circle, 44), height: min(circle, 44))
            .overlay(Circle().strokeBorder(Theme.textSecondary.opacity(0.7),
                                           style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
    }

    private var title: some View {
        Text(UntaggedNight.title)
            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var addPeople: some View {
        Text(UntaggedNight.action)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize()
    }
}

/// "Who was there?" for a night already logged, opened from `WhoWasThereAskRow`: the add flow's
/// own screen, then its invite step for anyone not on Lore. Save adds them to the night as the
/// add flow does (`AppModel.addPeople`); Skip just closes.
struct WhoWasThereSheet: View {
    @ObservedObject var model: AppModel
    let nightId: String
    @Binding var isPresented: Bool

    @State private var person = ""
    @State private var tagged: [SBFriend] = []
    @State private var invitees: [PendingPerson] = []
    @State private var askFriends: [String: SBFriend] = [:]
    @State private var tokenMaker: PendingTokenMaker
    @State private var inviting = false
    /// Who joined your plan for this evening: pre-picked, unless you took them off.
    @State private var planPicks = PlanJoinPreselection()

    init(model: AppModel, nightId: String, isPresented: Binding<Bool>) {
        self.model = model
        self.nightId = nightId
        _isPresented = isPresented
        _tokenMaker = State(initialValue: PendingTokenMaker(nightId: nightId))
    }

    private var title: String { model.db.evenings[nightId]?.title ?? "" }

    var body: some View {
        VStack {
            if inviting {
                BatchInviteView(invitees: invitees, nightTitle: title, tokenMaker: tokenMaker,
                                onDone: { isPresented = false }, askFriends: askFriends)
            } else {
                WhoWasThereView(person: $person, tagged: $tagged,
                                onSave: { person, friends, invitees in save(person, friends, invitees) },
                                onSkip: { isPresented = false },
                                nightTitle: title,
                                tokenMaker: tokenMaker,
                                past: whoPastPeople(evenings: Array(model.db.evenings.values),
                                                    nightTags: model.db.nightTags, excludingNight: nightId),
                                nights: Array(model.db.evenings.values),
                                nightTags: model.db.nightTags,
                                nightId: nightId,
                                onLink: { plan, target, hash in model.linkNameOnly(plan, to: target, phoneHash: hash) },
                                onUndoLink: { model.undoLinkNameOnly($0) })
            }
        }
        .padding(AddFlowView.edgePadding)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: tagged.map(\.id)) { old, new in planPicks.tagsChanged(from: old, to: new) }
        .task { await pickPlanJoiners() }
    }

    /// Only a suggestion: they're faces to keep or take off, and Skip leaves the night as it was.
    @MainActor
    private func pickPlanJoiners() async {
        guard let date = model.db.evenings[nightId]?.date else { return }
        let joiners = await PlanJoinersFetch.load(nightDate: date) ?? []
        guard !Task.isCancelled, !inviting, !joiners.isEmpty else { return }
        var people = WhoPeople(person: person, tagged: tagged)
        for f in planPicks.picks(from: joiners, tagged: tagged) { people.tag(f) }
        tagged = people.tagged
        person = people.person
    }

    /// As the add flow saves "Who was there?": the people go on the night, then anyone not on
    /// Lore gets the invite step.
    private func save(_ person: String, _ friends: [SBFriend], _ invitees: [PendingPerson]) {
        model.addPeople(nightId: nightId, person: person, friends: friends)
        guard !invitees.isEmpty else { isPresented = false; return }
        askFriends = [:]
        for p in invitees where p.phone == nil {
            askFriends[p.key] = askForNumberFriend(for: p.name, tagged: friends,
                                                   evenings: Array(model.db.evenings.values),
                                                   nightTags: model.db.nightTags, excludingNight: nightId)
        }
        self.invitees = invitees
        inviting = true
    }
}

/// Where the row shows, for the app's views: your own night (not your copy of a friend's), its
/// tags asked for, and nobody on it.
extension UntaggedNight {
    static func showsAddPeopleRow(_ ev: Evening, tagged: [SBFriend], tagsKnown: Bool) -> Bool {
        showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: RankedCopies.source(of: ev.id) != nil,
                          tagsKnown: tagsKnown, taggedCount: tagged.count, person: ev.person)
    }
}

#if DEBUG
/// `profile-v2-nights-untagged` sets WV Holiday Bar Crawl's people to nobody (ProfileV2Screenshots).
enum UntaggedNightShots {
    static let nightsScreen = "profile-v2-nights-untagged"

    /// Riley's made-up nights with the newest night's "with" text cleared and its tags gone.
    static func untagging(_ db: AppDatabase) -> AppDatabase {
        var db = db
        let newest = db.evenings.values.max { $0.date < $1.date }
        if let id = newest?.id {
            db.evenings[id]?.person = ""
            db.nightTags[id] = nil
        }
        return db
    }
}
#endif
