import SwiftUI
import LoreCore

// The night a link opens: lore://night/<id> (docs/night-link.md). The owner, their followers and
// the people tagged see the whole night. Anyone else signed in sees the public version (what the
// public page shows). A private, blocked or deleted night is "not available", never saying why.

/// A night loaded by id, with what the screen shows and what its link is built from.
struct LinkedNight: Equatable {
    struct Stop: Equatable {
        let name: String
        let category: Category
        let area: String?
        let highlight: Bool
        let timeMinutes: Int?
        let latitude: Double?
        let longitude: Double?
        let isPrivatePlace: Bool
        /// When the night's last stop ended. Never on the public version.
        var leftMinutes: Int? = nil
    }

    enum Access: Equatable {
        /// The owner, their followers, and the people tagged: the whole night.
        case full
        /// Anyone else signed in: what the public page shows. No ratings, takes or photos, and
        /// people with private accounts are counted, not named.
        case publicOnly
    }

    let id: String
    let ownerId: String
    let access: Access
    let title: String
    let date: String
    /// "Only me", or a server that didn't say. Either way there is no link to share.
    let isPrivate: Bool
    /// In the night's order.
    let stops: [Stop]
    let owner: NightLink.Person
    /// The people tagged on the night, without its owner, each once.
    let tagged: [NightLink.Person]
    /// The owner's own photo, on the whole night only.
    let ownerPhotoURL: String?

    /// The whole night, from `nights`. `publicIds` (any case) are the accounts known to be public;
    /// everyone else counts as private in the link, so leaving it empty never names anyone there.
    init(night: SBNight, taggedIds: [String], profiles: [String: SBProfile], publicIds: Set<String> = []) {
        let publicIds = Set(publicIds.map { $0.lowercased() })
        func person(_ id: String) -> NightLink.Person {
            let profile = profiles[id.lowercased()]
            return NightLink.Person(id: id, displayName: profile?.displayName, username: profile?.username,
                                    isPrivate: !publicIds.contains(id.lowercased()))
        }
        id = night.id
        ownerId = night.userId
        access = .full
        title = night.title
        date = night.date
        isPrivate = night.visibility != "public"
        stops = (night.stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }.map {
            Stop(name: $0.name, category: Category(rawValue: $0.category) ?? .other, area: $0.area,
                 highlight: $0.highlight, timeMinutes: $0.timeMinutes, latitude: $0.latitude,
                 longitude: $0.longitude, isPrivatePlace: $0.placeKind == "private", leftMinutes: $0.shownLeft)
        }
        owner = person(night.userId)
        ownerPhotoURL = profiles[night.userId.lowercased()]?.avatarUrl
        var seen: Set<String> = [night.userId.lowercased()]
        tagged = taggedIds.filter { seen.insert($0.lowercased()).inserted }.map(person)
    }

    /// The public version, from `public_night`: the title as the link carries it, and stops with
    /// only a name and a time ("A private place" for a private place). Anyone in `blockedIds`
    /// is left out.
    init(publicNight night: SBPublicNight, blockedIds: Set<String>) {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        func person(_ p: SBPublicNight.Person) -> NightLink.Person {
            NightLink.Person(id: p.id, displayName: p.displayName, username: p.username, isPrivate: p.isPrivate)
        }
        let ownerRow = night.people.first { $0.id.lowercased() == night.userId.lowercased() }
        id = night.id
        ownerId = night.userId
        access = .publicOnly
        title = NightLink.publicTitle(night.title, ownerUsername: ownerRow?.username)
        date = night.date
        isPrivate = false
        stops = night.stops.sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }.compactMap {
            (row: SBPublicNight.Stop) -> Stop? in
            let isPrivatePlace = row.placeKind == "private"
            let name = NightLink.publicStopName(row.name, isPrivatePlace: isPrivatePlace)
            guard !name.isEmpty else { return nil }
            return Stop(name: name, category: row.category.flatMap(Category.init(rawValue:)) ?? .other,
                        area: nil, highlight: false, timeMinutes: row.timeMinutes, latitude: nil,
                        longitude: nil, isPrivatePlace: isPrivatePlace)
        }
        owner = ownerRow.map(person)
            ?? NightLink.Person(id: night.userId, displayName: nil, username: nil, isPrivate: true)
        ownerPhotoURL = nil
        var seen: Set<String> = [night.userId.lowercased()]
        tagged = night.people
            .filter { !blocked.contains($0.id.lowercased()) && seen.insert($0.id.lowercased()).inserted }
            .map(person)
    }

    func isOwner(_ userId: String?) -> Bool { userId?.lowercased() == ownerId.lowercased() }

    /// Tagged on someone else's night: only they can take themselves off it.
    func canLeave(viewerId: String?) -> Bool {
        access == .full && NightTakes.role(viewerId: viewerId, ownerId: ownerId, taggedIds: tagged.map(\.id)) == .onNight
    }

    /// Who was there, for the whole night: everyone, the owner as one of them, by first name or
    /// else username. "You" for the person looking.
    func names(viewerId: String?) -> NightLink.People {
        var names: [String] = []
        var others = 0
        for person in [owner] + tagged {
            if person.id.lowercased() == viewerId?.lowercased() {
                names.append("You")
            } else if let name = NightLink.shownName(person) {
                names.append(name)
            } else {
                others += 1
            }
        }
        return NightLink.People(names: names, others: others)
    }

    /// Who was there, as the page's sky says it. The whole night leads with whose it was ("Maya",
    /// "with you, Sam and Leo"). The public version is one line, "With Maya, Leo and 1 other": it
    /// never says whose night it was, so `who` is empty there (and for an owner with no name).
    func whoLine(viewerId: String?, blockedIds: Set<String>) -> (who: String, with: String?) {
        guard access == .full else {
            return (who: "", with: NightLink.withLine(publicPeople(blockedIds: blockedIds)))
        }
        guard let lead = isOwner(viewerId) ? "You" : NightLink.shownName(owner) else {
            return (who: "", with: NightLink.withLine(names(viewerId: viewerId)))
        }
        var rest: [String] = []
        var others = 0
        for person in tagged {
            if person.id.lowercased() == viewerId?.lowercased() {
                rest.append("you")
            } else if let name = NightLink.shownName(person) {
                rest.append(name)
            } else {
                others += 1
            }
        }
        let list = NightLink.list(NightLink.People(names: rest, others: others))
        return (who: lead, with: list.map { "with " + $0 })
    }

    /// "Fri, Dec 11 · East Village": the line over the name. The public version has no areas.
    var dateLine: String {
        let open = stops.filter { !$0.isPrivatePlace }
        return NightSkyV4Words.dateLine(nightDate: date, dateLabel: formatShareCardDate(date),
                                        area: access == .full ? NightSkyV4Words.area(open.map(\.area)) : nil,
                                        posted: nil)
    }

    /// Where and when the night's sky is. Nil for the calm one: always on the public version, which
    /// isn't told where the night was.
    var skyMoment: NightSkyMoment? {
        guard access == .full else { return nil }
        return NightSkyV4Words.linkedMoment(nightDate: date, stops: stops.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude,
             isPrivate: $0.isPrivatePlace)
        })
    }

    /// The stops as the page's timeline has them.
    var stopRows: [NightSkyV4Stop] {
        NightSkyV4Stops.rows(places: stops.map {
            (name: $0.name, minutes: $0.timeMinutes, highlight: $0.highlight, area: $0.area,
             subtype: $0.isPrivatePlace ? PrivatePlace.subtype : nil)
        }, lastLeft: stops.last?.leftMinutes)
    }

    /// Who was there, for the public version: public accounts named, private ones counted.
    func publicPeople(blockedIds: Set<String>) -> NightLink.People {
        NightLink.publicPeople([owner] + tagged, blockedIds: blockedIds)
    }

    /// The link to send, or nil when there isn't one: only the owner shares a night, and never a
    /// private one.
    func shareURL(viewerId: String?, blockedIds: Set<String>) -> URL? {
        guard access == .full, isOwner(viewerId) else { return nil }
        return NightLink.url(for: NightLink.Night(
            id: id, title: title, date: date, isPrivate: isPrivate, ownerUsername: owner.username,
            people: [owner] + tagged,
            stops: stops.map {
                NightLink.Stop(name: $0.name, timeMinutes: $0.timeMinutes, latitude: $0.latitude,
                               longitude: $0.longitude, isPrivatePlace: $0.isPrivatePlace)
            }), blockedIds: blockedIds)
    }
}

/// Loads the night and makes its link. The server call is passed in, so tests run offline.
@MainActor
final class NightViewModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(LinkedNight)
        /// Private, blocked, deleted, not followed or never there: one state, on purpose.
        case notAvailable
        /// The viewer's own night came back empty: only its owner can delete it, so this tells
        /// nobody anything they don't know. Everyone else gets `notAvailable`.
        case deleted
        /// The request didn't get an answer. The same for every night, so it gives nothing away.
        case failed
    }

    @Published private(set) var state: State
    @Published private(set) var sharing = false
    @Published private(set) var shareError: String?
    /// The public version's Follow button, for the night's owner.
    @Published private(set) var followState: FollowState = .none
    @Published private(set) var followBusy = false
    @Published private(set) var followError: String?

    /// The invite loop: "Ask Noah to add you", for someone who opened the owner's share link.
    @Published private(set) var asked = false
    @Published private(set) var askBusy = false
    @Published private(set) var askFailure: String?

    let nightId: String
    /// The share token the link carried (`s`), or nil. Only with it can someone ask.
    let shareToken: String?
    private let fetch: (String) async throws -> LinkedNight?
    private let follow: (String) async throws -> FollowState
    private let askService: NightAskService

    init(nightId: String, state: State = .loading, shareToken: String? = nil,
         fetch: @escaping (String) async throws -> LinkedNight? = {
             try await SupabaseAPI.shared.fetchLinkedNight(id: $0)
         },
         follow: @escaping (String) async throws -> FollowState = {
             try await SupabaseAPI.shared.follow($0)
         },
         askService: NightAskService = LiveNightAskService(),
         asked: Bool = false) {
        self.nightId = nightId
        self.state = state
        self.shareToken = shareToken.flatMap(Invite.normalizedClaimToken)
        self.fetch = fetch
        self.follow = follow
        self.askService = askService
        self.asked = asked
    }

    /// Where the viewer stands: their own night, on it, or one ask away.
    func askState(viewerId: String?) -> NightAskRules.ViewerState {
        guard case .loaded(let night) = state else { return .nothing }
        return NightAskRules.viewerState(viewerId: viewerId, ownerId: night.ownerId,
                                         taggedIds: Set(night.tagged.map(\.id)), shareToken: shareToken, asked: asked)
    }

    /// Asks once. Whatever the owner later does, this side only ever reads "Asked Noah.".
    func askToBeAdded() async {
        guard let shareToken, !askBusy, !asked else { return }
        askBusy = true
        askFailure = nil
        defer { askBusy = false }
        let result: NightAskRules.AskResult
        do {
            result = try await askService.ask(shareToken: shareToken)
        } catch {
            askFailure = "Couldn't ask. Try again."
            return
        }
        switch result {
        case .asked:
            asked = true
        case .onNight:
            // Tagged already: the whole night is theirs.
            if let fresh = try? await fetch(nightId) {
                state = .loaded(fresh)
            } else {
                askFailure = "Couldn't load the night. Try again."
            }
        case .own:
            break
        case .expired, .invalid:
            askFailure = NightAskRules.askFailure(result)
        }
    }

    /// Follow from the public version. Once it's a follow (not a request), the night loads again:
    /// a follower sees the whole night. If that reload doesn't answer, the public version stays.
    func followOwner() async {
        guard case .loaded(let night) = state, night.access == .publicOnly, !followBusy,
              followState == .none else { return }
        followBusy = true
        followError = nil
        defer { followBusy = false }
        do {
            followState = try await follow(night.ownerId)
        } catch {
            followError = followFailureMessage(error)
            return
        }
        guard followState == .following, let fresh = try? await fetch(nightId) else { return }
        state = .loaded(fresh)
    }

    func load() async {
        state = .loading
        do {
            state = try await fetch(nightId).map(State.loaded) ?? .notAvailable
        } catch {
            state = .failed
        }
    }

    /// The link, from the night as it is now: it may have gone private, or someone on it may have
    /// blocked its owner, since the screen loaded.
    func makeShareURL(viewerId: String?, blockedIds: Set<String>) async -> URL? {
        guard !sharing else { return nil }
        sharing = true
        shareError = nil
        defer { sharing = false }
        let found: LinkedNight?
        do {
            found = try await fetch(nightId)
        } catch {
            shareError = "Couldn't make the link. Try again."
            return nil
        }
        // Deleted since the screen loaded: trying again wouldn't bring it back. Its owner is told
        // so; anyone else sees the same screen as any night they can't see.
        guard let fresh = found else {
            if case .loaded(let before) = state, before.isOwner(viewerId) {
                state = .deleted
            } else {
                state = .notAvailable
            }
            return nil
        }
        state = .loaded(fresh)
        let url = fresh.shareURL(viewerId: viewerId, blockedIds: blockedIds)
        if url == nil { shareError = "This night is private, so it can't be shared." }
        return url
    }

    /// Blocking the night's owner from its menu: the night is gone for them from here on.
    func ownerBlocked() { state = .notAvailable }
}

struct NightView: View {
    @StateObject private var model: NightViewModel
    private let viewerId: String?
    @State private var shareLink: IdentifiableStr?
    /// The night as a plan of yours, over the page.
    @State private var trying: WeekDraft?
    @State private var confirmLeave = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// One message for every night that can't be shown. It must never say, or hint, why.
    static let notAvailableMessage = "This night isn't available. Ask your friend to tell you about it."
    /// Only ever shown to the night's owner.
    static let deletedMessage = "You deleted this night."
    /// The Try again button under it says what to do.
    static let failedMessage = "Couldn't load this night."
    /// Above Share link: what the link shows.
    static let shareNote = "Anyone with the link can see the title, date, stops, times and map, "
        + "and who was there. People with private accounts are counted, not named."

    init(nightId: String, shareToken: String? = nil) {
        self.init(model: NightViewModel(nightId: nightId, shareToken: shareToken), viewerId: SupabaseAPI.shared.userId)
    }

    /// Tests and screenshots pass their own.
    init(model: @autoclosure @escaping () -> NightViewModel, viewerId: String?) {
        _model = StateObject(wrappedValue: model())
        self.viewerId = viewerId
    }

    var body: some View {
        NightSkyPageFrame(title: barTitle, onClose: { dismiss() }) {
            menu
        } content: { safeTop in
            page(safeTop: safeTop)
        }
        .loaderFades(model.state == .loading)
        .background(Theme.background.ignoresSafeArea())
        .task { if model.state == .loading { await model.load() } }
        .onChange(of: model.state, initial: true) { _, state in
            if case .loaded(let night) = state { AddedNightStore().openedOnItsPage(night, userId: viewerId) }
        }
        .sheet(item: $shareLink) { link in
            ShareSheet(items: [URL(string: link.value) ?? link.value])
        }
        .modifier(TryNightChrome(draft: $trying))
        .leaveNight(model.nightId, isPresented: $confirmLeave) { dismiss() }
    }

    /// The name in the top bar once the page's own has scrolled under it.
    private var barTitle: String {
        if case .loaded(let night) = model.state { return night.title }
        return "Night"
    }

    /// Leave (when you're tagged on it), report or block, across from Close. Nothing on your own night. No name passed: this screen
    /// shows first names only, so the menu says "this account", not the @username.
    @ViewBuilder private var menu: some View {
        if case .loaded(let night) = model.state {
            ModerationMenu(target: .night(id: night.id, ownerId: night.ownerId, ownerName: ""), onGlass: true,
                           onBlocked: { model.ownerBlocked() },
                           confirmLeave: night.canLeave(viewerId: viewerId) ? $confirmLeave : nil)
        }
    }

    @ViewBuilder private func page(safeTop: CGFloat) -> some View {
        switch model.state {
        case .loading:
            NightPageLoading(safeTop: safeTop)
        case .loaded(let night):
            loaded(night, safeTop: safeTop)
        case .notAvailable:
            message(Self.notAvailableMessage, safeTop: safeTop)
        case .deleted:
            message(Self.deletedMessage, safeTop: safeTop)
        case .failed:
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                message(Self.failedMessage, safeTop: safeTop)
                TextLinkButton(title: "Try again") { Task { await model.load() } }
                    .padding(.horizontal, FeedNightSkyPage.textEdge)
            }
        }
    }

    /// A few words on the calm sky, where a night's name would be.
    private func message(_ text: String, safeTop: CGFloat) -> some View {
        let size = Theme.scaledSize(CGFloat(NightSkyV4Layout.cardTitleSize), relativeTo: .title2, at: typeSize)
        return NightSkyPageBlock(sky: .calm, safeTop: safeTop, drift: nil) {
            Text(text)
                .font(NightSkyType.title(size))
                .foregroundColor(skyInk(NightSkyInk.title))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .onNightSky(lineHeight: NightSkyType.titleLineHeight(size))
                .tracksNightTitle()
                .padding(.horizontal, 8)
                .padding(.top, 20)
        }
    }

    private func loaded(_ night: LinkedNight, safeTop: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(night, safeTop: safeTop)
            if night.access == .full {
                // Tagged: your take in one tap, before any scrolling. Your own: your friends'.
                NightTakesPanel(nightId: night.id,
                                role: NightTakes.role(viewerId: viewerId, ownerId: night.ownerId,
                                                      taggedIds: night.tagged.map(\.id)),
                                hasRanked: YourSide.isRanked(copy: RankedCopies.copy(of: night.id), in: MyNightsSnapshot.shared.db),
                                topPadding: Theme.spaceLG)
                    .padding(.horizontal, FeedNightSkyPage.cardEdge)
                if night.canLeave(viewerId: viewerId) {
                    OnFriendsNightLine(owner: NightLink.shownName(night.owner)) { confirmLeave = true }
                        .padding(.horizontal, FeedNightSkyPage.textEdge)
                        .padding(.top, Theme.spaceLG)
                }
                tryButton(night)
                    .padding(.horizontal, FeedNightSkyPage.cardEdge)
                    .padding(.top, Theme.spaceLG)
            }
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                stops(night)
                NightLinkAsk(model: model, viewerId: viewerId)
                    .padding(.horizontal, Self.underEdge)
                Group {
                    switch night.access {
                    case .full: share(night)
                    // What the public page shows, nothing more: no ratings, takes or photos.
                    case .publicOnly: followOwner(night)
                    }
                }
                .padding(.horizontal, Self.underEdge)
            }
            .padding(.horizontal, FeedNightSkyPage.cardEdge)
            .padding(.top, Theme.spaceXL)
        }
        .padding(.bottom, Theme.spaceXL * 2)
    }

    /// From the stops card's edge in to the page's text edge.
    private static let underEdge = FeedNightSkyPage.textEdge - FeedNightSkyPage.cardEdge

    /// The date, the name and who was there on the night's sky, or on the calm one.
    private func header(_ night: LinkedNight, safeTop: CGFloat) -> some View {
        let moment = night.skyMoment
        let sky = moment.map(NightSkyCache.sky) ?? .calm
        let line = night.whoLine(viewerId: viewerId, blockedIds: SupabaseAPI.shared.blockedIds)
        let face = line.who.isEmpty ? nil : NightCardFace(key: night.ownerId, name: line.who, photoURL: night.ownerPhotoURL)
        return NightSkyPageBlock(sky: sky, safeTop: safeTop, drift: night.id) {
            NightSkyV4WordsView(dateLine: night.dateLine, title: night.title, score: nil, face: face,
                                who: line.who, with: line.with, ownerRef: nil,
                                skySpoken: moment.map { NightSkyV4Words.skySpoken(sky, moment: $0) } ?? "",
                                style: .page, nightId: night.isOwner(viewerId) ? night.id : nil)
                .tracksNightTitle()
                .padding(.horizontal, 8)
                .padding(.top, 20)
        }
    }

    /// A friend's night to try: its stops as a plan of yours.
    @ViewBuilder private func tryButton(_ night: LinkedNight) -> some View {
        if !night.isOwner(viewerId), let plan = night.plan {
            TryNightButton {
                let draft = WeekDraft.trying(plan)
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { trying = draft }
            }
            .onAppear { ExploreLeadStore.shared.opened(night.id) }
        }
    }

    @ViewBuilder private func stops(_ night: LinkedNight) -> some View {
        let rows = night.stopRows
        if rows.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                FaceliftSectionLabel(title: NightSkyV4Words.stopsTitle)
                Text("No stops on this night.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Self.underEdge)
        } else {
            FeedNightSkyStops(rows: rows, opensMaps: night.access == .full)
        }
    }

    /// The public version's Follow button. Named only when the account is public. It doesn't
    /// call them the owner.
    @ViewBuilder private func followOwner(_ night: LinkedNight) -> some View {
        // While they can ask to be added, that's the page's one button.
        if !night.isOwner(viewerId), !(LaunchFlags.inviteIsTheNight && model.askState(viewerId: viewerId) == .canAsk) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                if let error = model.followError {
                    Text(error)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: Self.followTitle(night.owner, state: model.followState),
                              disabled: model.followBusy || model.followState != .none) {
                    FaceliftHaptics.answer()
                    Task { await model.followOwner() }
                }
            }
            .failureHaptic(model.followError)
        }
    }

    /// "Follow Maya", "Requested" or "Following". Just "Follow" for a private account.
    static func followTitle(_ owner: NightLink.Person, state: FollowState) -> String {
        switch state {
        case .requested: return "Requested"
        case .following: return "Following"
        case .none:
            guard !owner.isPrivate, let name = NightLink.shownName(owner) else { return "Follow" }
            return "Follow \(name)"
        }
    }

    @ViewBuilder private func share(_ night: LinkedNight) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let error = model.shareError {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if night.shareURL(viewerId: viewerId, blockedIds: []) != nil {
                Text(Self.shareNote)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: model.sharing ? "Making the link…" : "Share link", disabled: model.sharing) {
                    FaceliftHaptics.answer()
                    Task {
                        let url = await model.makeShareURL(viewerId: viewerId,
                                                           blockedIds: SupabaseAPI.shared.blockedIds)
                        if let url { shareLink = IdentifiableStr(value: url.absoluteString) }
                    }
                }
            }
        }
    }
}

/// "Were you here? Ask Noah to add you": only from the owner's share link, and only for
/// someone not on the night. Nothing about them shows on it until the owner adds them.
struct NightLinkAsk: View {
    @ObservedObject var model: NightViewModel
    let viewerId: String?

    var body: some View {
        if case .loaded(let night) = model.state {
            NightAskCard(ownerName: night.owner.isPrivate ? nil : NightLink.shownName(night.owner),
                         ownerId: night.ownerId, state: model.askState(viewerId: viewerId), busy: model.askBusy,
                         failure: model.askFailure) {
                FaceliftHaptics.answer()
                Task { await model.askToBeAdded() }
            }
            .failureHaptic(model.askFailure)
        }
    }
}

/// A night's page while the night comes: the calm sky and the loader.
private struct NightPageLoading: View {
    let safeTop: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            NightSkyPageBlock(sky: .calm, safeTop: safeTop, drift: nil) { EmptyView() }
            ScreenLoading(screen: .night, padding: 50)
                .padding(.horizontal, FeedNightSkyPage.textEdge)
        }
    }
}

/// A stop's name, and the star when it's the highlight. The star rides in the same text as the
/// name, so at the largest sizes it wraps after the name instead of taking width from it and
/// breaking a one-word name mid-word.
struct NightStopName: View {
    let name: String
    let highlight: Bool
    var font: Font = Theme.body

    var body: some View {
        (Text(name).fontWeight(.semibold).foregroundColor(Theme.text)
            + (highlight
                ? Text("  ") + Text(Image(systemName: "star.fill")).font(Theme.caption)
                    .foregroundColor(Theme.accent).accessibilityLabel("Highlight")
                : Text("")))
            .font(font)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The full night

/// A night opened by its id: a link, a push, or a row in Activity. Yours is its own page, one you
/// may read in full (its owner's follower, or tagged on it) is the page the feed opens, and anyone
/// else gets `NightView`'s public version. `NightView` loads it, so what a night says when it's
/// gone, private or offline is the same as ever.
struct OpenedNightPage: View {
    enum Page: Equatable {
        case own(String), full, plain
        /// A link to a night they're on and haven't ranked: the night with "I was there".
        case invited
    }

    @StateObject private var link: NightViewModel
    @ObservedObject private var model: AppModel
    @ObservedObject private var blocks = BlockList.shared
    private let viewerId: String?
    private let fromLink: Bool
    /// The night's photos, for the page with one button.
    @State private var invitedPhotos: [String] = []
    @ObservedObject private var copies = RankedCopiesObserver.shared
    /// Kept once found, so deleting the night there doesn't swap the page while it closes.
    @State private var ownId: String?
    @Environment(\.dismiss) private var dismiss

    init(nightId: String, shareToken: String? = nil, model: AppModel, fromLink: Bool = false) {
        self.init(link: NightViewModel(nightId: nightId, shareToken: shareToken), nightId: nightId, model: model,
                  viewerId: SupabaseAPI.shared.userId, fromLink: fromLink)
    }

    /// Tests pass their own.
    init(link: @autoclosure @escaping () -> NightViewModel, nightId: String, model: AppModel, viewerId: String?,
         fromLink: Bool = false) {
        self.fromLink = fromLink
        _link = StateObject(wrappedValue: link())
        _model = ObservedObject(wrappedValue: model)
        self.viewerId = viewerId
        _ownId = State(initialValue: model.db.ownNightId(nightId))
    }

    /// Which page a night gets. Only a night the server gave in full leaves the plain one.
    /// `fromLink`: a link opened it. `ranked`: they have their own side of it.
    static func page(ownId: String?, state: NightViewModel.State, viewerId: String?, fromLink: Bool = false,
                     ranked: Bool = false, oneButton: Bool = LaunchFlags.inviteIsTheNight) -> Page {
        if let ownId { return .own(ownId) }
        // Your own before your nights have loaded: plain, until it's found among them.
        guard case .loaded(let night) = state, night.access == .full, !night.isOwner(viewerId) else { return .plain }
        if oneButton, fromLink, !ranked, night.canLeave(viewerId: viewerId) { return .invited }
        return .full
    }

    private var ranked: Bool {
        YourSide.isRanked(copy: RankedCopies.copy(of: link.nightId), in: MyNightsSnapshot.shared.db)
    }

    @ViewBuilder private var invited: some View {
        if case .loaded(let night) = link.state,
           let shown = AddedNight(night: night, viewerId: viewerId, photoURLs: invitedPhotos) {
            InvitedNightView(night: shown, onWasThere: { RankTooRouter.shared.request = shown.rankPost }, onClose: { dismiss() })
                .task(id: night.id) {
                    let found = (try? await AddedNightLoader.livePhotos(nightId: night.id, ownerId: night.ownerId)) ?? []
                    if !Task.isCancelled { arriveCalmly { invitedPhotos = found } }
                }
                // Ranking comes up from the root view, so the page makes way for it.
                .onReceive(RankTooRouter.shared.$request) { if $0 != nil { dismiss() } }
        }
    }

    var body: some View {
        Group {
            switch Self.page(ownId: ownId, state: link.state, viewerId: viewerId, fromLink: fromLink, ranked: ranked) {
            case .invited:
                invited
            case .own(let id):
                NightRecapView(eveningId: id, model: model,
                               isPresented: Binding(get: { true }, set: { if !$0 { dismiss() } }))
            case .full:
                FriendNightPage(nightId: link.nightId, link: link)
            case .plain:
                NightView(model: link, viewerId: viewerId)
            }
        }
        .onChange(of: model.db.ownNightId(link.nightId)) { _, found in
            if ownId == nil { ownId = found }
        }
        // Here too: `NightView` is gone from the screen as soon as a full night is in.
        .onChange(of: link.state, initial: true) { _, state in
            if case .loaded(let night) = state { AddedNightStore().openedOnItsPage(night, userId: viewerId) }
        }
        // Blocking its owner, from the page or their profile: the night is gone for you.
        .onChange(of: blocks.ids) { _, _ in
            if case .loaded(let night) = link.state, blocks.contains(night.ownerId) { link.ownerBlocked() }
        }
    }
}

/// A friend's night opened from their profile, your nights together or a place: the page the feed
/// opens, with its photos, map, comments and likes. `NightView` alone never had the photos (it was
/// made for shared links), so it's only the fallback here: a night you can't read in full, one with
/// no date, or a load that failed.
struct FriendNightPage: View {
    let nightId: String
    /// The link it was opened from (`OpenedNightPage`), for "Ask Noah to add you". Nil: not from one.
    private let link: NightViewModel?
    /// A like or a comment made on the page, for the list it was opened from.
    var onChange: (FeedPost) -> Void = { _ in }
    @State private var post: FeedPost?
    @State private var plain = false
    @Environment(\.nightScoresVisible) private var showScores
    @Environment(\.dismiss) private var dismiss

    /// `loaded`: the night, when the screen it opens from has it already.
    init(nightId: String, loaded: FeedPost? = nil, link: NightViewModel? = nil,
         onChange: @escaping (FeedPost) -> Void = { _ in }) {
        self.nightId = nightId
        self.link = link
        self.onChange = onChange
        _post = State(initialValue: loaded.flatMap { FeedPostCard.skyMoment($0) == nil ? nil : $0 })
    }

    var body: some View {
        Group {
            if let shown = post, let moment = FeedPostCard.skyMoment(shown) {
                FeedNightSkyPage(post: Binding(get: { post ?? shown }, set: { post = $0; onChange($0) }),
                                 showScore: showScores, moment: moment, style: .zoom, link: link,
                                 onClose: { dismiss() })
            } else if plain, let link {
                NightView(model: link, viewerId: SupabaseAPI.shared.userId)
            } else if plain {
                NightView(nightId: nightId)
            } else {
                loading
            }
        }
        .task { await load() }
    }

    /// The same page `NightView` loads on, so a link's night doesn't change loaders halfway.
    private var loading: some View {
        NightSkyPageFrame(title: "Night", onClose: { dismiss() }) {
            EmptyView()
        } content: { safeTop in
            NightPageLoading(safeTop: safeTop)
        }
        .background(Theme.background.ignoresSafeArea())
    }

    private func load() async {
        guard post == nil, !plain else { return }
        guard let night = try? await SupabaseAPI.shared.fetchFeedNight(id: nightId) else {
            if !Task.isCancelled { plain = true }
            return
        }
        var found = night.toFeedPost()
        guard FeedPostCard.skyMoment(found) != nil else { plain = true; return }
        if let social = (try? await SupabaseAPI.shared.fetchNightSocial(nightIds: [nightId]))?.first {
            found.likes = social.likeCount
            found.comments = social.commentCount
            found.likedByMe = social.likedByMe
        }
        guard !Task.isCancelled else { return }
        post = found
    }
}
