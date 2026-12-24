import SwiftUI
import LoreCore

// Explore (behind `LaunchFlags.exploreTab`): where have my friends been going? (Noah, Dec 23 2026.)
// A full-bleed night map with one floating search bar and a bottom sheet (low, or the whole screen;
// ExplorePanelView.swift).
//
// - The low sheet is a title and one friend's night at a time, big (`ExploreNightCard`). Lore picks how
//   far back to look and the title says it: "last night", "this week" (`ExploreLatest`). Swiping moves
//   the map to each night and draws its route; a tap opens it.
// - Pulled up: your open plans, the places your friends go (`ExploreFriendPlace`), then one quiet row of
//   suggested spots. With no friend's night, that row leads, under what Explore becomes.
// - The map: a bright glow where you've logged nights, a dim one where others have, the areas' names
//   and up to 4 of your friends' faces. Tapping one opens that neighbourhood: its places as type badges,
//   and the sheet a pager of its nights. ✕ or a tap outside: back.
//
// It opens on the neighborhoods you go out in and shows nights from there (`ExploreHome`); only the
// location button goes to where you are.
//
// docs/emotion-guardrails.md, Map / Tonight / explore: only posted nights, never anyone's
// location or "out right now", no counts of people, and copy that invites.

struct ExploreView: View {
    @ObservedObject var model: AppModel
    /// Owned by RootView, so the loaded nights survive switching tabs.
    @ObservedObject var explore: ExploreModel
    /// Screenshots: start with a route picked, an area open, the search open, or the sheet up
    /// (or `stoppedAt` part of the way, as under a finger).
    private let initialSelection: String?
    private let initialArea: String?
    private let initialSearch: PeopleSearchFixture?
    private let skipsLoad: Bool

    @State private var selectedId: String?
    /// The neighbourhood the map is focused on: a glow that was tapped, or the open night's.
    @State private var focusArea: ExploreArea?
    /// The pager swipes through the open area's nights (opened from the map), rather than every
    /// night (opened from the sheet's row or list).
    @State private var areaPaging = false
    /// What Explore is about: always your home area on opening, around you once the location button
    /// is tapped.
    @State private var scope = ExploreScope.opening
    /// Your blue dot's latest fix, for Near me. Kept on the phone, never sent anywhere.
    @State private var userCoordinate: ExploreCoordinate?
    /// The night card the low sheet's row last stopped on, and the night the map drew for it (until
    /// something opens or closes).
    @State private var stoppedCard: String?
    @State private var glidedId: String?
    /// The row was swiped with the sheet over the map: the map goes to its card once it shows again.
    @State private var mapIsBehind = false
    /// The open place's page (`PlacePageView`): its photos, nights and Apple Maps.
    @State private var placePage: PlaceRef?
    /// The location button was tapped with no fix yet: the first one moves the map.
    @State private var awaitingFix = false
    /// The night the pager shows; follows `selectedId`.
    @State private var pageId: String?
    @State private var revealCount = 0
    @State private var revealTask: Task<Void, Never>?
    @State private var camera: ExploreCameraRequest?
    @State private var cameraCounter = 0
    @State private var detent: ExploreDetent
    /// The sheet's height, frame by frame. Not observed here: a drag rebuilds nothing below.
    @State private var panel: ExplorePanelMotion
    /// The raised sheet's list is built just after Explore opens (or as a finger lands on the
    /// sheet), so it's there under the cards from the first point of a drag.
    @State private var listReady: Bool
    @State private var searchOpen = false
    /// The find-friends sheet, from the page with no friends' nights.
    @State private var findingFriends = false
    @State private var recapId: String?
    @State private var peekHeight: CGFloat = 340
    @State private var peekMeasured = false
    /// The open night's own height, once it's laid out.
    @State private var focusHeight: CGFloat?
    /// The search bar, measured from the top: the sheet's handle stops below it.
    @State private var topBarHeight: CGFloat = 0
    /// The room the big card's words need at this text size.
    @ScaledMetric(relativeTo: .title2) private var cardWords: CGFloat = ExploreView.standardWords
    /// Your saved places (the map's dots and the bookmarks), the open draft night ("Try this night")
    /// and the toast.
    @StateObject private var weekSaved = WeekSavedPlaces()
    @State private var weekDraft: WeekDraft?
    @State private var weekToast: String?
    @State private var weekMessage: WeekMessage?
    /// The plans you sent and joined, and the one that's open.
    @ObservedObject private var weekPlans = WeekPlans.shared
    @State private var weekOpenPlan: WeekOpenPlan?
    /// A block made while Explore is open: that person's nights leave the map.
    @ObservedObject private var blocks = BlockList.shared
    /// Whether your own nights are private, for "Try this night" on a night of yours.
    @ObservedObject private var ownVisibility = OwnNightVisibility.shared
    /// The map was sent to a place (not an area or a night): a load landing leaves it there.
    @State private var atPlace = false
    /// The place that's open: its pin on the map and its card in the sheet.
    @State private var openSpot: ExploreOpenPlace?
    /// Only the newest place lookup may move the map.
    @State private var placeLookup = LatestRequest<String>()
    /// The person has moved the map: a load that lands afterwards leaves it where it is.
    @State private var movedByHand = false
    /// Only the newest toast's timer may hide it.
    @State private var toastTurn = LatestRequest<String>()
    /// The peek's floor at this text size, so large text never squeezes it before it's measured.
    @ScaledMetric(relativeTo: .body) private var peekFloor: CGFloat = 150
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// The lists below, kept until what they're made from changes (`ExploreListsCache`).
    @State private var cache = ExploreListsCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.nightScoresVisible) private var friendScoresVisible

    init(model: AppModel, explore: ExploreModel, loads: Bool = true,
         selected: String? = nil, area: String? = nil, detent: ExploreDetent = .low,
         stoppedAt: Double? = nil, search: PeopleSearchFixture? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self._explore = ObservedObject(wrappedValue: explore)
        self.initialSelection = selected
        self.initialArea = area
        self._detent = State(initialValue: detent)
        self._panel = State(initialValue: ExplorePanelMotion(detent: detent, stoppedAt: stoppedAt))
        self._listReady = State(initialValue: detent == .full || stoppedAt != nil)
        self.initialSearch = search
        self.skipsLoad = !loads
    }

    // MARK: What's on the map

    /// The neighborhoods you go out in, Manhattan until you've logged a night (`ExploreHome`).
    private var home: ExploreHome { cache.home(model: model, now: explore.now()) }
    /// Whose nights show, on the map and in the list.
    private var reach: ExploreReach { scope.reach(home: home, you: userCoordinate) }

    private var listsKey: ExploreListsCache.Key {
        ExploreListsCache.key(model: model, explore: explore)
    }
    private var focusKey: ExploreListsCache.FocusKey {
        ExploreListsCache.FocusKey(lists: listsKey, areaId: focusArea?.id, selectedId: selectedId)
    }
    /// Every list on the screen (`ExploreRouteLists`), rebuilt only when what it's made from changes.
    private var lists: ExploreRouteLists { cache.lists(listsKey, model: model, explore: explore) }

    /// Every night the map can draw.
    private var allRoutes: [ExploreRoute] { lists.all }
    private var selected: ExploreRoute? {
        guard let selectedId else { return nil }
        return allRoutes.first { $0.id == selectedId }
    }
    /// The friends' nights Explore shows: the big cards, and the pager.
    private var browseRoutes: [ExploreRoute] { lists.browse }
    private var locationAllowed: Bool { LocationManager.shared.hasPermission }

    /// The glowing areas: posted nights (your friends', yours, crowd routes) and the server's heat.
    private var highlights: [ExploreHighlight] { lists.highlights }
    private var focusedHighlight: ExploreHighlight? {
        guard let id = focusArea?.id else { return nil }
        return highlights.first { $0.id == id }
    }
    /// The open area's nights, in the sheet's order.
    private var areaRoutes: [ExploreRoute] {
        guard let h = focusedHighlight else { return [] }
        return cache.areaRoutes(focusKey) { ExploreHighlights.routes(in: h, from: lists.all) }
    }
    /// What the pager swipes through.
    private var pagerRoutes: [ExploreRoute] { areaPaging ? areaRoutes : browseRoutes }
    /// A night, an area or a place is open: the map is in focus mode and the sheet shows it.
    private var focusOpen: Bool { selected != nil || focusArea != nil || openSpot != nil }

    /// The map's focus: the open area's places (or the open night's), and how far it reaches.
    private var mapFocus: ExploreMapFocus? {
        if let openSpot {
            guard let c = openSpot.coordinate else { return nil }
            let stop = ExploreStop(name: openSpot.name, coordinate: c,
                                   category: PlacePicture.curated(openSpot.name, area: openSpot.area)?.category.rawValue)
            return ExploreMapFocus(areaId: nil, center: c, radiusMeters: 500, venues: [ExploreVenue(stop: stop, routeId: "")])
        }
        guard focusOpen else { return nil }
        return cache.mapFocus(focusKey) { makeMapFocus() }
    }

    private func makeMapFocus() -> ExploreMapFocus? {
        let h = focusedHighlight
        // The open night joins the area's, so its places and its reach count too.
        let source = ExploreBrowse.withSelected(areaRoutes, from: allRoutes, selectedId: selectedId)
        var venues: [ExploreVenue] = []
        for r in source {
            for s in r.stops where focusArea == nil || r.id == selectedId
                || ExploreNeighbourhoods.area(for: s.coordinate).id == focusArea?.id {
                if !venues.contains(where: { $0.stop.coordinate.distance(to: s.coordinate) < ExploreRouteBuilder.samePlaceMeters }) {
                    venues.append(ExploreVenue(stop: s, routeId: r.id))
                }
            }
        }
        let points = venues.map(\.stop.coordinate) + (h.map { [$0.center] } ?? [])
        guard let middle = h?.center ?? ExploreRegion.fitting(points)?.center else { return nil }
        let reach = points.map { $0.distance(to: middle) }.max() ?? 0
        // Room around the area, so a tap near its edge doesn't close it.
        return ExploreMapFocus(areaId: focusArea?.id, center: middle,
                               radiusMeters: max(h?.radiusMeters ?? 0, reach) + 500, venues: venues)
    }

    /// Where the first load stands. Screenshots hand their nights in, so they're loaded.
    private var loadPhase: ExploreLoadPhase {
        #if DEBUG
        if LoadingShots.isOn { return .loading }
        #endif
        return skipsLoad ? .loaded : explore.phase
    }

    // The sheet's type (Facelift v2): Gelasio for the title, the sections and the names, DM Mono for
    // the small lines.
    static let titleFont = Facelift.Fonts.serif(32, relativeTo: .title)
    static let focusTitleFont = Facelift.Fonts.serif(22, relativeTo: .title3)
    static let sectionFont = Facelift.Fonts.serif(26, relativeTo: .title2)
    static let nameFont = Facelift.Fonts.card(17, relativeTo: .body)
    static let smallFont = Facelift.Fonts.label

    var body: some View {
        watched(screen)
    }

    /// Nothing on the map moves on its own: Reduce Motion, tests and screenshots.
    private var still: Bool { reduceMotion || MotionEnv.still }

    /// What Explore reacts to besides taps: a block, a follow or an unfollow, coming back to Lore,
    /// the open night leaving, and one of your own nights opening (its visibility decides "Try
    /// this night").
    private func watched<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: reach, initial: true) { _, area in explore.look(at: area) }
            .onChange(of: lists.lead?.id) { old, new in leadChanged(from: old, to: new) }
            .onChange(of: explore.requestedPlace, initial: true) { _, asked in
                guard asked != nil, let place = explore.takeRequestedPlace() else { return }
                searchOpen = false
                recapId = nil
                openPlace(place)
            }
            // Your nights finished loading and they're somewhere else: open there after all.
            .onChange(of: home.center) { old, new in
                guard scope == .home, ExploreBrowse.shouldReframe(previous: old, new: new),
                      ExploreFirstFrame.frames(focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand) else { return }
                frameOpening(animated: true)
            }
            .onChange(of: blocks.ids) { _, ids in
                explore.removeBlocked(ids)
                refreshWeekPlans()
            }
            .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
                followChanged(note)
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, !skipsLoad else { return }
                Task { await explore.refreshIfStale() }
                // Someone may have joined, or a plan's 3 days run out, while Lore was away.
                refreshWeekPlans()
            }
            .onChange(of: lists.allIds) { _, _ in closeIfGone() }
            .onChange(of: selectedId) { _, _ in loadOwnVisibility() }
    }

    private func refreshWeekPlans() {
        guard LaunchFlags.weekRhythm, !skipsLoad else { return }
        Task { @MainActor in await weekPlans.refresh() }
    }

    private func followChanged(_ note: Notification) {
        guard !skipsLoad, let change = followStateChange(note) else { return }
        Task { await explore.followChanged(userId: change.userId, state: change.state.rawValue) }
    }

    /// The open night was refreshed away (deleted, its owner blocked, or the list no longer has
    /// it), or the open area stopped glowing: back to the browser. The sheet used to stay on
    /// "ideas" for the area, with a pager pointing at a night that was gone.
    private func closeIfGone() {
        if !ExploreBrowse.keepsSelection(selectedId, in: allRoutes) {
            closeFocus()
        } else if selectedId == nil, focusArea != nil, focusedHighlight == nil {
            closeFocus()
        }
    }

    /// One of your own nights opened: find out whether it's private before offering Try this
    /// night (the feed's rule).
    private func loadOwnVisibility() {
        guard !skipsLoad, let r = selected, r.kind == .mine, let id = r.nightId,
              ownVisibility.isPrivate(id) == nil else { return }
        Task { await ownVisibility.load([id]) }
    }

    private var screen: some View {
        GeometryReader { geo in
            let total = geo.size.height
            // The low sheet's or the open night's: raising the sheet covers the map, and changes
            // nothing on it.
            let sheetHeight = lowHeight(total: total)
            let pinsFit = Self.showsPins(total: total, sheet: sheetHeight, topBar: topBarHeight)
            let mapTop: CGFloat = pinsFit ? geo.safeAreaInsets.top + topBarHeight : 0
            let faces: [ExploreFaceSpot] = pinsFit
                ? cache.faces(listsKey) { ExploreFaceSpot.make(highlights: highlights, order: lists.all) } : []
            ZStack(alignment: .top) {
                ExploreMapView(routes: allRoutes, highlights: highlights, focus: mapFocus,
                               faces: faces,
                               dark: scheme == .dark, selectedId: selectedId ?? glidedId, revealCount: revealCount, camera: camera,
                               showsUserLocation: LocationManager.shared.hasPermission,
                               // Decoration gives way to reading at the accessibility sizes.
                               showsLights: pinsFit && !typeSize.isAccessibilitySize,
                               animatesLights: !still,
                               showsLabels: pinsFit,
                               topInset: mapTop,
                               // Keeps Apple's Maps logo and Legal link above the sheet.
                               bottomInset: ExploreView.legalInset(sheet: sheetHeight, total: total,
                                                                   topBar: topBarHeight > 0 ? topBarHeight : nil),
                               savedDots: LaunchFlags.weekRhythm ? weekSaved.dots : [],
                               onSelect: { id in if let id { select(id) } },
                               onHighlight: { openArea($0) },
                               onFace: { area, night in openArea(area, at: night) },
                               onTapOutside: { backToCity() },
                               onMovedByHand: {
                                   if !movedByHand { movedByHand = true }
                               },
                               onUserLocation: { c in
                                   // Only a real move (200 m) reorders the nights, so cards don't
                                   // shuffle while you swipe.
                                   if let old = userCoordinate, old.distance(to: c) < 200 { return }
                                   userCoordinate = c
                                   // Only the fix the location button is waiting for moves the map.
                                   let inUse = !ExploreFirstFrame.frames(focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand)
                                   if scope.followsFix(awaited: awaitingFix, inUse: inUse) { frameMap(animated: true) }
                                   awaitingFix = false
                               })
                    .ignoresSafeArea(edges: .top)
                    .accessibilityLabel("Map of nights")
                    .accessibilityHidden(coversMap || searchOpen)

                // A soft scrim under the status bar and the search bar.
                LinearGradient(colors: [(scheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7)), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 90)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)

                // Over the sheet, which comes up behind it.
                HStack(spacing: Theme.spaceSM) {
                    searchBar
                    if coversMap {
                        ExploreMapButton { panel.go(to: .low) }
                            .transition(.opacity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(searchOpen)
                .padding(.horizontal, Theme.spaceLG)
                .padding(.top, Theme.spaceSM)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { topBarHeight = g.size.height + Theme.spaceSM }
                        .onChange(of: g.size.height) { _, h in topBarHeight = h + Theme.spaceSM }
                })
                .zIndex(1)

                // Not where a tall sheet (large text) leaves it no map to sit on.
                if locationAllowed && !focusOpen && total - sheetHeight - topBarHeight >= Self.locateRoom {
                    locateButton
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, Theme.spaceLG)
                        .padding(.bottom, Theme.spaceMD)
                        .modifier(ExplorePanelRider(motion: panel))
                        .accessibilityHidden(coversMap || searchOpen)
                        .transition(.opacity)
                }

                if LaunchFlags.weekRhythm && !weekSaved.dots.isEmpty && !focusOpen && !typeSize.isAccessibilitySize {
                    WeekMapLegend()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, Theme.spaceLG)
                        .padding(.bottom, Theme.spaceMD)
                        .modifier(ExplorePanelRider(motion: panel))
                        .accessibilityHidden(coversMap || searchOpen)
                        .allowsHitTesting(false)
                }

                sheet(total: total, width: geo.size.width, safeTop: geo.safeAreaInsets.top)
                    // The open search is all there is to hear, as it's all there is to see.
                    .accessibilityHidden(searchOpen)

                if searchOpen {
                    PeopleSearchView(nights: LibrarySearch.nights(model.db), places: LibrarySearch.places(model.db),
                                     onClose: { searchOpen = false },
                                     onNight: { id in recapId = id },
                                     onPlace: { place in
                                         searchOpen = false
                                         // Someone's place has no spot on purpose: it's never looked up.
                                         guard let c = place.coordinate else { return showWeekToast(WeekCopy.noSpotToast) }
                                         openPlace(WeekPlace(name: place.name, area: place.area,
                                                             latitude: c.latitude, longitude: c.longitude))
                                     },
                                     fixture: initialSearch)
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
        }
        .friendProfileHost()
        // Leaving Explore lets its cards rise in again next time.
        .riseInScope("explore")
        // The week's rhythm: the draft night over Explore, its toast and Send the plan's sheets.
        .modifier(WeekExploreChrome(draft: $weekDraft, toast: weekToast, message: $weekMessage,
                                    openPlan: $weekOpenPlan, onBack: { closeWeekDraft() }))
        .task { if LaunchFlags.weekRhythm && !skipsLoad { await weekPlans.refresh() } }
        .task { if LaunchFlags.weekRhythm && !skipsLoad { await weekSaved.refresh() } }
        // Saving there changes the same Want to try as the bookmark here.
        .sheet(item: $placePage, onDismiss: { if !skipsLoad { Task { await weekSaved.refresh() } } }) { place in
            PlaceSheet(place: place, model: model,
                       isPresented: Binding(get: { placePage != nil }, set: { if !$0 { placePage = nil } }))
        }
        .sheet(item: Binding(get: { recapId.map { IdentifiableStr(value: $0) } }, set: { recapId = $0?.value })) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recapId != nil }, set: { if !$0 { recapId = nil } }))
        }
        .sheet(isPresented: $findingFriends) {
            PeopleSearchSheet(startWithContacts: ContactSync.permissionStatus().canRead)
        }
        .task {
            if initialSearch != nil { searchOpen = true }
            explore.look(at: reach)
            if skipsLoad {
                // Screenshots hand their nights in, and remember nothing.
                explore.leadStore = ExploreLeadStore(defaults: nil)
                explore.chooseLead()
            } else {
                // Open where the map will stay: your home area is known before anything loads.
                if ExploreFirstFrame.framesBeforeLoad(
                    knowsWhere: true,
                    opensOnNight: initialArea != nil || initialSelection != nil,
                    focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand) {
                    frameOpening(animated: false)
                }
                await explore.load()
            }
            guard !Task.isCancelled else { return }
            if let initialArea {
                openArea(initialArea, animate: false)
            } else if let initialSelection {
                select(initialSelection, animate: false)
            } else if !showsLead, ExploreFirstFrame.frames(focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand) {
                frameOpening(animated: false)
            }
        }
        .onChange(of: scope) { _, _ in
            stoppedCard = nil
            mapIsBehind = false
            closeFocus()
            frameMap(animated: true)
        }
    }

    // MARK: Search bar and the locate button

    private var searchBar: some View {
        Button(action: { withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.2)) { searchOpen = true } }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(Theme.textSecondary)
                ViewThatFits(in: .horizontal) {
                    Text(ExplorePeekCopy.searchPlaceholder).lineLimit(1)
                    Text("Search").lineLimit(1)
                }
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceLG).padding(.vertical, 13)
            // As tall alone as beside the Map button, so nothing under it moves.
            .frame(minHeight: Facelift.minTarget)
            // A solid box, so the hint keeps 4.5:1 whatever the map shows under it.
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous).stroke(Theme.border))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ExplorePeekCopy.searchPlaceholder)
        .accessibilityAddTraits(.isSearchField)
        .accessibilityIdentifier("explore.search")
    }

    /// The one thing that takes you to where you are, and shows the nights near you there. Opening
    /// Explore again is back in your home area.
    private var locateButton: some View {
        Button(action: {
            glidedId = nil
            userCoordinate = LocationManager.shared.lastKnownCoordinate ?? userCoordinate
            awaitingFix = userCoordinate == nil
            if scope == .nearMe { frameMap(animated: true) } else { scope = .nearMe }
        }) {
            Image(systemName: scope == .nearMe ? "location.fill" : "location")
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text)
                .frame(width: 48, height: 48)
                .background(Theme.surface, in: Circle())
                .overlay(Circle().stroke(Theme.border))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ExploreScope.nearMe.label)
        .accessibilityAddTraits(scope == .nearMe ? .isSelected : [])
        .accessibilityIdentifier("explore.locate")
    }

    // MARK: The sheet's sizes

    /// The tallest a focus card gets: most of the screen at the accessibility sizes, 62% otherwise.
    private func peekCap(_ total: CGFloat) -> CGFloat {
        Self.peekCap(total: total, accessibility: typeSize.isAccessibilitySize, topBar: topBarHeight)
    }

    /// The map's bottom margin: the sheet's height, so Apple's Maps logo and Legal link (required
    /// by MapKit's terms) sit just above the sheet. At most the strip under the search bar once it's
    /// measured (`topBar`), else 70% of the screen, so it's never pushed off screen.
    static func legalInset(sheet: CGFloat, total: CGFloat, topBar: CGFloat? = nil) -> CGFloat {
        let ceiling = topBar.map { total - max(96, $0 + attributionRoom) } ?? total * 0.7
        return max(0, min(sheet, ceiling))
    }

    /// The strip of map kept open between the search bar and the tallest peek, for Apple's Maps
    /// logo and Legal link.
    static let attributionRoom: CGFloat = 36

    /// `topBar`: what's above the map, measured. At the accessibility sizes the sheet stops
    /// `attributionRoom` below it.
    static func peekCap(total: CGFloat, accessibility: Bool, topBar: CGFloat = 0) -> CGFloat {
        let underTopBar = total - max(96, topBar + attributionRoom)
        return accessibility ? underTopBar : min(total * 0.62, underTopBar)
    }

    /// The least open map that still fits the 48 pt locate button and its margins.
    static let locateRoom: CGFloat = 72

    /// The least open map that still fits a face with its area's name above it.
    static let pinRoom: CGFloat = 100

    /// Whether the strip of map between the search bar and the sheet has room for the faces, names
    /// and lights. With less, they'd sit behind the search bar and the status bar, so only the
    /// glows stay.
    static func showsPins(total: CGFloat, sheet: CGFloat, topBar: CGFloat) -> Bool {
        total - sheet - topBar >= pinRoom
    }

    /// The raised sheet's handle stops under the search bar at every text size; its page goes on to
    /// the top of the screen (`ExplorePanelBounds.approach`).
    static func fullHeight(total: CGFloat, topBar: CGFloat) -> CGFloat {
        max(total - max(72, topBar), total * 0.5)
    }

    /// How far the tab bar's + rises into the sheet: its 22 pt offset plus its 6 pt ring.
    static let plusOverhang: CGFloat = 28
    /// Room under the peek's content and under a focus card, so the + never covers either.
    static let peekBottomRoom: CGFloat = 30
    static let footerBottomRoom: CGFloat = 34

    /// The big card in a panel this wide: with another after it, 28 pt of that one shows.
    static func cardWidth(panel: CGFloat, count: Int) -> CGFloat {
        max(0, panel - 2 * Theme.spaceLG - (count > 1 ? 24 : 0))
    }

    /// The part of the big card that is only picture: less on a small phone, so there's map left, and
    /// less as the words grow, so the low sheet still shows the last of them.
    static func cardPicture(total: CGFloat, accessibility: Bool, words: CGFloat = standardWords) -> CGFloat {
        accessibility ? 60 : max(min(max(total * 0.16, 60), 120) - max(0, words - standardWords), 60)
    }

    /// The room the big card's words need at the standard text size.
    static let standardWords: CGFloat = 154

    /// The low sheet's height, or the open night's.
    private func lowHeight(total: CGFloat) -> CGFloat {
        let fit = focusOpen ? focusHeight ?? peekHeight : peekHeight
        return min(max(fit, peekFloor), peekCap(total))
    }

    private func panelBounds(total: CGFloat) -> ExplorePanelBounds {
        let low = lowHeight(total: total)
        let full = Self.fullHeight(total: total, topBar: topBarHeight)
        // Short of the tallest low sheet, so over the map its corners are always round.
        let approach = min(160, full - peekCap(total))
        return ExplorePanelBounds(low: Double(low), full: Double(focusOpen ? low : full), ceiling: Double(full),
                                  approach: Double(approach), closes: focusOpen)
    }

    /// The raised sheet is all there is to see and touch: the map is behind it.
    private var coversMap: Bool { detent == .full && !focusOpen }

    private func sheet(total: CGFloat, width: CGFloat, safeTop: CGFloat) -> some View {
        let bounds = panelBounds(total: total)
        let measured = topBarHeight > 0 && peekMeasured
        return ExplorePanelView(motion: panel, bounds: bounds, total: total, safeTop: safeTop, detent: detent) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) { peek(width: width, total: total) }
                    .loaderFades(loadPhase == .loading && browseRoutes.isEmpty)
                    // Always there, so nothing under it moves as the sheet is raised.
                    .padding(.bottom, Self.peekBottomRoom)
                    .background(sheetProbe { h in
                        peekHeight = h
                        peekMeasured = true
                    })
                if listReady {
                    list
                        // Closer to the cards, still out of sight below the low sheet.
                        .padding(.top, -Theme.spaceMD)
                        .padding(.bottom, Self.peekBottomRoom)
                        .accessibilityHidden(detent == .low)
                }
            }
        } night: {
            VStack(alignment: .leading, spacing: 0) { focusSheet(selected) }
                .padding(.bottom, Self.footerBottomRoom)
                .background(sheetProbe { h in focusHeight = h })
        }
        .onChange(of: measured ? bounds : nil, initial: true) { _, new in
            if let new { panel.place(new) }
        }
        .onChange(of: detent) { _, new in
            panel.go(to: new)
            if new == .low { mapShows() }
        }
        // The next night starts from its own height.
        .onChange(of: focusOpen) { _, open in if !open { focusHeight = nil } }
        .onReceive(panel.events) { event in
            switch event {
            case .settling(let new): withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { detent = new }
            case .pulledClosed: backToCity()
            case .grabbed: if !listReady { listReady = true }
            }
        }
        .task {
            // After the screen's first frames, so opening Explore stays quick.
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { listReady = true }
        }
    }

    /// Measures what's in the sheet, handle included, directly (not through a preference), so the
    /// sheet always fits the peek or the open night.
    private func sheetProbe(_ found: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { g in
            Color.clear
                .onAppear { found(g.size.height + ExplorePanelHandle.height) }
                .onChange(of: g.size.height) { _, h in found(h + ExplorePanelHandle.height) }
        }
    }

    // MARK: Peek

    /// The title and one friend's night at a time; nothing else until it's pulled up.
    @ViewBuilder private func peek(width: CGFloat, total: CGFloat) -> some View {
        Group {
            headline
            if loadPhase == .failed { retryRow }
        }
        .padding(.horizontal, Theme.spaceXL)
        if !browseRoutes.isEmpty {
            nightRow(width: width, total: total)
                .padding(.top, Theme.spaceMD)
        } else if loadPhase == .loading {
            ScreenLoading(screen: .explore, padding: Theme.spaceXL)
        } else {
            if loadPhase == .loaded { becomesThis }
            suggestionRow.padding(.top, Theme.spaceXL)
        }
    }

    /// "last night": when the nights in front of you were. VoiceOver hears whose, too.
    private var headline: some View {
        Text(SpruceTitle.text(ExplorePeekCopy.title(lists.latest, phase: loadPhase)))
            .font(Self.titleFont)
            .foregroundColor(Theme.text)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .accessibilityLabel(ExplorePeekCopy.spokenTitle(lists.latest, phase: loadPhase))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("explore.title")
    }

    /// No friend's night around here: what this page becomes, and the way to get there.
    private var becomesThis: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(ExplorePeekCopy.emptyLine)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
            PrimaryButton(title: ExplorePeekCopy.findFriends) { findingFriends = true }
                .accessibilityIdentifier("explore.findFriends")
        }
        .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceSM)
    }

    /// A failed load, under the title: what happened and the way to try again.
    private var retryRow: some View {
        Button(action: { Task { await explore.load() } }) {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                Text(ExplorePeekCopy.loadFailedLine)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .frame(minHeight: Facelift.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.retry")
    }

    /// Your friends' nights, one at a time with the next one peeking. Swiping moves the map to each;
    /// a tap opens it.
    private func nightRow(width: CGFloat, total: CGFloat) -> some View {
        let card = Self.cardWidth(panel: width, count: browseRoutes.count)
        let height = cardWords + Self.cardPicture(total: total, accessibility: typeSize.isAccessibilitySize, words: cardWords)
        return ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                if typeSize.isAccessibilitySize {
                    // Every card as tall as the tallest: their words wrap to different heights here.
                    HStack(alignment: .top, spacing: Theme.spaceMD) { nightCards(width: card, height: height) }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.spaceLG)
                        .background(settleProbe(card: card))
                } else {
                    LazyHStack(spacing: Theme.spaceMD) { nightCards(width: card, height: height) }
                        .frame(height: height)
                        .padding(.horizontal, Theme.spaceLG)
                        .background(settleProbe(card: card))
                }
            }
            .scrollTargetBehavior(ExploreCardSnap(count: browseRoutes.count, card: card))
            .onChange(of: browseRoutes.map(\.id)) { _, ids in
                guard let id = ExploreBrowse.rowCard(stopped: stoppedCard, in: ids) else { return }
                row.scrollTo(id, anchor: .center)
                if id != stoppedCard { startOver() }
            }
        }
        // Near me and back is another row, from its first card.
        .id(scope)
        // The sheet turns its scrolling off under an open night; its rows aren't part of that.
        .environment(\.isScrollEnabled, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browse nights")
    }

    private func settleProbe(card: CGFloat) -> some View {
        ExploreRowSettleProbe { offset, viewport in rowStopped(at: offset, viewport: viewport, card: card) }
    }

    /// A swipe stopped on another card in the low sheet: a light tick, and the map glides to its
    /// night and draws its route. Nothing opens; that's still a tap. Over the raised sheet the map
    /// waits until it can be seen.
    private func rowStopped(at offset: CGFloat, viewport: CGFloat, card: CGFloat) {
        guard !focusOpen else { return }
        let routes = browseRoutes
        let row = ExploreCardRow(count: routes.count, card: card, viewport: viewport)
        guard let i = row.index(at: Double(offset)), routes.indices.contains(i) else { return }
        let route = routes[i]
        guard route.id != (stoppedCard ?? routes.first?.id) else { return }
        stoppedCard = route.id
        // A load that lands now leaves the map here.
        movedByHand = true
        guard detent == .low else {
            mapIsBehind = true
            return
        }
        FaceliftHaptics.selection()
        follow(route)
    }

    /// The sheet is low again: the map goes to the card the row was swiped to meanwhile.
    private func mapShows() {
        guard mapIsBehind else { return }
        mapIsBehind = false
        guard !focusOpen, let route = browseRoutes.first(where: { $0.id == stoppedCard }) else { return }
        follow(route)
    }

    private func follow(_ route: ExploreRoute) {
        dropPlaceLookup()
        atPlace = false
        glide(to: route, animated: true)
    }

    /// The night you'd swiped to is gone (its person was blocked, or it was deleted): the map goes
    /// back to the first card with the row, unless something else is open.
    private func startOver() {
        stoppedCard = nil
        mapIsBehind = false
        guard ExploreFirstFrame.frames(focusOpen: focusOpen, atPlace: atPlace) else { return }
        frameOpening(animated: true)
    }

    /// The map on a card's night, with nothing open.
    private func glide(to route: ExploreRoute, animated: Bool) {
        glidedId = route.id
        let areaId = ExploreNeighbourhoods.area(of: route)?.id
        draw(route, in: highlights.first { $0.id == areaId }, animate: animated)
    }

    /// The cards on screen when Explore opens rise in one after another, as on the feed; each
    /// dips under a finger, and opening one taps lightly (the mockups' "open").
    private func nightCards(width: CGFloat, height: CGFloat) -> some View {
        ForEach(Array(browseRoutes.enumerated()), id: \.element.id) { i, r in
            Button(action: { openNightCard(r.id) }) {
                ExploreNightCard(route: r, now: explore.now(), height: height, saysWhen: lists.latest.cardsSayWhen)
                    .frame(width: width)
            }
            .buttonStyle(.pressResponse)
            .accessibilityHint("Opens the night on the map")
            .accessibilityIdentifier("explore.card.\(i)")
            .riseIn(i, scope: "explore")
        }
    }

    /// A night card tapped: a light tap, then it opens.
    private func openNightCard(_ id: String) {
        FaceliftHaptics.play(.open)
        select(id)
    }

    @ViewBuilder private func scoreBadge(_ r: ExploreRoute) -> some View {
        if let s = scoreText(r) {
            Text(s).font(.caption2.weight(.bold)).foregroundColor(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(4)
                .accessibilityLabel("Score \(s)")
        }
    }

    /// "Sam · Last night · with Kemi", or a crowd route's label.
    @ViewBuilder private func kindLine(_ r: ExploreRoute) -> some View {
        switch r.kind {
        case .crowd:
            Text(ExplorePeekCopy.crowdLabel + (r.note.map { " · " + $0 } ?? ""))
                .font(Self.smallFont).foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark)))
        case .friend, .mine:
            OnlyMeDated(nightId: r.kind == .mine ? r.nightId : nil) {
                Text(exploreCardByline(route: r, now: explore.now()))
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
            }
        }
    }

    // MARK: Raised

    /// Your open plans, where your friends go, and the suggested spots last.
    @ViewBuilder private var list: some View {
        let sent = plans(weekPlans.sent) { $0.isActive(at: explore.now()) }
        let joined = plans(weekPlans.joined) { $0.isActive(at: explore.now()) }
        VStack(alignment: .leading, spacing: 0) {
            if !sent.isEmpty || !joined.isEmpty {
                WeekPlansSection(sent: sent, joined: joined, onOpen: { weekOpenPlan = $0 })
                    .padding(.top, Theme.spaceMD)
            }
            if !lists.places.isEmpty {
                section(ExplorePeekCopy.placesTitle)
                ForEach(lists.places.prefix(Self.placeLimit)) { place in
                    ExploreFriendPlaceRow(place: place) { openPlace(place.place) }
                }
            }
            if !browseRoutes.isEmpty { suggestionRow.padding(.top, Theme.spaceXL) }
            Text(ExplorePeekCopy.foot)
                .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .frame(maxWidth: .infinity)
                .padding(.top, 30).padding(.horizontal, 40)
        }
    }

    /// The most places listed: the ones most friends have been to.
    static let placeLimit = 12

    private func plans<Plan>(_ all: [Plan], isOpen: (Plan) -> Bool) -> [Plan] {
        LaunchFlags.weekRhythm && !skipsLoad ? all.filter(isOpen) : []
    }

    /// The one row of suggestions: popular places and Lore's list, your own neighborhood's first.
    @ViewBuilder private var suggestionRow: some View {
        let spots = ExploreSuggestions.make(popular: explore.modules.listedHotPlaces(), catalog: explore.nearbyRecommendations,
                                            area: reach.center.nearestNeighborhood,
                                            leaving: Set(lists.places.map(\.place.key)))
        if !spots.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                Text(SpruceTitle.text(ExplorePeekCopy.suggestionsTitle))
                    .font(Self.nameFont).foregroundColor(Theme.textSecondary)
                    .tabSkyScrim()
                    .padding(.horizontal, Theme.spaceXL)
                    .accessibilityLabel(ExplorePeekCopy.suggestionsTitle)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.spaceSM) {
                        ForEach(spots) { spot in ExploreSuggestionCard(spot: spot) { openPlace(spot.place) } }
                    }
                    .padding(.horizontal, Theme.spaceLG)
                }
                .environment(\.isScrollEnabled, true)
            }
        }
    }

    /// A section's name, big and lowercase (Gelasio italic). VoiceOver reads it as it's written.
    private func section(_ title: String) -> some View {
        Text(SpruceTitle.text(title))
            .font(Self.sectionFont).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceSM)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Saved places and the draft night

    /// Everywhere Explore already knows the spot of.
    private var knownPlaces: [WeekPlace] {
        let hot: [WeekPlace] = explore.modules.hotPlaces.map {
            WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude, longitude: $0.coordinate?.longitude)
        }
        return hot + weekSaved.places + ExplorePlaceFinder.places(on: allRoutes)
    }

    /// Saves a place with its spot when it's known, so its dot shows on the map.
    private func savePlace(_ place: WeekPlace) {
        let spot = place.coordinate ?? ExplorePlaceFinder.coordinate(name: place.name, area: place.area, in: knownPlaces)
        Task { @MainActor in
            guard let line = await weekSaved.toggle(name: place.name, latitude: spot?.latitude,
                                                    longitude: spot?.longitude) else { return }
            if line == WeekCopy.saveFailedToast || line == WeekCopy.removeFailedToast { FaceliftHaptics.error() }
            showWeekToast(line)
        }
    }

    private func openDraft(_ draft: WeekDraft) {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { weekDraft = draft }
    }

    private func closeWeekDraft() {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { weekDraft = nil }
        // Sending it made it a plan: it joins Your plans.
        refreshWeekPlans()
    }

    private func showWeekToast(_ text: String) {
        // Each toast has its own turn: an older toast's timer used to hide a newer one with the
        // same words early.
        let turn = toastTurn.begin(text)
        withAnimation(.easeOut(duration: 0.3)) { weekToast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard toastTurn.isCurrent(turn) else { return }
            toastTurn.finish(turn)
            withAnimation(.easeOut(duration: 0.3)) { weekToast = nil }
        }
    }

    /// A friend's score shows once yours unlock; your own by your own setting; a crowd route has none.
    private func scoreVisible(_ r: ExploreRoute) -> Bool {
        switch r.kind {
        case .friend: return friendScoresVisible
        case .mine: return model.nightScoresVisible
        case .crowd: return false
        }
    }

    @ViewBuilder private func routeBadge(_ r: ExploreRoute, size: CGFloat) -> some View {
        switch r.kind {
        case .friend:
            AvatarView(url: r.ownerAvatarURL,
                       initial: String(r.ownerShortName.first.map(String.init) ?? "?").uppercased(),
                       size: size, bg: Color(uiColor: ExploreInk.face(for: r.ownerId ?? r.id)))
        case .crowd:
            Circle().fill(Color(uiColor: ExploreInk.crowd(scheme == .dark)).opacity(0.18))
                .overlay(Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark))))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        case .mine:
            Circle().fill(Theme.textSecondary.opacity(0.14))
                .overlay(Image(systemName: "moon.stars").foregroundColor(Theme.textSecondary))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    /// "8.9": always a number inside 0...10 (`NightScoreText`; a broken score used to print
    /// as it came), and only where scores may show.
    private func scoreText(_ r: ExploreRoute) -> String? {
        scoreVisible(r) ? NightScoreText.text(r.score) : nil
    }

    // MARK: Focus: a neighbourhood or a night open

    /// The header (✕, the area, "2 of 4 nights"), the nights to swipe through, then Try this night
    /// for the one on screen; an area with no posted nights shows ideas for it instead.
    @ViewBuilder private func focusSheet(_ r: ExploreRoute?) -> some View {
        let routes = r == nil ? [] : pagerRoutes
        let ids = routes.map(\.id)
        focusHeader(r, ids: ids)
        if let openSpot {
            ExplorePlaceCard(open: openSpot, saved: weekSaved.keys.contains(openSpot.place.key),
                             onSave: { savePlace(WeekPlace(name: openSpot.name, area: openSpot.area,
                                                           latitude: openSpot.coordinate?.latitude,
                                                           longitude: openSpot.coordinate?.longitude)) },
                             onRetry: { openPlace(openSpot.place) },
                             onOpen: {
                                 FaceliftHaptics.play(.open)
                                 placePage = PlaceRef(name: openSpot.name, latitude: openSpot.coordinate?.latitude,
                                                      longitude: openSpot.coordinate?.longitude, area: openSpot.area)
                             })
        } else if let r {
            if ids.count > 1, ids.contains(r.id) {
                ExploreCardPager(routes: routes, page: $pageId, start: r.id) { route in focusCard(route) }
                    .onChange(of: pageId) { _, id in
                        if let id, id != selectedId { select(id) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: Text("Next night")) { step(1) }
                    .accessibilityAction(named: Text("Previous night")) { step(-1) }
            } else {
                focusCard(r)
            }
            if offersTry(r), let plan = NightPlan.copy(of: r) {
                TryNightButton { openDraft(WeekDraft.trying(plan, now: explore.now())) }
                    .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD)
            }
        } else {
            areaIdeas
        }
    }

    private var focusTitle: String {
        openSpot?.name ?? focusArea?.name ?? focusedHighlight?.title ?? ExploreHighlights.unnamedTitle
    }

    private func focusHeader(_ r: ExploreRoute?, ids: [String]) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Button(action: backToCity) {
                Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundColor(Theme.text)
                    // Stays inside its 44 pt circle at every text size.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                    .background(Facelift.Colors.fill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("See all nights on the map")
            .accessibilityIdentifier("explore.focus.close")
            focusTitleBlock(r, ids: ids, lines: typeSize.isAccessibilitySize ? nil : 2)
            Spacer(minLength: 0)
            // A block takes their nights off the map, and this one closes with them.
            if let target = Self.moderationTarget(r) { ModerationMenu(target: target) }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceSM)
    }

    /// Report and Block for the open night, a friend's only (App Review 1.2: wherever someone else's
    /// night shows). A crowd route is nobody's, and yours has nothing to report.
    static func moderationTarget(_ r: ExploreRoute?) -> ReportTarget? {
        guard let r, r.kind == .friend, let nightId = r.nightId, let ownerId = r.ownerId else { return nil }
        return .night(id: nightId, ownerId: ownerId, ownerName: r.ownerUsername ?? "")
    }

    /// The area's name, lowercase in Gelasio italic like the sheet's headline, and "2 of 4
    /// nights" under it in mono.
    private func focusTitleBlock(_ r: ExploreRoute?, ids: [String], lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SpruceTitle.text(focusTitle))
                .font(Self.focusTitleFont).foregroundColor(Theme.text)
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
                .accessibilityLabel(focusTitle)
                .accessibilityAddTraits(.isHeader)
            if let r, let pos = ExploreBrowse.position(of: r.id, in: ids) {
                Text(areaPaging ? "\(pos) nights" : pos)
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                    .accessibilityLabel("Night \(pos)")
            }
        }
        .tabSkyScrim()
    }

    /// Whether the open night offers "Try this night": a crowd route or a friend's
    /// night always; your own only once it's known to be public, as on the feed. Explore used
    /// to offer it on a night you'd marked Only me. (Screenshots hand in their nights: public.)
    private func offersTry(_ r: ExploreRoute) -> Bool {
        ExploreTryOffer.isOffered(kind: r.kind, stopCount: max(r.stops.count, r.stopNames.count),
                                  ownNightIsPrivate: skipsLoad ? false : ownVisibility.isPrivate(r.nightId))
    }

    private func step(_ n: Int) {
        if let id = ExploreBrowse.neighbor(of: selectedId, in: pagerRoutes.map(\.id), step: n) { select(id) }
    }

    /// The open night: its photo, title, who and when, and its stops numbered with their glyphs.
    @ViewBuilder private func focusCard(_ r: ExploreRoute) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if !typeSize.isAccessibilitySize {
                    ExploreNightPicture(route: r)
                        .frame(width: 104, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                        .overlay(alignment: .bottomTrailing) { scoreBadge(r) }
                }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(r.title)
                        .font(FeedPostCard.titleFontNoCover)
                        .foregroundColor(Theme.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if r.kind == .friend {
                        ProfileLink(ref: ownerRef(r)) {
                            HStack(spacing: 6) {
                                routeBadge(r, size: 20)
                                // Who and when wraps rather than being cut ("Sam · Last night · wi…").
                                kindLine(r).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else {
                        kindLine(r).fixedSize(horizontal: false, vertical: true)
                    }
                    stopList(r)
                }
                Spacer(minLength: 0)
                if typeSize.isAccessibilitySize, let s = scoreText(r) {
                    Text(s).font(FeedPostCard.scoreFont).foregroundColor(Theme.text)
                        .accessibilityLabel("Score \(s)")
                }
            }
            if r.kind == .mine, let id = r.nightId {
                Button("See the night") { recapId = id }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44)
            }
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous)
            .strokeBorder(Color(uiColor: ExploreInk.route(scheme == .dark)).opacity(0.8), lineWidth: 1.5))
        .padding(.horizontal, Theme.spaceLG)
    }

    /// "① Noodle Bar", with the place type's glyph; places with no spot on the map are listed
    /// by name after the numbered ones.
    @ViewBuilder private func stopList(_ r: ExploreRoute) -> some View {
        let numbered = Array(r.stops.prefix(4).enumerated())
        VStack(alignment: .leading, spacing: 3) {
            ForEach(numbered, id: \.offset) { i, stop in
                stopRow(number: i + 1, stop: stop)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Stop \(i + 1): \(stop.name), \(stop.placeType.label)")
            }
            if r.stops.count > 4 || r.stopNames.count > r.stops.count {
                Text(r.stopsLine).font(Self.smallFont).foregroundColor(Theme.textSecondary).lineLimit(1)
            }
        }
    }

    /// At the accessibility sizes the name takes the glyph's room and wraps (VoiceOver still says
    /// the type), with its number beside the first line.
    private func stopRow(number: Int, stop: ExploreStop) -> some View {
        let large = typeSize.isAccessibilitySize
        return HStack(alignment: large ? .firstTextBaseline : .center, spacing: 6) {
            ExploreStopNumber(number: number, dark: scheme == .dark)
            if !large { ExplorePlaceGlyph(type: stop.placeType, size: 18) }
            Text(stop.name).font(Theme.body).foregroundColor(Theme.text)
                .lineLimit(large ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// An area that glows only from the city's heat (no posted nights to show): its places, and
    /// Lore's spots there.
    @ViewBuilder private var areaIdeas: some View {
        let popular = explore.modules.listedHotPlaces(limit: 60).filter { p in
            guard let c = p.coordinate, let h = focusedHighlight else { return false }
            return c.distance(to: h.center) <= h.radiusMeters + 300
        }
        let listed = explore.recommendations.all.filter { rec in
            focusArea?.name.map { ExploreNeighbourhoods.matches(rec.neighborhood, $0) } ?? false
        }
        let spots = ExploreSuggestions.make(popular: popular,
                                            catalog: NightRecommendationCatalog(city: "", recommendations: listed),
                                            area: nil, limit: 4)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("Nights from here show up once they're posted. Some ideas:")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
            ForEach(spots) { spot in ExploreSuggestionCard(spot: spot) { openPlace(spot.place) } }
        }
        .padding(.horizontal, Theme.spaceXL)
    }

    private func ownerRef(_ r: ExploreRoute) -> FriendRef? {
        guard let id = r.ownerId else { return nil }
        return FriendRef(id: id, username: r.ownerUsername ?? "", displayName: r.ownerDisplayName,
                         avatarURL: r.ownerAvatarURL)
    }

    // MARK: Opening and closing, and the camera

    /// Opens a glow: the map flies into the area and the sheet pages through its nights (from
    /// `night` when given, a face's).
    private func openArea(_ id: String, at night: String? = nil, animate: Bool = true) {
        guard let h = highlights.first(where: { $0.id == id }) else { return }
        dropPlaceLookup()
        atPlace = false
        openSpot = nil
        areaPaging = true
        focusArea = ExploreArea(id: h.id, name: h.name)
        detent = .low
        let nights = ExploreHighlights.routes(in: h, from: lists.all)
        if let first = nights.first(where: { $0.id == night }) ?? nights.first {
            select(first.id, animate: animate, area: h)
        } else {
            revealTask?.cancel()
            selectedId = nil
            glidedId = nil
            pageId = nil
            revealCount = 0
            if let region = ExploreHighlights.focusRegion(h, route: nil) { fly(to: roomy(region), animated: animate) }
        }
    }

    /// Opens a night: the map flies into its neighbourhood and draws its route stop by stop.
    private func select(_ id: String, animate: Bool = true, area: ExploreHighlight? = nil) {
        revealTask?.cancel()
        guard let route = allRoutes.first(where: { $0.id == id }) else { return }
        dropPlaceLookup()
        atPlace = false
        openSpot = nil
        if area == nil && !(areaPaging && areaRoutes.contains { $0.id == id }) {
            // From the sheet's row or list: the pager swipes every night, and the map focuses
            // each one's neighbourhood.
            areaPaging = false
            focusArea = ExploreNeighbourhoods.area(of: route)
        }
        if route.kind == .friend { explore.leadStore.opened(route.nightId, now: explore.now()) }
        glidedId = nil
        selectedId = id
        if pageId != id { pageId = id }
        let areaId = area?.id ?? focusArea?.id
        draw(route, in: area ?? highlights.first { $0.id == areaId }, animate: animate)
    }

    /// Flies the map to a night and draws its route stop by stop.
    private func draw(_ route: ExploreRoute, in h: ExploreHighlight?, animate: Bool) {
        revealTask?.cancel()
        if let region = ExploreHighlights.focusRegion(h, route: route) {
            fly(to: roomy(region), animated: animate)
        }
        let steps = ExploreRouteBuilder.revealSteps(stopCount: route.stops.count, reduceMotion: still || !animate)
        revealCount = steps.first ?? route.stops.count
        guard steps.count > 1 else { return }
        revealTask = Task { @MainActor in
            for step in steps.dropFirst() {
                // The whole route in about 0.6 s.
                try? await Task.sleep(nanoseconds: UInt64(600_000_000 / max(steps.count - 1, 1)))
                guard !Task.isCancelled, (selectedId ?? glidedId) == route.id else { return }
                revealCount = step
            }
        }
    }

    /// Closes whatever is open, leaving the camera where it is.
    private func closeFocus() {
        revealTask?.cancel()
        selectedId = nil
        glidedId = nil
        pageId = nil
        revealCount = 0
        focusArea = nil
        areaPaging = false
        atPlace = false
        openSpot = nil
    }

    /// ✕, a tap outside the area, or a drag down: back to the area Explore is about.
    private func backToCity() {
        dropPlaceLookup()
        closeFocus()
        frameMap(animated: true)
    }

    /// Every place opens here, from the feed, search, a friend's place or a suggestion: the map goes to it at street
    /// level, with its pin and its card. Whatever was open closes first. A place with no spot known
    /// on the phone is looked up once; its neighborhood shows meanwhile, and stays if that fails.
    private func openPlace(_ place: WeekPlace) {
        let known = place.coordinate ?? ExplorePlaceFinder.coordinate(name: place.name, area: place.area,
                                                                      in: knownPlaces + ExploreOpenPlace.bundled)
        let opened = ExploreOpenPlace(place: place, known: known)
        show(opened.region(home: home.region))
        openSpot = opened
        movedByHand = false
        guard opened.coordinate == nil else { return }
        // Only the newest lookup may move the map: a slow one used to land after you'd opened
        // something else and fly the map away from it.
        let ticket = placeLookup.begin(place.key)
        Task { @MainActor in
            let found = await ExplorePlaceLookup.spot(of: opened, near: home.center)
            guard placeLookup.isCurrent(ticket), var now = openSpot else { return }
            placeLookup.finish(ticket)
            now.spot = found.map { .found($0) } ?? .missing
            openSpot = now
            if found != nil && !movedByHand { fly(to: now.region(home: home.region)) }
        }
    }

    /// The map around a place or an area with nothing glowing there, with whatever was open closed.
    private func show(_ region: ExploreRegion) {
        dropPlaceLookup()
        closeFocus()
        detent = .low
        fly(to: region)
        atPlace = true
    }

    /// Whatever place lookup is out is stale: something else was opened or closed.
    private func dropPlaceLookup() {
        _ = placeLookup.begin("")
    }

    /// Room above and below, so no pin touches the search bar or the sheet. The map's own insets
    /// center it between the two. At the accessibility sizes the open strip is too thin to share.
    private func roomy(_ region: ExploreRegion) -> ExploreRegion {
        guard !typeSize.isAccessibilitySize else { return region }
        return ExploreRegion(center: region.center, latitudeDelta: region.latitudeDelta * 1.3,
                             longitudeDelta: region.longitudeDelta)
    }

    /// Every camera move goes through here, clamped to a region MapKit can show: nights far
    /// apart fit to a region wider than the globe once its room was added, and MapKit ends the
    /// app on one.
    private func fly(to region: ExploreRegion, animated: Bool = true) {
        cameraCounter += 1
        camera = ExploreCameraRequest(id: cameraCounter, region: region.clamped, animated: animated && !still)
    }

    /// Explore as it opens: the map on the night it leads with, its route drawn, as a swipe to its
    /// card would leave it. The night is in your home area. With none, the area.
    private func frameOpening(animated: Bool) {
        guard scope == .home, let lead = lists.lead else {
            glidedId = nil
            return frameMap(animated: animated)
        }
        atPlace = false
        movedByHand = false
        stoppedCard = nil
        glide(to: lead, animated: animated)
    }

    /// The map is on the night the row leads with, and nothing is open.
    private var showsLead: Bool { !focusOpen && glidedId != nil && glidedId == lists.lead?.id }

    /// The first load brought a night to lead with, or another leads now (its person was blocked, or
    /// it's another day): the map follows, unless it's in use.
    private func leadChanged(from old: String?, to new: String?) {
        // Nothing is left to swipe, and the row went with it.
        if new == nil, stoppedCard != nil { return startOver() }
        guard glidedId == old, stoppedCard == nil,
              ExploreFirstFrame.frames(focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand) else { return }
        frameOpening(animated: true)
    }

    /// Your home area, or around you once you've asked: the same view whatever nights there are.
    private func frameMap(animated: Bool) {
        atPlace = false
        movedByHand = false
        fly(to: scope.region(home: home, you: userCoordinate), animated: animated)
    }
}

/// The open night and the nights around it, one page each, swiped sideways.
///
/// SwiftUI passes "don't scroll" down the environment to every scroll view inside, which once froze
/// this row whenever the sheet around it was still, so the row turns scrolling on for itself.
struct ExploreCardPager<Card: View>: View {
    let routes: [ExploreRoute]
    @Binding var page: String?
    /// The night to show first.
    let start: String
    @ViewBuilder let card: (ExploreRoute) -> Card

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                // Lazy: only the cards near the one on screen are built (a busy night list can
                // hold dozens).
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(routes) { route in
                        card(route)
                            .containerRelativeFrame(.horizontal)
                            .id(route.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .environment(\.isScrollEnabled, true)
            .onAppear { proxy.scrollTo(start, anchor: .leading) }
        }
    }
}

/// A stop's number on the open night's card. The circle grows with the text, so the number is
/// always inside it.
struct ExploreStopNumber: View {
    let number: Int
    let dark: Bool
    @ScaledMetric(relativeTo: .caption2) private var side: CGFloat = 18

    /// As on the map's numbered stops: dark ink on the night map's light rose, white on the light
    /// map's deeper one.
    static func textInk(_ dark: Bool) -> UIColor { dark ? ExploreInk.ink : .white }

    var body: some View {
        Text("\(number)").font(.caption2.weight(.bold))
            .foregroundColor(Color(uiColor: Self.textInk(dark)))
            .fixedSize()
            .frame(width: side, height: side)
            .background(Color(uiColor: ExploreInk.route(dark)), in: Circle())
    }
}
