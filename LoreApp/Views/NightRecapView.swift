import SwiftUI
import PhotosUI
import UserNotifications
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
    /// "Everyone else shared this night. Make yours public?" on your private copy.
    @StateObject private var nudge: ShareNudgeModel
    /// What the people on the night added (photos, stops, lines), and the verdict's nudge.
    @StateObject private var contrib: NightContributionsModel
    @State private var showVerdict = false
    @State private var showNudge = false
    @State private var showAddYours = false
    @State private var showLineSheet = false
    @State private var showStopSheet = false
    @State private var contributedPhotoItems: [PhotosPickerItem] = []
    @State private var sharedPager: SharedPagerOpen? = nil
    @State private var pendingRemoval: PendingContributionRemoval? = nil
    /// Overlapping nights (flag off): friends' linked copies of this night. Nil keeps the page as today.
    @StateObject private var shared: SharedNightModel
    /// PR screenshots only: the shared night is already loaded (on a fake service) and the page is
    /// drawn as if the flag were on. Nil everywhere else.
    private let sharedPreview: Bool

    init(eveningId: String, model: AppModel, isPresented: Binding<Bool>, fixture: NightPageFixture? = nil,
         sharedPreview: SharedNightModel? = nil) {
        self.eveningId = eveningId
        self._model = ObservedObject(wrappedValue: model)
        self._isPresented = isPresented
        self.fixture = fixture
        _nudge = StateObject(wrappedValue: ShareNudgeModel(nightId: eveningId))
        _contrib = StateObject(wrappedValue: NightContributionsModel(fixture: fixture?.contributions))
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

    /// Overlapping nights (flag off): the linked shared night, when there is one to show.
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
            .task(id: uploads.landed) { await loadPhotos() }
            // Again when the copies cache changes: on a new device it fills in after your nights load.
            .task(id: rankedCopies.version) {
                guard fixture == nil else { return }
                await nudge.load(sourceId: RankedCopies.source(of: eveningId), userId: SupabaseAPI.shared.userId,
                                 isPrivate: { await SupabaseAPI.shared.nightIsPrivate(nightId: $0) },
                                 compareRows: { try await SupabaseAPI.shared.compareNight(nightId: $0) })
            }
            .task {
                guard fixture == nil, SupabaseAPI.isUUID(eveningId) else { return }
                tagFetch = await NightTagFetch.load(nightIds: [eveningId])
            }
            // Overlapping nights: does nothing with the flag off.
            .task {
                guard fixture == nil, !sharedPreview else { return }
                await shared.load(nightId: eveningId, meId: SupabaseAPI.shared.userId)
            }
            .task(id: compareSourceId ?? "") { await loadSides() }
            .task(id: "contributions|\(compareSourceId ?? "")") {
                guard fixture == nil else { return }
                await contrib.load(nightId: compareSourceId)
            }
            .task { await loadComments() }
            .background(verdictSheets)
            .background(contributionSheets)
            .onAppear(perform: openFixtureSheet)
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
            if let line = nudge.message {
                ShareNudgeCard(message: line, saving: nudge.saving, error: nudge.error,
                               onMakePublic: { Task { await nudge.makePublic { id in
                                   try await SupabaseAPI.shared.setNightPrivate(nightId: id, false)
                               } } },
                               onDismiss: { nudge.dismiss() })
                    .padding(.top, Theme.spaceLG)
            }
            // Overlapping nights (flag off): a linked shared night's verdict, faces, share and Leave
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
            if let waiting = nudgeRowText {
                nudgeRow(waiting)
                    .padding(.top, Theme.spaceMD)
            }
            if showsAddYours(contributions) {
                addYoursBanner
                    .padding(.top, Theme.spaceXL)
            }
            if SharedNightFlags.enabled, let message = contrib.message {
                Text(message)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM)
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
            // Overlapping nights (flag off): when paths differ, the route with faces (friends'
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
            // One photo is the cover itself; the grid starts at two. Once others added photos,
            // everyone's are in one grid, each labelled with who added it.
            if usesSharedGrid {
                SharedPhotoGrid(photos: sharedPhotos, showsLabels: sharedGridShowsLabels,
                                detail: contributions.flatMap { contributionPhotoCountDetail($0.photos) },
                                onOpen: { sharedPager = SharedPagerOpen(urls: sharedPhotos.map(\.url), index: $0) },
                                onRemove: { photo in
                                    pendingRemoval = PendingContributionRemoval(
                                        kind: .photo, contributionId: photo.contributionId ?? "",
                                        authorName: photo.authorName, mine: photo.mine, photoURL: photo.storedURL)
                                })
                    .padding(.top, Theme.spaceXXL)
                    .id(NightPageAnchor.photos)
            } else if photoURLs.count > 1 {
                photos
                    .padding(.top, Theme.spaceXXL)
                    .id(NightPageAnchor.photos)
            }
            if !shownLines.isEmpty {
                linesSection
                    .padding(.top, Theme.spaceXXL)
                    .id(NightPageAnchor.lines)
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
            (Text(m.lead).foregroundColor(Theme.textSecondary)
             + Text(m.rank == nil || m.lead.isEmpty ? "" : nightMetaSeparator).foregroundColor(Theme.textSecondary)
             + Text(m.rank ?? "").foregroundColor(m.isFirst ? Theme.accent : Theme.textSecondary)
                .fontWeight(m.isFirst ? .semibold : .regular))
                .font(Theme.meta)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Faces, "You, Sam, Ben and Maya", and the verdict when there is one. A tap shows who ranked
    /// what, once someone else could have ranked it.
    @ViewBuilder
    private func peopleLine(_ line: String) -> some View {
        let verdict = SharedNightFlags.enabled ? groupVerdictLine : nightVerdictLine(sides)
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
            Button {
                if SharedNightFlags.enabled, groupVerdict(sides)?.isRevealed == true {
                    showVerdict = true
                } else {
                    showCompare = true
                }
            } label: { content }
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
            if orderedStops.isEmpty && addedStops.isEmpty {
                Text("No stops on this night.")
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
            } else if addedStops.isEmpty {
                ForEach(orderedStops) { v in
                    NightPageStopRow(venue: v, highlight: model.db.highlights.contains(v.id))
                }
            } else {
                // Stops someone tagged added sit in time order, with who added them.
                ForEach(routeItems, id: \.key) { item in
                    routeRow(item.value)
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
            if contributions?.role == .tagged {
                Divider()
                Button { showAddYours = true } label: { Label("Add to the night", systemImage: "plus.square.on.square") }
                Button { Task { await contrib.muteNudges(allNights: false) } } label: {
                    Label("Mute nudges for this night", systemImage: "bell.slash")
                }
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
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text)
        }
        .disabled(deleting)
        .accessibilityLabel("More")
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
            coverURL: sharePhotoURLs.isEmpty ? photoURLs.first : shareCoverURL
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
        let index = await api.photoIndex(for: [ev], db: model.db, perStop: true, covers: true)
        guard !Task.isCancelled else { return }
        var refs = index.refsByNight[eveningId] ?? []
        var signed: [String: String] = [:]
        if refs.isEmpty, let urls = try? await api.fetchNightPhotos(nightId: eveningId) {
            refs = urls.map { NightPhotoRef(id: nil, url: $0) }
        } else if !refs.isEmpty {
            signed = await api.resolveNightPhotoURLs(refs.map(\.url))
            refs = refs.map { NightPhotoRef(id: $0.id, url: signed[$0.url] ?? $0.url, stopId: $0.stopId) }
        }
        guard !Task.isCancelled else { return }
        photoRefs = refs
        starredStopIds = index.starredStopIds[eveningId] ?? []
        venueForStop = Dictionary(index.serverStopIds.map { ($0.value.lowercased(), $0.key) },
                                  uniquingKeysWith: { first, _ in first })
        await NightCoverStore.shared.load(nightIds: [eveningId])
        let card = index.shareCardPhotosCoverFirst(nightId: ev.id, stopIds: orderedStops.map(\.id),
                                                   chosen: NightCoverStore.shared.chosen(for: ev.id))
        sharePhotoURLs = card.urls.map { signed[$0] ?? $0 }
        shareCoverURL = card.cover.map { signed[$0] ?? $0 }
        shareCover = index.shareCoverControl(nightId: ev.id) { signed[$0] ?? $0 }
        cardPhotoStops = Dictionary(card.stops.map { (signed[$0.key] ?? $0.key, $0.value) },
                                    uniquingKeysWith: { first, _ in first })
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
        revealVerdictOnce()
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
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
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
    /// What the people on the night added (the shared night page).
    var contributions: NightContributions? = nil
    /// A sheet to open once the page is up.
    var opens: NightPageSheet? = nil
    /// What the line sheet opens with.
    var lineDraft: String? = nil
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
/// - `night-page-solo`: a night on your own with one photo: no people line, no verdict.
///
/// The shared night page and the group verdict (`SharedNightFlags`, on in DEBUG):
/// - `night-page-shared`, `-shared-photos`, `-shared-lines`: Halloween as its owner, after Sam, Ben
///   and Maya added photos, lines and a stop: scrolled to the route (Ben's "Late slice" at 1:15 AM,
///   "Added by Ben"), the labelled photo grid, and the lore lines.
/// - `night-page-add-yours`: Sam's "Karaoke till close", which you were tagged on and haven't added
///   to: "You were there. Add yours". `-add-sheet` opens Add to the night from the •••, `-line` the
///   line sheet with a line typed.
/// - `night-page-waiting`: only you have ranked Halloween: "Waiting on Sam, Ben and Maya" and Nudge.
///   `-nudge`: you and Ben ranked it, "Top 3 for you and Ben", the nudge sheet open.
/// - `night-page-verdict`: the reveal, "Top 3 for all four of you". `-verdict-edge`: Ben ranked it
///   outside his top 5 ("Ranked"), and a private copy ("Someone else who was there").
/// - `night-page-verdict-card`: the verdict's share card.
enum NightPageShots {
    static let screens = ["night-page", "night-page-scrolled", "night-page-comments",
                          "night-page-tagged", "night-page-solo",
                          "night-page-shared", "night-page-shared-photos", "night-page-shared-lines",
                          "night-page-add-yours", "night-page-add-sheet", "night-page-line",
                          "night-page-waiting", "night-page-nudge",
                          "night-page-verdict", "night-page-verdict-edge", "night-page-verdict-card"]

    static let halloweenId = "0de00000-0000-4000-8000-00000000e0a1"
    static let taggedId = "0de00000-0000-4000-8000-00000000e0a2"
    static let soloId = "0de00000-0000-4000-8000-00000000e0a3"

    static let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                              displayName: "Sam Okafor", avatarUrl: ProfileShots.avatars["sam"])
    static let ben = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "benito",
                              displayName: "Ben Ito", avatarUrl: nil)
    static let maya = SBFriend(id: "0de00000-0000-4000-8000-0000000000b3", username: "maya_r",
                               displayName: "Maya Rosen", avatarUrl: nil)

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
                out.append(Night(id: soloId, title: "Late one after work", person: "", date: "2026-12-10",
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

    static let myId = "0de00000-0000-4000-8000-0000000000b0"

    private static func contributed(_ i: Int, _ look: String, by user: SBFriend?) -> NightContribPhoto? {
        guard let url = ProfileShots.photos[look] else { return nil }
        return NightContribPhoto(id: String(format: "0de00000-0000-4000-8000-0000000d%04d", i), url: url,
                                 userId: user?.id ?? myId, name: user?.displayName ?? "Riley", mine: user == nil,
                                 canRemove: true)
    }

    /// Halloween after everyone added their side, seen by you, its owner.
    static var halloweenShared: NightContributions {
        let photos = [contributed(1, "karaoke", by: nil), contributed(2, "neon", by: nil),
                      contributed(3, "lucien", by: sam), contributed(4, "dante", by: sam),
                      contributed(5, "pisellino", by: ben), contributed(6, "roof", by: maya)].compactMap { $0 }
        return NightContributions(
            nightId: halloweenId, ownerId: myId, role: .owner, photos: photos,
            lines: [NightContribLine(id: "0de00000-0000-4000-8000-0000000e0001", userId: ben.id, name: "Ben Ito",
                                     body: "the cab driver who sang ABBA", canRemove: true),
                    NightContribLine(id: "0de00000-0000-4000-8000-0000000e0002", userId: maya.id, name: "Maya Rosen",
                                     body: "Maya's cone costume got us in free", canRemove: true),
                    NightContribLine(id: "0de00000-0000-4000-8000-0000000e0003", userId: sam.id, name: "Sam Okafor",
                                     body: "we closed Insa with Dancing Queen", canRemove: true)],
            stops: [NightContribStop(id: "0de00000-0000-4000-8000-0000000f0001", userId: ben.id, name: "Ben Ito",
                                     place: "Late slice", area: "Gowanus", timeMinutes: 75, canRemove: true)])
    }

    /// Sam's night you were tagged on, before you added anything.
    static var karaokeTagged: NightContributions {
        let photos = [contributed(11, "neon", by: sam), contributed(12, "karaoke", by: sam)].compactMap { $0 }
        return NightContributions(nightId: taggedId, ownerId: sam.id, role: .tagged,
                                  photos: photos.map {
                                      NightContribPhoto(id: $0.id, url: $0.url, userId: $0.userId, name: $0.name)
                                  })
    }

    private static let everyoneRanked = [CompareSide(name: "You", position: 1, bucket: .loved, isMe: true),
                                         CompareSide(name: "Sam", position: 1, bucket: .loved, isMe: false),
                                         CompareSide(name: "Ben", position: 3, bucket: .loved, isMe: false),
                                         CompareSide(name: "Maya", position: 2, bucket: .loved, isMe: false)]

    /// The night a screen shows, and its made-up data.
    static func screen(_ name: String) -> (nightId: String, fixture: NightPageFixture) {
        switch name {
        case "night-page-add-yours", "night-page-add-sheet", "night-page-line":
            var fixture = NightPageFixture(
                tagged: [sam],
                sides: [CompareSide(name: "You", position: 9, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: 3, bucket: .loved, isMe: false)],
                canCompare: true, contributions: karaokeTagged)
            if name == "night-page-add-sheet" { fixture.opens = .addYours }
            if name == "night-page-line" {
                fixture.opens = .line
                fixture.lineDraft = "Worst decision: Joe's Pizza at 2:30 AM. Zero regrets"
            }
            return (taggedId, fixture)
        case "night-page-waiting", "night-page-nudge":
            let onlyYou = name == "night-page-waiting"
            var shared = halloweenShared
            shared = NightContributions(nightId: shared.nightId, ownerId: shared.ownerId, role: .owner,
                                        photos: shared.photos, lines: shared.lines, stops: shared.stops,
                                        nudgeable: onlyYou ? 3 : 2)
            var fixture = NightPageFixture(
                photos: photos(["karaoke", "neon", "lucien"]),
                tagged: [sam, ben, maya],
                sides: [CompareSide(name: "You", position: 2, bucket: .loved, isMe: true),
                        CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false),
                        CompareSide(name: "Ben", position: onlyYou ? nil : 3, bucket: onlyYou ? nil : .loved, isMe: false),
                        CompareSide(name: "Maya", position: nil, bucket: nil, isMe: false)],
                canCompare: true, contributions: shared)
            if !onlyYou { fixture.opens = .nudge }
            return (halloweenId, fixture)
        case "night-page-verdict", "night-page-verdict-edge", "night-page-shared", "night-page-shared-photos",
             "night-page-shared-lines":
            var fixture = NightPageFixture(
                photos: photos(["karaoke", "neon", "lucien", "dante", "pisellino", "roof"]),
                tagged: [sam, ben, maya], sides: everyoneRanked, canCompare: true, contributions: halloweenShared)
            switch name {
            case "night-page-verdict": fixture.opens = .verdict
            case "night-page-verdict-edge":
                fixture.sides = [CompareSide(name: "You", position: 1, bucket: .loved, isMe: true),
                                 CompareSide(name: "Sam", position: 2, bucket: .loved, isMe: false),
                                 CompareSide(name: "Ben", position: 9, bucket: .fine, isMe: false),
                                 .anonymous]
                fixture.opens = .verdict
            case "night-page-shared": fixture.scrollTo = NightPageAnchor.route
            case "night-page-shared-photos": fixture.scrollTo = NightPageAnchor.photos
            default: fixture.scrollTo = NightPageAnchor.lines
            }
            return (halloweenId, fixture)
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
            if ready, name == "night-page-verdict-card", let verdict = groupVerdict(NightPageShots.screen("night-page-verdict").fixture.sides) {
                // The share card, scaled to fit the screen.
                GeometryReader { geo in
                    let scale = min(geo.size.width / VerdictShareCardView.size.width,
                                    geo.size.height / VerdictShareCardView.size.height)
                    VerdictShareCardView(
                        eyebrow: groupVerdictEyebrow(nightTitle: "Halloween", nightDate: "2026-10-31"),
                        verdict: verdict, topLine: (body: "the cab driver who sang ABBA", by: "\u{2014} Ben"),
                        route: [("7:30 PM", "Lucien"), ("10 PM", "Dante"), ("11:45 PM", "Insa"), ("2:30 AM", "Joe's Pizza")])
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            } else if ready {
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

// MARK: - Shared night (Dec 13): what tagged people add, and the group verdict

// Everyone tagged on a night adds their side: photos (in the night's one grid, labelled by who
// added them), a stop the owner didn't log, and their line. Contributions only add; the owner
// can remove any of them and authors their own. Once two people have ranked the night, the
// verdict shows ("Top 3 for all four of you"), with at most one friendly nudge to the others.
// Mockups: mockups/lore/sheet-shared-night.png and sheet-verdict.png.

/// The shared night page and the group verdict. On in DEBUG builds (screenshots, tests, Xcode
/// runs), off in release until Ben applies
/// supabase/migrations/20261213210000_shared_night_contributions.sql. With it on and the migration
/// not applied, the contributions read fails as a missing function and the page shows none of it;
/// the verdict reads compare_night, which is already live. Turn it on for release here.
enum SharedNightFlags {
    #if DEBUG
    static let enabled = true
    #else
    static let enabled = false
    #endif
}

/// Loads and changes what the people on a night added to it. The server calls are passed in, so
/// tests run offline.
@MainActor
final class NightContributionsModel: ObservableObject {
    struct Calls {
        var load: (String) async throws -> NightContributions?
        var resolve: ([String]) async -> [String: String]
        var addPhoto: (Data, String) async throws -> Void
        var setLine: (String, String) async throws -> Void
        var addStop: (String, String, String?, Int?) async throws -> Void
        var remove: (NightContributionKind, String, String?) async throws -> Bool
        var nudge: (String) async throws -> Int
        var mute: (String?, Bool) async throws -> Void

        static var live: Calls {
            let api = SupabaseAPI.shared
            return Calls(
                load: { try await api.nightContributions(nightId: $0) },
                resolve: { await api.resolveNightPhotoURLs($0) },
                addPhoto: { jpeg, night in try await api.addNightContributionPhoto(jpeg, nightId: night) },
                setLine: { night, body in try await api.setNightContributionLine(nightId: night, body: body) },
                addStop: { night, name, area, time in
                    try await api.addNightContributionStop(nightId: night, name: name, area: area, timeMinutes: time)
                },
                remove: { kind, id, url in try await api.removeNightContribution(kind: kind, id: id, photoURL: url) },
                nudge: { try await api.sendVerdictNudge(nightId: $0) },
                mute: { night, muted in try await api.setVerdictNudgesMuted(nightId: night, muted: muted) })
        }
    }

    enum LoadState: Equatable {
        case idle, loading, loaded
        /// Not applied yet, offline, or not yours to see: the page shows none of it.
        case unavailable
    }

    @Published private(set) var contributions: NightContributions? = nil
    /// Stored photo url → the url to show (signed once the bucket is private).
    @Published private(set) var shownURLs: [String: String] = [:]
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var busy = false
    /// A short line after something didn't work, or after muting.
    @Published var message: String? = nil
    /// You sent this night's nudge from this page.
    @Published private(set) var nudgeSent = false

    /// The night contributions go on: the original one, never your copy of it.
    private(set) var nightId: String? = nil
    let calls: Calls

    init(calls: Calls = .live, fixture: NightContributions? = nil) {
        self.calls = calls
        if let fixture {
            contributions = fixture
            nightId = fixture.nightId
            state = .loaded
        }
    }

    func load(nightId: String?) async {
        guard SharedNightFlags.enabled, let nightId else {
            contributions = nil
            state = .idle
            return
        }
        self.nightId = nightId
        if contributions == nil { state = .loading }
        do {
            let loaded = try await calls.load(nightId)
            guard !Task.isCancelled else { return }
            contributions = loaded
            state = loaded == nil ? .unavailable : .loaded
            if let loaded, !loaded.photos.isEmpty {
                shownURLs = await calls.resolve(loaded.photos.map(\.url))
            }
        } catch {
            contributions = nil
            state = .unavailable
        }
    }

    func url(for photo: NightContribPhoto) -> String { shownURLs[photo.url] ?? photo.url }

    /// Uploads your photos, as many as you still can, then reloads.
    func addPhotos(_ images: [Data]) async {
        guard let nightId, !images.isEmpty else { return }
        busy = true
        message = nil
        let room = contributions?.photosLeft ?? nightContributionPhotoMax
        var failed = 0
        var reason: String? = nil
        for jpeg in images.prefix(room) {
            do {
                try await calls.addPhoto(jpeg, nightId)
            } catch {
                failed += 1
                reason = contributionErrorMessage(error.localizedDescription)
            }
        }
        if images.count > room {
            message = contributionErrorMessage("photo_limit")
        } else if failed > 0 {
            message = failed == images.count ? (reason ?? "Couldn't add your photos. Try again.")
                : "\(countWord(failed, "photo")) didn't upload. Try again."
        }
        busy = false
        await load(nightId: nightId)
    }

    /// Saves your line (an empty one removes it). False when it didn't save.
    @discardableResult
    func saveLine(_ text: String) async -> Bool {
        guard let nightId else { return false }
        busy = true
        message = nil
        do {
            try await calls.setLine(nightId, contributionLineSaved(text) ?? "")
            busy = false
            await load(nightId: nightId)
            return true
        } catch {
            busy = false
            message = contributionErrorMessage(error.localizedDescription)
            return false
        }
    }

    /// Adds a stop the owner didn't log. False when it didn't save.
    @discardableResult
    func addStop(name: String, area: String, timeMinutes: Int?) async -> Bool {
        guard let nightId else { return false }
        let place = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty else { return false }
        let where_ = area.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        message = nil
        do {
            try await calls.addStop(nightId, place, where_.isEmpty ? nil : where_, timeMinutes)
            busy = false
            await load(nightId: nightId)
            return true
        } catch {
            busy = false
            message = contributionErrorMessage(error.localizedDescription)
            return false
        }
    }

    func remove(_ kind: NightContributionKind, id: String, photoURL: String? = nil) async {
        guard let nightId else { return }
        busy = true
        message = nil
        do {
            let removed = try await calls.remove(kind, id, photoURL)
            if !removed { message = "That was already removed." }
        } catch {
            message = "Couldn't remove it. Try again."
        }
        busy = false
        await load(nightId: nightId)
    }

    /// One friendly nudge to everyone who hasn't ranked it. Returns how many it reached.
    @discardableResult
    func sendNudge() async -> Int? {
        guard let nightId, !nudgeSent else { return nil }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let reached = try await calls.nudge(nightId)
            nudgeSent = true
            message = reached == 0 ? "They've all had a nudge for this night already." : nil
            return reached
        } catch {
            message = "Couldn't send the nudge. Try again."
            return nil
        }
    }

    /// "Mute nudges for this night", or for every night.
    func muteNudges(allNights: Bool) async {
        guard let nightId else { return }
        do {
            try await calls.mute(allNights ? nil : nightId, true)
            message = allNights ? "Nudges are muted for every night." : "Nudges are muted for this night."
        } catch {
            message = "Couldn't mute nudges. Try again."
        }
    }
}

/// Remembers that the verdict reveal was shown, per account and night, so it opens on its own once.
struct VerdictSeenStore {
    private static let key = "lore.verdictSeen"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func entry(_ userId: String, _ nightId: String) -> String { "\(userId.lowercased())|\(nightId.lowercased())" }

    func hasSeen(userId: String, nightId: String) -> Bool {
        (defaults.stringArray(forKey: Self.key) ?? []).contains(entry(userId, nightId))
    }

    func markSeen(userId: String, nightId: String) {
        var all = Set(defaults.stringArray(forKey: Self.key) ?? [])
        all.insert(entry(userId, nightId))
        defaults.set(Array(all).sorted(), forKey: Self.key)
    }
}

/// "Mute nudges for this night" and "Mute all nudges" on a nudge's push (push-notify sends it with
/// the VERDICT_NUDGE category).
enum NudgeMute: Equatable {
    case night(String)
    case all

    static let category = "VERDICT_NUDGE"
    static let muteNightAction = "lore.nudge.muteNight"
    static let muteAllAction = "lore.nudge.muteAll"

    /// The mute a push action asks for, or nil for any other action or a payload without a night.
    init?(action: String, userInfo: [AnyHashable: Any]) {
        switch action {
        case Self.muteAllAction:
            self = .all
        case Self.muteNightAction:
            guard let raw = userInfo["night_id"] as? String, UUID(uuidString: raw) != nil else { return nil }
            self = .night(raw.lowercased())
        default:
            return nil
        }
    }

    var nightId: String? {
        if case .night(let id) = self { return id }
        return nil
    }
    /// The category push-notify puts on a nudge, with its two actions. Neither opens the app.
    static var notificationCategory: UNNotificationCategory {
        UNNotificationCategory(
            identifier: category,
            actions: [UNNotificationAction(identifier: muteNightAction, title: "Mute nudges for this night", options: []),
                      UNNotificationAction(identifier: muteAllAction, title: "Mute all nudges", options: [])],
            intentIdentifiers: [], options: [])
    }
}

// MARK: Pieces of the shared night page

/// One tile in the shared photo grid.
struct SharedGridPhoto: Identifiable, Equatable {
    let id: String
    let url: String
    let storedURL: String
    /// "You", "Sam"; shown only when several people added photos.
    let label: String
    let authorName: String
    let mine: Bool
    let canRemove: Bool
    /// Its id on the server, for removing it (nil for one of your copy's own photos).
    let contributionId: String?
}

/// Everyone's photos in one grid, three across, each with a small label for who added it.
struct SharedPhotoGrid: View {
    let photos: [SharedGridPhoto]
    let showsLabels: Bool
    let detail: String?
    let onOpen: (Int) -> Void
    let onRemove: (SharedGridPhoto) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            SimpleSectionHeading(title: "Photos", count: photos.count, detail: detail)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.spaceSM), count: 3),
                      spacing: Theme.spaceSM) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { i, photo in
                    Button { onOpen(i) } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(SharedGridImage(url: photo.url))
                            .overlay(alignment: .bottomLeading) {
                                if showsLabels {
                                    Text(photo.label)
                                        .font(Theme.caption).foregroundColor(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.black.opacity(0.55))
                                        .clipShape(Capsule())
                                        .padding(6)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusThumb, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsLabels ? "Photo \(i + 1) of \(photos.count), added by \(photo.label)"
                                                    : "Photo \(i + 1) of \(photos.count)")
                    .contextMenu {
                        if photo.canRemove, photo.contributionId != nil {
                            Button(role: .destructive) { onRemove(photo) } label: {
                                Label("Remove photo", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SharedGridImage: View {
    let url: String

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Theme.surface
            }
        }
    }
}

/// One line on the night: the quote in the serif, then "— Sam".
struct SharedLineRow: View {
    let body_: String
    let attribution: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text("\u{201C}\(body_)\u{201D}")
                .font(.system(.title3, design: .serif).italic())
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(attribution)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A stop someone tagged added: its name and "2:30 AM · Greenwich Village · Added by Ben".
struct AddedStopRow: View {
    let stop: NightContribStop

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stop.place)
                .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(addedStopMeta(stop))
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// "You were there. Add yours": for someone tagged who hasn't added anything yet. Unboxed like the
/// rest of the page; its buttons are outlined, since Share is the page's one accent button.
struct AddYoursBanner<PhotoButton: View>: View {
    let line: String
    let onLine: () -> Void
    let onStop: () -> Void
    @ViewBuilder let photoButton: () -> PhotoButton

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("You were there. Add yours")
                .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(line)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) { buttons }
                VStack(alignment: .leading, spacing: Theme.spaceSM) { buttons }
            }
            .padding(.top, Theme.spaceXS)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        photoButton()
        Button(action: onLine) { AddYoursPill(title: AddYoursItem.line.title, systemImage: "quote.opening") }
            .buttonStyle(.plain)
        Button(action: onStop) { AddYoursPill(title: "A stop", systemImage: "mappin") }
            .buttonStyle(.plain)
    }
}

/// An outlined pill: "Photos", "Your line", "A stop".
struct AddYoursPill: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
            .padding(.horizontal, Theme.spaceMD)
            .frame(minHeight: 44)
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// "Add to Halloween": the three things someone tagged can add, from the night's •••.
struct AddYoursSheet<PhotoRow: View>: View {
    let nightTitle: String
    let ownerName: String
    let onLine: () -> Void
    let onStop: () -> Void
    @ViewBuilder let photoRow: () -> PhotoRow
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text("Add to \(nightTitle.isEmpty ? "this night" : nightTitle)")
                        .font(Theme.nameSerif).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("It adds to the night. Nothing anyone else added changes.")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    photoRow()
                    Divider()
                    Button { dismiss(); onLine() } label: { AddYoursRow(item: .line) }.buttonStyle(.plain)
                    Divider()
                    Button { dismiss(); onStop() } label: { AddYoursRow(item: .stop) }.buttonStyle(.plain)
                    Text(addYoursFootnote(ownerName: ownerName))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.spaceSM)
                }
                .padding(Theme.pageEdge)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.foregroundColor(Theme.text)
                }
            }
        }
    }
}

/// One row in the Add yours sheet: title, one grey line, a chevron.
struct AddYoursRow: View {
    let item: AddYoursItem

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spaceMD) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                Text(item.detail).font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.spaceSM)
            Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "What's the story?": your one line on the night, with starters from the night itself.
struct ContributionLineSheet: View {
    let starters: [String]
    let initial: String
    let saving: Bool
    let error: String?
    let onSave: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(starters: [String], initial: String, saving: Bool, error: String?, onSave: @escaping (String) -> Void) {
        self.starters = starters
        self.initial = initial
        self.saving = saving
        self.error = error
        self.onSave = onSave
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text("What's the story?")
                        .font(Theme.nameSerif).foregroundColor(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("One line you'll all remember.")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    StarterChips(items: starters) { starter in
                        Button { text = contributionLineTyped(starter); focused = true } label: {
                            Text(starter)
                                .font(Theme.meta).foregroundColor(Theme.text)
                                .padding(.horizontal, Theme.spaceMD)
                                .frame(minHeight: 36)
                                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    TextField("Say it like you'd text it", text: $text, axis: .vertical)
                        .font(.system(.title3, design: .serif))
                        .lineLimit(2...4)
                        .focused($focused)
                        .padding(Theme.spaceMD)
                        .background(Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                        .onChange(of: text) { _, new in
                            let typed = contributionLineTyped(new)
                            if typed != new { text = typed }
                        }
                    HStack {
                        if let error {
                            Text(error).font(Theme.caption).foregroundColor(Theme.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Theme.spaceSM)
                        Text(contributionLineCounter(text))
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .monospacedDigit()
                    }
                }
                .padding(Theme.pageEdge)
            }
            .safeAreaInset(edge: .bottom) {
                Button { onSave(text) } label: {
                    Text(saving ? "Saving\u{2026}" : "Save")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.accent.opacity(contributionLineSaved(text) == nil && initial.isEmpty ? 0.4 : 1))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(saving || (contributionLineSaved(text) == nil && initial.isEmpty))
                .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
                .background(Theme.background)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundColor(Theme.text)
                }
            }
        }
    }
}

/// Chips that wrap onto as many rows as they need.
struct StarterChips<Content: View>: View {
    let items: [String]
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        WrapLayout(spacing: Theme.spaceSM) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

/// Lays its children out left to right, wrapping to a new row when one doesn't fit.
struct WrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// "A stop we missed": the place, where it is, and (if you know it) when.
struct ContributionStopSheet: View {
    let saving: Bool
    let error: String?
    let onSave: (_ name: String, _ area: String, _ timeMinutes: Int?) -> Void
    @State var name = ""
    @State var area = ""
    @State var knowsTime = false
    @State var time = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Where was it?", text: $name)
                    TextField("Neighborhood (optional)", text: $area)
                } footer: {
                    Text("It shows on the route as added by you. Nobody's own night or score changes.")
                }
                Section {
                    Toggle("I know roughly when", isOn: $knowsTime)
                    if knowsTime {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    }
                }
                if let error {
                    Section { Text(error).foregroundColor(Theme.destructive) }
                }
            }
            .navigationTitle("A stop we missed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundColor(Theme.text)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Adding\u{2026}" : "Add") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        onSave(name, area, knowsTime ? (c.hour ?? 0) * 60 + (c.minute ?? 0) : nil)
                    }
                    .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: The group verdict

/// Faces with each person's rank under them: "#1", "Ranked" (outside their top 5), nothing yet.
struct VerdictFacesRow: View {
    let verdict: GroupVerdict
    var onDark = false
    @ScaledMetric(relativeTo: .body) var size: CGFloat = 48

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceSM) {
            ForEach(Array(verdict.people.enumerated()), id: \.offset) { _, person in
                VStack(spacing: Theme.spaceXS) {
                    face(person)
                    Text(person.name)
                        .font(Theme.caption).foregroundColor(onDark ? VerdictCardInk.creamMuted : Theme.textSecondary)
                        .lineLimit(2).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let label = person.rank.label {
                        Text(label)
                            .font(person.rank.position != nil ? Font.system(.title2, design: .serif, weight: .semibold)
                                                               : Theme.caption)
                            .foregroundColor(person.isMe ? (onDark ? VerdictCardInk.roseLight : Theme.accent)
                                                         : (onDark ? VerdictCardInk.cream : Theme.text))
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func face(_ person: GroupVerdictPerson) -> some View {
        let side = min(size, 64)
        if person.isAnonymous {
            Image(systemName: "person")
                .font(Theme.body).foregroundColor(onDark ? VerdictCardInk.creamMuted : Theme.textSecondary)
                .frame(width: side, height: side)
                .overlay(Circle().strokeBorder(onDark ? VerdictCardInk.creamMuted : Theme.border,
                                               style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
        } else {
            Text(String(person.name.prefix(1)).uppercased())
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: side, height: side)
                .background(personFaceColor(person.name))
                .clipShape(Circle())
                .overlay(Circle().stroke(person.isMe ? (onDark ? VerdictCardInk.roseLight : Theme.accent) : .clear,
                                         lineWidth: 2).padding(-3))
        }
    }
}

/// "The verdict is in": the reveal, once two people have ranked the night. Dry copy, a little
/// ink-line confetti, one rose accent.
struct GroupVerdictRevealView: View {
    let eyebrow: String
    let verdict: GroupVerdict
    /// The night's top line and who wrote it, when there is one.
    let topLine: (body: String, by: String)?
    /// Draws the share card (`VerdictShareCardView`) when Share is tapped.
    let makeCard: () -> UIImage?
    let onSeeNight: () -> Void
    @State var sharing: VerdictShareImage? = nil
    @State var cardFailed = false
    @Environment(\.dismiss) var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spaceLG) {
                InkConfetti()
                    .frame(height: 120)
                    .overlay(Image(systemName: "trophy").font(.system(size: 44, weight: .light))
                        .foregroundColor(Theme.text).accessibilityHidden(true))
                Text(eyebrow)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Text(groupVerdictTitle)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                VerdictFacesRow(verdict: verdict)
                    .padding(Theme.spaceLG)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                if let line = verdict.consensus() {
                    Text(verdictSentence(line))
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Everyone ranked it on their own. A rank only shows if it's in that person's top 5.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let topLine {
                    Divider().padding(.vertical, Theme.spaceXS)
                    VStack(spacing: Theme.spaceXS) {
                        Text("\u{201C}\(topLine.body)\u{201D}")
                            .font(.system(.title3, design: .serif).italic()).foregroundColor(Theme.text)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(topLine.by).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Theme.pageEdge)
            .padding(.top, Theme.spaceXL)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.spaceSM) {
                if cardFailed {
                    Text("Couldn't build the card. Try again.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Button {
                    if let image = makeCard() {
                        cardFailed = false
                        sharing = VerdictShareImage(image: image)
                    } else {
                        cardFailed = true
                    }
                } label: {
                    Label("Share the verdict", systemImage: "square.and.arrow.up")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.accent).clipShape(Capsule())
                }
                .buttonStyle(.plain)
                Button(action: onSeeNight) {
                    Text("See the night")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
            .background(Theme.background)
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(item: $sharing) { shared in ShareSheet(items: [shared.image]) }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundColor(Theme.text)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .padding(.leading, Theme.spaceSM)
        }
    }
}

/// The consensus as a sentence: "Top 3 for all four of you." ("Your #1. Sam's #2." already ends).
func verdictSentence(_ line: String) -> String { line.hasSuffix(".") ? line : line + "." }

/// A few hand-drawn ink squiggles and plus signs, one in rose. Drawn, not animated.
struct InkConfetti: View {
    var body: some View {
        Canvas { context, size in
            var rng = SeededRNG(seed: 31)
            for i in 0..<14 {
                let x = CGFloat(rng.nextUnit()) * size.width
                let y = CGFloat(rng.nextUnit()) * size.height
                // Leave the middle for the trophy.
                if abs(x - size.width / 2) < 44 && abs(y - size.height / 2) < 44 { continue }
                var path = Path()
                if i % 3 == 0 {
                    path.move(to: CGPoint(x: x - 4, y: y)); path.addLine(to: CGPoint(x: x + 4, y: y))
                    path.move(to: CGPoint(x: x, y: y - 4)); path.addLine(to: CGPoint(x: x, y: y + 4))
                } else {
                    path.move(to: CGPoint(x: x - 7, y: y))
                    path.addCurve(to: CGPoint(x: x + 7, y: y), control1: CGPoint(x: x - 2, y: y - 6),
                                  control2: CGPoint(x: x + 2, y: y + 6))
                }
                context.stroke(path, with: .color(i == 5 ? Theme.accent : Theme.textSecondary), lineWidth: 1.2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// "Nudge Sam and Maya?": one friendly push each, a preview of exactly what they'll see.
struct VerdictNudgeSheet: View {
    let names: [String]
    let preview: (title: String, body: String)
    let sending: Bool
    let onSend: () -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                Text(verdictNudgeTitle(names))
                    .font(Theme.nameSerif).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("They each get one friendly push. Nobody else sees who was nudged.")
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("WHAT THEY'LL SEE")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, Theme.spaceSM)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.title).font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(preview.body).font(Theme.meta).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.spaceMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                .accessibilityElement(children: .combine)
                ForEach(verdictNudgeRules, id: \.self) { rule in
                    Text(rule).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.pageEdge)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.spaceSM) {
                Button(action: onSend) {
                    Label(sending ? "Sending\u{2026}" : "Send nudge", systemImage: "paperplane")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.accent).clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(sending)
                Button("Not now") { dismiss() }
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
            .background(Theme.background)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// The verdict share card's colors: the night-mode palette of share card v2 (#185).
enum VerdictCardInk {
    static let night = Color(red: 0x12 / 255, green: 0x10 / 255, blue: 0x0E / 255)
    static let wine = Color(red: 0x3C / 255, green: 0x24 / 255, blue: 0x2A / 255)
    static let cream = Color(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE6 / 255)
    static let creamMuted = Color(red: 0xA6 / 255, green: 0x9C / 255, blue: 0x92 / 255)
    static let roseLight = Color(red: 0xF2 / 255, green: 0xA8 / 255, blue: 0xB4 / 255)
}

/// "Share the verdict": a 9:16 night-mode card (share card v2's look) with the wordmark, the
/// faces and ranks shown on the reveal, the consensus in first person plural, the top line and
/// the route. Only people the reveal shows appear; private copies stay anonymous.
struct VerdictShareCardView: View {
    let eyebrow: String
    let verdict: GroupVerdict
    let topLine: (body: String, by: String)?
    let route: [(time: String, name: String)]
    var cover: UIImage? = nil

    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        ZStack {
            LinearGradient(colors: [VerdictCardInk.wine, VerdictCardInk.night], startPoint: .top, endPoint: .bottom)
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: Self.size.width, height: Self.size.height)
                    .blur(radius: 18).opacity(0.35).clipped()
                LinearGradient(colors: [.clear, VerdictCardInk.night.opacity(0.9)], startPoint: .top, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("lore.").font(.system(size: 30, weight: .semibold, design: .serif)).italic()
                    .foregroundColor(VerdictCardInk.cream)
                Text(eyebrow).font(.system(size: 11, weight: .semibold)).tracking(0.8)
                    .foregroundColor(VerdictCardInk.roseLight)
                Text(groupVerdictTitle).font(.system(size: 34, weight: .semibold, design: .serif))
                    .foregroundColor(VerdictCardInk.cream)
                    .fixedSize(horizontal: false, vertical: true)
                VerdictFacesRow(verdict: verdict, onDark: true)
                    .padding(14)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                if let line = verdict.consensus(.us) {
                    Text(verdictSentence(line)).font(.system(size: 20, weight: .semibold, design: .serif))
                        .foregroundColor(VerdictCardInk.cream)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let topLine {
                    Rectangle().fill(VerdictCardInk.roseLight).frame(width: 28, height: 1).padding(.top, 6)
                    Text("\u{201C}\(topLine.body)\u{201D}").font(.system(size: 19, design: .serif)).italic()
                        .foregroundColor(VerdictCardInk.roseLight)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(topLine.by).font(.system(size: 11)).foregroundColor(VerdictCardInk.creamMuted)
                }
                Spacer(minLength: 0)
                if !route.isEmpty {
                    Text("The route").font(.system(size: 10, weight: .semibold)).foregroundColor(VerdictCardInk.creamMuted)
                    Text(route.map { "\($0.time) \($0.name)" }.joined(separator: " \u{2192} "))
                        .font(.system(size: 14, design: .serif)).italic()
                        .foregroundColor(VerdictCardInk.cream)
                        .lineLimit(3)
                }
            }
            .padding(28)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    /// The card as an image for the share sheet: 1080 x 1920.
    @MainActor
    func rendered() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The rendered verdict card, ready for the share sheet.
struct VerdictShareImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: The night page's shared-night pieces

/// The shared photo pager: everyone's photos, opened on one.
struct SharedPagerOpen: Identifiable {
    let id = UUID()
    let urls: [String]
    let index: Int
}

/// A contribution waiting on "Remove".
struct PendingContributionRemoval: Identifiable {
    let id = UUID()
    let kind: NightContributionKind
    let contributionId: String
    let authorName: String
    let mine: Bool
    let photoURL: String?
}

/// Which sheet a screenshot opens on its own.
enum NightPageSheet: Equatable {
    case verdict, nudge, addYours, line, stop
}

extension NightPageAnchor {
    static let lines = "night-page-lines"
}

extension NightRecapView {
    /// What the people on the night added; nil with the flag off, before it loads, and before the
    /// migration is applied.
    fileprivate var contributions: NightContributions? {
        SharedNightFlags.enabled ? contrib.contributions : nil
    }

    /// The verdict's one line on the people line: the consensus once two have ranked it.
    fileprivate var groupVerdictLine: String? { groupVerdict(sides)?.consensus() }

    /// "Waiting on Sam and Maya" with Nudge, when a nudge from you would reach someone.
    fileprivate var nudgeRowText: String? {
        guard SharedNightFlags.enabled, let v = groupVerdict(sides) else { return nil }
        let nudgeable = contributions?.nudgeable ?? 0
        if verdictShowsNudge(v, nudgeable: nudgeable, sent: contrib.nudgeSent) {
            return "Waiting on \(nudgeNames(v.waitingOn))"
        }
        return verdictWaitingLine(v)
    }

    fileprivate func nudgeRow(_ text: String) -> some View {
        let canNudge = groupVerdict(sides).map {
            verdictShowsNudge($0, nudgeable: contributions?.nudgeable ?? 0, sent: contrib.nudgeSent)
        } ?? false
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                nudgeText(text)
                Spacer(minLength: Theme.spaceSM)
                if canNudge { nudgeButton }
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                nudgeText(text)
                if canNudge { nudgeButton }
            }
        }
    }

    private func nudgeText(_ text: String) -> some View {
        Text(text)
            .font(Theme.meta).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var nudgeButton: some View {
        Button { showNudge = true } label: { AddYoursPill(title: "Nudge", systemImage: "hand.wave") }
            .buttonStyle(.plain)
            .accessibilityHint("Sends one friendly push to who hasn't ranked it")
    }

    fileprivate var ownerFirstName: String {
        guard let c = contributions else { return "" }
        if let p = c.photos.first(where: { $0.userId.lowercased() == c.ownerId.lowercased() }) {
            return firstWord(p.name)
        }
        return ""
    }

    fileprivate var addYoursBanner: some View {
        AddYoursBanner(line: contributions.map { addYoursLine($0, ownerName: ownerFirstName) } ?? "",
                       onLine: { showLineSheet = true }, onStop: { showStopSheet = true }) {
            PhotosPicker(selection: $contributedPhotoItems,
                         maxSelectionCount: max(1, contributions?.photosLeft ?? 1), matching: .images) {
                AddYoursPill(title: AddYoursItem.photos.title, systemImage: "photo")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Photos

    /// Everyone's photos: the night's (owner's and others'), then your own copy's that aren't on it.
    fileprivate var sharedPhotos: [SharedGridPhoto] {
        guard let c = contributions, !c.photos.isEmpty else { return [] }
        var out = c.photos.map { p in
            SharedGridPhoto(id: p.id, url: contrib.url(for: p), storedURL: p.url,
                            label: contributorLabel(name: p.name, mine: p.mine), authorName: p.name,
                            mine: p.mine, canRemove: p.canRemove, contributionId: p.id)
        }
        if c.nightId.lowercased() != eveningId.lowercased() {
            let have = Set(out.map(\.url))
            for (i, url) in photoURLs.enumerated() where !have.contains(url) {
                out.append(SharedGridPhoto(id: "own-\(i)", url: url, storedURL: url, label: "You", authorName: "",
                                           mine: true, canRemove: false, contributionId: nil))
            }
        }
        return out
    }

    /// The shared grid takes over once someone other than the owner added a photo.
    fileprivate var usesSharedGrid: Bool {
        guard let c = contributions, !c.contributedPhotos.isEmpty else { return false }
        return sharedPhotos.count > 1
    }

    fileprivate var sharedGridShowsLabels: Bool { Set(sharedPhotos.map(\.label)).count > 1 }

    // MARK: Lines

    /// The owner's line first (from the night itself), then everyone else's.
    fileprivate var shownLines: [NightContribLine] {
        guard let c = contributions else { return [] }
        var out: [NightContribLine] = []
        if let own = c.ownerLine?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty {
            out.append(NightContribLine(id: "owner-line", userId: c.ownerId, name: ownerFirstName, body: own,
                                        mine: c.role == .owner, canRemove: false))
        }
        return out + c.lines
    }

    fileprivate var linesSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            SimpleSectionHeading(title: "Lore lines")
            ForEach(shownLines) { line in
                SharedLineRow(body_: line.body, attribution: contributionLineAttribution(line))
                    .contextMenu {
                        if line.mine, contributions?.role == .tagged {
                            Button { showLineSheet = true } label: { Label("Edit your line", systemImage: "pencil") }
                        }
                        if line.canRemove, line.id != "owner-line" {
                            Button(role: .destructive) {
                                pendingRemoval = PendingContributionRemoval(kind: .line, contributionId: line.id,
                                                                            authorName: line.name, mine: line.mine,
                                                                            photoURL: nil)
                            } label: { Label("Remove line", systemImage: "trash") }
                        }
                    }
            }
        }
    }

    /// The top line for the verdict and its card: the owner's, else the first one added.
    fileprivate var topLine: (body: String, by: String)? {
        guard let first = shownLines.first else { return nil }
        return (body: first.body, by: contributionLineAttribution(first))
    }

    // MARK: Route

    fileprivate var addedStops: [NightContribStop] { contributions?.stops ?? [] }

    fileprivate var routeItems: [(key: String, value: SharedRouteItem)] {
        let stops = orderedStops
        return sharedRoute(ownTimes: stops.map(\.timeMinutes), added: addedStops).map { item in
            switch item {
            case .own(let i): return (key: "own-\(stops[i].id)", value: item)
            case .added(let s): return (key: "added-\(s.id)", value: item)
            }
        }
    }

    @ViewBuilder
    fileprivate func routeRow(_ item: SharedRouteItem) -> some View {
        switch item {
        case .own(let i):
            let v = orderedStops[i]
            NightPageStopRow(venue: v, highlight: model.db.highlights.contains(v.id))
        case .added(let stop):
            AddedStopRow(stop: stop)
                .contextMenu {
                    if stop.canRemove {
                        Button(role: .destructive) {
                            pendingRemoval = PendingContributionRemoval(kind: .stop, contributionId: stop.id,
                                                                        authorName: stop.name, mine: stop.mine,
                                                                        photoURL: nil)
                        } label: { Label("Remove stop", systemImage: "trash") }
                    }
                }
        }
    }

    // MARK: Sheets

    fileprivate var verdictEyebrow: String {
        groupVerdictEyebrow(nightTitle: ev?.title ?? "", nightDate: ev?.date ?? "")
    }

    /// The verdict card for the share sheet.
    @MainActor
    fileprivate func verdictCard(_ v: GroupVerdict) -> UIImage? {
        let route = orderedStops.prefix(5).map { (time: $0.timeMinutes.map(routeStartTime) ?? "", name: $0.name) }
        return VerdictShareCardView(eyebrow: verdictEyebrow, verdict: v, topLine: topLine, route: route).rendered()
    }

    /// The reveal and the nudge sheet. Hung on the page's background so the page's own long
    /// modifier chain stays as it was.
    fileprivate var verdictSheets: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(isPresented: $showVerdict) {
                if let v = groupVerdict(sides) {
                    GroupVerdictRevealView(eyebrow: verdictEyebrow, verdict: v, topLine: topLine,
                                           makeCard: { verdictCard(v) },
                                           onSeeNight: { showVerdict = false })
                }
            }
            .sheet(isPresented: $showNudge) {
                if let v = groupVerdict(sides) {
                    let ranked = v.people.filter { !$0.isAnonymous && $0.rank != .notRanked }
                        .map { $0.isMe ? (sides.first(where: \.isMe)?.name ?? "") : $0.name }
                    VerdictNudgeSheet(names: v.waitingOn,
                                      preview: verdictNudgePreview(nightTitle: ev?.title ?? "", rankedNames: ranked),
                                      sending: contrib.busy,
                                      onSend: { Task { if await contrib.sendNudge() != nil { showNudge = false } } })
                        .presentationDetents([.large])
                }
            }
    }

    fileprivate var contributionSheets: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(isPresented: $showAddYours) {
                AddYoursSheet(nightTitle: ev?.title ?? "", ownerName: ownerFirstName,
                              onLine: { showLineSheet = true }, onStop: { showStopSheet = true }) {
                    PhotosPicker(selection: $contributedPhotoItems,
                                 maxSelectionCount: max(1, contributions?.photosLeft ?? 1), matching: .images) {
                        AddYoursRow(item: .photos)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showLineSheet) {
                ContributionLineSheet(
                    starters: contributionLineStarters(endMinutes: orderedStops.last?.timeMinutes,
                                                       stops: orderedStops.map(\.name),
                                                       friends: tagged.map { firstWord($0.displayName ?? $0.username) }),
                    initial: contributions?.myLine?.body ?? fixture?.lineDraft ?? "",
                    saving: contrib.busy, error: contrib.message,
                    onSave: { text in Task { if await contrib.saveLine(text) { showLineSheet = false } } })
            }
            .sheet(isPresented: $showStopSheet) {
                ContributionStopSheet(saving: contrib.busy, error: contrib.message) { name, area, time in
                    Task { if await contrib.addStop(name: name, area: area, timeMinutes: time) { showStopSheet = false } }
                }
            }
            .fullScreenCover(item: $sharedPager) { open in
                PhotoPagerView(urls: open.urls, startIndex: open.index)
            }
            .confirmationDialog(
                pendingRemoval.map { removeContributionPrompt(kind: $0.kind, authorName: $0.authorName, mine: $0.mine).title } ?? "",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible, presenting: pendingRemoval
            ) { r in
                Button("Remove", role: .destructive) {
                    Task { await contrib.remove(r.kind, id: r.contributionId, photoURL: r.photoURL) }
                }
            } message: { r in
                Text(removeContributionPrompt(kind: r.kind, authorName: r.authorName, mine: r.mine).message)
            }
            .onChange(of: contributedPhotoItems) { _, items in
                guard !items.isEmpty else { return }
                showAddYours = false
                Task { await importContributedPhotos(items) }
            }
    }

    /// Shrinks each picked photo (longest side about 1600 px, JPEG 0.8) off the main thread, then
    /// adds them to the night.
    @MainActor
    fileprivate func importContributedPhotos(_ items: [PhotosPickerItem]) async {
        var jpegs: [Data] = []
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            let jpeg = await Task.detached(priority: .userInitiated) {
                UIImage(data: raw)?.preparedForUpload().jpegData(compressionQuality: 0.8)
            }.value
            if let jpeg { jpegs.append(jpeg) }
        }
        contributedPhotoItems = []
        await contrib.addPhotos(jpegs)
    }

    /// The reveal opens on its own once per night: the first time you open the night after two
    /// people have ranked it, if you're one of them.
    fileprivate func revealVerdictOnce() {
        guard fixture == nil, SharedNightFlags.enabled, let v = groupVerdict(sides), v.isRevealed, v.iHaveRanked,
              let me = SupabaseAPI.shared.userId, let night = compareSourceId else { return }
        let store = VerdictSeenStore()
        guard !store.hasSeen(userId: me, nightId: night) else { return }
        store.markSeen(userId: me, nightId: night)
        showVerdict = true
    }

    /// Screenshots open one sheet on their own.
    fileprivate func openFixtureSheet() {
        guard let sheet = fixture?.opens else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            switch sheet {
            case .verdict: showVerdict = true
            case .nudge: showNudge = true
            case .addYours: showAddYours = true
            case .line: showLineSheet = true
            case .stop: showStopSheet = true
            }
        }
    }
}
