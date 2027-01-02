import SwiftUI
import UIKit
import LoreCore

/// The night page (round 3, simple): one of your nights as a memory. Opened by tapping a night.
///
/// Top to bottom: the cover photo, the title (serif) with one grey meta line, the people line
/// ("You, Sam, Ben and Maya") with its faces and, when everyone has ranked it, one verdict line,
/// then the route, the photos three across, and the comments. One accent button (Share). Every
/// other action sits in the one •••: Edit night, Set cover, Re-rank.
/// Tap the thing: the cover and each photo open the photo pager (Set as cover is in it too), a
/// stop opens Maps, the people line opens who ranked what. Mockup:
/// cards-v2/round3/night-before-after.png.
struct NightRecapView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    /// DEBUG screenshots only: made-up photos, people, ranks and comments. Nothing loads.
    let fixture: NightPageFixture?
    /// The photo on the card that was tapped, shown until the server says which photos the night has.
    private let openingPhoto: String?
    /// It has: `openingPhoto` is done with, even when the night has none.
    @State private var photosKnown = false

    /// The share card's photos: each stop's in timeline order, then the night's others.
    @State private var sharePhotoURLs: [String] = []
    /// The stop each of `sharePhotoURLs` was taken at, as an index into `orderedStops`.
    /// (Not named `sharePhotoStops`: that would hide LoreCore's function of that name.)
    @State private var cardPhotoStops: [String: Int] = [:]
    /// The night's cover among `sharePhotoURLs`: the card's Main to start with.
    @State private var shareCoverURL: String? = nil
    /// Saves the share card's Main as this night's cover.
    @State private var shareCover: NightCoverControl? = nil
    /// Leave your friend's night and Delete night, from the •••.
    @State private var confirmLeave = false
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var deleteError: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var covers = NightCoverStore.shared
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Every saved photo of the night with its id and stop, oldest first (urls ready to show).
    @State private var photoRefs: [NightPhotoRef] = []
    /// The others' photos of the same shared night, signed: the tapped card's, then the server's. Kept apart from `photoRefs`: nothing on this
    /// page can set one as the cover, delete it or put it on your share card.
    @State private var friendPhotos: [String] = []
    /// Who reacted: their stars in the night's sky. Asked for again when the page opens.
    @State private var reactions: [NightReaction]
    @State private var reactionsRead = false
    @State private var pick = StarPick()
    /// The ones you took off, by their path: gone at once, and back if the server didn't.
    @State private var takenOff: Set<String> = []
    @State private var takeOffFailed = false
    /// On your copy of a friend's night: yours on their way to it.
    @ObservedObject private var myPhotos = FriendNightPhotos.shared
    /// `stops.id` of the starred stops, for the default cover.
    @State private var starredStopIds: [String] = []
    /// Lowercased `stops.id` → this phone's venue id, so the share card knows each photo's stop.
    @State private var venueForStop: [String: String] = [:]
    @State private var showShareCard = false
    /// The night's photos have been asked for once, so the share card has the ones there are.
    @State private var photosTried = false
    /// Share is waiting for them, and its button says so.
    @State private var openingShareCard = false
    @State private var showCompare = false
    @ObservedObject private var ownPhoto = OwnPhoto.shared
    @State private var pickingOwnPhoto = false
    @State private var showRerank = false
    @State private var showComments = false
    @State private var editing: EditNightOpen? = nil
    @State private var pager: PhotoPage? = nil
    @State private var pickingTop = false
    /// The stop whose people are being changed.
    @State private var choosing: String?
    /// The stop picked in the route and shown on the map.
    @State private var pickedStop: String?
    /// How you and the friends who were there ranked it (`compare_night`). Empty until loaded,
    /// and when nobody else was tagged.
    @State private var sides: [CompareSide] = []
    /// The stop the people on the night agree on, from what they already gave.
    @State private var favorite: NightFavorite?
    @State private var comments: [SBNightComment] = []
    /// The comments sheet works on a feed post; this one stands for this night.
    @State private var commentsPost: FeedPost
    /// The comments couldn't be loaded, so none on screen doesn't mean there are none.
    @State private var commentsFailed = false
    /// Redraws "who ranked what" when the copies cache changes (your nights finish loading).
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    /// Only me: while it is on, or switching, everything that would send this night is gone.
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @State private var onlyMe: OnlyMeRequest?
    /// The friend's night you left, if this one was your copy of it: offers the way back.
    @ObservedObject private var leftNights = LeftNightsStore.shared
    /// The night's tags from the server. `model.db.nightTags` only has tags added on this
    /// phone since launch, so a tagged night loaded from the server needs these.
    @State private var tagFetch: NightTagFetch = .idle
    /// The server's tags have been asked for, so E1's row knows who is on the night.
    @State private var tagsChecked = false
    /// "Everyone else shared this night. Make yours public?" on your private copy.
    @StateObject private var nudge: ShareNudgeModel
    /// Overlapping nights (flag on): friends' linked copies of this night. Nil keeps the page as today.
    @StateObject private var shared: SharedNightModel
    /// "I was there" on the shared route, and what it added while this page is open.
    @StateObject private var wereThere: RouteWereYouThereModel
    /// PR screenshots only: the shared night is already loaded (on a fake service) and the page is
    /// drawn with the flag on, whatever it is set to. Nil everywhere else.
    private let sharedPreview: Bool
    /// "Share this night" from the profile's #1 card: the share card opens once the page is up.
    private let opensShareCard: Bool
    /// The top bar's chrome, worked out from the big title's frame (`NightHeaderChrome`). Only the
    /// answer is kept, not the frame: the frame changes on every scrolled frame, and storing it
    /// redrew the whole page each time. The bar starts clear, as if the title were far below it.
    @State private var headerChrome = NightHeaderChrome.state(titleMinY: 10_000, titleMaxY: 10_000, barBottom: 0)
    @Environment(\.colorScheme) private var colorScheme
    /// Hall of Fame: your mark (the orb by the title), the friends who put their side of this
    /// night in theirs, "Send to Ben and Jake", and Make room when the year is full.
    @ObservedObject private var hallOfFame = HallOfFameStore.shared
    @State private var hallOfFamePeople: [HallOfFamePerson] = []
    @State private var hallOfFameSend: HallOfFameSendRequest?
    @State private var hallOfFameSwap: HallOfFameSwapRequest?
    /// Put in your Hall of Fame on this page: its orb flies onto the photo.
    @State private var hallOfFameMarkedHere = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    /// Reduce Motion for the rank chip's shimmer (`faceliftReduceMotion` overrides it in tests).
    private var reduceMotion: Bool { reduceOverride ?? systemReduceMotion }
    /// The sky over the night: the page's top safe area, so the sky can run up under it.
    @State private var skyTopInset: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var skyDateSize: CGFloat = 12
    @ScaledMetric(relativeTo: .title) private var skyScoreSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption2) private var skyCaptionSize: CGFloat = 10.5
    @ScaledMetric(relativeTo: .subheadline) private var skyPeopleSize: CGFloat = 14.5

    init(eveningId: String, model: AppModel, isPresented: Binding<Bool>, fixture: NightPageFixture? = nil,
         sharedPreview: SharedNightModel? = nil, opensShareCard: Bool = false,
         wereThere: RouteWereYouThereModel? = nil, openingPhoto: String? = nil, friendPhotos: [String] = [],
         reactions: [NightReaction] = []) {
        self.eveningId = eveningId
        _friendPhotos = State(initialValue: friendPhotos)
        _reactions = State(initialValue: reactions)
        self.openingPhoto = openingPhoto
        self.opensShareCard = opensShareCard
        self._model = ObservedObject(wrappedValue: model)
        self._isPresented = isPresented
        self.fixture = fixture
        _nudge = StateObject(wrappedValue: ShareNudgeModel(nightId: eveningId))
        _shared = StateObject(wrappedValue: sharedPreview ?? SharedNightModel())
        _wereThere = StateObject(wrappedValue: wereThere ?? RouteWereYouThereModel())
        self.sharedPreview = sharedPreview != nil
        let ev = model.db.evenings[eveningId]
        _commentsPost = State(initialValue: FeedPost(
            id: eveningId, who: "you", initials: "", when: "", dateLabel: ev.map { formatDateLabel($0.date) },
            title: ev?.title ?? "",
            person: ev?.person ?? "", score: 0, stops: [], rankContext: "", comments: 0,
            ownerId: SupabaseAPI.shared.userId, nightDate: ev?.date, nightId: eveningId))
        if let fixture {
            _hallOfFamePeople = State(initialValue: fixture.hallOfFamePeople)
            _photoRefs = State(initialValue: fixture.photos)
            _sides = State(initialValue: fixture.sides)
            _favorite = State(initialValue: fixture.favorite)
            _comments = State(initialValue: fixture.comments)
        }
    }

    private var ev: Evening? { model.db.evenings[eveningId] }
    private var onServer: Bool { isServerUUID(eveningId) }
    private var hidesSharing: Bool { visibility.hidesSharing(eveningId) }

    /// `LaunchFlags.overlappingNights`, or on for a screenshot preview.
    private var overlapOn: Bool { sharedPreview || LaunchFlags.overlappingNights }

    /// Overlapping nights (flag on): the linked shared night, when there is one to show, with your
    /// own stops as they are on this phone now.
    private var sharedDisplay: SharedNightDisplay? {
        guard !hidesSharing, OverlapUI.showsSharedSection(shared.display, flag: overlapOn) else { return nil }
        guard let route = wereThere.route(shared.display, mine: orderedStops) else { return nil }
        // Changed on this phone since the server was asked.
        return placesNow?.route(route) ?? route
    }

    /// Who was at each of your stops, on your night and the ones linked to it. Once those have been asked for.
    private var placesNow: NightPlaces? {
        guard fixture == nil, shared.isReady else { return nil }
        return model.nightPlaces(eveningId, fetch: tagFetch, linked: overlapOn ? shared.display : nil, said: shared.said)
    }

    /// What the shared route's rows can do: your own saved night, signed in.
    @MainActor
    private func routeActions(_ display: SharedNightDisplay) -> SharedRouteActions {
        let mine = orderedStops
        let canSave = onServer && !deleting && (sharedPreview || SupabaseAPI.shared.userId != nil)
        return SharedRouteActions(
            keepsFaces: !wereThere.added.isEmpty,
            offers: { RouteWereYouThere.offers($0, on: display, mine: mine, canSave: canSave) },
            justAdded: { wereThere.justAdded($0) },
            canUndo: { wereThere.canUndo($0, in: model.db) },
            failure: { wereThere.failures[$0.id] },
            add: { wereThere.add($0, on: display, nightId: eveningId, app: model) },
            edit: { stop in
                guard let id = stop.myStopId else { return }
                editing = EditNightOpen(focus: .stop(id))
            },
            undo: { wereThere.undo($0, nightId: eveningId, app: model) },
            onMap: { row in
                guard let stop = mine.first(where: { $0.id == row.myStopId }), NightRouteMapCard.shows(stop) else { return nil }
                return (isOn: pickedStop == stop.id, toggle: { pick(stop) })
            },
            onFaces: { row in
                guard let id = row.myStopId, let stop = mine.first(where: { $0.id.lowercased() == id.lowercased() }),
                      placesNow?.there[stop.id] != nil else { return nil }
                return { choosing = stop.id }
            })
    }

    /// A tap on a stop: on the map, or back to the whole route.
    private func pick(_ stop: Venue) { pickedStop = pickedStop == stop.id ? nil : stop.id }

    /// The evening this night is about, so a New Year's Eve logged at 2 AM (dated Jan 1) still
    /// compares as "Our NYE, ranked".
    private var compareNightDate: String? {
        ev.map { nightOfDate($0.date, loggedAt: $0.loggedAt, calendar: .current) }
    }

    private var orderedStops: [Venue] {
        let venues = (ev?.stopIds ?? []).compactMap { model.db.items[$0] }
        return venues.sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }

    /// What the page shows: yours, then the others', which wait until yours have been asked for, so
    /// one of theirs never leads the page and then moves.
    private var shownPhotos: [String] {
        let own = Self.withLanded(photoURLs, landed: sourceId.flatMap { myPhotos.landed[$0.lowercased()] } ?? [])
        guard photosTried || !own.isEmpty else { return own }
        return own + othersPhotos.filter { !own.contains($0) }
    }

    /// Yours, with the ones that just made it onto the friend's night: each used to leave the page until all
    /// of them were up.
    static func withLanded(_ own: [String], landed: [String]) -> [String] {
        func place(_ link: String) -> String { StorageObjectRef.path(link, bucket: "night-photos")?.lowercased() ?? link }
        let known = Set(own.map(place))
        return own + landed.filter { !known.contains(place($0)) }
    }

    /// The friend's night this is your copy of.
    private var sourceId: String? { fixture == nil ? RankedCopies.source(of: eveningId) : nil }
    private var adding: [FriendNightPhotos.Item] { sourceId.map(myPhotos.items(on:)) ?? [] }

    private var othersPhotos: [String] {
        friendPhotos.filter { !takenOff.contains(StorageObjectRef.path($0, bucket: "night-photos") ?? "") }
    }

    /// "Remove from this night" on a friend's photo in the viewer.
    private var friendsControl: FriendsPhotosControl? {
        guard onServer, let me = fixture?.myId ?? SupabaseAPI.shared.userId else { return nil }
        return FriendsPhotosControl(nightId: eveningId, me: me, tagged: tagged, failed: takeOffFailed, remove: takeOff)
    }

    private func takeOff(_ url: String) {
        guard fixture == nil, let path = StorageObjectRef.path(url, bucket: "night-photos") else { return }
        takenOff.insert(path)
        takeOffFailed = false
        Task {
            do {
                try await SupabaseAPI.shared.removeFriendsPhoto(path, fromMyNight: eveningId)
                // Every screen that could show it loads again.
                NotificationCenter.default.post(name: NightPhotoDeletion.deleted, object: nil)
            } catch {
                takenOff.remove(path)
                takeOffFailed = true
                UIAccessibility.post(notification: .announcement, argument: NightAddPhotos.theirsNotRemoved)
            }
        }
    }

    /// Your photos, cover first (the chosen one, else the starred stop's, else the first).
    private var photoURLs: [String] {
        NightCover.coverFirst(photoRefs, chosen: covers.chosen(for: eveningId), starredStopIds: starredStopIds)
            .map(\.url)
    }

    /// The photo at the top: the night's cover, or until that's known, the tapped card's. Without
    /// either, the first of the others'.
    private var topPhoto: String? {
        Self.topPhoto(cover: photoURLs.first, known: photosKnown, opening: openingPhoto) ?? shownPhotos.first
    }

    /// Where the photo at the top is among the page's. Nil until they're in.
    private var topIndex: Int? { topPhoto.flatMap { shownPhotos.firstIndex(of: $0) } }

    /// Never one the night no longer has: not once the server has answered, nor one deleted here
    /// that the card behind still shows.
    static func topPhoto(cover: String?, known: Bool, opening: String?) -> String? {
        if let cover { return cover }
        guard !known, let opening, !PhotoLoader.isDeleted(opening) else { return nil }
        return opening
    }

    /// The ones that take turns at the top. Only the tapped card's until the night's are in.
    private var topPhotos: [String] {
        guard let topPhoto else { return [] }
        return topIndex == nil ? [topPhoto] : NightTurns.photos(shownPhotos, picked: pickedRefs.map(\.url))
    }

    /// Your picks for the top, while they're still photos of this night.
    private var pickedRefs: [NightPhotoRef] {
        NightCover.picked(in: photoRefs, chosen: covers.chosen(for: eveningId), picks: covers.picks(for: eveningId))
    }

    /// "Pick your top 3" takes Set cover's place in the •••, once the server can keep them.
    private var picksTop: Bool { covers.picksAvailable && photoRefs.filter { $0.id != nil }.count > 1 }

    /// What is numbered as the picker opens: the picks, or the cover alone.
    private var startingPicks: [String] {
        let shown = pickedRefs.isEmpty
            ? [NightCover.cover(in: photoRefs, chosen: covers.chosen(for: eveningId), starredStopIds: starredStopIds)].compactMap { $0 }
            : pickedRefs
        return shown.compactMap(\.id)
    }

    /// Opens the photos on `url`, once they are in.
    private func open(photo url: String) {
        guard let index = shownPhotos.firstIndex(of: url) else { return }
        FaceliftHaptics.play(.open)
        pager = PhotoPage(index: index)
    }

    /// Everyone this page names already: you and who's tagged.
    private var knownPeople: [NightPhotoPerson] {
        let me = MyNightsSnapshot.shared
        return (me.me.map { [NightPhotoPerson(id: $0, name: "You", avatarURL: me.avatarURL)] } ?? [])
            + tagged.map { NightPhotoPerson(id: $0.id, name: firstNameOrUsername($0), avatarURL: $0.avatarUrl) }
    }

    /// "Set as cover" in the pager. Your own night only, once its photos have ids.
    private var coverControl: NightCoverControl? {
        guard onServer, covers.available, !photoRefs.isEmpty else { return nil }
        if let fixture {
            return NightCoverControl(nightId: eveningId, viewerId: fixture.myId, ownerId: fixture.myId,
                                     photos: photoRefs, starredStopIds: starredStopIds)
        }
        return NightCoverControl.own(nightId: eveningId, photos: photoRefs, starredStopIds: starredStopIds)
    }

    /// The original night "who ranked what" opens on, or nil when nobody else could have ranked it.
    private var compareSourceId: String? {
        if hidesSharing { return nil }
        if let fixture { return fixture.canCompare ? eveningId : nil }
        return compareSource(nightId: eveningId, rankedFrom: RankedCopies.source(of: eveningId),
                             tagFetch: tagFetch, localTags: model.db.nightTags[eveningId] ?? [])
    }

    private var tagged: [SBFriend] {
        fixture?.tagged ?? model.friendsOn(eveningId, fetch: tagFetch)
    }

    private var people: NightPeople {
        nightPeople(tagged: tagged.map { (name: $0.displayName ?? "", username: $0.username) },
                    withText: ev?.person ?? "")
    }

    private var meta: NightPageMeta {
        let ranked = model.db.eveningRank
        let position = model.db.eveningBucket[eveningId] == nil ? nil : ranked.firstIndex(of: eveningId).map { $0 + 1 }
        return nightPageMeta(date: ev?.date ?? "", stopCount: orderedStops.count, position: position,
                             total: ranked.count)
    }

    /// Layout spruce-up 3: "the details" (when?, where?, the stops, the times), from what the
    /// night already has.
    private var details: [NightDetail] {
        NightDetails.rows(date: ev?.date ?? "", stops: orderedStops.map {
            NightDetailStop(name: $0.name, area: $0.area, timeMinutes: $0.timeMinutes,
                            highlight: model.db.highlights.contains($0.id), leftMinutes: $0.leftMinutes)
        })
    }

    private var menuItems: [NightPageMenuItem] {
        nightPageMenuItems(onServer: onServer, photoCount: photoRefs.count, coversAvailable: covers.available,
                           rerankEnabled: model.rerankEnabled)
    }

    /// The scroll view's coordinate space, for the title's frame.
    static let scrollSpace = "night-page-scroll"

    var body: some View {
        NavigationStack {
            // The facelift (facelift-v2 night page): the cover runs full bleed under the status
            // bar, and back, share and ••• are glass circles over it in our own top bar, which
            // gets its chrome before the big title reaches it (`NightHeaderChrome`).
            GeometryReader { outer in
                let barBottom = outer.safeAreaInsets.top + CGFloat(NightHeaderChrome.barHeight)
                ScrollViewReader { proxy in
                    ScrollView {
                        if let ev {
                            page(ev, barBottom: barBottom)
                        } else {
                            Text("This night is no longer available.")
                                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(Theme.pageEdge)
                                .padding(.top, barBottom)
                        }
                    }
                    .coordinateSpace(name: Self.scrollSpace)
                    .ignoresSafeArea(edges: .top)
                    .onPreferenceChange(NightTitleFrameKey.self) { frame in
                        let next = NightHeaderChrome.state(titleMinY: Double(frame.minY), titleMaxY: Double(frame.maxY),
                                                           barBottom: Double(barBottom))
                        if next != headerChrome { headerChrome = next }
                    }
                    .bringsMapIntoView(pickedStop, with: proxy)
                    .onAppear {
                        guard let anchor = fixture?.scrollTo else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(anchor, anchor: .top) }
                    }
                }
                .overlay(alignment: .top) { topBar(barBottom: barBottom, safeTop: outer.safeAreaInsets.top,
                                                   width: outer.size.width) }
            }
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { skyTopInset = geo.safeAreaInsets.top }
                    .onChange(of: geo.safeAreaInsets.top) { _, top in skyTopInset = top }
            })
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(deleting)
            .question("Delete this night?", message: Self.deleteMessage, action: "Delete night",
                      isPresented: $confirmDelete, onConfirm: deleteNight)
            .leaveNight(RankedCopies.source(of: eveningId) ?? "", isPresented: $confirmLeave)
            .failureHaptic(deleteError)
            // The page has no button row to put the line under, so it comes up as an alert.
            .alert("Couldn't delete this night", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteError ?? "")
            }
            // Signed photo links: reloads before they expire, and when an upload lands.
            .signedPhotoReload(id: uploads.landed) { await loadPhotos() }
            // On its own, so yours and the share card never wait for it. Again when the copies cache
            // changes: it says which night yours was made from.
            .signedPhotoReload(id: rankedCopies.version) { await loadFriendPhotos() }
            // Again when the copies cache changes: on a new device it fills in after your nights load.
            .task(id: rankedCopies.version) {
                guard fixture == nil else { return }
                await nudge.load(sourceId: RankedCopies.source(of: eveningId), userId: SupabaseAPI.shared.userId,
                                 isPrivate: { await SupabaseAPI.shared.nightIsPrivate(nightId: $0) },
                                 compareRows: { try await SupabaseAPI.shared.compareNight(nightId: $0) })
            }
            .task {
                guard fixture == nil, SupabaseAPI.isUUID(eveningId) else { tagsChecked = true; return }
                let tags = await NightTagFetch.load(nightIds: [eveningId])
                arriveCalmly(reduceMotion: reduceMotion) { (tagFetch, tagsChecked) = (tags, true) }
            }
            // Overlapping nights: does nothing with the flag off.
            .task {
                guard fixture == nil, !sharedPreview else { return }
                await shared.load(nightId: eveningId, meId: SupabaseAPI.shared.userId)
            }
            .task(id: compareSourceId ?? "") { await loadSides() }
            .modifier(OwnPhotoPicker(isPresented: $pickingOwnPhoto, saves: fixture == nil))
            .task { await loadComments() }
            .task {
                if let found = await SupabaseAPI.shared.fetchReactions(nightIds: [eveningId]) {
                    let stars = found[eveningId.lowercased()] ?? []
                    ReactionWrites.shared.remember(stars, on: eveningId)
                    arriveCalmly(reduceMotion: reduceMotion) { (reactions, reactionsRead) = (stars, true) }
                }
            }
            .task {
                guard fixture == nil, onServer else { return }
                await hallOfFame.load()
                if let found = await SupabaseAPI.shared.fetchHallOfFamePeople(nightIds: [eveningId]) {
                    arriveCalmly(reduceMotion: reduceMotion) { hallOfFamePeople = found[eveningId.lowercased()] ?? [] }
                }
            }
            .hallOfFameSend($hallOfFameSend)
            .sheet(item: $hallOfFameSwap) { swap in
                HallOfFameSwapSheet(year: swap.year, nights: HallOfFame.marks(hallOfFame.marks, in: swap.year),
                                    titleFor: { id in model.db.evenings[id]?.title }) { out in
                    if hallOfFame.takeOut(out, toFit: eveningId, day: swap.day,
                                          then: { if $0 { HallOfFameHaptics.marked() } }) {
                        hallOfFameSwap = nil
                        hallOfFameMarkedHere = true
                    }
                }
            }
            .onlyMeSwitch($onlyMe, model: model)
            .task {
                guard opensShareCard, !hidesSharing else { return }
                // Let the page finish appearing (and its photos start loading) first.
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                await openShareCard()
            }
            .sheet(isPresented: $showShareCard) {
                ShareCardEditor(data: shareData, isPresented: $showShareCard, cover: shareCover,
                                textLinkNightId: fixture == nil ? model.textLinkNightId(eveningId) : nil)
            }
            .sheet(isPresented: $showCompare) {
                if let source = compareSourceId {
                    CompareView(sourceNightId: source, title: ev?.title ?? "",
                                dateLabel: formatDateLabel(ev?.date ?? ""), nightDate: compareNightDate,
                                isPresented: $showCompare)
                }
            }
            .sheet(item: $editing, onDismiss: { Task { await loadPhotos() } }) { opened in
                EditNightView(eveningId: eveningId, model: model,
                              isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
                              focus: opened.focus)
            }
            .sheet(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } })) {
                if let places = placesNow {
                    WhoAtPlaceSheet.saved(eveningId, model: model, fetch: tagFetch, places: places, only: choosing)
                }
            }
            .sheet(isPresented: $pickingTop) {
                NightTopPicker(nightId: eveningId, photos: photoRefs.filter { $0.id != nil }, picks: startingPicks)
            }
            .sheet(isPresented: $showRerank, onDismiss: {
                // The friend's night it came from: "I was there" on its card turns into "Compare your ranks".
                if sourceId != nil { rankedCopies.changed() }
            }) {
                RerankView(target: .night(eveningId), model: model, isPresented: $showRerank)
            }
            .sheet(isPresented: $showComments, onDismiss: { Task { await loadComments() } }) {
                NightCommentsView(post: $commentsPost, isPresented: $showComments)
            }
            .fullScreenCover(item: $pager) { page in
                PhotoPagerView(urls: shownPhotos, startIndex: page.index, cover: coverControl, friendsNightId: sourceId,
                               friends: friendsControl)
            }
        }
        .holdsSwipeDown(deleting)
    }

    /// Loved / Fine / Meh until night scores unlock, as on the night's card in Nights.
    static func pill(_ nightId: String, model: AppModel) -> ScorePillContent {
        .night(score: model.eveningScores[nightId], bucket: model.db.eveningBucket[nightId],
               scoresVisible: model.nightScoresVisible)
    }

    /// The share card's number: none until night scores unlock, as when sharing from Nights.
    static func shareScore(_ nightId: String, model: AppModel) -> Double? {
        model.nightScoresVisible ? model.eveningScores[nightId] : nil
    }

    // MARK: Page

    private func page(_ ev: Evening, barBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let cover = topPhoto
            if let moment = skyMoment {
                // The sky over the night (#367), behind its name (never on its photo). The
                // facelift's top bar (#365) floats over it with back, Share and •••.
                skyHeader(ev, moment: moment)
                    .padding(.horizontal, -Self.cardEdge)
            } else {
                if let cover {
                    coverPhoto(cover)
                        .padding(.horizontal, -Self.cardEdge)
                }
                // `#nHead`: 24 pt from the edges, its top 176 pt up into the cover's fade.
                header(ev)
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
                    .padding(.top, cover == nil ? barBottom + Theme.spaceMD : -CGFloat(NightHeaderChrome.titleOverlap))
            }
            hallOfFameSection
            if let line = nudge.message {
                ShareNudgeCard(message: line, saving: nudge.saving, error: nudge.error,
                               onMakePublic: { Task { await nudge.makePublic { id in
                                   if let problem = await model.setOnlyMe(id, false) { throw SupabaseAPI.Err.api(problem) }
                               } } },
                               onDismiss: { nudge.dismiss() })
                    .padding(.top, Theme.spaceLG)
            }
            // Overlapping nights (flag on): a linked shared night's verdict, faces, share and Leave
            // take the people line's place; otherwise the people line as before.
            if let display = sharedDisplay {
                SharedNightSection(display: display, onLeave: OverlapUI.showsAutoLinkSetting(flag: overlapOn) ? {
                    UIAccessibility.post(notification: .announcement, argument: AutoLinkNightsCopy.left)
                    Task { await shared.leave(nightId: eveningId) }
                } : nil)
                    .padding(.top, Theme.spaceXL)
            } else if skyMoment == nil, let line = people.line {
                // `#nWho`: the faces and the names on a card, 22 pt under the header. On the sky,
                // they're on the sky instead (#367).
                peopleLine(line)
                    .padding(.vertical, 12).padding(.horizontal, 14)
                    .faceliftCard(radius: 24)
                    .padding(.top, 22)
            }
            // Who can see it, right under who was there.
            NightAudienceLine(model: model, nightId: eveningId,
                              tagged: fixture.map { $0.tagged.map(firstNameOrUsername) }
                                  ?? tagFetch.savedFirstNames(on: eveningId, model: model),
                              ask: { onlyMe = $0 })
                .padding(.horizontal, Self.textEdge - Self.cardEdge)
                .padding(.top, Theme.spaceSM)
            // Your friends' takes, when they've added some.
            if fixture == nil, onServer, RankedCopies.source(of: eveningId) == nil {
                NightTakesPanel(nightId: eveningId, role: .owner, topPadding: Theme.spaceLG)
            }
            // E1: one quiet row, "Who was there?" or, with someone on the night, "Anyone else?".
            if !hidesSharing, UntaggedNight.showsAddPeopleRow(ev, tagsKnown: tagsChecked || fixture != nil) {
                AnyoneElseRow(model: model, nightId: eveningId, tagged: tagged)
                    .padding(.top, Theme.spaceLG)
            }
            // "You left this shared night · Undo", or "Couldn't leave yet."
            if shared.leftMessage != nil || shared.note != nil {
                SharedNightLeaveLine(model: shared)
                    .padding(.top, Theme.spaceLG)
            }
            // Your copy of a friend's night you left: the line and the way back (main's #243).
            if RankedCopies.source(of: eveningId) == nil, let left = leftNights.nights.left(copy: eveningId) {
                LeftNightLine(text: "You left your friend's night.", night: left)
                    .padding(.top, Theme.spaceLG)
            }
            // Overlapping nights (flag on): when paths differ, the route with faces (friends'
            // stops too); otherwise the route as before.
            // The stop everyone on it agrees on, over the map.
            if !hidesSharing, favorite != nil {
                NightFavoriteLine(favorite: favorite)
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
                    .padding(.top, Theme.spaceXL)
                    .background(alignment: .top) { scrollMarker(NightPageAnchor.favorite, barBottom: barBottom) }
            }
            // `#nMap`: the route on a map card, when the stops have places.
            if NightRouteMapCard.hasPlaces(orderedStops) {
                NightRouteMapCard(stops: orderedStops, drawn: fixture?.drawsMap == true, nightId: eveningId,
                                  photos: mapPhotos, heldAt: fixture?.mapHeldAt, selected: $pickedStop)
                    // Drawn again around the stops when one is added or taken off.
                    .id(orderedStops.map(\.id))
                    .nightMapAnchor(barBottom: barBottom)
                    .padding(.top, Theme.spaceMD)
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                // A stop just added stays on the list it was added from, even if that means everyone
                // was everywhere.
                if let display = sharedDisplay, display.pathsDiffer || !wereThere.added.isEmpty {
                    SharedRouteList(display: display, actions: routeActions(display))
                        .padding(.horizontal, Self.textEdge - Self.cardEdge)
                } else {
                    route
                }
                if fixture == nil {
                    RankPlacesRow(model: model, nightId: eveningId)
                        .padding(.horizontal, Self.textEdge - Self.cardEdge)
                }
                RouteAddStopButton { FaceliftHaptics.play(.open); editing = EditNightOpen(focus: .addStop) }
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
                    .disabled(deleting)
            }
            .onAppear { wereThere.note(orderedStops) }
            .onReceive(uploads.$items) { wereThere.notePhotos($0.map(\.localStopId)) }
            .onChange(of: orderedStops.map(\.id)) { _, _ in
                pickedStop = nil
                wereThere.note(orderedStops)
            }
            .padding(.top, Theme.spaceXL)
            .background(alignment: .top) { scrollMarker(NightPageAnchor.route, barBottom: barBottom) }
            // Layout spruce-up 3's "the details", kept, after the stops.
            let shownDetails = details
            if !shownDetails.isEmpty {
                NightDetailsBlock(rows: shownDetails)
                    .padding(.top, Theme.spaceMD)
                    .background(alignment: .top) { scrollMarker(NightPageAnchor.details, barBottom: barBottom) }
            }
            // One photo is the cover itself; the grid, with its own "Add yours", starts at two.
            if shownPhotos.count > (othersPhotos.isEmpty ? 1 : 0) || !adding.isEmpty {
                photos
                    .padding(.top, Theme.spaceXL)
                    .background(alignment: .top) { scrollMarker(NightPageAnchor.photos, barBottom: barBottom) }
            } else if onServer, !orderedStops.isEmpty, photosTried || fixture != nil {
                addPhotosButton
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
                    .disabled(deleting)
            }
            if onServer {
                commentsSection
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
                    .padding(.top, Theme.spaceXL)
                    .background(alignment: .top) { scrollMarker(NightPageAnchor.comments, barBottom: barBottom) }
            }
        }
        .padding(.horizontal, Self.cardEdge)
        .padding(.bottom, 120)
    }

    /// Cards sit 16 pt from the screen's edge, text 24 (the mockups' `margin: 0 16px` and
    /// `padding: 0 24px`).
    static let cardEdge: CGFloat = 16
    static let textEdge: CGFloat = 24

    /// Where a screenshot scrolls to: a mark the bar's height above the section, so the section
    /// lands just under the top bar instead of behind it.
    private func scrollMarker(_ id: String, barBottom: CGFloat) -> some View {
        // Its bottom on the section's top, so the whole mark sits above the section.
        Color.clear
            .frame(height: barBottom + Theme.spaceSM)
            .alignmentGuide(.top) { $0[.bottom] }
            .id(id)
            .accessibilityHidden(true)
    }

    /// The bar over the page: back on the left, share and ••• on the right, glass circles; its
    /// chrome fades in as the title comes up, and the title shows small in it once the big one
    /// is under it.
    private func topBar(barBottom: CGFloat, safeTop: CGFloat, width: CGFloat) -> some View {
        let state = headerChrome
        return HStack(spacing: 10) {
            Button { isPresented = false } label: { FaceliftCircle(symbol: "chevron.left", glass: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .disabled(deleting)
            Spacer(minLength: 0)
            if ev != nil {
                if !hidesSharing {
                    Button { Task { await openShareCard() } } label: {
                        FaceliftCircle(symbol: "square.and.arrow.up", glass: true, busy: openingShareCard)
                    }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Share this night")
                        .accessibilityValue(openingShareCard ? "Getting your photos…" : "")
                }
                moreMenu
            }
        }
        .overlay {
            Text(ev?.title ?? "")
                .font(Facelift.Fonts.card(17, relativeTo: .headline))
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .frame(maxWidth: CGFloat(NightHeaderChrome.compactTitleWidth(screenWidth: Double(width))))
                .opacity(state.showsCompactTitle ? 1 : 0)
                .accessibilityHidden(!state.showsCompactTitle)
        }
        .padding(.horizontal, 16)
        .frame(height: CGFloat(NightHeaderChrome.barHeight))
        .frame(maxWidth: .infinity)
        .background {
            ZStack(alignment: .bottom) {
                Rectangle().fill(.ultraThinMaterial)
                Facelift.Colors.chrome
                Rectangle().fill(Theme.border).frame(height: 0.5)
            }
            .opacity(state.barOpacity)
            .ignoresSafeArea(edges: .top)
        }
        .animation(.easeOut(duration: 0.18), value: state.showsCompactTitle)
    }

    /// The cover, full bleed and 420 pt tall (`#nCover`), fading into the page. A tap opens the
    /// photos on it.
    private func coverPhoto(_ url: String) -> some View {
        Button { open(photo: url) } label: {
            Color.clear
                .frame(height: CGFloat(NightHeaderChrome.coverHeight))
                .overlay(NightPagePhoto(url: url))
                .overlay(Self.coverFade(dark: colorScheme == .dark))
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photoRefs.isEmpty ? "Photo" : "Cover photo")
        .accessibilityHint("Opens the photos")
    }

    /// `#nCover::after`: a shade under the status bar, then the photo, then the page color.
    static func coverFade(dark: Bool) -> LinearGradient {
        let stops: [Gradient.Stop] = dark
            ? [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.26),
               .init(color: .clear, location: 0.40), .init(color: Theme.background, location: 0.96)]
            : [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.22),
               .init(color: .clear, location: 0.30), .init(color: Color.white.opacity(0.75), location: 0.56),
               .init(color: Theme.background, location: 0.80)]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    // The night page's type (facelift-v2 `#nKicker`, `#nTitle`, `#nChip`, `#nMeta`).
    static let kickerFont = Facelift.Fonts.mono(12.5, relativeTo: .caption)
    static let titleFont = Facelift.Fonts.wide(36, relativeTo: .largeTitle)
    static let chipFont = Font.system(.subheadline, weight: .bold)

    /// The rank chip's words: the rank line, then the score ("your #1 of 24 · 10.0"), or the
    /// score (or Loved it while scores are hidden) alone. On your #1 the "#1" is in the shimmer
    /// at `phase` (`.shim`); any other rank is plain.
    private func chipText(phase: Double) -> Text? {
        let pill = Self.pill(eveningId, model: model)
        let score: String? = pill.score == nil ? nil : pill.text
        let m = meta
        if let rank = m.rank, let split = NightHeaderLines.splitRank(rank) {
            let number = m.isFirst
                ? Text(split.rank).foregroundStyle(FaceliftShimmer.gradient(phase: phase))
                : Text(split.rank)
            return Text(split.lead) + number + Text(split.rest) + Text(score.map { nightMetaSeparator + $0 } ?? "")
        }
        if let rank = m.rank { return Text(rank) + Text(score.map { nightMetaSeparator + $0 } ?? "") }
        return score.map { Text($0) }
    }

    /// The kicker (the night's day), the big title over the cover's foot, the rank chip and the
    /// times and neighbourhood in mono.
    private func header(_ ev: Evening) -> some View {
        let rows = details
        return VStack(alignment: .leading, spacing: 0) {
            if let kicker = NightHeaderLines.kicker(rows) {
                OnlyMeDated(nightId: eveningId) {
                    Text(kicker)
                        .font(Self.kickerFont).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(ev.title)
                .font(Self.titleFont).kerning(-0.9)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6)
                .background {
                    GeometryReader { g in
                        Color.clear.preference(key: NightTitleFrameKey.self,
                                               value: g.frame(in: .named(Self.scrollSpace)))
                    }
                }
            if chipText(phase: FaceliftShimmer.restingPhase) != nil {
                // `#nChip`: a charcoal capsule, dark in light mode too. On your #1 the number
                // shimmers and a sheen crosses the chip; both hold still with Reduce Motion.
                let first = meta.isFirst
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !first)) { context in
                    let phase = reduceMotion || !first ? FaceliftShimmer.restingPhase
                        : FaceliftShimmer.phase(at: context.date.timeIntervalSinceReferenceDate)
                    (chipText(phase: phase) ?? Text(""))
                        .font(Self.chipFont)
                        .foregroundColor(Facelift.Colors.rankChipText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16).padding(.vertical, 9)
                .frame(minHeight: 38)
                .background(Facelift.Colors.rankChip, in: Capsule())
                .overlay { if first { FaceliftSheen() } }
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
                .padding(.top, 14)
            }
            if canRank { RankItChip { showRerank = true }.padding(.top, Theme.spaceSM) }
            let line = NightHeaderLines.timesAndPlace(rows) ?? (rows.isEmpty ? meta.lead : "")
            if !line.isEmpty {
                Text(line)
                    .font(Self.kickerFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
    }

    /// Your own face in the row. Its plus only where a tap on the row doesn't open who ranked what.
    private var ownFace: OwnFaceState {
        let free = compareSourceId == nil
        let asks = fixture == nil ? free && ownPhoto.isMissing : free
        return OwnFaceState(image: fixture == nil ? ownPhoto.image : nil, url: fixture == nil ? ownPhoto.url : nil,
                            add: asks ? { FaceliftHaptics.play(.open); pickingOwnPhoto = true } : nil)
    }

    /// Faces, "You, Sam, Ben and Maya", and the verdict when there is one. A tap shows who ranked
    /// what, once someone else could have ranked it.
    @ViewBuilder
    private func peopleLine(_ line: String) -> some View {
        let verdict = nightVerdictLine(sides)
        // At accessibility sizes the faces sit above the names, so the names get the full width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        let content = layout {
            NightFaces(people: people, tagged: tagged,
                       myInitial: fixture?.myInitial ?? MyNightsSnapshot.shared.initial ?? "Y",
                       myId: fixture?.myId ?? MyNightsSnapshot.shared.me ?? "me",
                       own: ownFace)
            // `#nWho .t`: the names at 15 pt, then the verdict, or "who was there" in mono.
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .font(Theme.meta).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let verdict {
                    Text(verdict)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("who was there")
                        .font(Facelift.Fonts.label).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if compareSourceId != nil {
            Button { FaceliftHaptics.play(.open); showCompare = true } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows who ranked what")
        } else {
            content.accessibilityElement(children: .combine)
                .accessibilityActions {
                    if let add = ownFace.add { Button(AvatarTapAction.pickPhoto.accessibilityHint ?? "", action: add) }
                }
        }
    }

    /// "The route": each stop with one grey line, the star on the highlight. A tap shows it on the map.
    private var route: some View {
        VStack(alignment: .leading, spacing: 10) {
            // `.sec`: the mono label and the count, 24 pt from the edges.
            FaceliftSectionLabel(title: "The route",
                                 trailing: orderedStops.isEmpty ? nil : countWord(orderedStops.count, "stop"))
                .padding(.horizontal, Self.textEdge - Self.cardEdge)
            if orderedStops.isEmpty {
                Text("No stops on this night.")
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .padding(.horizontal, Self.textEdge - Self.cardEdge)
            } else {
                ForEach(Array(orderedStops.enumerated()), id: \.element.id) { i, v in
                    NightPageStopRow(venue: v, highlight: model.db.highlights.contains(v.id),
                                     number: i + 1, endsNight: i == orderedStops.count - 1, photoURL: stopPhoto(v.id),
                                     isPicked: pickedStop == v.id, faces: faces(at: v.id),
                                     onPick: NightRouteMapCard.shows(v) ? { pick(v) } : nil)
                }
            }
        }
    }

    /// Who was at a stop, at the end of its row: a tap changes them.
    private func faces(at stop: String) -> PlaceFaces? {
        placesNow?.faces(at: stop, person: ev?.person ?? "") { choosing = stop }
    }

    /// The first photo taken at a stop, for its row's thumbnail.
    private func stopPhoto(_ venueId: String) -> String? {
        photoRefs.first { ref in
            guard let stop = ref.stopId?.lowercased() else { return false }
            return stop == venueId.lowercased() || venueForStop[stop] == venueId
        }?.url
    }

    /// A photo for each stop's pin on the map.
    private var mapPhotos: [String: String] {
        orderedStops.reduce(into: [:]) { out, stop in out[stop.id] = stopPhoto(stop.id) }
    }

    /// Under the route's "Add a stop", and drawn like it: Edit night on its stops, which take the photos.
    private var addPhotosButton: some View {
        Button { FaceliftHaptics.play(.open); editing = EditNightOpen(focus: .photos) } label: {
            Label(NightAddPhotos.addPhotos, systemImage: "photo")
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("night.addPhotos")
    }

    /// The photos, cover first. A tap opens the pager on that photo.
    private var photos: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            NightPhotosGrid(urls: shownPhotos, includesOthers: !othersPhotos.isEmpty, known: knownPeople,
                            onAdd: onServer ? { FaceliftHaptics.play(.open); editing = EditNightOpen(focus: .photos) } : nil, adding: adding, onOpen: open(photo:))
            if let sourceId, adding.contains(where: { $0.problem != nil }) {
                PhotosNotAdded(nightId: sourceId, uploads: myPhotos)
            }
            if takeOffFailed {
                Text(NightAddPhotos.theirsNotRemoved)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
            .padding(.horizontal, Self.textEdge - Self.cardEdge)
            // Someone blocked from this page: theirs go at once.
            .onReceive(BlockList.shared.$ids.dropFirst()) { ids in friendPhotos.removeNightPhotos(addedBy: ids) }
    }

    /// The two newest comments, then one grey link to the whole thread (or to add the first).
    private var commentsSection: some View {
        let shown = Array(comments.suffix(2))
        return VStack(alignment: .leading, spacing: Theme.spaceLG) {
            FaceliftSectionLabel(title: "Comments", trailing: comments.isEmpty ? nil : "\(comments.count)")
            ForEach(shown) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.username ?? "someone")
                        .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(c.body)
                        .font(Theme.meta).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if commentsFailed && comments.isEmpty {
                // Not "add the first comment": there may be some, they just didn't load.
                VStack(alignment: .leading, spacing: 0) {
                    Text("Couldn't load the comments.")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextLinkButton(title: "Try again") { Task { await loadComments() } }
                        .accessibilityIdentifier("night.comments.retry")
                }
            } else {
            Button { FaceliftHaptics.play(.open); showComments = true } label: {
                Text(nightCommentsLink(total: comments.count, shown: shown.count))
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -Theme.spaceSM)
            }
        }
    }

    /// The night's one •••: everything secondary.
    private var moreMenu: some View {
        Menu { moreMenuItems } label: {
            FaceliftCircle(symbol: "ellipsis", glass: true)
        }
        .disabled(deleting)
        .accessibilityLabel("More")
    }

    // MARK: Hall of Fame

    /// The people on the night by first name, for "Send to Ben and Jake".
    private var hallOfFameNames: [String] {
        tagged.map { friend in
            let display = friend.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return display.split(separator: " ").first.map(String.init) ?? friend.username
        }
    }

    /// Friends whose side of this night is in their Hall of Fame (not you: yours is the orb).
    private var hallOfFameFriends: [HallOfFamePerson] {
        let me = fixture?.myId ?? SupabaseAPI.shared.userId
        return HallOfFame.friendsToName(hallOfFamePeople, ownerId: me ?? "", viewerId: me,
                                        blockedIds: fixture == nil ? SupabaseAPI.shared.blockedIds : [])
    }

    /// Under the header: who else put it in theirs, and Send once it's in yours.
    @ViewBuilder private var hallOfFameSection: some View {
        let marked = hallOfFame.isMarked(eveningId)
        let friends = hallOfFameFriends
        if marked || !friends.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                HallOfFameFriendsLine(people: friends, youToo: marked && !friends.isEmpty, mine: marked,
                                      me: (id: fixture?.myId ?? SupabaseAPI.shared.userId ?? "me",
                                           initial: fixture?.myInitial ?? MyNightsSnapshot.shared.initial ?? "Y"))
                if marked, !hidesSharing {
                    SecondaryPill(title: HallOfFame.sendTitle(hallOfFameNames), systemImage: "square.and.arrow.up") {
                        let chosen = NightCoverStore.shared.chosen(for: eveningId)
                        hallOfFameSend = HallOfFameSendRequest(data: shareData.sentAsItIs(
                            coverChosen: NightCover.isChosen(chosen, in: photoRefs)))
                    }
                }
            }
            .padding(.top, 22)
        }
    }

    /// "Put in Hall of Fame" or "Take out of Hall of Fame" in the •••. A full year opens Make room.
    @ViewBuilder private var hallOfFameMenuItem: some View {
        if let day = ev?.date {
            switch hallOfFame.ask(nightId: eveningId, day: day) {
            case .marked:
                Button {
                    HallOfFameHaptics.removed()
                    Task { await hallOfFame.unmark(nightId: eveningId) }
                } label: { Label(HallOfFame.menuRemove, systemImage: "sparkles") }
            case .ask:
                Button {
                    HallOfFameHaptics.marked()
                    hallOfFameMarkedHere = true
                    Task { await hallOfFame.mark(nightId: eveningId, day: day) }
                } label: { Label(HallOfFame.menuAdd, systemImage: "sparkles") }
            case .full(let year, let nights):
                Button { hallOfFameSwap = HallOfFameSwapRequest(year: year, nights: nights, day: day) } label: {
                    Label(HallOfFame.menuAdd, systemImage: "sparkles")
                }
            case .unavailable:
                EmptyView()
            }
        }
    }

    /// The •••'s items (the facelift's ••• circle in the top bar).
    @ViewBuilder private var moreMenuItems: some View {
        ForEach(menuItems, id: \.self) { item in
            Button { run(item) } label: { Label(menuTitle(item), systemImage: item.systemImage) }
        }
        hallOfFameMenuItem
        if onServer { OnlyMeMenuItem(nightId: eveningId, ask: { onlyMe = $0 }) }
        // The ways out (main's #243), last and apart from the edits.
        Divider()
        // Your copy of a friend's night: take yourself off theirs. Yours stays.
        if RankedCopies.source(of: eveningId) != nil {
            Button { confirmLeave = true } label: {
                Label("Leave your friend's night", systemImage: "person.crop.circle.badge.minus")
            }
        }
        Button(role: .destructive) { confirmDelete = true } label: {
            Label("Delete night", systemImage: "trash")
        }
    }

    private func menuTitle(_ item: NightPageMenuItem) -> String {
        if item == .setCover && picksTop { return NightTopPicker.title }
        if item == .rerank && canRank { return RankYourSideButton.title }
        return item.title
    }

    private func run(_ item: NightPageMenuItem) {
        FaceliftHaptics.play(.open)
        switch item {
        case .editNight: editing = EditNightOpen(focus: .details)
        // Without the picks: the photos, on the cover; "Set as cover" is under each of the others.
        case .setCover: if picksTop { pickingTop = true } else { pager = PhotoPage(index: 0) }
        case .rerank: showRerank = true
        }
    }

    static let deleteMessage = "Its stops, photos, tags, likes and comments go too, for good. Friends who ranked it keep their own night."

    private func deleteNight() {
        guard !deleting else { return }
        FaceliftHaptics.answer(adds: false)
        deleting = true
        deleteError = nil
        Task { @MainActor in
            deleteError = await model.deleteNight(eveningId)
            deleting = false
            if deleteError == nil { isPresented = false }
        }
    }

    // MARK: Share data

    private var shareData: ShareCardData {
        ShareCardData(
            title: ev?.title ?? "", person: ev?.person ?? "",
            score: Self.shareScore(eveningId, model: model),
            dateLabel: formatShareCardDate(ev?.date ?? ""),
            venues: orderedStops.map { (name: $0.name, category: $0.category, timeMinutes: $0.timeMinutes) },
            // The share card's own pick (#216: each stop's photos, cover first) once loaded; the
            // page's photos, cover first, until then (and on screenshot fixtures).
            photoURLs: sharePhotoURLs.isEmpty ? photoURLs : sharePhotoURLs,
            // Each photo's stop, so the card spreads its first picks across the stops (BB-40):
            // the pick's own stops once loaded, else worked out from the page's photos.
            photoStops: sharePhotoURLs.isEmpty
                ? sharePhotoStops(refs: photoRefs, venueForStop: venueForStop,
                                  stopOrder: orderedStops.map(\.id))
                : cardPhotoStops,
            bandLabel: model.db.eveningBucket[eveningId].map { band(for: $0).label },
            nightDate: ev?.date ?? "",
            coverURL: sharePhotoURLs.isEmpty ? photoURLs.first : shareCoverURL,
            hallOfFame: hallOfFame.isMarked(eveningId),
            venuePlaces: orderedStops.map(Self.skyPlace),
            area: orderedStops.last { !PrivatePlace.isPrivate(subtype: $0.subtype) }?.area
        ).hidingPrivatePlaces(orderedStops.map(\.subtype))
    }

    // MARK: Loading

    /// How long Share waits for the night's photos before it opens without them.
    static let shareCardPhotoWait: TimeInterval = 8

    /// Opens the share card once the night's photos are in: the editor copies its card as it opens,
    /// so photos that arrive after never get on it.
    @MainActor
    private func openShareCard() async {
        guard !openingShareCard else { return }
        FaceliftHaptics.play(.open)
        openingShareCard = true
        defer { openingShareCard = false }
        let until = Date().addingTimeInterval(Self.shareCardPhotoWait)
        while !photosTried, fixture == nil, onServer, Date() < until {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
        }
        guard !hidesSharing else { return }
        showShareCard = true
    }

    /// The night's photos with their ids and stops, ready to show, then its chosen cover. Also
    /// the share card's photos (#216), spread across the stops like the Nights tab's card, with
    /// the cover first so the card opens with it as Main.
    @MainActor
    private func loadPhotos() async {
        guard fixture == nil, onServer, let ev = model.db.evenings[eveningId] else { return }
        defer { if !Task.isCancelled { photosTried = true } }
        let api = SupabaseAPI.shared
        // `photoIndex` signs every photo, so each ref's url is already a signed link (or the
        // public URL for one that couldn't be signed). `fetchNightPhotos` signs too. Per stop,
        // so the share card (#216) can spread its photos across the stops.
        // The chosen cover is asked for at the same time, so the photo on top is right the first time.
        async let choice: Void = NightCoverStore.shared.load(nightIds: [eveningId])
        async let picks: Void = NightCoverStore.shared.loadPicks(nightId: eveningId)
        let index = await api.photoIndex(for: [ev], db: model.db, perStop: true, covers: true, orSaved: true)
        guard !Task.isCancelled else { return }
        var refs = index.refsByNight[eveningId] ?? []
        var loaded = index.photosLoaded
        if refs.isEmpty, let urls = try? await api.fetchNightPhotos(nightId: eveningId) {
            refs = urls.map { NightPhotoRef(id: nil, url: $0) }
            loaded = true
        }
        await choice
        await picks
        // Cancelled partway, the rows can arrive but not their signed links, leaving public URLs.
        guard !Task.isCancelled else { return }
        // A failed reload (offline) keeps the photos, and the stops they're tied to, already showing.
        if loaded {
            photoRefs = refs
            photosKnown = true
        }
        if index.stopsLoaded {
            starredStopIds = index.starredStopIds[eveningId] ?? []
            venueForStop = Dictionary(index.serverStopIds.map { ($0.value.lowercased(), $0.key) },
                                      uniquingKeysWith: { first, _ in first })
        }
        // The share card's photos come straight from the index (already signed), and only when
        // its photo rows loaded, so a failed reload keeps the card's photos already set.
        guard index.photosLoaded else { return }
        let card = index.shareCardPhotosCoverFirst(nightId: ev.id, stopIds: orderedStops.map(\.id),
                                                   chosen: NightCoverStore.shared.chosen(for: ev.id))
        sharePhotoURLs = card.urls
        shareCoverURL = card.cover
        shareCover = index.shareCoverControl(nightId: ev.id)
        cardPhotoStops = card.stops
    }

    /// The others' photos of this shared night. A failed read keeps the ones showing.
    @MainActor
    private func loadFriendPhotos() async {
        guard fixture == nil, onServer, let found = await SupabaseAPI.shared.fetchFriendPhotos(
            nightId: eveningId, originalId: RankedCopies.source(of: eveningId)), !Task.isCancelled else { return }
        friendPhotos = found
    }

    /// How everyone who was there ranked it, for the verdict line. Nothing on any failure.
    @MainActor
    private func loadSides() async {
        guard fixture == nil else { return }
        guard let source = compareSourceId, let me = SupabaseAPI.shared.userId,
              let rows = try? await SupabaseAPI.shared.compareNight(nightId: source) else {
            sides = []
            favorite = nil
            return
        }
        sides = compareSides(rows: compareSideRows(rows), myId: me)
        let found = await SupabaseAPI.shared.fetchNightFavorite(nightId: source, withText: ev?.person, rows: rows)
        guard !Task.isCancelled else { return }
        withAnimation(MotionEnv.still || reduceMotion ? nil : .easeOut(duration: 0.25)) { favorite = found }
    }

    @MainActor
    private func loadComments() async {
        guard fixture == nil, onServer else { return }
        guard let loaded = try? await SupabaseAPI.shared.fetchComments(nightId: eveningId) else {
            if !Task.isCancelled { commentsFailed = true }
            return
        }
        commentsFailed = false
        comments = loaded
        commentsPost.comments = loaded.count
    }
}

/// Which part of Edit night the page opened.
struct EditNightOpen: Identifiable {
    let id = UUID()
    let focus: EditNightFocus
}

/// Where the screenshots scroll the night page to.
enum NightPageAnchor {
    static let details = "night-page-details"
    static let route = "night-page-route"
    static let map = "night-page-map"
    static let favorite = "night-page-favorite"
    static let photos = "night-page-photos"
    static let comments = "night-page-comments"
}

extension NightPageMenuItem {
    /// The glyph beside each item in the ••• menu.
    var systemImage: String {
        switch self {
        case .editNight: return "pencil"
        case .setCover: return "star"
        case .rerank: return "arrow.up.arrow.down"
        }
    }
}

// MARK: - The sky over the night

/// The night page's top on the real sky over its last stop (`NightSkyVariant.current`: V4 "the
/// print" today, V2 and V3 one value away). The sky is only behind the words: the photo sits on it
/// as a print, untouched. Mockup: night-sky.
extension NightRecapView {
    /// The place and time of the night's sky: its last stop with a place, at that stop's time.
    /// Nil only when the night's date can't be read (the page is then drawn as before).
    var skyMoment: NightSkyMoment? {
        guard let ev else { return nil }
        return NightSkyMoment.of(date: ev.date, stops: orderedStops.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude)
        })
    }

    static func skyPlace(_ venue: Venue) -> NightSkyPlace? {
        guard let lat = venue.latitude, let lon = venue.longitude else { return nil }
        return NightSkyPlace(latitude: lat, longitude: lon)
    }

    /// The buttons' top: just under the status bar when there is one, else 16 pt down the sheet.
    var skyTop: CGFloat { max(16, skyTopInset + 6) }

    /// "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion.", read after the name.
    func skyVoiceOver(_ sky: NightSkySnapshot, _ moment: NightSkyMoment) -> String {
        NightSkyWords.voiceOver(sky, stopName: moment.stopName, time: clockLabel(moment.minutes))
    }

    @ViewBuilder
    func skyHeader(_ ev: Evening, moment: NightSkyMoment) -> some View {
        let sky = NightSkyCache.sky(moment)
        switch fixture?.skyVariant ?? NightSkyVariant.current {
        case .print: skyPrint(ev, sky: sky, moment: moment)
        case .skyHeader: skyBigHeader(ev, sky: sky, moment: moment)
        case .skyCard: skyCardHeader(ev, sky: sky, moment: moment)
        }
    }

    /// The sky block's soft shadow in light mode, so it reads as an inset, not a hole.
    private var skyShadow: Color {
        Color(red: 40 / 255, green: 24 / 255, blue: 48 / 255).opacity(colorScheme == .dark ? 0 : 0.2)
    }

    /// The people on the sky only when the overlapping-nights section isn't showing them.
    private var skyPeopleLine: String? { sharedDisplay == nil ? people.line : nil }

    private var skyScore: String? {
        guard model.nightScoresVisible, let score = model.eveningScores[eveningId] else { return nil }
        return String(format: "%.1f", score)
    }

    /// You haven't ranked it, so there's no score: "Rank it" is in its place.
    private var canRank: Bool {
        YourSide.toRank(copy: eveningId, in: model.db) != nil && model.eveningScores[eveningId] == nil
    }

    /// Everyone's stars but anyone blocked's.
    private var stars: [NightReaction] {
        Reactions.shown(reactions.isEmpty && !reactionsRead ? ReactionWrites.shared.remembered(eveningId) : reactions,
                        viewerId: SupabaseAPI.shared.userId, blockedIds: SupabaseAPI.shared.blockedIds)
    }

    // MARK: V4 · the print

    private func skyPrint(_ ev: Evening, sky: NightSkySnapshot, moment: NightSkyMoment) -> some View {
        // Live background drift (Launch 1.1): the stars float a little behind the words.
        NightSkyPanel(sky: sky, slot: NightSkyV4Layout.pageSlot(top: Double(skyTop)), drift: eveningId) {
            VStack(alignment: .leading, spacing: 0) {
                skyButtons(glass: true)
                    .padding(.top, skyTop)
                if !stars.isEmpty {
                    NightStars(stars: stars, night: eveningId, onPage: true, moves: pager == nil, pick: $pick)
                        .onNightSky(shadow: false)
                        .transition(.opacity)
                }
                if topPhoto != nil {
                    skyPhoto(aspect: 361.0 / 276.0, radius: 22)
                        .padding(.top, 8)
                }
                VStack(alignment: .leading, spacing: 0) {
                    skyDate
                    skyTitle(ev, size: 34, lineHeight: 39, sky: sky, moment: moment)
                        .padding(.top, 6)
                    skyScoreAndPeople(scoreSize: skyScoreSize, divider: true)
                        .padding(.top, 16)
                }
                .padding(.horizontal, 8)
                .padding(.top, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .shadow(color: skyShadow, radius: 17, x: 0, y: 14)
    }

    // MARK: V2 · sky header

    private func skyBigHeader(_ ev: Evening, sky: NightSkySnapshot, moment: NightSkyMoment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NightSkyPanel(sky: sky, slot: NightSkySlot(x: -50, y: skyTop + 66), drift: eveningId) {
                VStack(alignment: .leading, spacing: 0) {
                    skyButtons(glass: true)
                        .padding(.horizontal, 16)
                        .padding(.top, skyTop)
                    VStack(alignment: .leading, spacing: 0) {
                        skyDate
                        skyTitle(ev, size: 40, lineHeight: 44, sky: sky, moment: moment)
                            .frame(maxWidth: 300, alignment: .leading)
                            .padding(.top, 8)
                        if let line = skyPeopleLine {
                            skyPeople(line).padding(.top, 22)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                }
                .frame(maxWidth: .infinity, minHeight: 332 - 56 + skyTop, alignment: .topLeading)
                .padding(.bottom, 24)
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
            .shadow(color: skyShadow, radius: 17, x: 0, y: 14)
            if topPhoto != nil {
                skyPhoto(aspect: 361.0 / 212.0, radius: 26)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
            }
            if let score = skyScore {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(score)
                            .font(.system(size: skyScoreSize + 2, weight: .semibold, design: .serif))
                            .foregroundStyle(colorScheme == .dark ? NightSkyScore.gradient : Self.lightScoreGradient)
                        Text("your score")
                            .font(.system(size: skyCaptionSize, design: .monospaced))
                            .foregroundColor(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Your score \(score)")
                    Text(meta.lead)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12).padding(.leading, 18).padding(.trailing, 16)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }
        }
    }

    /// The score's gradient in light mode, darker so it clears 4.5:1 on the page (the mockup's).
    static let lightScoreGradient = LinearGradient(colors: [skyInk(0xB33A6E), skyInk(0xA8521F), skyInk(0x6B43B3)],
                                                   startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))

    // MARK: V3 · sky card

    private func skyCardHeader(_ ev: Evening, sky: NightSkySnapshot, moment: NightSkyMoment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if topPhoto != nil {
                skyPhoto(aspect: 393.0 / 350.0, radius: 0)
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
                    .overlay(alignment: .top) {
                        skyButtons(glass: true)
                            .padding(.horizontal, 16)
                            .padding(.top, skyTop)
                    }
            } else {
                skyButtons(glass: false)
                    .padding(.horizontal, 16)
                    .padding(.top, skyTop)
            }
            NightSkyPanel(sky: sky, slot: NightSkySlot(x: -44, y: 42), drift: eveningId) {
                VStack(alignment: .leading, spacing: 0) {
                    skyDate
                    skyTitle(ev, size: 30, lineHeight: 35, sky: sky, moment: moment)
                        .frame(maxWidth: 270, alignment: .leading)
                        .padding(.top, 6)
                    skyScoreAndPeople(scoreSize: skyScoreSize + 4, divider: true)
                        .padding(.top, 14)
                        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                        .padding(.top, 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 20).padding(.trailing, 20).padding(.bottom, 16).padding(.leading, 22)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .shadow(color: skyShadow, radius: 17, x: 0, y: 14)
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
    }

    // MARK: Pieces

    /// Room for the top bar's buttons on the sky. Launch 1.1: the facelift's top bar (#365) draws
    /// back, Share and ••• over the sky as glass circles, so the sky's own back and ••• (#367)
    /// would be a second set; this keeps their place in the layout.
    private func skyButtons(glass: Bool) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: Theme.minTarget)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func skyCircle<L: View>(glass: Bool, @ViewBuilder label: () -> L) -> some View {
        if glass {
            NightSkyGlassCircle { label() }
        } else {
            label()
                .foregroundColor(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.surface, in: Circle())
                .contentShape(Circle())
        }
    }

    /// The night's top photos on the sky, taking turns. A tap opens the photos on the one that's up.
    private func skyPhoto(aspect: CGFloat, radius: CGFloat) -> some View {
        NightTopPhotos(urls: topPhotos, radius: radius, aspect: aspect, paused: pager != nil,
                       firstLabel: photoRefs.isEmpty ? "Photo" : "Cover photo", onOpen: open(photo:))
        .allowsHitTesting(topIndex != nil)
        .overlay {
            HallOfFamePhotoSeal(marked: hallOfFame.isMarked(eveningId), markedHere: hallOfFameMarkedHere)
        }
    }

    /// The night's grey line on the sky: "Sat, Dec 19 · 3 stops · #2 of 40", in the mono.
    private var skyDate: some View {
        OnlyMeDated(nightId: eveningId, color: skyInk(NightSkyInk.date)) { skyDateText }
    }

    private var skyDateText: some View {
        let m = meta
        return (Text(m.lead)
                + Text(m.rank == nil || m.lead.isEmpty ? "" : nightMetaSeparator)
                + Text(m.rank ?? "").fontWeight(m.isFirst ? .semibold : .regular))
            .font(.system(size: skyDateSize, design: .monospaced))
            .foregroundColor(skyInk(NightSkyInk.date))
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky(lineHeight: skyDateSize * 4 / 3)
    }

    /// The name, in the serif italic, then (for VoiceOver only) the sky in words.
    private func skyTitle(_ ev: Evening, size: CGFloat, lineHeight: CGFloat, sky: NightSkySnapshot,
                          moment: NightSkyMoment) -> some View {
        let scaled = Theme.scaledSize(size, relativeTo: .largeTitle, at: typeSize)
        return Text(ev.title)
            .font(.system(size: scaled, weight: .semibold, design: .serif)).italic()
            .tracking(-scaled * 0.02)
            .foregroundColor(skyInk(NightSkyInk.title))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .onNightSky(lineHeight: lineHeight * scaled / size)
            // The facelift's top bar gets its chrome once the name scrolls up to it (#365).
            .background {
                GeometryReader { g in
                    Color.clear.preference(key: NightTitleFrameKey.self,
                                           value: g.frame(in: .named(Self.scrollSpace)))
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(skyVoiceOver(sky, moment))
                    .font(.system(size: 1))
                    .foregroundColor(.clear)
                    .frame(width: 1, height: 1)
                    .clipped()
                    .accessibilityLabel(skyVoiceOver(sky, moment))
            }
    }

    /// The score (when scores show), a hairline, then the faces and who was there.
    @ViewBuilder
    private func skyScoreAndPeople(scoreSize: CGFloat, divider: Bool) -> some View {
        let line = skyPeopleLine
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        if skyScore != nil || canRank || line != nil {
            layout {
                if canRank { RankItChip { showRerank = true }.onNightSky(shadow: false) }
                if let score = skyScore {
                    NightSkyScore(text: score, caption: "your score", size: scoreSize, captionSize: skyCaptionSize)
                        .onNightSky(shadow: false)
                        .padding(.trailing, divider && line != nil && !typeSize.isAccessibilitySize ? 14 : 0)
                        .overlay(alignment: .trailing) {
                            if divider && line != nil && !typeSize.isAccessibilitySize {
                                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Your score \(score)")
                }
                if let line { skyPeople(line) }
            }
        }
    }

    /// The faces and "You, Sam and Ava" on the sky (the verdict under it when there is one). A tap
    /// shows who ranked what, as on the page without the sky.
    @ViewBuilder
    private func skyPeople(_ line: String) -> some View {
        let verdict = nightVerdictLine(sides)
        let content = HStack(alignment: .center, spacing: 10) {
            NightFaces(people: people, tagged: tagged,
                       myInitial: fixture?.myInitial ?? MyNightsSnapshot.shared.initial ?? "Y",
                       myId: fixture?.myId ?? MyNightsSnapshot.shared.me ?? "me",
                       own: ownFace, ring: skyInk(0x1B1722), scale: 34.0 / 38.0)
                .padding(.leading, -4)
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .font(.system(size: skyPeopleSize, weight: .semibold))
                    .foregroundColor(skyInk(NightSkyInk.title))
                    .fixedSize(horizontal: false, vertical: true)
                    .onNightSky()
                if let verdict {
                    Text(verdict)
                        .font(.system(size: skyPeopleSize))
                        .foregroundColor(skyInk(NightSkyInk.with))
                        .fixedSize(horizontal: false, vertical: true)
                        .onNightSky()
                }
            }
        }
        .frame(minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if compareSourceId != nil {
            Button { FaceliftHaptics.play(.open); showCompare = true } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows who ranked what")
        } else {
            content.accessibilityElement(children: .combine)
                .accessibilityActions {
                    if let add = ownFace.add { Button(AvatarTapAction.pickPhoto.accessibilityHint ?? "", action: add) }
                }
        }
    }
}

// MARK: - Pieces

/// Layout spruce-up 3: "the details", a mono question-and-answer card under the title. DM Mono:
/// small grey questions, medium answers, two to a row (one at accessibility sizes, so answers
/// keep the width). Each pair reads as one VoiceOver element ("First stop, Lucien").
struct NightDetailsBlock: View {
    let rows: [NightDetail]
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two columns, or one at the accessibility sizes.
    static func columns(at size: DynamicTypeSize) -> Int { size.isAccessibilitySize ? 1 : 2 }

    /// `rows` in reading order, `columns` to a line.
    static func lines(_ rows: [NightDetail], columns: Int) -> [[NightDetail]] {
        let n = max(1, columns)
        return stride(from: 0, to: rows.count, by: n).map { Array(rows[$0..<min($0 + n, rows.count)]) }
    }

    static let questionFont = Facelift.Fonts.mono(11.5, relativeTo: .caption2)
    static let answerFont = Facelift.Fonts.mono(15, relativeTo: .subheadline, medium: true)

    var body: some View {
        let columns = Self.columns(at: typeSize)
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(NightDetails.title)
                .font(Facelift.Fonts.label).foregroundColor(Theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: Theme.spaceMD) {
                ForEach(Array(Self.lines(rows, columns: columns).enumerated()), id: \.offset) { _, line in
                    GridRow {
                        ForEach(line) { cell($0) }
                        if line.count < columns {
                            Color.clear.frame(height: 0).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CGFloat(SpruceCard.coverRadius), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CGFloat(SpruceCard.coverRadius), style: .continuous)
            .strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func cell(_ row: NightDetail) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.question)
                .font(Self.questionFont).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            (Text(row.answer).foregroundColor(Theme.text)
             + (row.isHighlight
                ? Text("\u{00A0}") + Text(Image(systemName: "star.fill")).font(Theme.caption).foregroundColor(Theme.fine)
                : Text("")))
                .font(Self.answerFont)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}

/// A photo filling its frame, or the soft empty square while it loads.
private struct NightPagePhoto: View {
    let url: String
    /// The longer side of a small frame (`CachedImage`).
    var tile: CGFloat? = nil

    var body: some View {
        CachedImage(url: URL(string: url), tile: tile) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                // A link that ran out: the night page signs its photos again.
                Theme.surface.onAppear { SignedPhotoFailure.report(url) }
            default:
                Theme.surface
            }
        }
    }
}

/// One stop: its name (the star on the highlight) and one grey line. A tap shows it on the page's map, or
/// opens Maps when it has no place on it.
/// Internal, not private, so tests can measure it.
struct NightPageStopRow: View {
    let venue: Venue
    let highlight: Bool
    /// Its place on the night (1 is the first stop), in the small circle before the name.
    var number: Int? = nil
    /// The night's last stop shows when it ended too.
    var endsNight: Bool = false
    /// A photo from the stop, for the thumbnail. No photo, no thumbnail.
    var photoURL: String? = nil
    /// It's the one the map shows.
    var isPicked = false
    /// Who was there, a button of its own.
    var faces: PlaceFaces? = nil
    var onPick: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    /// `.srow`: 11 pt above and below, growing with the text.
    @ScaledMetric(relativeTo: .body) private var vertical: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) private var numberSide: CGFloat = 22

    static let nameFont = Facelift.Fonts.card(17, relativeTo: .body)
    static let metaFont = Facelift.Fonts.mono(12, relativeTo: .caption)

    private var meta: String {
        nightStopMeta(timeMinutes: venue.timeMinutes, leftMinutes: endsNight ? venue.leftMinutes : nil,
                      category: venue.category, subtype: venue.subtype, area: venue.area)
    }

    var body: some View {
        // Under the words at the largest sizes, which need the width.
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            content
            if let faces {
                faces.padding(large ? .leading : .trailing, 12).padding(.bottom, large ? 11 : 0)
            }
        }
            .faceliftCard(radius: 24)
            .overlay {
                if isPicked {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Facelift.Gradients.pastel, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if PrivatePlace.isPrivate(subtype: venue.subtype) {
            // Someone's place isn't in Maps: looking it up found some other place with that name.
            line.accessibilityElement(children: .combine)
        } else if let onPick {
            line.modifier(NightStopTap(isOn: isPicked,
                                       spoken: [venue.name, highlight ? "the highlight" : nil, meta].compactMap { $0 }.joined(separator: ", "),
                                       maps: mapsURL(venue.name, area: venue.area), inset: photoURL == nil ? 12 : 82, toggle: onPick))
        } else {
            Link(destination: mapsURL(venue.name, area: venue.area)) { line }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens in Maps")
        }
    }

    private var line: some View {
        // The facelift's stop card (`.srow`): a 58 x 62 photo, the number, the name in
        // Gelasio with the gradient star on the highlight, and the meta in mono.
        HStack(spacing: 12) {
            if let photoURL {
                Color.clear
                    .frame(width: 58, height: 62)
                    .overlay(NightPagePhoto(url: photoURL, tile: 62))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let number {
                        Text("\(number)")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(Theme.text)
                            .frame(width: numberSide, height: numberSide)
                            .background(Facelift.Colors.fill, in: Circle())
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                            .accessibilityHidden(true)
                    }
                    Text(venue.name)
                        .font(Self.nameFont).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if highlight {
                        Image(systemName: "star.fill")
                            .font(Theme.caption).foregroundStyle(Facelift.Gradients.pastel)
                            .accessibilityLabel("the highlight")
                    }
                }
                Text(meta)
                    .font(Self.metaFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, vertical)
        .contentShape(Rectangle())
    }
}

/// The big title's frame on the night page, in the scroll view's space (`NightHeaderChrome`).
struct NightTitleFrameKey: PreferenceKey {
    static let defaultValue = CGRect(x: 0, y: 10_000, width: 0, height: 0)
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

/// The faces before the people line, overlapping: you, the tagged friends (their photos), then
/// people named only in the "with" line (their initial on a dashed circle). Five at most.
private struct NightFaces: View {
    let people: NightPeople
    let tagged: [SBFriend]
    let myInitial: String
    let myId: String
    let own: OwnFaceState
    // `facesRow(…, 38)`: 38 pt faces, 8 pt overlap, a 2 pt ring in the card's color.
    /// The ring around each face: the card's color, or the sky's (#1B1722) on the sky (#367).
    var ring: Color = Theme.surface
    /// 34/38 on the sky, as in its mockup.
    var scale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 38

    var body: some View {
        let side = min(size, 56) * scale
        HStack(spacing: -8 * scale) {
            ForEach(Array(people.names.prefix(5).enumerated()), id: \.offset) { i, name in
                face(index: i, name: name, side: side)
                    .overlay(Circle().stroke(ring, lineWidth: 2))
                    .overlay { if i == 0, let add = own.add { addButton(add, side: side) } }
                    .zIndex(i == 0 && own.add != nil ? 1 : 0)
            }
        }
        .accessibilityHidden(true)
    }

    /// The plus, over a tap area of 44 pt. The row reads it to VoiceOver.
    private func addButton(_ add: @escaping () -> Void, side: CGFloat) -> some View {
        Button(action: add) {
            Color.clear.frame(width: side, height: side).addPhotoPlus(true, size: side)
                .frame(width: max(44, side), height: max(44, side))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func face(index: Int, name: String, side: CGFloat) -> some View {
        let initial = String(name.prefix(1)).uppercased()
        if index == 0 {
            if let image = own.image {
                Image(uiImage: image).resizable().scaledToFill().frame(width: side, height: side).clipShape(Circle())
            } else {
                AvatarView(url: own.url, initial: myInitial, size: side, bg: personFaceColor(myId))
            }
        } else if index <= people.taggedCount, let account = taggedFriend(named: name) {
            AvatarView(url: account.avatarUrl, initial: account.initial, size: side, bg: personFaceColor(account.id))
        } else {
            Text(initial)
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: side, height: side)
                .background(Theme.surface)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
        }
    }

    private func taggedFriend(named name: String) -> SBFriend? {
        tagged.first { firstWord(($0.displayName ?? "").isEmpty ? $0.username : $0.displayName ?? "").lowercased()
            == name.lowercased() }
    }
}

// MARK: - Make yours public? (private copy nudge)

// "Everyone else shared this night. Make yours public?" A gentle prompt on your own private
// copy of a night a friend tagged you in, once at least one other tagged friend shared theirs.
// "Not now" is remembered per night and per user. Product decision, Dec 10.

/// Where "Not now" is remembered. `UserDefaults.standard` in the app; tests pass their own suite.
struct ShareNudgeStore {
    private static let key = "lore.shareNudgeDismissed"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var dismissals: ShareNudgeDismissals {
        ShareNudgeDismissals(keys: Set(defaults.stringArray(forKey: Self.key) ?? []))
    }

    func isDismissed(userId: String, nightId: String) -> Bool {
        dismissals.isDismissed(userId: userId, nightId: nightId)
    }

    func dismiss(userId: String, nightId: String) {
        var d = dismissals
        d.dismiss(userId: userId, nightId: nightId)
        defaults.set(Array(d.keys).sorted(), forKey: Self.key)
    }
}

/// Decides whether the prompt shows, and runs its two buttons. The server calls are passed in,
/// so tests run offline.
@MainActor
final class ShareNudgeModel: ObservableObject {
    /// The line to show, or nil for no prompt.
    @Published private(set) var message: String? = nil
    @Published private(set) var saving = false
    @Published private(set) var error: String? = nil

    /// Your copy (the night on screen).
    let nightId: String
    let store: ShareNudgeStore
    /// Who "Not now" is remembered for: the account `load` ran as.
    private(set) var userId: String? = nil

    init(nightId: String, store: ShareNudgeStore = ShareNudgeStore()) {
        self.nightId = nightId
        self.store = store
    }

    /// Checks, in order: this night is a copy (`sourceId`, the friend's night it was ranked
    /// from), signed in, not dismissed, private, then who else shared. Any failure means no prompt.
    func load(sourceId: String?, userId: String?,
              isPrivate: (String) async -> Bool?,
              compareRows: (String) async throws -> [SBCompareRow]) async {
        self.userId = userId
        guard let sourceId, sourceId.lowercased() != nightId.lowercased(),
              let userId, !store.isDismissed(userId: userId, nightId: nightId),
              await isPrivate(nightId) == true,
              let rows = try? await compareRows(sourceId) else {
            message = nil
            return
        }
        let counts = shareNudgeCounts(in: rows, me: userId)
        message = shareNudgeMessage(myCopyIsPrivate: true,
                                    dismissed: store.isDismissed(userId: userId, nightId: nightId),
                                    othersShared: counts.othersShared, othersPrivate: counts.othersPrivate)
    }

    /// "Not now": hides it here and on every later visit to this night, for this account.
    func dismiss() {
        if let userId { store.dismiss(userId: userId, nightId: nightId) }
        message = nil
        error = nil
    }

    /// "Make it public": on success the prompt goes away; on failure it stays with a short reason.
    func makePublic(_ setPublic: (String) async throws -> Void) async {
        guard !saving else { return }
        saving = true
        error = nil
        do {
            try await setPublic(nightId)
            message = nil
        } catch {
            self.error = "Couldn't make it public. Try again."
        }
        saving = false
    }
}

/// The prompt itself: one warm line and two text buttons, unboxed like the rest of the page.
struct ShareNudgeCard: View {
    let message: String
    var saving: Bool = false
    var error: String? = nil
    let onMakePublic: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(message)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceLG) { buttons }
                VStack(alignment: .leading, spacing: Theme.spaceSM) { buttons }
            }
        }
        // No box (round 3): the space above sets it apart.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onMakePublic) {
            // Not in the accent: Share is the page's one accent button.
            Text(shareNudgeAction)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.text)
                .minTapTarget(alignment: .leading)
        }
        .disabled(saving)
        Button(action: onDismiss) {
            Text(shareNudgeDismiss)
                .font(Theme.body)
                .foregroundColor(Theme.textSecondary)
                .minTapTarget(alignment: .leading)
        }
        .disabled(saving)
    }
}

// MARK: - Screenshot data

/// Made-up photos, people, ranks and comments for the night page's screenshots. With one, the
/// page loads nothing. Only `NightPageShots` (DEBUG) makes one.
struct NightPageFixture {
    var photos: [NightPhotoRef] = []
    var tagged: [SBFriend] = []
    var sides: [CompareSide] = []
    var comments: [SBNightComment] = []
    /// Someone else could have ranked it, so the people line opens who ranked what.
    var canCompare = false
    var myId = "0de00000-0000-4000-8000-0000000000b0"
    var myInitial = "Y"
    /// A `NightPageAnchor` to scroll to once the page is up.
    var scrollTo: String? = nil
    /// Friends whose side of the night is in their Hall of Fame.
    var hallOfFamePeople: [HallOfFamePerson] = []
    /// PR screenshots: the route card's map is drawn, for shots with no map tiles.
    var drawsMap = false
    /// Screenshots: the night drawing itself, held this many seconds in.
    var mapHeldAt: Double? = nil
    var favorite: NightFavorite? = nil
    /// PR screenshots of the other sky layouts (V2, V3). Nil: `NightSkyVariant.current`.
    var skyVariant: NightSkyVariant? = nil
}

/// The Hall of Fame's Make room sheet, from the night's •••.
struct HallOfFameSwapRequest: Identifiable {
    let id = UUID()
    let year: Int
    let nights: [HallOfFameMark]
    let day: String
}

#if DEBUG
/// Debug builds only: the night page's screens for PR screenshots, opened with
/// `-LoreShotScreen <name>` like the rest of `ScreenshotHarness`. Made-up people and places,
/// drawn photos (`ProfileShots.photos`), no network.
///
/// - `night-page`: "Halloween", your #1 of 24: cover, title, meta line, "You, Sam, Ben and
///   Maya" with "Top 3 for all four of you", the route, Share.
/// - `night-page-scrolled`: the same, scrolled to the route and the photos.
/// - `night-page-comments`: the same, scrolled to the comments.
/// - `night-page-tagged`: a night with Sam tagged who hasn't ranked it: the people line, no
///   verdict, no photos.
/// - `night-page-solo`: a night on your own with one photo: no people line, no verdict, and the
///   quiet "Who was there? · Add people" row (E1): nobody is on it.
/// - `night-page-details`: Halloween scrolled to "the details" (layout spruce-up 3).
/// - `night-page-favorite`: the crawl scrolled to "Everyone's favorite: Employees Only" and its map, drawn.
/// - `night-page-split`: the same, "Split between Employees Only and Smalls".
/// - `night-page-draws`: the same map while the night draws itself, held between the 2nd and 3rd stop.
/// Each also takes `-dark` (`night-page-details-dark`).
enum NightPageShots {
    static let screens = ["night-page", "night-page-scrolled", "night-page-comments",
                          "night-page-tagged", "night-page-solo", "night-page-details",
                          "night-page-favorite", "night-page-split", "night-page-draws"]
    /// The sky over your night (mockup night-sky): the crawl under its real sky over Smalls at
    /// 1:20 AM (V4, light and dark, then V2 and V3), and Dinner at Dante with the moon not up yet.
    static let skyScreens = ["night-page-sky", "night-page-sky-dark", "night-page-sky-v2", "night-page-sky-v3",
                             "night-page-sky-moonless"]

    static let crawlId = "0de00000-0000-4000-8000-00000000e0a4"
    static let danteId = "0de00000-0000-4000-8000-00000000e0a5"

    static let halloweenId = "0de00000-0000-4000-8000-00000000e0a1"
    static let taggedId = "0de00000-0000-4000-8000-00000000e0a2"
    static let soloId = "0de00000-0000-4000-8000-00000000e0a3"

    static let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                              displayName: "Sam Okafor", avatarUrl: ProfileShots.avatars["sam"])
    static let ben = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "benito",
                              displayName: "Ben Ito", avatarUrl: nil)
    static let maya = SBFriend(id: ProfileShots.mayaId, username: "mayaf",
                               displayName: "Maya Fields", avatarUrl: nil)
    static let ava = SBFriend(id: "0de00000-0000-4000-8000-00000000a5a1", username: "avakim",
                              displayName: "Ava Kim", avatarUrl: nil)

    private struct Night {
        let id: String
        let title: String
        let person: String
        let date: String
        let bucket: Bucket
        let stops: [(name: String, cat: Category, area: String, time: Int?, star: Bool)]
        var tags: [SBFriend] = []
        /// Each stop's latitude and longitude, when the night has them (the sky screens).
        var places: [(Double, Double)] = []
    }

    /// 24 ranked nights: Halloween is #1, the solo night #5, the tagged night #9.
    private static var nights: [Night] {
        var out: [Night] = []
        let fillers: [(String, Category, String)] = [
            ("Bar Pisellino", .drinks, "West Village"), ("Via Carota", .dinner, "West Village"),
            ("Death & Co", .drinks, "East Village"), ("Le Bain", .club, "Meatpacking"),
        ]
        for i in 1...24 {
            switch i {
            case 1:
                out.append(Night(id: halloweenId, title: "Halloween", person: "Sam, Ben, Maya", date: "2026-10-31",
                                 bucket: .loved,
                                 stops: [("Lucien", .dinner, "East Village", 19 * 60 + 30, false),
                                         ("Dante", .drinks, "West Village", 22 * 60, false),
                                         ("Insa", .club, "Gowanus", 23 * 60 + 45, true),
                                         ("Joe's Pizza", .dinner, "Greenwich Village", 2 * 60 + 30, false)],
                                 tags: [sam, ben, maya]))
            case 2:
                out.append(Night(id: crawlId, title: "WV Holiday Bar Crawl", person: "Sam, Ava", date: "2026-12-19",
                                 bucket: .loved,
                                 stops: [("Bar Pisellino", .drinks, "West Village", 21 * 60 + 10, false),
                                         ("Employees Only", .drinks, "West Village", 23 * 60 + 5, true),
                                         ("Smalls", .club, "West Village", 60 + 20, false)],
                                 tags: [sam, ava],
                                 places: [(40.7330, -74.0033), (40.7335, -74.0061), (40.7344, -74.0027)]))
            case 3:
                out.append(Night(id: danteId, title: "Dinner at Dante", person: "Ben", date: "2026-12-04",
                                 bucket: .loved,
                                 stops: [("Dante", .dinner, "Greenwich Village", 19 * 60, true)],
                                 tags: [ben],
                                 places: [(40.7290, -74.0006)]))
            case 5:
                out.append(Night(id: soloId, title: "Just me and the bar", person: "", date: "2026-12-10",
                                 bucket: .loved,
                                 stops: [("Dante", .drinks, "West Village", 21 * 60 + 40, true),
                                         ("Los Tacos No. 1", .dinner, "Chelsea Market", 23 * 60, false)]))
            case 9:
                out.append(Night(id: taggedId, title: "Karaoke till close", person: "Sam, Jess +2", date: "2026-09-25",
                                 bucket: .loved,
                                 stops: [("Nom Wah", .dinner, "Chinatown", 20 * 60, false),
                                         ("Insa", .club, "Gowanus", 22 * 60 + 30, true)],
                                 tags: [sam]))
            default:
                let place = fillers[i % fillers.count]
                out.append(Night(id: "np\(i)", title: "Night out \(i)", person: "", date: String(format: "2026-0%d-1%d", 1 + i % 8, i % 9),
                                 bucket: i < 16 ? .loved : .fine,
                                 stops: [(place.0, place.1, place.2, 21 * 60, false)]))
            }
        }
        return out
    }

    static var database: AppDatabase {
        var db = emptyDatabase()
        for night in nights {
            var stopIds: [String] = []
            for (i, stop) in night.stops.enumerated() {
                let vid = "\(night.id)-v\(i)"
                let place = night.places.indices.contains(i) ? night.places[i] : nil
                db.items[vid] = Venue(id: vid, name: stop.name, category: stop.cat, eveningId: night.id,
                                      bucket: night.bucket, area: stop.area, timeMinutes: stop.time,
                                      latitude: place?.0 ?? places[stop.name]?.0,
                                      longitude: place?.1 ?? places[stop.name]?.1,
                                      leftMinutes: night.id == crawlId && i == night.stops.count - 1 ? 165 : nil)
                db.catRanks[stop.cat, default: []].append(vid)
                if stop.star { db.highlights.insert(vid) }
                stopIds.append(vid)
            }
            db.evenings[night.id] = Evening(id: night.id, title: night.title, person: night.person,
                                            date: night.date, stopIds: stopIds)
            db.eveningBucket[night.id] = night.bucket
            if !night.tags.isEmpty { db.nightTags[night.id] = night.tags.map { NightTag(friend: $0, stopId: nil) } }
            db.eveningRank.append(night.id)
        }
        return db
    }

    /// Where the made-up stops are, for the night page's map card.
    private static let places: [String: (Double, Double)] = [
        "Lucien": (40.7237, -73.9873), "Dante": (40.7300, -74.0009), "Insa": (40.6801, -73.9887),
        "Joe's Pizza": (40.7305, -74.0021), "Bar Pisellino": (40.7334, -74.0035),
    ]

    /// Drawn photos; the first `atStops` are each taken at that stop of `nightId` (its row's
    /// thumbnail on the night page).
    private static func photos(_ looks: [String], nightId: String? = nil, atStops: Int = 0) -> [NightPhotoRef] {
        looks.enumerated().compactMap { i, look in
            ProfileShots.photos[look].map {
                NightPhotoRef(id: String(format: "0de00000-0000-4000-8000-0000000f%04d", i), url: $0,
                              stopId: nightId != nil && i < atStops ? "\(nightId!)-v\(i)" : nil)
            }
        }
    }

    private static func comment(_ i: Int, _ user: SBFriend, _ body: String) -> SBNightComment {
        SBNightComment(id: "0de00000-0000-4000-8000-0000000c000\(i)", nightId: halloweenId, userId: user.id,
                       body: body, createdAt: "2026-11-01T1\(i):00:00Z", username: user.username)
    }

    /// The night a screen shows, and its made-up data.
    static func screen(_ name: String) -> (nightId: String, fixture: NightPageFixture) {
        // `-dark` is the same screen in Dark mode.
        let name = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        switch name {
        case "night-page-tagged":
            return (taggedId, NightPageFixture(
                tagged: [sam],
                sides: [CompareSide(name: "You", position: 9, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false)],
                canCompare: true))
        case "night-page-solo":
            return (soloId, NightPageFixture(photos: photos(["neon"])))
        case "night-page-sky", "night-page-sky-dark", "night-page-sky-v2", "night-page-sky-v3":
            let variant: NightSkyVariant? = name.hasSuffix("-v2") ? .skyHeader : name.hasSuffix("-v3") ? .skyCard : nil
            return (crawlId, NightPageFixture(
                photos: photos(["pisellino", "neon", "karaoke"]),
                tagged: [sam, ava],
                sides: [CompareSide(name: "You", position: 2, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: 1, bucket: .loved, isMe: false),
                        CompareSide(name: "Ava", position: 3, bucket: .loved, isMe: false)],
                canCompare: true, skyVariant: variant))
        case "night-page-favorite", "night-page-split", "night-page-draws":
            var fixture = NightPageFixture(
                photos: photos(["pisellino", "neon", "karaoke"], nightId: crawlId, atStops: 3),
                tagged: [sam, ava],
                sides: [CompareSide(name: "You", position: 2, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: 1, bucket: .loved, isMe: false),
                        CompareSide(name: "Ava", position: 3, bucket: .loved, isMe: false)],
                canCompare: true)
            fixture.scrollTo = NightPageAnchor.favorite
            fixture.drawsMap = true
            fixture.favorite = name == "night-page-split" ? .split("Employees Only", "Smalls") : .everyone("Employees Only")
            if name == "night-page-draws" { fixture.mapHeldAt = 1.25 }
            return (crawlId, fixture)
        case "night-page-sky-moonless":
            return (danteId, NightPageFixture(photos: photos(["dante"]), tagged: [ben]))
        default:
            var fixture = NightPageFixture(
                photos: photos(["karaoke", "neon", "lucien", "dante", "pisellino", "roof"],
                               nightId: halloweenId, atStops: 4),
                tagged: [sam, ben, maya],
                sides: [CompareSide(name: "You", position: 1, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: 1, bucket: .loved, isMe: false),
                        CompareSide(name: "Ben", position: 3, bucket: .loved, isMe: false),
                        CompareSide(name: "Maya", position: 2, bucket: .loved, isMe: false)],
                comments: [comment(1, maya, "Best Halloween yet."),
                           comment(2, sam, "Insa at midnight was unreal"),
                           comment(3, ben, "Who has the photo of the pizza line?")],
                canCompare: true)
            switch name {
            case "night-page-scrolled": fixture.scrollTo = NightPageAnchor.route
            case "night-page-details", "night-page-details-dark": fixture.scrollTo = NightPageAnchor.details
            case "night-page-comments": fixture.scrollTo = NightPageAnchor.comments
            default: break
            }
            return (halloweenId, fixture)
        }
    }
}

/// One `night-page…` screen: the night page as it opens, on the made-up library.
struct NightPageShot: View {
    let name: String
    @StateObject private var model = AppModel()
    @State private var ready = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
        }
        // On a sheet, as the app opens it.
        .sheet(isPresented: .constant(ready)) {
            let shown = NightPageShots.screen(name)
            NightRecapView(eveningId: shown.nightId, model: model, isPresented: .constant(true),
                           fixture: shown.fixture)
        }
        .onAppear {
            model.db = NightPageShots.database
            ready = true
        }
    }
}
#endif
