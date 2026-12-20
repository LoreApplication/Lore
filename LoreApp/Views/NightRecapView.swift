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
    /// The sky over the night: the page's top safe area, so the sky can run up under it.
    @State private var skyTopInset: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption) private var skyDateSize: CGFloat = 12
    @ScaledMetric(relativeTo: .title) private var skyScoreSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption2) private var skyCaptionSize: CGFloat = 10.5
    @ScaledMetric(relativeTo: .subheadline) private var skyPeopleSize: CGFloat = 14.5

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
                // The sky runs up to the top edge, under the status bar when there is one.
                .ignoresSafeArea(.container, edges: skyMoment == nil ? [] : .top)
            }
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { skyTopInset = geo.safeAreaInsets.top }
                    .onChange(of: geo.safeAreaInsets.top) { _, top in skyTopInset = top }
            })
            .background(Theme.background.ignoresSafeArea())
            // The sky has its own back and ••• buttons on it.
            .toolbar(skyMoment == nil ? .automatic : .hidden, for: .navigationBar)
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
            if let moment = skyMoment {
                // The sky over the night, behind its name (never on its photo).
                skyHeader(ev, moment: moment)
                    .padding(.horizontal, -Theme.pageEdge)
                    .padding(.top, -Theme.spaceSM)
            } else {
                if let cover = photoURLs.first {
                    coverPhoto(cover)
                        .padding(.bottom, Theme.spaceXL)
                }
                header(ev)
            }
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
            } else if skyMoment == nil, let line = people.line {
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
        Menu { moreMenuItems } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text)
        }
        .disabled(deleting)
        .accessibilityLabel("More")
    }

    /// The •••'s items (in the toolbar, or on the sky's ••• button).
    @ViewBuilder private var moreMenuItems: some View {
        ForEach(menuItems, id: \.self) { item in
            Button { run(item) } label: { Label(item.title, systemImage: item.systemImage) }
        }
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
            venuePlaces: orderedStops.map(Self.skyPlace),
            area: orderedStops.last?.area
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
        let sky = moment.sky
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

    // MARK: V4 · the print

    private func skyPrint(_ ev: Evening, sky: NightSkySnapshot, moment: NightSkyMoment) -> some View {
        NightSkyPanel(sky: sky, slot: NightSkySlot(x: 0.5, y: skyTop + 16, xIsFraction: true)) {
            VStack(alignment: .leading, spacing: 0) {
                skyButtons(glass: true)
                    .padding(.top, skyTop)
                if let cover = photoURLs.first {
                    skyPhoto(cover, aspect: 361.0 / 276.0, radius: 22)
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
            NightSkyPanel(sky: sky, slot: NightSkySlot(x: -50, y: skyTop + 66)) {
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
            if let cover = photoURLs.first {
                skyPhoto(cover, aspect: 361.0 / 212.0, radius: 26)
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
            if let cover = photoURLs.first {
                skyPhoto(cover, aspect: 393.0 / 350.0, radius: 0)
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
            NightSkyPanel(sky: sky, slot: NightSkySlot(x: -44, y: 42)) {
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

    /// Back and •••, as round glass buttons on the sky (plain circles off it).
    private func skyButtons(glass: Bool) -> some View {
        HStack {
            Button { isPresented = false } label: {
                skyCircle(glass: glass) {
                    Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .disabled(deleting)
            Spacer()
            Menu { moreMenuItems } label: {
                skyCircle(glass: glass) {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                }
            }
            .disabled(deleting)
            .accessibilityLabel("More")
        }
        .frame(height: Theme.minTarget)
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

    /// The cover as a print on the sky. A tap opens the photos on it.
    private func skyPhoto(_ url: String, aspect: CGFloat, radius: CGFloat) -> some View {
        Button { pager = PhotoPage(index: 0) } label: {
            Color.clear
                .aspectRatio(aspect, contentMode: .fit)
                .overlay(NightPagePhoto(url: url))
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(radius > 0 ? 0.08 : 0), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(radius > 0 ? 0.45 : 0), radius: 20, x: 0, y: 18)
        .accessibilityLabel("Cover photo")
        .accessibilityHint("Opens the photos")
    }

    /// The night's grey line on the sky: "Sat, Dec 19 · 3 stops · #2 of 40", in the mono.
    private var skyDate: some View {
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
        if skyScore != nil || line != nil {
            layout {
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
                       ring: skyInk(0x1B1722), scale: 34.0 / 32.0)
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
            Button { showCompare = true } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows who ranked what")
        } else {
            content.accessibilityElement(children: .combine)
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
    /// The ring around each face: the page's background, or the sky's (#1B1722) on the sky.
    var ring: Color = Theme.background
    /// 34/32 on the sky, as in the mockup.
    var scale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 32

    var body: some View {
        let side = min(size, 48) * scale
        HStack(spacing: -side * 0.25) {
            ForEach(Array(people.names.prefix(5).enumerated()), id: \.offset) { i, name in
                face(index: i, name: name, side: side)
                    .overlay(Circle().stroke(ring, lineWidth: 2))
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
    /// PR screenshots of the other sky layouts (V2, V3). Nil: `NightSkyVariant.current`.
    var skyVariant: NightSkyVariant? = nil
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
                                      latitude: place?.0, longitude: place?.1)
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
        case "night-page-sky", "night-page-sky-dark", "night-page-sky-v2", "night-page-sky-v3":
            let variant: NightSkyVariant? = name.hasSuffix("-v2") ? .skyHeader : name.hasSuffix("-v3") ? .skyCard : nil
            return (crawlId, NightPageFixture(
                photos: photos(["pisellino", "neon", "karaoke"]),
                tagged: [sam, ava],
                sides: [CompareSide(name: "You", position: 2, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: 1, bucket: .loved, isMe: false),
                        CompareSide(name: "Ava", position: 3, bucket: .loved, isMe: false)],
                canCompare: true, skyVariant: variant))
        case "night-page-sky-moonless":
            return (danteId, NightPageFixture(photos: photos(["dante"]), tagged: [ben]))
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
