import SwiftUI
import LoreCore

// "Noah added you to a night" (growth canvas B1). Replaces the "You were added" alert. A sheet
// with the night (title, date, who was there, the stops, Noah's photos), "Add your side" and "Later".
//
// It comes up:
//   * when an invite link's night is claimed (`AuthModel.claimedNightId`), and
//   * when someone already on Lore was tagged on a friend's night and opens the app.
// One night at a time, each night once. The first check for an account on this phone only notes
// the nights it is already on, so nobody gets a sheet for every old tag.
//
// "Add your side" opens the existing flows for the viewer's own copy of the night: Edit night when
// they already have one, else "Rank it too", which makes it.

/// One of your `night_tags` rows.
struct AddedNightTag: Decodable, Equatable {
    let nightId: String
    let taggedBy: String?
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case taggedBy = "tagged_by"
    }
}

// MARK: - What the sheet shows

struct AddedNight: Identifiable, Equatable {
    let nightId: String
    let ownerId: String
    /// "Noah": first name, else username.
    let ownerName: String
    let ownerUsername: String?
    let title: String
    /// yyyy-MM-dd
    let date: String
    /// "Noah, Ben and Jake": everyone on the night the viewer may see, without the viewer.
    let people: String?
    let stops: [LinkedNight.Stop]
    /// The photos the night's owner added. With one button (`InvitedNightView`), everyone's.
    let photoURLs: [String]
    /// Everyone on it the viewer may see, the owner first.
    var faces: [Face] = []
    /// "Sam, Ava and you".
    var peopleWithYou: String?
    /// "How was the night?", answered in the App Clip.
    var knownTake: Bucket?

    struct Face: Equatable {
        let id: String
        let name: String
        var photoURL: String?
    }

    var id: String { nightId }

    /// The whole night as its tagged viewer may see it (`LinkedNight`, `.full`), or nil: the
    /// public version, the viewer's own night, or no night at all show nothing.
    init?(night: LinkedNight, viewerId: String?, photoURLs: [String]) {
        guard night.access == .full, !night.isOwner(viewerId) else { return nil }
        let everyone = night.names(viewerId: viewerId)
        nightId = night.id
        ownerId = night.ownerId
        ownerName = NightLink.shownName(night.owner) ?? "A friend"
        ownerUsername = night.owner.username
        title = night.title
        date = night.date
        people = NightLink.list(NightLink.People(names: everyone.names.filter { $0 != "You" },
                                                 others: everyone.others))
        stops = night.stops
        self.photoURLs = photoURLs
        faces = ([night.owner] + night.tagged).map {
            Face(id: $0.id, name: NightLink.shownName($0) ?? "", photoURL: $0.id == night.ownerId ? night.ownerPhotoURL : nil)
        }
        peopleWithYou = NightLink.list(NightLink.People(names: everyone.names.filter { $0 != "You" } + ["you"],
                                                        others: everyone.others))
    }

    /// Screenshots.
    init(nightId: String, ownerId: String, ownerName: String, ownerUsername: String?, title: String,
         date: String, people: String?, stops: [LinkedNight.Stop], photoURLs: [String]) {
        self.nightId = nightId
        self.ownerId = ownerId
        self.ownerName = ownerName
        self.ownerUsername = ownerUsername
        self.title = title
        self.date = date
        self.people = people
        self.stops = stops
        self.photoURLs = photoURLs
        faces = [Face(id: ownerId, name: ownerName)]
        peopleWithYou = people
    }

    /// "Noah added you to a night"
    var headline: String { "\(ownerName) added you to a night" }

    /// Report night and Block, in the sheet's •••.
    var moderationTarget: ReportTarget { .night(id: nightId, ownerId: ownerId, ownerName: ownerUsername ?? "") }

    /// "Dec 12 · with Noah, Ben and Jake"
    func detailLine(now: Date = Date()) -> String {
        [formatNightDate(date, now: now), people.map { "with \($0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "Noah added 6 photos." Nil with no photos.
    var photosLine: String? {
        switch photoURLs.count {
        case 0: return nil
        case 1: return "\(ownerName) added a photo."
        case let n: return "\(ownerName) added \(n) photos."
        }
    }

    /// The night as a feed card, for "Rank it too".
    var rankPost: FeedPost {
        let who = ownerUsername ?? "someone"
        var post = FeedPost(id: nightId, who: who, initials: String(who.prefix(1)).uppercased(), when: "",
                        dateLabel: formatNightDate(date), title: title, person: "", score: 0,
                        stops: stops.map {
                            // Someone's place stays one on your copy: saved as a venue, it would be public.
                            FeedStop(name: $0.name, category: $0.category,
                                     subtype: $0.isPrivatePlace ? PrivatePlace.subtype : nil, highlight: $0.highlight,
                                     repeatCount: 1, timeMinutes: $0.timeMinutes, area: $0.area,
                                     latitude: $0.latitude, longitude: $0.longitude)
                        },
                        rankContext: "", comments: 0, ownerId: ownerId, nightDate: date, nightId: nightId)
        post.knownTake = knownTake
        // For the top of the pages that rank it.
        if LaunchFlags.inviteIsTheNight { post.photoURLs = photoURLs }
        return post
    }
}

/// Where "Add your side" goes.
enum AddYoursRoute: Equatable {
    /// Edit night, on the viewer's copy.
    case edit(copyId: String)
    /// A night of yours that date already: the friend's stops go on it.
    case addToExisting
    /// The old join left a short copy: merge onto your night and open that.
    case repair(nightId: String)
    /// "Rank it too", which makes the copy.
    case rankIt

    static func route(nightId: String, knownCopy: String?) -> AddYoursRoute {
        route(nightId: nightId, knownCopy: knownCopy, ownNightId: nil)
    }

    /// `ownNightId`: your night on the friend's date, when you logged one of your own.
    static func route(nightId: String, knownCopy: String?, ownNightId: String?,
                      copyStops: [SharedNightJoinStop] = [],
                      ownStops: [SharedNightJoinStop] = []) -> AddYoursRoute {
        switch SharedNightJoin.route(knownCopy: knownCopy, ownNightId: ownNightId,
                                     copyStops: copyStops, ownStops: ownStops) {
        case .editCopy(let copyId): return .edit(copyId: copyId)
        case .addToExisting: return .addToExisting
        case .repairOwnNight(let nightId): return .repair(nightId: nightId)
        case .rankCopy: return .rankIt
        }
    }
}

// MARK: - When it comes up

/// The nights each account on this phone has been shown (or was already on at its first check).
struct AddedNightStore {
    var defaults: UserDefaults = .standard
    static let keep = 300

    private func key(_ userId: String) -> String { "lore.addedNight.seen.\(userId.lowercased())" }

    /// Nil before this account's first check on this phone.
    func seen(userId: String) -> Set<String>? {
        (defaults.array(forKey: key(userId)) as? [String]).map { Set($0) }
    }

    func setSeen(_ ids: [String], userId: String) {
        defaults.set(Array(ids.prefix(Self.keep)), forKey: key(userId))
    }

    /// Marks one night as shown. Before the account's first check it does nothing: that check
    /// notes every night the account is on, this one too.
    func markShown(_ nightId: String, userId: String) {
        guard let old = defaults.array(forKey: key(userId)) as? [String] else { return }
        let id = nightId.lowercased()
        guard !old.contains(id) else { return }
        setSeen([id] + old, userId: userId)
    }

    // The nights the sheet actually came up for, apart from `seen`: the first check seeds `seen`
    // with every night the account is on, the one an invite link just claimed too, so `seen`
    // can't say whether the sheet was shown. This can: re-opening a claimed link (the server
    // answers "claimed" again) or the tag check and the claim both picking the same night no
    // longer bring the sheet up twice.
    private func presentedKey(_ userId: String) -> String { "lore.addedNight.presented.\(userId.lowercased())" }

    func wasPresented(_ nightId: String, userId: String) -> Bool {
        ((defaults.array(forKey: presentedKey(userId)) as? [String]) ?? []).contains(nightId.lowercased())
    }

    func markPresented(_ nightId: String, userId: String) {
        let old = (defaults.array(forKey: presentedKey(userId)) as? [String]) ?? []
        let id = nightId.lowercased()
        guard !old.contains(id) else { return }
        defaults.set(Array(([id] + old).prefix(Self.keep)), forKey: presentedKey(userId))
    }

    /// You opened the night itself (a friend's link) and you're on it: "Noah added you to a night"
    /// doesn't come up for it after. Not while you aren't on it: being added later is news.
    func openedOnItsPage(_ night: LinkedNight, userId: String?) {
        guard let userId, night.access == .full,
              NightTakes.role(viewerId: userId, ownerId: night.ownerId, taggedIds: night.tagged.map(\.id)) == .onNight
        else { return }
        markShown(night.id, userId: userId)
        markPresented(night.id, userId: userId)
    }
}

enum AddedNightTrigger {
    struct Pick: Equatable {
        /// The night to show now, if any.
        let show: String?
        /// What the store keeps as seen, when it changes (the first check).
        let seed: [String]?
        /// The ones after it, newest first, for when it can't be opened (made private, say).
        var next: [String] = []
    }

    /// From your tags, newest first: the newest night a friend tagged you on that you haven't been
    /// shown. Your own tags (on your own nights) never count. At the account's first check
    /// (`seen` nil) nothing shows, and every night found is kept as seen.
    static func pick(tags: [AddedNightTag], me: String, seen: Set<String>?) -> Pick {
        var nights: [String] = []
        for tag in tags {
            guard let by = tag.taggedBy, by.lowercased() != me.lowercased() else { continue }
            let id = tag.nightId.lowercased()
            if !nights.contains(id) { nights.append(id) }
        }
        guard let seen else { return Pick(show: nil, seed: nights) }
        let unseen = nights.filter { !seen.contains($0) }
        return Pick(show: unseen.first, seed: nil, next: Array(unseen.dropFirst().prefix(4)))
    }
}

/// Loads the night for the sheet: the whole night as its tagged viewer sees it, and its owner's
/// photos. Nil when the night can't be shown (gone, private, a block, offline).
enum AddedNightLoader {
    static func load(nightId: String, viewerId: String? = SupabaseAPI.shared.userId,
                     fetch: (String) async throws -> LinkedNight? = { try await SupabaseAPI.shared.fetchLinkedNight(id: $0) },
                     photos: (String, String) async throws -> [String] = { try await livePhotos(nightId: $0, ownerId: $1) }) async -> AddedNight? {
        guard let night = try? await fetch(nightId) else { return nil }
        let urls = (try? await photos(night.id, night.ownerId)) ?? []
        return AddedNight(night: night, viewerId: viewerId, photoURLs: urls)
    }

    /// Everyone's you may see, as on the night's page, cover first. Its owner's alone when that can't be read.
    static func livePhotos(nightId: String, ownerId: String) async throws -> [String] {
        if LaunchFlags.inviteIsTheNight, let night = try? await SupabaseAPI.shared.fetchFeedNight(id: nightId) {
            return night.toFeedPost().photosCoverFirst
        }
        return try await SupabaseAPI.shared.fetchOwnerNightPhotos(nightId: nightId, ownerId: ownerId)
    }
}

@MainActor
final class AddedNightPresenter: ObservableObject {
    /// The sheet on screen.
    @Published var shown: AddedNight?
    /// The old "You were added to …" line, for a claimed night the sheet couldn't load.
    @Published var fallbackNotice: String?

    var store = AddedNightStore()
    var userId: () -> String? = { SupabaseAPI.shared.userId }
    var fetchTags: () async throws -> [AddedNightTag] = { try await SupabaseAPI.shared.fetchMyNightTags() }
    var load: (String) async -> AddedNight? = { await AddedNightLoader.load(nightId: $0) }
    /// Waits while something else is on screen (onboarding, the add flow, another sheet).
    var waitWhileBusy: @MainActor () async -> Bool = { true }
    var fetchTaggedNights: () async throws -> [TaggedNightRow] = { try await SupabaseAPI.shared.fetchTaggedNightRows() }
    /// The night on screen is last night's, opened as the morning's one prompt.
    @Published private(set) var lastNightId: String?

    /// "I was there" was said on the web page or in the App Clip: this night goes on to "How was the night?"
    /// with nothing asked first (`SaidThereStore`).
    @Published private(set) var straightOn: AddedNight?
    var saidThere = SaidThereStore()
    var hasCopy: (String) -> Bool = { RankedCopies.copy(of: $0) != nil }

    private var working = false
    /// A claimed night is loading, or waits for its turn on screen.
    private(set) var isOpening = false

    /// The morning after: a friend already built last night with you on it, so theirs opens in place
    /// of the draft of your own. False: nobody did, and the morning goes on as usual. `asked` runs
    /// when it's true, before the sheet: that night has had its morning prompt. One you've seen
    /// already isn't opened again, unless you asked (`evenIfSeen`: the reminder tapped).
    func openLastNight(_ night: String, loggedNightDates: Set<String>, evenIfSeen: Bool = false,
                       blockedIds: Set<String> = SupabaseAPI.shared.blockedIds, calendar: Calendar = .current,
                       asked: () -> Void) async -> Bool {
        guard let me = userId(), !loggedNightDates.contains(night),
              let rows = try? await fetchTaggedNights(),
              let id = FriendsLastNight.pick(rows, night: night, me: me, loggedNightDates: loggedNightDates,
                                             hasCopy: { RankedCopies.copy(of: $0) != nil },
                                             blockedIds: blockedIds, calendar: calendar) else { return false }
        if shown?.nightId.lowercased() == id || (!evenIfSeen && store.wasPresented(id, userId: me)) {
            asked()
            return true
        }
        guard let found = await load(id), userId() == me else { return false }
        asked()
        lastNightId = found.nightId
        // On its own: the morning check that called this can be replaced by a newer one.
        Task { await present(found, userId: me, evenIfSeen: evenIfSeen) }
        return true
    }

    /// At launch and whenever the app comes forward: a night a friend tagged you on since.
    func checkTags() async {
        guard !working, shown == nil, let me = userId() else { return }
        working = true
        defer { working = false }
        guard let tags = try? await fetchTags() else { return }
        let pick = AddedNightTrigger.pick(tags: tags, me: me, seen: store.seen(userId: me))
        if let seed = pick.seed { store.setSeen(seed, userId: me) }
        // One that can't be opened never got marked as shown, and hid every other night behind it.
        for nightId in [pick.show].compactMap({ $0 }) + pick.next {
            guard let night = await load(nightId) else { continue }
            guard userId() == me else { return }
            return await present(night, userId: me)
        }
    }

    /// An invite link's night was just claimed.
    func claimed(nightId: String?, notice: String?) async {
        isOpening = true
        defer { isOpening = false }
        let night: AddedNight?
        if let nightId { night = await load(nightId) } else { night = nil }
        guard let night else {
            // Waits its turn as the sheet does: iOS drops an alert put up under first run's cover.
            guard notice != nil, await waitWhileBusy() else { return }
            fallbackNotice = notice
            return
        }
        if await goesStraightOn(night) { return }
        await present(night, userId: userId())
    }

    /// The night the App Clip put them on, opening in the app for the first time. False: open it as usual.
    func openSaid(_ nightId: String) async -> Bool {
        guard saidThere.isFor(night: nightId) else { return false }
        isOpening = true
        defer { isOpening = false }
        guard let night = await load(nightId) else { return false }
        return await goesStraightOn(night)
    }

    /// Once, and never for a night they have their own side of already.
    private func goesStraightOn(_ night: AddedNight, isOn: Bool = LaunchFlags.inviteIsTheNight) async -> Bool {
        guard isOn, saidThere.isFor(night: night.nightId) else { return false }
        guard !hasCopy(night.nightId) else {
            saidThere.clear()
            return false
        }
        var night = night
        night.knownTake = saidThere.gut(night: night.nightId)?.bucket
        guard await waitWhileBusy() else { return false }
        saidThere.clear()
        if let me = userId() {
            store.markShown(night.nightId, userId: me)
            store.markPresented(night.nightId, userId: me)
        }
        straightOn = night
        return true
    }

    private func present(_ night: AddedNight, userId: String?, evenIfSeen: Bool = false) async {
        guard shown?.nightId != night.nightId else { return }
        if let userId, !evenIfSeen, store.wasPresented(night.nightId, userId: userId) { return }
        guard await waitWhileBusy() else { return }
        // Asked again after the wait: another caller may have shown this night meanwhile.
        guard shown?.nightId != night.nightId else { return }
        if let userId {
            guard evenIfSeen || !store.wasPresented(night.nightId, userId: userId) else { return }
            store.markShown(night.nightId, userId: userId)
            store.markPresented(night.nightId, userId: userId)
        }
        shown = night
    }
}

// MARK: - The sheet

struct AddedNightSheet: View {
    let night: AddedNight
    /// Last night's, opened as the morning's prompt.
    var isLastNight = false
    var takes: NightTakesService = .live
    var meId: () -> String? = { SupabaseAPI.shared.userId }
    /// Your photos from the night. Nil: looked for here. Tests and screenshots pass their own.
    var side: NightAddModel?
    let onAddYours: () -> Void
    let onLater: () -> Void
    /// The photos' links signed again while the sheet is up: they were made when the night loaded,
    /// which can be a while before the sheet had its turn on screen.
    @State private var photoLinks = SignedPhotoLinks()
    /// A take went in here, so "Later" reads "Done".
    @State private var took = false
    @State private var confirmLeave = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: Theme.spaceSM) {
                    Text(isLastNight ? NightTakes.lastNightHeadline(owner: night.ownerName) : night.headline)
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    // Leave, report or block, as on the night's own page. Left or blocked: it closes.
                    ModerationMenu(target: night.moderationTarget, onBlocked: onLater, confirmLeave: $confirmLeave)
                }
                Text(night.title)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Theme.spaceSM)
                Text(night.detailLine())
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceXS)
                OnFriendsNightLine(owner: night.ownerName) { confirmLeave = true }
                    .padding(.top, Theme.spaceMD)
                // One tap and your take is on the night. "Add your side" below is still your own copy.
                NightTakesPanel(nightId: night.nightId, role: .onNight,
                                hasRanked: YourSide.isRanked(copy: RankedCopies.copy(of: night.nightId), in: MyNightsSnapshot.shared.db),
                                topPadding: Theme.spaceLG,
                                service: takes, meId: meId, onTake: { took = true })
                if !night.stops.isEmpty {
                    ChipFlow {
                        ForEach(Array(night.stops.enumerated()), id: \.offset) { _, stop in
                            Chip(name: stop.name, icon: stop.category.icon, highlight: stop.highlight)
                        }
                    }
                    .padding(.top, Theme.spaceLG)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Stops: " + night.stops.map(\.name).joined(separator: ", "))
                }
                if let line = night.photosLine {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        // Out to the card's edge, so a photo cut there reads as "more to the side".
                        PhotoStrip(urls: photoLinks.links(for: night.photoURLs))
                            .padding(.trailing, -Theme.spaceMD)
                        Text(line)
                            .font(Theme.body).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Theme.spaceMD)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
                    .padding(.top, Theme.spaceLG)
                }
                SidePhotosTeaser(post: night.rankPost, model: side ?? NightAddFinder.shared.start(night.rankPost))
                    .padding(.top, Theme.spaceXL)
                PrimaryButton(title: NightAskRules.wasThere, action: onAddYours)
                    .padding(.top, Theme.spaceMD)
                Button(action: onLater) {
                    Text(took ? "Done" : "Later")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity)
                        .minTapTarget()
                }
                .buttonStyle(.plain)
                .padding(.top, Theme.spaceSM)
            }
            .padding(.horizontal, Theme.spaceXL)
            .padding(.vertical, Theme.spaceXL)
        }
        .background(Theme.background.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .leaveNight(night.nightId, isPresented: $confirmLeave, onLeft: onLater)
        .signedPhotoReload(id: night.nightId) {
            let links = await SupabaseAPI.shared.refreshedPhotoLinks(night.photoURLs)
            if !Task.isCancelled { photoLinks = links }
        }
    }
}

// MARK: - Hooked into RootView

extension View {
    /// "Noah added you to a night", over the signed-in app. `isBusy` is true while something
    /// else is on screen; `onAddYours` opens Edit night or "Rank it too" once the sheet is gone.
    func addedNightSheet(_ presenter: AddedNightPresenter, auth: AuthModel, isBusy: @escaping () -> Bool,
                         onAddYours: @escaping (AddedNight) -> Void) -> some View {
        modifier(AddedNightModifier(presenter: presenter, auth: auth, isBusy: isBusy, onAddYours: onAddYours))
    }
}

private struct AddedNightModifier: ViewModifier {
    @ObservedObject var presenter: AddedNightPresenter
    @ObservedObject var auth: AuthModel
    let isBusy: () -> Bool
    let onAddYours: (AddedNight) -> Void
    /// "Add your side" was tapped: run once the sheet has gone, so the next screen can come up.
    @State private var addYours: AddedNight?

    func body(content: Content) -> some View {
        content
            .task {
                presenter.waitWhileBusy = { [isBusy] in
                    // As a night link waits (RootView.openPendingNight): a moment first, so what
                    // opens with the app is up already, then until nothing else is on screen.
                    repeat {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        if Task.isCancelled { return false }
                    } while isBusy() || UIApplication.shared.applicationState != .active
                    return true
                }
                await handleClaim()
                await presenter.checkTags()
            }
            .onChange(of: auth.claimedNightId) { _, _ in Task { await handleClaim() } }
            .onChange(of: auth.claimedNightNotice) { _, _ in Task { await handleClaim() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await presenter.checkTags() }
            }
            .sheet(item: $presenter.shown, onDismiss: {
                if let night = addYours {
                    addYours = nil
                    onAddYours(night)
                }
            }) { night in
                let isLastNight = presenter.lastNightId == night.nightId
                if LaunchFlags.inviteIsTheNight {
                    InvitedNightView(night: night, kicker: isLastNight ? NightTakes.lastNightHeadline(owner: night.ownerName) : nil,
                                     onWasThere: { addYours = night; presenter.shown = nil },
                                     onClose: { presenter.shown = nil })
                } else {
                    AddedNightSheet(night: night, isLastNight: isLastNight,
                                    onAddYours: { addYours = night; presenter.shown = nil },
                                    onLater: { presenter.shown = nil })
                }
            }
            .onChange(of: presenter.straightOn?.nightId) { _, _ in
                if let night = presenter.straightOn { onAddYours(night) }
            }
            .alert(presenter.fallbackNotice ?? "", isPresented: Binding(
                get: { presenter.fallbackNotice != nil },
                set: { if !$0 { presenter.fallbackNotice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(OverlapUI.claimedNightMessage)
            }
    }

    private func handleClaim() async {
        guard auth.claimedNightId != nil || auth.claimedNightNotice != nil else { return }
        let id = auth.claimedNightId
        let notice = auth.claimedNightNotice
        auth.claimedNightId = nil
        auth.claimedNightNotice = nil
        await presenter.claimed(nightId: id, notice: notice)
    }
}

// MARK: - Screenshots

#if DEBUG
enum AddedNightShots {
    /// `added-night`: the sheet over the feed. `-dark`: dark appearance. `-noshots`: no photos.
    /// `added-last-night`: the same sheet as the morning's prompt.
    static let screens: Set<String> = ["added-night", "added-night-dark", "added-night-noshots",
                                       "added-last-night", "added-last-night-dark",
                                       "invited-night", "invited-night-dark", "invited-gut", "invited-gut-dark",
                                       "signup-first-launch", "signup-invited", "signup-invited-dark",
                                       "signup-apple", "signup-apple-dark",
                                       "signup-apple-form", "signup-apple-form-dark"]

    static let demo = AddedNight(
        nightId: "0de00000-0000-4000-8000-0000000000b1", ownerId: "0de00000-0000-4000-8000-0000000000a1",
        ownerName: "Noah", ownerUsername: "noah", title: "WV Holiday Bar Crawl", date: "2026-12-12",
        people: "Noah, Ben and Jake",
        stops: ["Dante", "Bar Pisellino", "Employees Only"].map {
            LinkedNight.Stop(name: $0, category: .drinks, area: nil, highlight: false, timeMinutes: nil,
                             latitude: nil, longitude: nil, isPrivatePlace: false)
        },
        photoURLs: [])

    static let invited = InvitedNight(from: "Noah", title: "WV Holiday Bar Crawl",
                                      stops: ["Dante", "Bar Pisellino", "Employees Only"])
}

/// The B1 sheet and the C2 sign-up screens, on made-up data.
struct AddedNightShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel

    var body: some View {
        switch name {
        case "signup-first-launch":
            LoginView(auth: auth, startsOn: LoginView.firstMode(hasHadAccount: false))
        case "signup-invited", "signup-invited-dark":
            LoginView(auth: auth, startsOn: .signUp)
                .onAppear {
                    PendingClaimStore().save("0123456789abcdef0123456789abcdef")
                    auth.pendingInviteNight = AddedNightShots.invited
                    auth.pendingInviteCode = "AB12CD"
                }
        case "signup-apple", "signup-apple-dark":
            LoginView(auth: auth, appleSignUp: .madeUp)
        case "signup-apple-form", "signup-apple-form-dark":
            LoginView(auth: auth, appleSignUp: .madeUp, username: "maya.nights")
        case "invited-night", "invited-night-dark":
            InvitedNightView(night: withPhotos, onWasThere: {}, onClose: {})
        case "invited-gut", "invited-gut-dark":
            InvitedNightGutView(title: AddedNightShots.demo.title, date: AddedNightShots.demo.date,
                                photoURL: withPhotos.photoURLs.first, onPick: { _ in })
                .background(LN.bg.ignoresSafeArea())
        default:
            let night = name == "added-night-noshots" ? AddedNightShots.demo : withPhotos
            Theme.background.ignoresSafeArea()
                .sheet(isPresented: .constant(true)) {
                    AddedNightSheet(night: night, isLastNight: name.hasPrefix("added-last-night"),
                                    takes: NightTakeShotScreen.service(mine: nil), meId: { NightTakeShotScreen.me },
                                    side: SidePhotosShotScreen.model(name == "added-night-noshots" ? "side-photos-ask" : "side-photos-found"),
                                    onAddYours: {}, onLater: {})
                }
        }
    }

    /// Six made-up photos, as files (the harness makes no network calls).
    private var withPhotos: AddedNight {
        let colors: [UIColor] = [.systemPink, .systemTeal, .systemIndigo, .systemOrange, .systemGreen, .systemPurple]
        let urls = colors.enumerated().compactMap { i, color -> String? in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("added-night-\(i).jpg")
            let size = CGSize(width: 200, height: 200)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                color.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            guard let data = image.jpegData(compressionQuality: 0.7), (try? data.write(to: url)) != nil else { return nil }
            return url.absoluteString
        }
        let d = AddedNightShots.demo
        return AddedNight(nightId: d.nightId, ownerId: d.ownerId, ownerName: d.ownerName,
                          ownerUsername: d.ownerUsername, title: d.title, date: d.date, people: d.people,
                          stops: d.stops, photoURLs: urls)
    }
}
#endif
