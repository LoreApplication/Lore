import SwiftUI
import UIKit
import LoreCore
import DeepvisionVision

/// E1 (Noah, Dec 17; on every night since Dec 23): one quiet row on a night of yours, on its card in
/// Nights, on its page and on Edit night: "Who was there? · Add people", or "Anyone else? · Add
/// people" once someone is on it. A tap opens "Who was there?" for that night. No badge, no count,
/// no reminder.
struct WhoWasThereAskRow: View {
    let hasPeople: Bool
    /// Photos just added to the night have at least two faces in them and nobody is on it (`FacesAsk`).
    var faces = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 30

    var body: some View {
        Button(action: open) {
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
        .accessibilityLabel("\(words) \(UntaggedNight.action)")
        .accessibilityAddTraits(.isButton)
        // `.ignore` above drops the button's own, so VoiceOver has it here.
        .accessibilityAction { open() }
        .accessibilityIdentifier("night.addPeople")
    }

    private func open() {
        FaceliftHaptics.play(.open)
        action()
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

    private var words: String { faces && !hasPeople ? FacesAsk.title : UntaggedNight.title(hasPeople: hasPeople) }

    private var title: some View {
        Text(words)
            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var addPeople: some View {
        Text(UntaggedNight.action)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize()
    }
}

// MARK: - Faces in the night's photos

/// Whether a night's photos have at least two faces in them, looked for on the phone with Apple's Vision
/// (`DeepvisionFaceCount`: a count, never who). Nothing is kept, logged or sent.
struct NightFaceFinder: Sendable {
    /// How many faces are in one photo. Throws when the phone can't look.
    var count: @Sendable (UIImage) throws -> Int = NightFaceFinder.vision

    /// One photo at a time, behind everything else the phone is doing: never the main thread.
    private static let queue = DispatchQueue(label: "lore.night-faces", qos: .utility)

    /// The faces found, stopping as soon as there are enough to ask about. A photo that can't be looked at
    /// counts as having none, so a failure leaves the question as it always was.
    func faces(in photos: [UIImage]) async -> Int {
        var found = 0
        for photo in photos {
            guard found < FacesAsk.minFaces, !Task.isCancelled else { break }
            let count = self.count
            found += await withCheckedContinuation { (done: CheckedContinuation<Int, Never>) in
                Self.queue.async { done.resume(returning: autoreleasepool { (try? count(photo)) ?? 0 }) }
            }
        }
        return found
    }

    @Sendable static func vision(_ photo: UIImage) throws -> Int {
        guard let picture = photo.cgImage else { return 0 }
        return try DeepvisionFaceCount.faces(in: picture, orientation: .init(photo.imageOrientation))
    }
}

/// Whether "Who was there?" is asked as "Looks like you were out with people. Who were they?" on the screen
/// holding this. In memory only, and gone with the screen: opened again, the photos are looked at again.
@MainActor
final class NightFacesAsk: ObservableObject {
    /// What there is to look at. The photos count as the same while they're the same pictures.
    struct Look: Equatable {
        let photos: [UIImage]
        let wanted: Bool
        static func == (a: Look, b: Look) -> Bool {
            a.wanted == b.wanted && a.photos.elementsEqual(b.photos, by: ===)
        }
    }

    @Published private(set) var shows = false
    private let finder: NightFaceFinder
    /// Photos come in one after the other: they're looked at once they've stopped.
    private let settle: TimeInterval

    init(finder: NightFaceFinder = NightFaceFinder(), settle: TimeInterval = 0.3) {
        self.finder = finder
        self.settle = settle
    }

    /// Photos are only looked at while the night asks and nobody is on it. Once it's asked this way it stays
    /// while you answer, so nothing moves under a tap.
    func look(_ photos: [UIImage], offered: Bool, onNight: Int) -> Look {
        let wanted = !photos.isEmpty && offered && (onNight == 0 || shows)
        return Look(photos: wanted ? photos : [], wanted: wanted)
    }

    func run(_ look: Look) async {
        guard look.wanted else {
            if shows { shows = false }
            return
        }
        if settle > 0 { try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000)) }
        guard !Task.isCancelled else { return }
        let found = await finder.faces(in: look.photos)
        guard !Task.isCancelled else { return }
        // Someone put on the night meanwhile changes `Look`, which cancels this.
        let asks = FacesAsk.asks(faces: found, offered: true, onNight: 0)
        if shows != asks { shows = asks }
    }
}

extension View {
    /// Keeps `ask` up to date with the night's photos and who is on it.
    func looksForFaces(_ ask: NightFacesAsk, in photos: [UIImage], offered: Bool, onNight: Int) -> some View {
        let look = ask.look(photos, offered: offered, onNight: onNight)
        return task(id: look) { await ask.run(look) }
    }
}

/// The row with its sheet, for your night's page. `tagged` are the Lore accounts on the night
/// (`AppModel.friendsOn`). The add flow's last page has its own small button instead, back to the
/// "Who was there?" step it came from.
struct AnyoneElseRow: View {
    @ObservedObject var model: AppModel
    let nightId: String
    let tagged: [SBFriend]
    @State private var adding = false

    var body: some View {
        WhoWasThereAskRow(hasPeople: !UntaggedNight.isUntagged(taggedCount: tagged.count,
                                                              person: model.db.evenings[nightId]?.person ?? "")) {
            adding = true
        }
        .sheet(isPresented: $adding) {
            WhoWasThereSheet(model: model, nightId: nightId, tagged: tagged, isPresented: $adding)
        }
    }
}

/// "Who was there?" for a night already logged: the add flow's own screen with everyone on the
/// night filled in, then its invite step for anyone new who isn't on Lore. Save changes the night as
/// the add flow does (`AppModel.addPeople`); Cancel just closes.
struct WhoWasThereSheet: View {
    @ObservedObject var model: AppModel
    let nightId: String
    @Binding var isPresented: Bool
    /// "Theo" from an old night, to match to a friend or contact.
    let matching: String?
    /// The row that opened this asked about the faces in photos just added (`FacesAsk`), so this does too.
    let asksAboutFaces: Bool

    /// Who was on the night when this opened.
    @State private var opened: WhoPeople
    @State private var person: String
    @State private var tagged: [SBFriend]
    @State private var invitees: [PendingPerson] = []
    @State private var askFriends: [String: SBFriend] = [:]
    @State private var tokenMaker: PendingTokenMaker
    @State private var inviting = false
    /// Who joined your plan for this evening: the ones you follow pre-picked, unless you took them off.
    @State private var planJoiners: [SBFriend] = []
    @State private var planPicks = PlanJoinPreselection()
    @StateObject private var history = WhoHistory()
    @StateObject private var overlap = WhoOverlapModel()

    init(model: AppModel, nightId: String, tagged: [SBFriend], matching: String? = nil, asksAboutFaces: Bool = false,
         isPresented: Binding<Bool>) {
        self.model = model
        self.nightId = nightId
        self.matching = matching
        self.asksAboutFaces = asksAboutFaces
        _isPresented = isPresented
        let people = WhoPeople(person: model.db.evenings[nightId]?.person ?? "", tagged: tagged)
        _opened = State(initialValue: people)
        _person = State(initialValue: people.person)
        _tagged = State(initialValue: people.tagged)
        let maker = PendingTokenMaker(nightId: nightId)
        maker.usesRowsOnTheNight = true
        _tokenMaker = State(initialValue: maker)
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
                                past: history.past, usual: history.usual, overlap: overlap.suggestions, planJoiners: planJoiners,
                                matching: matching, skipTitle: "Cancel",
                                nights: model.nightsWithKnownTags,
                                nightTags: model.allTags,
                                nightId: nightId,
                                onLink: { plan, target, hash in model.linkNameOnly(plan, to: target, phoneHash: hash) },
                                onUndoLink: { model.undoLinkNameOnly($0) },
                                textLinkNightId: model.textLinkNightId(nightId),
                                asksAboutFaces: asksAboutFaces)
            }
        }
        .padding(AddFlowView.edgePadding)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: tagged.map(\.id)) { old, new in planPicks.tagsChanged(from: old, to: new) }
        .task { await pickPlanJoiners() }
        .task {
            await history.load(evenings: Array(model.db.evenings.values), nightTags: model.db.nightTags,
                               excludingNight: nightId, nightDate: model.db.evenings[nightId]?.date ?? "")
        }
        .task {
            await overlap.load(nightId: nightId, meId: SupabaseAPI.shared.userId,
                               taggedIds: Set(opened.tagged.map(\.id)), blockedIds: SupabaseAPI.shared.blockedIds,
                               isLinkPending: { model.willLink(nightId) })
        }
    }

    /// Only a suggestion: they're faces to keep or take off, and Cancel leaves the night as it was.
    /// Only on a night with nobody on it yet, so someone taken off earlier isn't put back.
    @MainActor
    private func pickPlanJoiners() async {
        guard matching == nil, opened.tagged.isEmpty, opened.pending.isEmpty,
              let date = model.db.evenings[nightId]?.date else { return }
        guard let found = await PlanJoinersFetch.load(nightDate: date), !Task.isCancelled, !inviting,
              !found.joiners.isEmpty else { return }
        planJoiners = found.joiners
        var people = WhoPeople(person: person, tagged: tagged)
        for f in planPicks.picks(from: found.joiners, tagged: tagged, followedIds: found.followedIds) { people.tag(f) }
        tagged = people.tagged
        person = people.person
    }

    /// The people on screen are the night's people, then anyone new who isn't on Lore gets the invite
    /// step. Names that were on the night already aren't offered again, unless they were just
    /// matched to a contact's number.
    private func save(_ person: String, _ friends: [SBFriend], _ invitees: [PendingPerson]) {
        model.editPeople(nightId: nightId, person: person, friends: friends, opened: opened)
        let before = Set(opened.pending.map(whoKey))
        let new = invitees.filter { !before.contains($0.key) || $0.phone != nil }
        guard !new.isEmpty else { isPresented = false; return }
        askFriends = [:]
        for p in new where p.phone == nil {
            askFriends[p.key] = askForNumberFriend(for: p.name, tagged: friends,
                                                   evenings: Array(model.db.evenings.values),
                                                   nightTags: model.allTags, excludingNight: nightId)
        }
        self.invitees = new
        inviting = true
    }
}

extension AppModel {
    /// Saves "Who was there?" on a night that already had people. Everyone who was on it when the
    /// screen opened (`opened`) can come off; anyone who arrived since stays. Nothing is written when
    /// nothing changed, so an old night's text stays exactly as it was typed.
    func editPeople(nightId: String, person: String, friends: [SBFriend], opened: WhoPeople,
                    dropRows: @escaping ([String], String) async -> Void = { await PendingRows.drop($0, nightId: $1) }) {
        guard let current = db.evenings[nightId]?.person else { return }
        let edited = WhoPeople(person: person, tagged: friends)
        guard edited.pending != opened.pending
                || Set(edited.tagged.map(\.id)) != Set(opened.tagged.map(\.id)) else { return }
        let people = whoKeepingArrivals(edited, opened: opened, current: current)
        addPeople(nightId: nightId,
                  person: resolvedPerson(typed: people.person, taggedNames: people.tagged.map(whoName(of:))),
                  friends: friends,
                  replacing: WhoSaved(person: current, friendIds: opened.tagged.map(\.id)))
        let gone = whoNamesGone(before: opened, after: edited)
        if !gone.isEmpty { Task { await dropRows(gone, nightId) } }
    }
}

/// The invite rows of people taken off a night: without this, a link sent for that name would still
/// add whoever opens it.
enum PendingRows {
    static func drop(_ names: [String], nightId: String) async {
        let gone = Set(names.map(whoKey))
        for row in await SupabaseAPI.shared.fetchPendingNightTags(nightId: nightId)
        where gone.contains(whoKey(row.displayName)) {
            await SupabaseAPI.shared.deletePendingNightTag(token: row.token)
        }
    }
}

/// Where the row shows, for the app's views: your own night (not your copy of a friend's), its
/// tags asked for.
extension UntaggedNight {
    static func showsAddPeopleRow(_ ev: Evening, tagsKnown: Bool) -> Bool {
        showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: RankedCopies.source(of: ev.id) != nil,
                          tagsKnown: tagsKnown)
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
