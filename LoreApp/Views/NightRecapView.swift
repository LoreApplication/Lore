import SwiftUI
import UIKit
import LoreCore

/// The night page (round 3, simple): one of your nights as a memory. Opened by tapping a night.
///
/// Top to bottom: the cover photo, the title (serif) with one grey meta line, the people line
/// ("You, Sam, Ben and Maya") with its faces and, when everyone has ranked it, one verdict line,
/// then the route, the photos three across, and the comments. One accent button (Share). Every
/// other action sits in the one •••: Add a stop, Add photos, Set cover, Re-rank, Edit details.
/// Tap the thing: the cover and each photo open the photo pager (Set as cover is in it too), a
/// stop opens Maps, the people line opens who ranked what. Mockup:
/// cards-v2/round3/night-before-after.png.
struct NightRecapView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    /// DEBUG screenshots only: made-up photos, people, ranks and comments. Nothing loads.
    let fixture: NightPageFixture?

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
    /// `stops.id` of the starred stops, for the default cover.
    @State private var starredStopIds: [String] = []
    /// Lowercased `stops.id` → this phone's venue id, so the share card knows each photo's stop.
    @State private var venueForStop: [String: String] = [:]
    @State private var showShareCard = false
    @State private var showCompare = false
    @State private var showRerank = false
    @State private var showComments = false
    @State private var editing: EditNightOpen? = nil
    @State private var pager: PhotoPage? = nil
    /// How you and the friends who were there ranked it (`compare_night`). Empty until loaded,
    /// and when nobody else was tagged.
    @State private var sides: [CompareSide] = []
    @State private var comments: [SBNightComment] = []
    /// The comments sheet works on a feed post; this one stands for this night.
    @State private var commentsPost: FeedPost
    /// Redraws "who ranked what" when the copies cache changes (your nights finish loading).
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    /// The friend's night you left, if this one was your copy of it: offers the way back.
    @ObservedObject private var leftNights = LeftNightsStore.shared
    /// The night's tags from the server. `model.db.nightTags` only has tags added on this
    /// phone since launch, so a tagged night loaded from the server needs these.
    @State private var tagFetch: NightTagFetch = .idle
    /// The server's tags have been asked for, so E1's row doesn't flash while they load.
    @State private var tagsChecked = false
    /// E1: "Who was there?" opened from the night's quiet row.
    @State private var addingPeople = false
    /// "Everyone else shared this night. Make yours public?" on your private copy.
    @StateObject private var nudge: ShareNudgeModel
    /// Overlapping nights (flag on): friends' linked copies of this night. Nil keeps the page as today.
    @StateObject private var shared: SharedNightModel
    /// PR screenshots only: the shared night is already loaded (on a fake service) and the page is
    /// drawn with the flag on, whatever it is set to. Nil everywhere else.
    private let sharedPreview: Bool
    /// "Share this night" from the profile's #1 card: the share card opens once the page is up.
    private let opensShareCard: Bool
    /// Hall of Fame: your mark (the orb by the title), the friends who put their side of this
    /// night in theirs, "Send to Ben and Jake", and Make room when the year is full.
    @ObservedObject private var hallOfFame = HallOfFameStore.shared
    @State private var hallOfFamePeople: [HallOfFamePerson] = []
    @State private var hallOfFameSend: HallOfFameSendRequest?
    @State private var hallOfFameSwap: HallOfFameSwapRequest?

    init(eveningId: String, model: AppModel, isPresented: Binding<Bool>, fixture: NightPageFixture? = nil,
         sharedPreview: SharedNightModel? = nil, opensShareCard: Bool = false) {
        self.eveningId = eveningId
        self.opensShareCard = opensShareCard
        self._model = ObservedObject(wrappedValue: model)
        self._isPresented = isPresented
        self.fixture = fixture
        _nudge = StateObject(wrappedValue: ShareNudgeModel(nightId: eveningId))
        _shared = StateObject(wrappedValue: sharedPreview ?? SharedNightModel())
        self.sharedPreview = sharedPreview != nil
        let ev = model.db.evenings[eveningId]
        _commentsPost = State(initialValue: FeedPost(
            id: eveningId, who: "you", initials: "", when: "", title: ev?.title ?? "",
            person: ev?.person ?? "", score: 0, stops: [], rankContext: "", comments: 0,
            ownerId: SupabaseAPI.shared.userId, nightId: eveningId))
        if let fixture {
            _hallOfFamePeople = State(initialValue: fixture.hallOfFamePeople)
            _photoRefs = State(initialValue: fixture.photos)
            _sides = State(initialValue: fixture.sides)
            _comments = State(initialValue: fixture.comments)
        }
    }

    private var ev: Evening? { model.db.evenings[eveningId] }
    private var onServer: Bool { isServerUUID(eveningId) }

    /// `LaunchFlags.overlappingNights`, or on for a screenshot preview.
    private var overlapOn: Bool { sharedPreview || LaunchFlags.overlappingNights }

    /// Overlapping nights (flag on): the linked shared night, when there is one to show.
    private var sharedDisplay: SharedNightDisplay? {
        OverlapUI.showsSharedSection(shared.display, flag: overlapOn) ? shared.display : nil
    }

    /// The evening this night is about, so a New Year's Eve logged at 2 AM (dated Jan 1) still
    /// compares as "Our NYE, ranked".
    private var compareNightDate: String? {
        ev.map { nightOfDate($0.date, loggedAt: $0.loggedAt, calendar: .current) }
    }

    private var orderedStops: [Venue] {
        let venues = (ev?.stopIds ?? []).compactMap { model.db.items[$0] }
        return venues.sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }

    /// The photos, cover first (the chosen one, else the starred stop's, else the first).
    private var photoURLs: [String] {
        NightCover.coverFirst(photoRefs, chosen: covers.chosen(for: eveningId), starredStopIds: starredStopIds)
            .map(\.url)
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
        if let fixture { return fixture.canCompare ? eveningId : nil }
        return compareSource(nightId: eveningId, rankedFrom: RankedCopies.source(of: eveningId),
                             tagFetch: tagFetch, localTags: model.db.nightTags[eveningId] ?? [])
    }

    private var tagged: [SBFriend] {
        fixture?.tagged ?? tagFetch.friends(on: eveningId, local: model.db.nightTags[eveningId] ?? [])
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

    private var menuItems: [NightPageMenuItem] {
        nightPageMenuItems(onServer: onServer, photoCount: photoRefs.count, coversAvailable: covers.available,
                           rerankEnabled: model.rerankEnabled)
    }

    /// Accessibility text sizes: Share follows the page instead of being pinned under it.
    private var shareScrolls: Bool { ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: typeSize) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if let ev {
                        page(ev)
                    } else {
                        Text("This night is no longer available.")
                            .font(Theme.meta).foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.pageEdge)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if ev != nil && !shareScrolls {
                        shareButton
                            .padding(.horizontal, Theme.pageEdge)
                            .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceSM)
                            .background(Theme.background)
                            // The page fades out above the bar, so a heading that runs under it reads
                            // as "more below" instead of being sliced.
                            .overlay(alignment: .top) {
                                LinearGradient(colors: [Theme.background.opacity(0), Theme.background],
                                               startPoint: .top, endPoint: .bottom)
                                    .frame(height: Theme.spaceXXL)
                                    .offset(y: -Theme.spaceXXL)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                    }
                }
                .onAppear {
                    guard let anchor = fixture?.scrollTo else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(anchor, anchor: .top) }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { isPresented = false } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundColor(Theme.text)
                    }
                    .accessibilityLabel("Close")
                    .disabled(deleting)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if ev != nil { moreMenu }
                }
            }
            .interactiveDismissDisabled(deleting)
            .question("Delete this night?", message: Self.deleteMessage, action: "Delete night",
                      isPresented: $confirmDelete, onConfirm: deleteNight)
            .leaveNight(RankedCopies.source(of: eveningId) ?? "", isPresented: $confirmLeave)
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
            // Again when the copies cache changes: on a new device it fills in after your nights load.
            .task(id: rankedCopies.version) {
                guard fixture == nil else { return }
                await nudge.load(sourceId: RankedCopies.source(of: eveningId), userId: SupabaseAPI.shared.userId,
                                 isPrivate: { await SupabaseAPI.shared.nightIsPrivate(nightId: $0) },
                                 compareRows: { try await SupabaseAPI.shared.compareNight(nightId: $0) })
            }
            .task {
                guard fixture == nil, SupabaseAPI.isUUID(eveningId) else { tagsChecked = true; return }
                tagFetch = await NightTagFetch.load(nightIds: [eveningId])
                tagsChecked = true
            }
            // Overlapping nights: does nothing with the flag off.
            .task {
                guard fixture == nil, !sharedPreview else { return }
                await shared.load(nightId: eveningId, meId: SupabaseAPI.shared.userId)
            }
            .task(id: compareSourceId ?? "") { await loadSides() }
            .task { await loadComments() }
            .task {
                guard fixture == nil, onServer else { return }
                await hallOfFame.load()
                let found = await SupabaseAPI.shared.fetchHallOfFamePeople(nightIds: [eveningId])
                hallOfFamePeople = found[eveningId.lowercased()] ?? []
            }
            .hallOfFameSend($hallOfFameSend)
            .sheet(item: $hallOfFameSwap) { swap in
                HallOfFameSwapSheet(year: swap.year, nights: swap.nights,
                                    titleFor: { id in model.db.evenings[id]?.title }) { out in
                    hallOfFameSwap = nil
                    Task {
                        if await hallOfFame.swap(out: out, for: eveningId, day: swap.day) { HallOfFameHaptics.marked() }
                    }
                }
            }
            .task {
                guard opensShareCard else { return }
                // Let the page finish appearing (and its photos start loading) first.
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                showShareCard = true
            }
            .sheet(isPresented: $showShareCard) {
                ShareCardEditor(nightId: eveningId, data: shareData, isPresented: $showShareCard,
                                cover: shareCover)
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
            .sheet(isPresented: $addingPeople) {
                WhoWasThereSheet(model: model, nightId: eveningId, isPresented: $addingPeople)
            }
            .sheet(isPresented: $showRerank) {
                RerankView(target: .night(eveningId), model: model, isPresented: $showRerank)
            }
            .sheet(isPresented: $showComments, onDismiss: { Task { await loadComments() } }) {
                NightCommentsView(post: $commentsPost, isPresented: $showComments)
            }
            .fullScreenCover(item: $pager) { page in
                PhotoPagerView(urls: photoURLs, startIndex: page.index, cover: coverControl)
            }
        }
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

    private func page(_ ev: Evening) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover = photoURLs.first {
                coverPhoto(cover)
                    .padding(.bottom, Theme.spaceXL)
            }
            header(ev)
            hallOfFameSection
            if let line = nudge.message {
                ShareNudgeCard(message: line, saving: nudge.saving, error: nudge.error,
                               onMakePublic: { Task { await nudge.makePublic { id in
                                   try await SupabaseAPI.shared.setNightPrivate(nightId: id, false)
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
            } else if let line = people.line {
                peopleLine(line)
                    .padding(.top, Theme.spaceXL)
            }
            // E1: nobody on this night yet. One quiet row; it goes once anyone is added.
            if sharedDisplay == nil,
               UntaggedNight.showsAddPeopleRow(ev, tagged: tagged, tagsKnown: tagsChecked || fixture != nil) {
                WhoWasThereAskRow { addingPeople = true }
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
            Group {
                if let display = sharedDisplay, display.pathsDiffer {
                    SharedRouteList(display: display)
                } else {
                    route
                }
            }
            .padding(.top, Theme.spaceXXL)
            .id(NightPageAnchor.route)
            // One photo is the cover itself; the grid starts at two.
            if photoURLs.count > 1 {
                photos
                    .padding(.top, Theme.spaceXXL)
                    .id(NightPageAnchor.photos)
            }
            if onServer {
                commentsSection
                    .padding(.top, Theme.spaceXXL)
                    .id(NightPageAnchor.comments)
            }
            if shareScrolls {
                shareButton.padding(.top, Theme.spaceXXL)
            }
        }
        .padding(.horizontal, Theme.pageEdge)
        .padding(.top, Theme.spaceSM)
        .padding(.bottom, Theme.spaceXXL)
    }

    /// The cover, big. A tap opens the photos on it.
    private func coverPhoto(_ url: String) -> some View {
        Button { pager = PhotoPage(index: 0) } label: {
            Color.clear
                .aspectRatio(1.25, contentMode: .fit)
                .overlay(NightPagePhoto(url: url))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cover photo")
        .accessibilityHint("Opens the photos")
    }

    /// The title in the serif, the score right-aligned once scores show, and one grey meta line.
    private func header(_ ev: Evening) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            // At accessibility sizes the score goes under the title, so the title never breaks
            // mid-word ("Hal-" / "loween") to make room for it.
            let titleLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.spaceLG))
            titleLayout {
                Text(ev.title)
                    .font(Theme.nameSerif).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                if model.nightScoresVisible, let score = model.eveningScores[eveningId] {
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(String(format: "%.1f", score))
                        .font(Theme.rowScore).foregroundColor(Theme.text)
                        .monospacedDigit()
                        .fixedSize()
                        .accessibilityLabel("Score \(String(format: "%.1f", score))")
                }
            }
            let m = meta
            // At accessibility sizes the rank goes on its own line, not after a dot left hanging.
            let gap = typeSize.isAccessibilitySize ? "\n" : nightMetaSeparator
            (Text(m.lead).foregroundColor(Theme.textSecondary)
             + Text(m.rank == nil || m.lead.isEmpty ? "" : gap).foregroundColor(Theme.textSecondary)
             + Text(m.rank ?? "").foregroundColor(m.isFirst ? Theme.accent : Theme.textSecondary)
                .fontWeight(m.isFirst ? .semibold : .regular))
                .font(Theme.meta)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(m.full)
        }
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
                       myId: fixture?.myId ?? MyNightsSnapshot.shared.me ?? "me")
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let verdict {
                    Text(verdict)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if compareSourceId != nil {
            Button { showCompare = true } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows who ranked what")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    /// "The route": each stop with one grey line, the star on the highlight. A tap opens Maps.
    private var route: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            SimpleSectionHeading(title: "The route")
            if orderedStops.isEmpty {
                Text("No stops on this night.")
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
            } else {
                ForEach(orderedStops) { v in
                    NightPageStopRow(venue: v, highlight: model.db.highlights.contains(v.id))
                }
            }
        }
    }

    /// The photos, three across, cover first. A tap opens the pager on that photo.
    private var photos: some View {
        let urls = photoURLs
        return VStack(alignment: .leading, spacing: Theme.spaceLG) {
            SimpleSectionHeading(title: "Photos", count: urls.count)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.spaceSM), count: 3),
                      spacing: Theme.spaceSM) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                    Button { pager = PhotoPage(index: i) } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(NightPagePhoto(url: url))
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusThumb, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
                }
            }
        }
    }

    /// The two newest comments, then one grey link to the whole thread (or to add the first).
    private var commentsSection: some View {
        let shown = Array(comments.suffix(2))
        return VStack(alignment: .leading, spacing: Theme.spaceLG) {
            SimpleSectionHeading(title: "Comments", count: comments.isEmpty ? nil : comments.count)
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
            Button { showComments = true } label: {
                Text(nightCommentsLink(total: comments.count, shown: shown.count))
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -Theme.spaceSM)
        }
    }

    /// The one accent button.
    private var shareButton: some View {
        Button { showShareCard = true } label: {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: "square.and.arrow.up")
                Text("Share")
            }
            .font(Theme.body.weight(.semibold))
            .foregroundColor(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accent)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share this night")
    }

    /// The night's one •••: everything secondary.
    private var moreMenu: some View {
        Menu {
            ForEach(menuItems, id: \.self) { item in
                Button { run(item) } label: { Label(item.title, systemImage: item.systemImage) }
            }
            hallOfFameMenuItem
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
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text)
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
                if marked {
                    SecondaryPill(title: HallOfFame.sendTitle(hallOfFameNames), systemImage: "square.and.arrow.up") {
                        hallOfFameSend = HallOfFameSendRequest(data: shareData)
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

    private func run(_ item: NightPageMenuItem) {
        switch item {
        case .addStop: editing = EditNightOpen(focus: .addStop)
        case .addPhotos: editing = EditNightOpen(focus: .photos)
        // Opens the photos on the cover; "Set as cover" is under each of the others.
        case .setCover: pager = PhotoPage(index: 0)
        case .rerank: showRerank = true
        case .editDetails: editing = EditNightOpen(focus: .details)
        }
    }

    static let deleteMessage = "Its stops, photos, tags, likes and comments go too, for good. Friends who ranked it keep their own night."

    private func deleteNight() {
        guard !deleting else { return }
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
            hallOfFame: hallOfFame.isMarked(eveningId)
        )
    }

    // MARK: Loading

    /// The night's photos with their ids and stops, ready to show, then its chosen cover. Also
    /// the share card's photos (#216), spread across the stops like the Nights tab's card, with
    /// the cover first so the card opens with it as Main.
    @MainActor
    private func loadPhotos() async {
        guard fixture == nil, onServer, let ev = model.db.evenings[eveningId] else { return }
        let api = SupabaseAPI.shared
        // `photoIndex` signs every photo, so each ref's url is already a signed link (or the
        // public URL for one that couldn't be signed). `fetchNightPhotos` signs too. Per stop,
        // so the share card (#216) can spread its photos across the stops.
        let index = await api.photoIndex(for: [ev], db: model.db, perStop: true, covers: true)
        guard !Task.isCancelled else { return }
        var refs = index.refsByNight[eveningId] ?? []
        var loaded = index.photosLoaded
        if refs.isEmpty, let urls = try? await api.fetchNightPhotos(nightId: eveningId) {
            refs = urls.map { NightPhotoRef(id: nil, url: $0) }
            loaded = true
        }
        // Cancelled partway, the rows can arrive but not their signed links, leaving public URLs.
        guard !Task.isCancelled else { return }
        // A failed reload (offline) keeps the photos, and the stops they're tied to, already showing.
        if loaded { photoRefs = refs }
        if index.stopsLoaded {
            starredStopIds = index.starredStopIds[eveningId] ?? []
            venueForStop = Dictionary(index.serverStopIds.map { ($0.value.lowercased(), $0.key) },
                                      uniquingKeysWith: { first, _ in first })
        }
        await NightCoverStore.shared.load(nightIds: [eveningId])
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

    /// How everyone who was there ranked it, for the verdict line. Nothing on any failure.
    @MainActor
    private func loadSides() async {
        guard fixture == nil else { return }
        guard let source = compareSourceId, let me = SupabaseAPI.shared.userId,
              let rows = try? await SupabaseAPI.shared.compareNight(nightId: source) else {
            sides = []
            return
        }
        sides = compareSides(rows: compareSideRows(rows), myId: me)
    }

    @MainActor
    private func loadComments() async {
        guard fixture == nil, onServer,
              let loaded = try? await SupabaseAPI.shared.fetchComments(nightId: eveningId) else { return }
        comments = loaded
        commentsPost.comments = loaded.count
    }
}

/// Which part of Edit night the ••• opened.
struct EditNightOpen: Identifiable {
    let id = UUID()
    let focus: EditNightFocus
}

/// Where the screenshots scroll the night page to.
enum NightPageAnchor {
    static let route = "night-page-route"
    static let photos = "night-page-photos"
    static let comments = "night-page-comments"
}

extension NightPageMenuItem {
    /// The glyph beside each item in the ••• menu.
    var systemImage: String {
        switch self {
        case .addStop: return "plus"
        case .addPhotos: return "photo"
        case .setCover: return "star"
        case .rerank: return "arrow.up.arrow.down"
        case .editDetails: return "pencil"
        }
    }
}

// MARK: - Pieces

/// A photo filling its frame, or the soft empty square while it loads.
private struct NightPagePhoto: View {
    let url: String

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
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

/// One stop: its name (the star on the highlight) and one grey line. A tap opens it in Maps.
/// Internal, not private, so tests can measure it.
struct NightPageStopRow: View {
    let venue: Venue
    let highlight: Bool

    var body: some View {
        Link(destination: mapsURL(venue.name)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spaceXS) {
                    Text(venue.name)
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if highlight {
                        Image(systemName: "star.fill")
                            .font(Theme.caption).foregroundColor(Theme.fine)
                            .accessibilityLabel("the highlight")
                    }
                }
                Text(nightStopMeta(timeMinutes: venue.timeMinutes, category: venue.category,
                                   subtype: venue.subtype, area: venue.area))
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens in Maps")
    }
}

/// The faces before the people line, overlapping: you, the tagged friends (their photos), then
/// people named only in the "with" line (their initial on a dashed circle). Five at most.
private struct NightFaces: View {
    let people: NightPeople
    let tagged: [SBFriend]
    let myInitial: String
    let myId: String
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 32

    var body: some View {
        let side = min(size, 48)
        HStack(spacing: -side * 0.25) {
            ForEach(Array(people.names.prefix(5).enumerated()), id: \.offset) { i, name in
                face(index: i, name: name, side: side)
                    .overlay(Circle().stroke(Theme.background, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func face(index: Int, name: String, side: CGFloat) -> some View {
        let initial = String(name.prefix(1)).uppercased()
        if index == 0 {
            AvatarView(url: nil, initial: myInitial, size: side, bg: personFaceColor(myId))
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
        }
        .disabled(saving)
        Button(action: onDismiss) {
            Text(shareNudgeDismiss)
                .font(Theme.body)
                .foregroundColor(Theme.textSecondary)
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
enum NightPageShots {
    static let screens = ["night-page", "night-page-scrolled", "night-page-comments",
                          "night-page-tagged", "night-page-solo"]

    static let halloweenId = "0de00000-0000-4000-8000-00000000e0a1"
    static let taggedId = "0de00000-0000-4000-8000-00000000e0a2"
    static let soloId = "0de00000-0000-4000-8000-00000000e0a3"

    static let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                              displayName: "Sam Okafor", avatarUrl: ProfileShots.avatars["sam"])
    static let ben = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "benito",
                              displayName: "Ben Ito", avatarUrl: nil)
    static let maya = SBFriend(id: ProfileShots.mayaId, username: "mayaf",
                               displayName: "Maya Fields", avatarUrl: nil)

    private struct Night {
        let id: String
        let title: String
        let person: String
        let date: String
        let bucket: Bucket
        let stops: [(name: String, cat: Category, area: String, time: Int?, star: Bool)]
        var tags: [SBFriend] = []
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
                db.items[vid] = Venue(id: vid, name: stop.name, category: stop.cat, eveningId: night.id,
                                      bucket: night.bucket, area: stop.area, timeMinutes: stop.time)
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

    private static func photos(_ looks: [String]) -> [NightPhotoRef] {
        looks.enumerated().compactMap { i, look in
            ProfileShots.photos[look].map {
                NightPhotoRef(id: String(format: "0de00000-0000-4000-8000-0000000f%04d", i), url: $0)
            }
        }
    }

    private static func comment(_ i: Int, _ user: SBFriend, _ body: String) -> SBNightComment {
        SBNightComment(id: "0de00000-0000-4000-8000-0000000c000\(i)", nightId: halloweenId, userId: user.id,
                       body: body, createdAt: "2026-11-01T1\(i):00:00Z", username: user.username)
    }

    /// The night a screen shows, and its made-up data.
    static func screen(_ name: String) -> (nightId: String, fixture: NightPageFixture) {
        switch name {
        case "night-page-tagged":
            return (taggedId, NightPageFixture(
                tagged: [sam],
                sides: [CompareSide(name: "You", position: 9, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false)],
                canCompare: true))
        case "night-page-solo":
            return (soloId, NightPageFixture(photos: photos(["neon"])))
        default:
            var fixture = NightPageFixture(
                photos: photos(["karaoke", "neon", "lucien", "dante", "pisellino", "roof"]),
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
            if ready {
                let shown = NightPageShots.screen(name)
                NightRecapView(eveningId: shown.nightId, model: model, isPresented: .constant(true),
                               fixture: shown.fixture)
            }
        }
        .onAppear {
            model.db = NightPageShots.database
            ready = true
        }
    }
}
#endif
