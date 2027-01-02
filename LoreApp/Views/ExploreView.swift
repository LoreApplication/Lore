import SwiftUI
import LoreCore

// Explore (behind `LaunchFlags.exploreTab`): where your friends have been going, and somewhere to go
// yourself (Noah, Dec 23 2026). A full-bleed night map with one floating search bar and a bottom sheet
// (low, or the whole screen; ExplorePanelView.swift).
//
// - The low sheet stays low: a title and one row of small night cards. Your friends' nights lead, and
//   the title is the time control's ("last night"), or "latest from friends" on all time. With too
//   few of them the row goes on with suggested nights, each labelled. Swiping moves the map to each
//   night and draws its route; a tap opens it.
// - Pulled up: your open plans, then `ExploreSection`: your friends' nights, where they go, what's
//   popular around here and places to try. An empty one isn't shown, and with no friends there is still
//   plenty to open. Your own nights are on Lists and your profile; they're here only where there would be
//   nothing else (`ExploreRouteLists.yours`).
// - The time control beside the search bar filters the map and the sheet together (`ExploreTimeFilter`).
// - The map: a glow where nights are, brighter where there are more, the areas' names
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
    /// The location button had iOS ask, and goes there once the answer is yes.
    @State private var askedForLocation = false
    @State private var showsLocationOff = false
    /// The find-friends sheet, from the page with no friends' nights.
    @State private var findingFriends = false
    @State private var rowTouch = ExploreRowTouch()
    /// The words of most open nights' cards: a title, who and when, and three stops.
    @ScaledMetric(relativeTo: .body) private var evenWords: CGFloat = 138
    @State private var recapId: String?
    /// A friend's night opened whole, as from the feed.
    @State private var friendNight: IdentifiableStr?
    @State private var peekHeight: CGFloat = 200
    @State private var peekMeasured = false
    /// The open night's own height, once it's laid out.
    @State private var focusHeight: CGFloat?
    /// The search bar, measured from the top: the sheet's handle stops below it.
    @State private var topBarHeight: CGFloat = 0
    /// How far the title's dot sits above its baseline: the middle of the small letters.
    @ScaledMetric(relativeTo: .title3) private var titleDotLift: CGFloat = 6
    /// Your saved places (the map's dots, the bookmarks and the plans), the start picked for a plan,
    /// the plans added as drafts, the open draft night and the toast.
    @StateObject private var weekSaved: WeekSavedPlaces
    /// Your lists, for the bookmark on a place, and the place being saved to one.
    @StateObject private var userLists = UserListsModel()
    @State private var savingPlace: PlaceRef?
    @State private var weekStart: String?
    @State private var weekAdded: Set<String> = []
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
    /// The nights' photos, for the cards' pictures and photo counts.
    @ObservedObject private var photoIndex = ExplorePhotoIndex.shared
    /// The map was sent to a place (not an area or a night): a load landing leaves it there.
    @State private var atPlace = false
    /// The place that's open: its pin on the map and its card in the sheet.
    @State private var openSpot: ExploreOpenPlace?
    /// Only the newest place lookup may move the map.
    @State private var placeLookup = LatestRequest<String>()
    /// The open night, when it's a Pick or a crowd route (`ExploreRoute.isSuggested`): it stays open when
    /// the server's layers land without it.
    @State private var openPick: ExploreRoute?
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
         stoppedAt: Double? = nil, search: PeopleSearchFixture? = nil, saved: [SBWantToTry]? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self._explore = ObservedObject(wrappedValue: explore)
        self.initialSelection = selected
        self.initialArea = area
        self._detent = State(initialValue: detent)
        self._panel = State(initialValue: ExplorePanelMotion(detent: detent, stoppedAt: stoppedAt))
        self._listReady = State(initialValue: detent == .full || stoppedAt != nil)
        self.initialSearch = search
        self.skipsLoad = !loads
        self._weekSaved = StateObject(wrappedValue: saved.map { WeekSavedPlaces(rows: $0, live: false) } ?? WeekSavedPlaces())
    }

    // MARK: What's on the map

    /// The neighborhoods you go out in, Manhattan until you've logged a night (`ExploreHome`). Your
    /// friends' nights count only once yours are known.
    private var home: ExploreHome {
        cache.home(model: model, friends: model.libraryLoaded || model.isShowingSavedLibrary ? explore.friendRoutes : [], now: explore.now())
    }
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

    /// Every night the map can draw, the open one always.
    private var allRoutes: [ExploreRoute] {
        ExploreBrowse.withSelected(lists.all, from: openPick.map { [$0] } ?? [], selectedId: selectedId)
    }
    private var selected: ExploreRoute? {
        guard let selectedId else { return nil }
        return allRoutes.first { $0.id == selectedId }
    }
    /// The low sheet's row of nights.
    private var browseRoutes: [ExploreRoute] { lists.browse }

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
    private var pagerRoutes: [ExploreRoute] { areaPaging ? areaRoutes : lists.pager(for: selectedId) }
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

    /// The nights on screen, once the server's are in. Nil: nothing to read yet (and screenshots).
    private var photoKey: [String]? {
        guard !skipsLoad, explore.hasLoaded, !explore.loading else { return nil }
        return lists.allIds + [selectedId ?? ""]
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
    static let titleFont = Facelift.Fonts.serif(22, relativeTo: .title3)
    static let sectionFont = Facelift.Fonts.serif(24, relativeTo: .title2)
    static let nameFont = Facelift.Fonts.card(17, relativeTo: .body)
    static let smallFont = Facelift.Fonts.label
    /// A night's width in the list, and the side of a place's square picture.
    static let nightCardWidth: CGFloat = 320
    static let placeTileWidth: CGFloat = 200

    var body: some View {
        asked(watched(screen))
    }

    /// Something was opened, or the map or the sheet moved: the first-open tip is done.
    private var isUsed: Bool { focusOpen || searchOpen || movedByHand || detent == .full }

    /// Nothing on the map moves on its own: Reduce Motion, tests and screenshots.
    private var still: Bool { reduceMotion || MotionEnv.still }

    /// What Explore reacts to besides taps: a block, a follow or an unfollow, coming back to Lore,
    /// the open night leaving, and one of your own nights opening (its visibility decides "Try
    /// this night").
    private func watched<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: reach, initial: true) { _, area in explore.look(at: area) }
            .onChange(of: lists.opening?.id) { old, new in leadChanged(from: old, to: new) }
            .onChange(of: explore.window) { _, _ in timeChanged() }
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
            .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
                if explore.loadFailed, !skipsLoad { Task { await explore.load() } }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, !skipsLoad else { return }
                Task { await explore.refreshIfStale() }
                // Someone may have joined, or a plan's 3 days run out, while Lore was away.
                refreshWeekPlans()
            }
            .onChange(of: lists.allIds) { _, _ in closeIfGone() }
            .onChange(of: selectedId) { _, _ in loadOwnVisibility() }
            .onChange(of: isUsed) { _, used in if used { FirstTipsStore.shared.close(.explore) } }
    }

    /// What the feed asked Explore to open: a place, or a whole night.
    private func asked<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: explore.requestedPlace, initial: true) { _, asked in
                guard asked != nil, let place = explore.takeRequestedPlace() else { return }
                searchOpen = false
                recapId = nil
                openPlace(place)
            }
            .onChange(of: explore.requestedRoute, initial: true) { _, asked in
                guard asked != nil, let route = explore.takeRequestedRoute() else { return }
                searchOpen = false
                recapId = nil
                closeFocus()
                detent = .low
                openNight(route)
            }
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
                               onSelect: { id in if let id { openNightCard(id) } },
                               onHighlight: { FaceliftHaptics.play(.open); openArea($0) },
                               onFace: { area, night in FaceliftHaptics.play(.open); openArea(area, at: night) },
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
                    if lists.hasTime {
                        ExploreTimeButton(window: lists.time.window, iconOnly: coversMap && geo.size.width < 350) { pickTime($0) }
                    }
                    if coversMap {
                        ExploreMapButton(iconOnly: lists.hasTime && (geo.size.width < 390 || typeSize > .xLarge)) { panel.go(to: .low) }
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
                if !focusOpen && total - sheetHeight - topBarHeight >= Self.locateRoom {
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

                sheet(total: total, safeTop: geo.safeAreaInsets.top)
                    // The open search is all there is to hear, as it's all there is to see.
                    .accessibilityHidden(searchOpen)

                // Under the search bar, over the map, until the map is used.
                if !focusOpen && !searchOpen && detent == .low {
                    FirstTipSlot(.explore)
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                        .padding(.horizontal, Theme.spaceLG)
                        .padding(.top, topBarHeight + Theme.spaceSM)
                }

                if searchOpen {
                    PeopleSearchView(nights: LibrarySearch.nights(model.db), places: searchablePlaces,
                                     onClose: { searchOpen = false },
                                     onNight: { id in recapId = id },
                                     onPlace: { place in
                                         searchOpen = false
                                         // Someone's place has no spot on purpose: it's never looked up. One
                                         // of Lore's picks is.
                                         let c = place.coordinate
                                         let pick = c == nil ? ExplorePlaceFinder.recommendation(
                                             name: place.name, area: place.area, in: explore.recommendations.all) : nil
                                         guard c != nil || pick != nil else { return showWeekToast(WeekCopy.noSpotToast) }
                                         openPlace(WeekPlace(name: place.name, area: place.area ?? pick?.neighborhood,
                                                             latitude: c?.latitude, longitude: c?.longitude))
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
        .task { if !skipsLoad { await userLists.refresh() } }
        // The photos the feed didn't bring, once the nights are on screen.
        .task(id: photoKey) {
            guard photoKey != nil else { return }
            await photoIndex.load(lists.browse + lists.people + allRoutes)
        }
        .modifier(SaveSheetHost(place: $savingPlace, lists: userLists, onClose: refreshSaved))
        // Saving there changes the same lists as the bookmark here.
        .sheet(item: $placePage, onDismiss: refreshSaved) { place in
            PlaceSheet(place: place, model: model,
                       isPresented: Binding(get: { placePage != nil }, set: { if !$0 { placePage = nil } }), lists: userLists)
        }
        .sheet(item: Binding(get: { recapId.map { IdentifiableStr(value: $0) } }, set: { recapId = $0?.value })) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recapId != nil }, set: { if !$0 { recapId = nil } }))
        }
        .fullScreenCover(item: $friendNight) { FriendNightPage(nightId: $0.value) }
        .sheet(isPresented: $findingFriends) {
            PeopleSearchSheet(startWithContacts: ContactSync.permissionStatus().canRead)
        }
        .task {
            if initialSearch != nil { searchOpen = true }
            explore.look(at: reach)
            if skipsLoad {
                // Screenshots hand their nights in, and remember nothing.
                explore.leadStore = ExploreLeadStore(defaults: nil)
                if loadPhase == .loaded { explore.chooseLead() }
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
        Button(action: {
            FaceliftHaptics.play(.open)
            withAnimation(Facelift.Motion.quick) { searchOpen = true }
        }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(Theme.textSecondary)
                ViewThatFits(in: .horizontal) {
                    Text(ExplorePeekCopy.searchPlaceholder).lineLimit(1)
                    Text("Search").lineLimit(1).minimumScaleFactor(0.7)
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
            FaceliftHaptics.selection()
            let location = LocationManager.shared
            if location.hasPermission {
                goNearMe()
            } else if location.requestForFirstRun() {
                askedForLocation = true
            } else {
                showsLocationOff = true
            }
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
        .onReceive(LocationManager.shared.$authorizationAnswers.dropFirst()) { _ in
            guard askedForLocation else { return }
            askedForLocation = false
            if LocationManager.shared.hasPermission { goNearMe() }
        }
        .alert("Location is off for Lore", isPresented: $showsLocationOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Turn it on in Settings to see nights near you.")
        }
    }

    private func goNearMe() {
        glidedId = nil
        userCoordinate = LocationManager.shared.lastKnownCoordinate ?? userCoordinate
        awaitingFix = userCoordinate == nil
        if scope == .nearMe { frameMap(animated: true) } else { scope = .nearMe }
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

    /// A small card's picture.
    static let cardPhotoSide: CGFloat = 72
    /// A small card: wide enough for "WV Holiday Bar Crawl" beside its picture, narrow enough that the
    /// next one's picture shows too.
    static func compactCardWidth(accessibility: Bool) -> CGFloat { accessibility ? 300 : 272 }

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

    private func sheet(total: CGFloat, safeTop: CGFloat) -> some View {
        let bounds = panelBounds(total: total)
        let measured = topBarHeight > 0 && peekMeasured
        return ExplorePanelView(motion: panel, bounds: bounds, total: total, safeTop: safeTop, detent: detent) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) { peek }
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
            case .settling(let new): withAnimation(reduceMotion ? nil : Facelift.Motion.quick) { detent = new }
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

    /// The title, a line under it and the row of nights; nothing else until it's pulled up.
    @ViewBuilder private var peek: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            headline
            if loadPhase == .failed {
                retryRow
            } else if let line = ExplorePeekCopy.subtitle(lists.time, row: browseRoutes) {
                Text(line)
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tabSkyScrim()
        .padding(.horizontal, Theme.spaceXL)
        if !browseRoutes.isEmpty {
            nightRow
                .padding(.top, Theme.spaceMD)
        } else if loadPhase == .loading {
            ScreenLoading(screen: .explore, padding: Theme.spaceXL)
        } else if loadPhase == .loaded {
            findFriends
        }
    }

    /// "latest from friends", or the time you picked ("last night"), in the facelift's lowercase Gelasio italic.
    /// VoiceOver hears whose, too.
    private var headline: some View {
        let glow = Color(uiColor: ExploreInk.glow(scheme == .dark))
        let first = lists.lead?.kind
        return HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
            // Beside the first line, also when the line wraps.
            Circle().fill(glow)
                .frame(width: 8, height: 8)
                .shadow(color: glow, radius: 4)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + titleDotLift }
            Text(SpruceTitle.text(ExplorePeekCopy.title(lists.time, first: first, phase: loadPhase)))
                .font(Self.titleFont)
                .foregroundColor(Theme.text)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ExplorePeekCopy.spokenTitle(lists.time, first: first, phase: loadPhase))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("explore.title")
    }

    /// No friend's night around here: what this page becomes, and the way to get there.
    private var findFriends: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(ExplorePeekCopy.emptyLine)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
            PrimaryButton(title: ExplorePeekCopy.findFriends) { FaceliftHaptics.play(.open); findingFriends = true }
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

    /// The night browser: one row of small cards. Swiping moves the map to each; a tap opens it.
    private var nightRow: some View {
        ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                if typeSize.isAccessibilitySize {
                    // Every card as tall as the tallest: their words wrap to different heights here.
                    HStack(alignment: .top, spacing: Theme.spaceMD) { nightRowCards }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.spaceLG)
                        .background(settleProbe)
                } else {
                    LazyHStack(spacing: Theme.spaceMD) { nightRowCards }
                        .padding(.horizontal, Theme.spaceLG)
                        .background(settleProbe)
                }
            }
            .scrollTargetBehavior(ExploreCardSnap(count: browseRoutes.count, card: compactCardWidth,
                                                  touch: rowTouch, onLand: { landed(on: $0) }))
            .onChange(of: browseRoutes.map(\.id)) { _, ids in
                guard let id = ExploreBrowse.rowCard(stopped: stoppedCard, in: ids) else { return }
                row.scrollTo(id, anchor: .center)
                if id != stoppedCard { startOver() }
            }
        }
        // Near me and back, or another time, is another row, from its first card.
        .id([AnyHashable(scope), AnyHashable(explore.window)])
        // The sheet turns its scrolling off under an open night; its rows aren't part of that.
        .environment(\.isScrollEnabled, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browse nights")
    }

    private var compactCardWidth: CGFloat { Self.compactCardWidth(accessibility: typeSize.isAccessibilitySize) }

    private var settleProbe: some View {
        ExploreRowSettleProbe(touch: rowTouch) { offset, viewport in rowStopped(at: offset, viewport: viewport) }
    }

    /// A swipe stopped on another card in the low sheet: a light tick, and the map glides to its
    /// night and draws its route. Nothing opens; that's still a tap. Over the raised sheet the map
    /// waits until it can be seen.
    private func rowStopped(at offset: CGFloat, viewport: CGFloat) {
        let row = ExploreCardRow(count: browseRoutes.count, card: compactCardWidth, viewport: viewport)
        if let i = row.index(at: Double(offset)) { landed(on: i) }
    }

    /// The card a swipe is about to stop on, as the finger lifts, and again once it has.
    private func landed(on i: Int) {
        let routes = browseRoutes
        guard !focusOpen, routes.indices.contains(i) else { return }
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
        glide(to: route, animated: true, swiped: true)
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
    private func glide(to route: ExploreRoute, animated: Bool, swiped: Bool = false) {
        glidedId = route.id
        let areaId = ExploreNeighbourhoods.area(of: route)?.id
        draw(route, in: highlights.first { $0.id == areaId }, animate: animated, swiped: swiped)
    }

    /// The cards on screen when Explore opens rise in one after another, as on the feed; each
    /// dips under a finger, and opening one taps lightly (the mockups' "open").
    private var nightRowCards: some View {
        ForEach(Array(browseRoutes.enumerated()), id: \.element.id) { i, r in
            Button(action: { openNightCard(r.id) }) { compactCard(r) }
                .buttonStyle(.pressResponse)
                .accessibilityLabel(spokenCard(r))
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

    /// The low sheet's card: the picture, then the title, who and when, and where it went. Small, so the
    /// sheet leaves the map most of the screen.
    private func compactCard(_ r: ExploreRoute) -> some View {
        let large = typeSize.isAccessibilitySize
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous)
        return HStack(spacing: Theme.spaceMD) {
            if !large {
                ExploreNightPhoto(route: r)
                    .frame(width: Self.cardPhotoSide, height: Self.cardPhotoSide)
                    .clipShape(RoundedRectangle(cornerRadius: Facelift.Radius.chip, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { scoreBadge(r) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(Self.nameFont).foregroundColor(Theme.text)
                kindLine(r, small: true)
                Text(ExploreNightWords.stopsLine(r)).font(Self.smallFont).foregroundColor(Theme.textSecondary)
            }
            .lineLimit(large ? 3 : 1)
            .minimumScaleFactor(0.9)
            .multilineTextAlignment(.leading)
        }
        .padding(Theme.spaceSM)
        .frame(width: compactCardWidth, alignment: .leading)
        .frame(maxHeight: large ? .infinity : nil, alignment: .topLeading)
        .background(Theme.surface, in: shape)
        .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        .contentShape(shape)
    }

    /// A night's card in one sentence, for VoiceOver.
    private func spokenCard(_ r: ExploreRoute) -> String {
        cardContent(r).spoken + ownVisibility.spokenSuffix(r.kind == .mine ? r.nightId : nil)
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

    /// "Sam · Last night · with Kemi", or a Pick's or a crowd route's label. `small`: on the low sheet's
    /// card, where a crowd route's whole line doesn't fit and "last night" has said when for all of them.
    @ViewBuilder private func kindLine(_ r: ExploreRoute, small: Bool = false) -> some View {
        switch r.kind {
        case .pick:
            Text(ExplorePeekCopy.pickShortLabel)
                .font(Self.smallFont).foregroundColor(Color(uiColor: ExploreInk.pickText(scheme == .dark)))
        case .crowd:
            Text(ExplorePeekCopy.crowdLabel + (small ? "" : r.note.map { " · " + $0 } ?? ""))
                .font(Self.smallFont).foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark)))
        case .friend, .mine:
            OnlyMeDated(nightId: r.kind == .mine ? r.nightId : nil) {
                // The small card has room for the day or for who came, not both.
                Text(ExploreNightWords.byline(r, saysWhen: !small || lists.time.cardsSayWhen, saysWith: !small,
                                              now: explore.now()))
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
            }
        }
    }

    // MARK: Raised

    /// Your open plans, then the sections that have something in them (`ExploreSection`).
    @ViewBuilder private var list: some View {
        let sent = plans(weekPlans.sent) { $0.isActive(at: explore.now()) }
        let joined = plans(weekPlans.joined) { $0.isActive(at: explore.now()) }
        let hasFriends = !lists.people.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            if !sent.isEmpty || !joined.isEmpty || weekPlans.canMake {
                WeekPlansSection(sent: sent, joined: joined, canMake: weekPlans.canMake, onOpen: { weekOpenPlan = $0 })
                    .padding(.top, Theme.spaceMD)
            }
            // Bar crawls (universe/bar-crawls): off in everything that ships.
            if CrawlSwitch.isOn(.planning) { CrawlExploreSection() }
            // Not while your friends' nights are still coming: they'd push the rest down.
            if hasFriends || loadPhase != .loading {
                ForEach(ExploreSection.order(hasFriends: hasFriends), id: \.self) { listSection($0) }
            }
            Text(ExplorePeekCopy.foot)
                .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .frame(maxWidth: .infinity)
                .padding(.top, 30).padding(.horizontal, 40)
        }
        // What's popular comes after your friends' nights: the sections under it slide down for it.
        .animation(MotionEnv.still || reduceMotion ? nil : Facelift.Motion.push, value: showsNearby)
    }

    private var showsNearby: Bool {
        !explore.modules.listedHotPlaces().isEmpty || !lists.crowd.isEmpty || explore.modules.loved != nil
    }

    @ViewBuilder private func listSection(_ which: ExploreSection) -> some View {
        switch which {
        case .people:
            if !lists.people.isEmpty {
                section(which.title)
                nightTiles(lists.people)
            } else if loadPhase == .loaded && !browseRoutes.isEmpty {
                // Not after a failed load: an empty map then isn't "nobody posted". (With no row at
                // all it's on the low sheet.)
                section(ExplorePeekCopy.placesTitle)
                findFriends
            }
        case .friendPlaces:
            if !lists.places.isEmpty {
                section(which.title)
                ForEach(lists.places.prefix(Self.placeLimit)) { place in
                    ExploreFriendPlaceRow(place: place) { FaceliftHaptics.play(.open); openPlace(place.place) }
                }
            }
        case .nearby:
            nearbySection
        case .places:
            placesSection
        case .yours:
            if !lists.yours.isEmpty {
                section(which.title)
                nightTiles(lists.yours)
            }
        }
    }

    /// What the area has been up to: its popular places, busiest first in buckets (not a ranking, so no
    /// numbers), and the crowd's favorite nights.
    @ViewBuilder private var nearbySection: some View {
        let spots = explore.modules.listedHotPlaces()
        let loved = explore.modules.loved
        if showsNearby {
            section(ExploreSection.nearby.title)
            if !spots.isEmpty {
                placeTiles(spots, id: \.id) { spot in
                    ExploreSuggestion(place: WeekPlace(name: spot.name, area: spot.area, latitude: spot.coordinate?.latitude,
                                                       longitude: spot.coordinate?.longitude), type: spot.placeType)
                } photo: { spot in
                    ExplorePlacePhoto(coordinate: spot.coordinate, type: spot.placeType)
                }
            }
            if !lists.crowd.isEmpty { nightTiles(lists.crowd).padding(.top, spots.isEmpty ? 0 : Theme.spaceLG) }
            if let loved { lovedRow(loved) }
        }
    }

    /// "Loved this week in the West Village": up to 3 names, under what's popular. Small on purpose:
    /// friends come first here.
    private func lovedRow(_ pulse: CityPulse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ExploreSubhead(text: pulse.title)
            WrapHStack(spacing: Theme.spaceSM) {
                ForEach(pulse.places) { spot in
                    Button {
                        FaceliftHaptics.play(.open)
                        openPlace(WeekPlace(name: spot.name, area: pulse.area, latitude: spot.coordinate?.latitude,
                                            longitude: spot.coordinate?.longitude))
                    } label: {
                        Text(spot.name).font(Theme.body).foregroundColor(Theme.text)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 16).padding(.vertical, Theme.spaceSM)
                            .frame(minHeight: Facelift.minTarget)
                            .faceliftCard(radius: Facelift.minTarget / 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressResponse)
                    .accessibilityHint("Shows it on the map")
                }
            }
            .padding(.horizontal, Theme.spaceXL)
        }
    }

    /// A night built from your saved places, Lore's picks, and the first of the curated shelves, led by
    /// your own neighborhood's.
    @ViewBuilder private var placesSection: some View {
        let shelves = ExploreShelves.make(catalog: explore.nearbyRecommendations, area: reach.center.nearestNeighborhood)
            .prefix(Self.shelfLimit)
        let built = savedPlans
        let plan = built.plan(from: weekStart)
        if plan != nil || !lists.picks.isEmpty || !shelves.isEmpty {
            section(ExploreSection.places.title)
            if let plan { planPiece(plan, of: built) }
            if !lists.picks.isEmpty {
                ExploreSubhead(text: ExplorePeekCopy.picksShelfTitle)
                nightTiles(lists.picks)
            }
            ForEach(shelves) { shelf in
                ExploreSubhead(text: shelf.title)
                placeTiles(shelf.places, id: \.id) { rec in
                    ExploreSuggestion(place: WeekPlace(name: rec.name, area: rec.neighborhood), type: ExplorePlaceType(rec.category))
                } photo: { rec in
                    ExploreRecPhoto(rec: rec)
                }
            }
        }
    }

    /// Enough to browse without burying your own nights under them.
    static let shelfLimit = 3

    /// The most places listed: the ones most friends have been to.
    static let placeLimit = 12

    private func plans<Plan>(_ all: [Plan], isOpen: (Plan) -> Bool) -> [Plan] {
        LaunchFlags.weekRhythm && !skipsLoad ? all.filter(isOpen) : []
    }

    /// A section's name, big and lowercase (Gelasio italic). VoiceOver reads it as it's written.
    private func section(_ title: String) -> some View {
        Text(SpruceTitle.text(title))
            .font(Self.sectionFont).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceMD)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    /// A row of nights, 6 pt from the screen's edge so its words line up with the section's name; plain
    /// rows at the accessibility sizes.
    @ViewBuilder private func nightTiles(_ routes: [ExploreRoute]) -> some View {
        if typeSize.isAccessibilitySize {
            ForEach(routes) { routeRow($0) }
        } else {
            photoRow(routes, id: \.id, edge: CGFloat(SpruceCard.screenEdge)) { r in nightTile(r) }
        }
    }

    /// One night, whole: the card opens it on the map. It dips under a finger, taps lightly as it opens,
    /// and rises in with the sheet.
    private func nightTile(_ r: ExploreRoute) -> some View {
        Button(action: { openNightCard(r.id) }) {
            ExploreNightCard(content: cardContent(r), route: r, face: cardFace(r))
                .frame(width: Self.nightCardWidth, alignment: .leading)
        }
        .buttonStyle(.pressResponse)
        .accessibilityLabel(spokenCard(r))
        .accessibilityHint("Opens the night on the map")
        .riseIn(0, scope: "explore")
    }

    /// What a card says for a route (`NightCardContent`).
    private func cardContent(_ r: ExploreRoute) -> NightCardContent {
        NightCardContent.explore(route: r, scoreVisible: scoreVisible(r), photoCount: photoCount(r), now: explore.now())
    }

    /// The night's photos the feed already loaded.
    private func photoCount(_ r: ExploreRoute) -> Int {
        guard let id = r.nightId else { return 0 }
        return photoIndex.photos[id.lowercased()]?.count ?? 0
    }

    private func cardFace(_ r: ExploreRoute) -> NightCardFace? {
        switch r.kind {
        case .friend:
            return NightCardFace(key: r.ownerId ?? r.id, name: r.ownerShortName, photoURL: r.ownerAvatarURL)
        case .mine:
            return NightCardFace(key: SupabaseAPI.shared.userId ?? "me",
                                 name: SupabaseAPI.shared.storedUsername ?? "You")
        case .pick, .crowd:
            return nil
        }
    }

    /// A sideways row of tiles that scrolls on its own inside the sheet.
    private func photoRow<Data: RandomAccessCollection, ID: Hashable, Tile: View>(
        _ data: Data, id: KeyPath<Data.Element, ID>, edge: CGFloat = Theme.spaceXL,
        @ViewBuilder tile: @escaping (Data.Element) -> Tile
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.spaceMD) {
                ForEach(data, id: id) { tile($0) }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, edge, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .environment(\.isScrollEnabled, true)
    }

    /// A sideways row of places, each a big picture; rows at the accessibility sizes.
    @ViewBuilder private func placeTiles<Place, ID: Hashable, Photo: View>(
        _ places: [Place], id: KeyPath<Place, ID>, spot: @escaping (Place) -> ExploreSuggestion,
        @ViewBuilder photo: @escaping (Place) -> Photo
    ) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                ForEach(places.prefix(6), id: id) { place in
                    let shown = spot(place)
                    ExploreSuggestionCard(spot: shown) { FaceliftHaptics.play(.open); openPlace(shown.place) }
                }
            }
            .padding(.horizontal, Theme.spaceXL)
        } else {
            photoRow(places, id: id) { place in
                let shown = spot(place)
                placeTile(name: shown.place.name, line: shown.place.area) { photo(place) } action: {
                    FaceliftHaptics.play(.open)
                    openPlace(shown.place)
                }
            }
        }
    }

    /// A place tile: its picture with the name and the area under it.
    @ViewBuilder private func placeTile<Photo: View>(name: String, line: String?,
                                                     @ViewBuilder photo: () -> Photo,
                                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                photo()
                    .frame(width: Self.placeTileWidth, height: Self.placeTileWidth)
                    .clipShape(RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous))
                ZStack(alignment: .topLeading) {
                    // Every tile has room for a two-line name: a lazy row is as tall as its first tile, and
                    // cut the area off under a longer name further along.
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        Text(verbatim: " ").font(Self.nameFont).lineLimit(2, reservesSpace: true)
                        Text(verbatim: " ").font(Self.smallFont)
                    }
                    .hidden()
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        Text(name).font(Self.nameFont)
                            .foregroundColor(Theme.text).lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let line {
                            Text(line).font(Self.smallFont).foregroundColor(Theme.textSecondary).lineLimit(1)
                        }
                    }
                }
            }
            .frame(width: Self.placeTileWidth, alignment: .leading)
            .tabSkyScrim()
            .contentShape(Rectangle())
        }
        // A tile dips under a finger.
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows it on the map")
    }

    private func routeRow(_ r: ExploreRoute) -> some View {
        Button(action: { openNightCard(r.id) }) {
            HStack(spacing: Theme.spaceMD) {
                routeBadge(r, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(Self.nameFont)
                        .foregroundColor(Theme.text)
                    Text(r.kind == .pick || r.kind == .crowd ? (r.note ?? r.stopsLine)
                                                             : exploreCardByline(route: r, now: explore.now()))
                        .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .tabSkyScrim()
                Spacer(minLength: 0)
                if let s = scoreText(r) {
                    Text(s).font(Self.nameFont).foregroundColor(Theme.text)
                        .accessibilityLabel("Score \(s)")
                }
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Facelift.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }


    // MARK: Saved places and the draft night

    /// The nights that can start at one of your saved places, from the nights you can read in the area:
    /// the feed's cards and Explore's own.
    private var savedPlans: SavedPlacePlans {
        guard LaunchFlags.weekRhythm, !weekSaved.rows.isEmpty else { return SavedPlacePlans() }
        let indexed = cache.weekNights(WeekNightIndex.shared.nights, in: reach)
            .filter { !blocks.ids.contains($0.ownerId.lowercased()) }
        let ids = Set(indexed.map { $0.id.lowercased() })
        let routes = explore.nearbyFriendRoutes.map(\.weekNight).filter { !ids.contains($0.id.lowercased()) }
        let crowd = explore.modules.hotPlaces.map {
            WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude, longitude: $0.coordinate?.longitude)
        }
        return SavedPlacePlans.make(saved: weekSaved.places, nights: indexed + routes, places: crowd)
    }

    /// "Build your night": where to start, and where people often go next.
    private func planPiece(_ plan: NightPlan, of built: SavedPlacePlans) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ExploreSubhead(text: WeekCopy.buildTitle)
            WeekStartChips(starts: built.starts, photos: WeekNightIndex.shared.placePhotos, selected: plan.start.key) { p in
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.bouncy, reduceMotion: reduceMotion)) { weekStart = p.key }
            }
            WeekPlanBox(plan: plan, favorites: built.favorites, photos: WeekNightIndex.shared.placePhotos,
                        added: weekAddedNow.contains(plan.start.key), onAdd: { addWeekPlan(plan, favorites: built.favorites) })
                .id(plan.start.key)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
        }
    }

    /// The plans in your draft night: none once that draft was discarded or logged, so a plan can be
    /// added again.
    private var weekAddedNow: Set<String> { LogDraftStore.shared.hasDraft ? weekAdded : [] }

    @MainActor
    private func addWeekPlan(_ plan: NightPlan, favorites: [String: String]) {
        let now = explore.now()
        let draft = WeekDraft.tonight(plan, favorites: favorites, photos: WeekNightIndex.shared.placePhotos, now: now)
        let again = weekAddedNow.contains(plan.start.key)
        if !again {
            let kept = LogDraftStore.shared.hasDraft
            guard WeekDraftWriter.save(draft, date: WeekRhythm.dayString(now, calendar: .current)) else {
                // Nothing was added: say so, and don't mark the plan as in your night.
                FaceliftHaptics.error()
                showWeekToast(kept ? WeekCopy.draftKeptToast : WeekCopy.planFailedToast)
                return
            }
            weekAdded.insert(plan.start.key)
            showWeekToast(WeekCopy.addedToast)
        }
        openDraft(draft)
    }

    /// Everywhere Explore already knows the spot of.
    /// What the search finds: your places, then the ones Explore has. A friend's stop far from here isn't
    /// among them, as on the map.
    private var searchablePlaces: [SearchPlace] {
        LibrarySearch.places(model.db) + LocalSearch.explorePlaces(
            friends: ExploreFriendPlace.make(explore.nearbyFriendRoutes, in: explore.reach),
            popular: explore.modules.hotPlaces, picks: explore.recommendations.all)
    }

    private var knownPlaces: [WeekPlace] {
        let hot: [WeekPlace] = explore.modules.hotPlaces.map {
            WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude, longitude: $0.coordinate?.longitude)
        }
        return hot + weekSaved.places + ExplorePlaceFinder.places(on: allRoutes)
    }

    private func refreshSaved() {
        if !skipsLoad { Task { await weekSaved.refresh() } }
    }

    /// Which list to save it to, with its spot when it's known.
    private func savePlace(_ place: WeekPlace) {
        let spot = place.coordinate ?? ExplorePlaceFinder.coordinate(name: place.name, area: place.area, in: knownPlaces)
        savingPlace = PlaceRef(name: place.name, latitude: spot?.latitude, longitude: spot?.longitude, area: place.area)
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
        withAnimation(Facelift.Motion.quick) { weekToast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard toastTurn.isCurrent(turn) else { return }
            toastTurn.finish(turn)
            withAnimation(Facelift.Motion.quick) { weekToast = nil }
        }
    }

    /// A friend's score shows once yours unlock; your own by your own setting; a Pick or a
    /// crowd route has none.
    private func scoreVisible(_ r: ExploreRoute) -> Bool {
        switch r.kind {
        case .friend: return friendScoresVisible
        case .mine: return model.nightScoresVisible
        case .pick, .crowd: return false
        }
    }

    @ViewBuilder private func routeBadge(_ r: ExploreRoute, size: CGFloat) -> some View {
        switch r.kind {
        case .friend:
            AvatarView(url: r.ownerAvatarURL,
                       initial: String(r.ownerShortName.first.map(String.init) ?? "?").uppercased(),
                       size: size, bg: Color(uiColor: ExploreInk.face(for: r.ownerId ?? r.id)))
        case .pick:
            Circle().fill(Color(uiColor: ExploreInk.pick(scheme == .dark)).opacity(0.18))
                .overlay(Image(systemName: "sparkle").foregroundColor(Color(uiColor: ExploreInk.pickText(scheme == .dark))))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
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
            ExplorePlaceCard(open: openSpot, saved: weekSaved.keys.union(userLists.placeKeys).contains(openSpot.place.key),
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
                ExploreCardPager(routes: routes, page: $pageId, start: r.id) { route in focusCard(route, evenly: true) }
                    .onChange(of: pageId) { _, id in
                        // Swiped to another night: a tap already has the id here.
                        if let id, id != selectedId {
                            FaceliftHaptics.selection()
                            select(id, swiped: true)
                        }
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
                .font(Self.titleFont).foregroundColor(Theme.text)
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

    /// Whether the open night offers "Try this night": a Pick, a crowd route or a friend's
    /// night always; your own only once it's known to be public, as on the feed. Explore used
    /// to offer it on a night you'd marked Only me. (Screenshots hand in their nights: public.)
    private func offersTry(_ r: ExploreRoute) -> Bool {
        ExploreTryOffer.isOffered(kind: r.kind, stopCount: max(r.stops.count, r.stopNames.count),
                                  ownNightIsPrivate: skipsLoad ? false : ownVisibility.isPrivate(r.nightId))
    }

    private func step(_ n: Int) {
        if let id = ExploreBrowse.neighbor(of: selectedId, in: pagerRoutes.map(\.id), step: n) { select(id) }
    }

    /// The open night: its photo, title, who and when, and its stops numbered.
    /// `evenly`: with room for a title and three stops, so most cards of a row are one height.
    @ViewBuilder private func focusCard(_ r: ExploreRoute, evenly: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if !typeSize.isAccessibilitySize {
                    ExploreNightPhoto(route: r)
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
                .frame(minHeight: evenly && !typeSize.isAccessibilitySize ? evenWords : nil, alignment: .topLeading)
                Spacer(minLength: 0)
                if typeSize.isAccessibilitySize, let s = scoreText(r) {
                    Text(s).font(FeedPostCard.scoreFont).foregroundColor(Theme.text)
                        .accessibilityLabel("Score \(s)")
                }
            }
            if opensWhole(r) {
                Button(action: { openWhole(r) }) {
                    HStack(spacing: 6) {
                        Text("See the full night")
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).accessibilityHidden(true)
                    }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(Facelift.Colors.fill))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("explore.night.whole")
            }
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous)
            .strokeBorder(Color(uiColor: ExploreInk.route(scheme == .dark)).opacity(0.8), lineWidth: 1.5))
        // The picture and the words open it too. A name still opens its person.
        .contentShape(RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous))
        .onTapGesture { openWhole(r) }
        .padding(.horizontal, Theme.spaceLG)
    }

    /// Yours and a friend's open whole: the photos, the stops, reactions and comments. A Pick or a
    /// crowd route is nobody's night: all there is of it is on the card.
    private func opensWhole(_ r: ExploreRoute) -> Bool {
        (r.kind == .mine || r.kind == .friend) && r.nightId != nil
    }

    private func openWhole(_ r: ExploreRoute) {
        guard opensWhole(r), let id = r.nightId else { return }
        FaceliftHaptics.play(.open)
        if r.kind == .mine { recapId = id } else { friendNight = IdentifiableStr(value: id) }
    }

    /// "① Noodle Bar"; places with no spot on the map are listed
    /// by name after the numbered ones.
    @ViewBuilder private func stopList(_ r: ExploreRoute) -> some View {
        let total = max(r.stops.count, r.stopNames.count)
        // Four fit; past that, three and "+2 more", so the card and its buttons fit the sheet.
        let numbered = Array(r.stops.prefix(total > 4 ? 3 : 4).enumerated())
        VStack(alignment: .leading, spacing: 3) {
            ForEach(numbered, id: \.offset) { i, stop in
                stopRow(number: i + 1, stop: stop)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Stop \(i + 1): \(stop.name), \(stop.placeType.label)")
            }
            if total > 4 {
                Text("+\(total - numbered.count) more").font(Self.smallFont).foregroundColor(Theme.textSecondary)
                    .accessibilityLabel("\(total - numbered.count) more stops")
            } else if r.stopNames.count > r.stops.count {
                Text(r.stopsLine).font(Self.smallFont).foregroundColor(Theme.textSecondary).lineLimit(1)
            }
        }
    }

    /// At the accessibility sizes the name wraps, with its number beside the first line. VoiceOver says
    /// what kind of place it is.
    private func stopRow(number: Int, stop: ExploreStop) -> some View {
        let large = typeSize.isAccessibilitySize
        return HStack(alignment: large ? .firstTextBaseline : .center, spacing: 6) {
            ExploreStopNumber(number: number, dark: scheme == .dark)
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
            ForEach(spots) { spot in ExploreSuggestionCard(spot: spot) { FaceliftHaptics.play(.open); openPlace(spot.place) } }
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
    private func select(_ id: String, animate: Bool = true, area: ExploreHighlight? = nil, swiped: Bool = false) {
        revealTask?.cancel()
        guard let route = allRoutes.first(where: { $0.id == id }) else { return }
        openNight(route, animate: animate, area: area, swiped: swiped)
    }

    /// The same for a night in hand, which the lists may not have: a trending one from the feed.
    private func openNight(_ route: ExploreRoute, animate: Bool = true, area: ExploreHighlight? = nil, swiped: Bool = false) {
        dropPlaceLookup()
        atPlace = false
        openSpot = nil
        if area == nil && !(areaPaging && areaRoutes.contains { $0.id == route.id }) {
            // From the sheet's row or list: the pager swipes every night, and the map focuses
            // each one's neighbourhood.
            areaPaging = false
            focusArea = ExploreNeighbourhoods.area(of: route)
        }
        if route.kind == .friend { explore.leadStore.opened(route.nightId, now: explore.now()) }
        glidedId = nil
        openPick = route.isSuggested ? route : nil
        selectedId = route.id
        if pageId != route.id { pageId = route.id }
        let areaId = area?.id ?? focusArea?.id
        draw(route, in: area ?? highlights.first { $0.id == areaId }, animate: animate, swiped: swiped)
    }

    /// Flies the map to a night and draws its route stop by stop. `swiped`: from the night beside it. The
    /// route is there at once and the map keeps its height where the night fits, so a swipe is one move.
    private func draw(_ route: ExploreRoute, in h: ExploreHighlight?, animate: Bool, swiped: Bool = false) {
        revealTask?.cancel()
        if let region = ExploreHighlights.focusRegion(h, route: route) {
            let framed = roomy(region)
            fly(to: swiped ? framed.keeping(camera?.region) : framed, animated: animate)
        }
        if swiped {
            revealCount = route.stops.count
            return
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
        openPick = nil
    }

    /// ✕, a tap outside the area, or a drag down: back to the area Explore is about.
    private func backToCity() {
        dropPlaceLookup()
        closeFocus()
        // Nothing glows yet (nobody has posted here, and nor have you): the map goes back to a card's
        // route rather than to empty streets.
        if highlights.isEmpty, let route = browseRoutes.first(where: { $0.id == stoppedCard }) ?? lists.opening {
            movedByHand = false
            return glide(to: route, animated: true)
        }
        frameMap(animated: true)
    }

    /// A time was chosen at the top. The map and the sheet are about it once `explore.window` changes.
    private func pickTime(_ next: ExploreTimeWindow) {
        guard next != lists.time.window else { return }
        FaceliftHaptics.selection()
        explore.show(next)
    }

    /// Other nights are on the map: start over from the first of them, with nothing open.
    private func timeChanged() {
        stoppedCard = nil
        mapIsBehind = false
        dropPlaceLookup()
        closeFocus()
        frameOpening(animated: true)
    }

    /// Every place opens here, from the feed, search, a row or a tile: the map goes to it at street level,
    /// with its pin and its card. Whatever was open closes first. A place with no spot known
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

    /// Explore as it opens: the map on the night it leads with (`ExploreRouteLists.opening`), its route
    /// drawn, as a swipe to its card would leave it. The night is in your home area. With none, the area.
    private func frameOpening(animated: Bool) {
        guard scope == .home, let lead = lists.opening else {
            glidedId = nil
            return frameMap(animated: animated)
        }
        atPlace = false
        movedByHand = false
        stoppedCard = nil
        glide(to: lead, animated: animated)
    }

    /// The map is on the night the row leads with, and nothing is open.
    private var showsLead: Bool { !focusOpen && glidedId != nil && glidedId == lists.opening?.id }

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

    /// The tallest card so far. A lazy row is only as tall as its first card, which cut the bottom off a
    /// taller one further along. It never shrinks: the sheet and the map would jump with every swipe.
    @State private var height: CGFloat?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                // Lazy: only the cards near the one on screen are built (a busy night list can
                // hold dozens).
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(routes) { route in
                        card(route)
                            .containerRelativeFrame(.horizontal)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { g in
                                Color.clear.onChange(of: g.size.height, initial: true) { _, h in height = max(height ?? 0, h) }
                            })
                            .id(route.id)
                    }
                }
                .scrollTargetLayout()
                // On what scrolls too, or a row shorter than its frame sits in the middle of it.
                .frame(height: height, alignment: .top)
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
