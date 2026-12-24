import SwiftUI
import LoreCore

// Explore (behind `LaunchFlags.exploreTab`), v3 (Noah, Dec 18; prototype /explore-v2): a
// full-bleed night map with one floating search bar and a bottom sheet (low, or the whole screen;
// ExplorePanelView.swift).
//
// - The city: a bright glow where you've logged nights, a dim one where the window's other nights
//   are, a few twinkling lights where you go most, the areas' names and up to 4 of your people's faces. No routes at rest.
// - Tap a glow, a name, a face or a night: the map flies into that neighbourhood, shows its
//   places as type badges and draws the night's route with numbered stops. The sheet becomes a
//   pager of the area's nights; paging redraws the route. ✕ or a tap outside: back to the city.
// - The resting sheet stays low (about 30% of the screen): a live line, the time tabs and one
//   row of compact night cards, which is the night browser: swiping it moves the map to each night. Pull it up for photo rows and, for
//   someone new, shelves of recommendations.
//
// Launch 1.1's revamp (Option A, Facelift v2): the sheet's headline and its sections are big,
// lowercase Gelasio italic, the small lines DM Mono, the time control a rail of 44 pt pills, and
// a night in the list is a `SharedNightCard`.
//
// It opens on the neighborhoods you go out in and shows nights from there (`ExploreHome`); only the
// location button goes to where you are (Noah, Dec 23).
//
// docs/emotion-guardrails.md, Map / Tonight / explore: only posted nights, never anyone's
// location or "out right now", no counts of people, and copy that invites.

struct ExploreView: View {
    @ObservedObject var model: AppModel
    /// Owned by RootView, so the window and the loaded nights survive switching tabs.
    @ObservedObject var explore: ExploreModel
    /// Opens the add flow (the quiet "Tag your people" row).
    var onLogNight: () -> Void = {}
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
    /// The cards moved the map. Until a hand does, the lists stay as they are: they follow the
    /// map's middle, and would change under the finger that's swiping them.
    @State private var cardsMovedMap = false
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
    @State private var center: ExploreCoordinate?
    @State private var detent: ExploreDetent
    /// The sheet's height, frame by frame. Not observed here: a drag rebuilds nothing below.
    @State private var panel: ExplorePanelMotion
    /// The raised sheet's list is built just after Explore opens (or as a finger lands on the
    /// sheet), so it's there under the cards from the first point of a drag.
    @State private var listReady: Bool
    @State private var searchOpen = false
    @State private var firstRunNote = !ExploreFirstRun.noteDismissed
    @State private var recapId: String?
    @State private var peekHeight: CGFloat = 190
    @State private var peekMeasured = false
    /// The open night's own height, once it's laid out.
    @State private var focusHeight: CGFloat?
    /// The search bar, measured from the top: the sheet's handle stops below it.
    @State private var topBarHeight: CGFloat = 0
    /// The live line's turn: it rotates through the peek's line and the trends.
    @State private var liveIndex = 0
    /// Off for a moment between two lines, so the old one is gone before the next one shows.
    @State private var liveShown = true
    /// How far the live line's dot sits above its baseline: the middle of the small letters.
    @ScaledMetric(relativeTo: .title3) private var liveDotLift: CGFloat = 6
    /// The week's rhythm (`LaunchFlags.weekRhythm`): your saved places (the map's dots and the
    /// plans), the start picked on Thursday, the plans added as drafts, the open draft night and
    /// the toast.
    @StateObject private var weekSaved = WeekSavedPlaces()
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
    /// The photos the feed already loaded, for the cards' photo counts.
    @ObservedObject private var photoIndex = ExplorePhotoIndex.shared
    /// The map was sent to a place (not an area or a night): a load landing leaves it there.
    @State private var atPlace = false
    /// The place that's open: its pin on the map and its card in the sheet.
    @State private var openSpot: ExploreOpenPlace?
    /// Only the newest place lookup may move the map.
    @State private var placeLookup = LatestRequest<String>()
    /// The open night, when it's a Pick: Picks are made again as the map moves (`allRoutes`).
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

    init(model: AppModel, explore: ExploreModel, loads: Bool = true, onLogNight: @escaping () -> Void = {},
         selected: String? = nil, area: String? = nil, detent: ExploreDetent = .low,
         stoppedAt: Double? = nil, search: PeopleSearchFixture? = nil, firstRunNote: Bool? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self._explore = ObservedObject(wrappedValue: explore)
        self.onLogNight = onLogNight
        self.initialSelection = selected
        self.initialArea = area
        self._detent = State(initialValue: detent)
        self._panel = State(initialValue: ExplorePanelMotion(detent: detent, stoppedAt: stoppedAt))
        self._listReady = State(initialValue: detent == .full || stoppedAt != nil)
        self.initialSearch = search
        self.skipsLoad = !loads
        if let firstRunNote { self._firstRunNote = State(initialValue: firstRunNote) }
    }

    // MARK: What's on the map

    /// The neighborhoods you go out in, Manhattan until you've logged a night (`ExploreHome`).
    private var home: ExploreHome { cache.home(model: model, now: explore.now()) }
    /// Whose nights show, on the map and in the list.
    private var reach: ExploreReach { scope.reach(home: home, you: userCoordinate) }

    private var listsKey: ExploreListsCache.Key {
        ExploreListsCache.key(model: model, explore: explore, center: reach.center,
                              near: scope == .nearMe ? userCoordinate : nil)
    }
    private var focusKey: ExploreListsCache.FocusKey {
        ExploreListsCache.FocusKey(lists: listsKey, areaId: focusArea?.id, selectedId: selectedId)
    }
    /// Every list on the screen (`ExploreRouteLists`), rebuilt only when what it's made from changes.
    private var lists: ExploreRouteLists { cache.lists(listsKey, model: model, explore: explore) }

    private var friendRoutes: [ExploreRoute] { lists.friends }
    private var picks: [ExploreRoute] { lists.picks }
    private var crowd: [ExploreRoute] { lists.crowd }
    /// "Your people" and "Your nights".
    private var peopleListed: [ExploreRoute] { lists.peopleListed }
    private var yoursListed: [ExploreRoute] { lists.yoursListed }
    /// Every night on screen, and what the map can draw. The open night stays in it after the
    /// lists move on without it: the server's layers landing used to close a night the list had
    /// filled in from another window, and any Pick they covered.
    private var allRoutes: [ExploreRoute] {
        guard let selectedId, !lists.all.contains(where: { $0.id == selectedId }) else { return lists.all }
        return ExploreBrowse.withSelected(lists.all, from: explore.friendRoutes + lists.own + (openPick.map { [$0] } ?? []),
                                          selectedId: selectedId)
    }
    private var selected: ExploreRoute? {
        guard let selectedId else { return nil }
        return allRoutes.first { $0.id == selectedId }
    }
    /// Every night, in the sheet's order, nearest first on Near me: the peek's row and the pager.
    private var browseRoutes: [ExploreRoute] { lists.browse }
    private var locationAllowed: Bool { LocationManager.shared.hasPermission }

    /// The window's glowing areas: posted nights (your people's, yours, crowd routes) and the
    /// server's heat. Picks never light an area.
    private var highlights: [ExploreHighlight] { lists.highlights }
    private var focusedHighlight: ExploreHighlight? {
        guard let id = focusArea?.id else { return nil }
        return highlights.first { $0.id == id }
    }
    /// The open area's nights, in the sheet's order.
    private var areaRoutes: [ExploreRoute] {
        guard let h = focusedHighlight else { return [] }
        return cache.areaRoutes(focusKey) { ExploreHighlights.routes(in: h, from: lists.everyInOrder) }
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
        // The area's nights are this window's; the open night joins them when it came from another
        // window (`peopleListed`), so its places and its reach count too.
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

    private var peekCopy: ExplorePeekCopy {
        ExplorePeekCopy.make(window: explore.window, friendRoutes: friendRoutes.count,
                             ownRoutes: lists.own.count, picks: picks.count, phase: loadPhase)
    }

    // The sheet's type (Facelift v2): Gelasio for the headline, the sections and the names, DM
    // Mono for the small lines.
    static let liveFont = Facelift.Fonts.serif(22, relativeTo: .title3)
    static let sectionFont = Facelift.Fonts.serif(24, relativeTo: .title2)
    static let nameFont = Facelift.Fonts.card(17, relativeTo: .body)
    static let smallFont = Facelift.Fonts.label
    /// A night card's width in the sheet's rows: the feed's card, narrower.
    static let nightCardWidth: CGFloat = 320

    /// A place's square picture in the sheet's rows.
    static let placeTileWidth: CGFloat = 200

    /// The live line's turns: the peek's line, then each trend ("Rooftops are up this week").
    private var liveLines: [String] { ExploreLiveLine.lines(peek: peekCopy.title, trends: explore.modules.trends) }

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
            .onChange(of: reach, initial: true) { _, area in explore.look(at: area, leads: scope == .home) }
            .onChange(of: lists.lead?.id) { old, _ in leadChanged(from: old) }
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
            // The open night can be one the lists don't have (`allRoutes`).
            .onChange(of: explore.revision) { _, _ in closeIfGone() }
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
                ? cache.faces(listsKey) { ExploreFaceSpot.make(highlights: highlights, order: browseRoutes) } : []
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
                               onCenterChange: { c in
                                   if cardsMovedMap { return }
                                   if center == nil || center!.distance(to: c) > 2000 { center = c }
                               },
                               onMovedByHand: {
                                   if !movedByHand { movedByHand = true }
                                   if cardsMovedMap { cardsMovedMap = false }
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
                    .accessibilityHidden(coversMap)

                // A soft scrim under the status bar and the search bar.
                LinearGradient(colors: [(scheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7)), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 90)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)

                // Over the sheet, which comes up behind it.
                searchBar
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
                        .accessibilityHidden(coversMap)
                        .transition(.opacity)
                }

                if LaunchFlags.weekRhythm && !weekSaved.dots.isEmpty && !focusOpen && !typeSize.isAccessibilitySize {
                    WeekMapLegend()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, Theme.spaceLG)
                        .padding(.bottom, Theme.spaceMD)
                        .modifier(ExplorePanelRider(motion: panel))
                        .accessibilityHidden(coversMap)
                        .allowsHitTesting(false)
                }

                sheet(total: total, safeTop: geo.safeAreaInsets.top)

                if coversMap {
                    ExploreMapButton { panel.go(to: .low) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, Self.plusOverhang + Theme.spaceLG)
                        .transition(.opacity)
                }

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
        .task {
            if initialSearch != nil { searchOpen = true }
            explore.look(at: reach, leads: scope == .home)
            if skipsLoad {
                // Screenshots hand their nights in, and remember nothing.
                explore.leadStore = ExploreLeadStore(defaults: nil)
                explore.chooseLeads()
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
        // The live line rotates every 5 s while there are trends; still with Reduce Motion (and in
        // screenshots). It fades out, changes, then fades in: a cross-fade drew both lines at once,
        // one on top of the other, and two of them never fit at large text.
        .task(id: "\(liveLines.count)|\(reduceMotion)") {
            liveIndex = 0
            liveShown = true
            guard liveLines.count > 1, !reduceMotion, !skipsLoad else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { liveShown = false }
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled else { return }
                liveIndex += 1
                withAnimation(.easeIn(duration: 0.25)) { liveShown = true }
            }
        }
        .onChange(of: scope) { _, _ in
            closeFocus()
            frameMap(animated: true)
        }
        .onChange(of: explore.window) { _, _ in
            // The glows cross-fade to the new window's (ExploreMapView). A tab that leads with the
            // night the map is on leaves it there.
            stoppedCard = nil
            if !showsLead || movedByHand {
                closeFocus()
                frameOpening(animated: true)
            }
            if !skipsLoad { Task { await explore.reloadModules() } }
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
            cardsMovedMap = false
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

    /// The resting sheet's share of the screen (Noah, Dec 18: bottom bars covered half the map).
    static let restingShare: CGFloat = 0.30

    /// The resting peek's cap: about 30% of the screen at standard text; at the accessibility
    /// sizes the words win and it may grow to `peekCap`.
    static func restingCap(total: CGFloat, accessibility: Bool, topBar: CGFloat = 0) -> CGFloat {
        let cap = peekCap(total: total, accessibility: accessibility, topBar: topBar)
        return accessibility ? cap : min(cap, total * restingShare)
    }

    /// How far the tab bar's + rises into the sheet: its 22 pt offset plus its 6 pt ring.
    static let plusOverhang: CGFloat = 28
    /// Room under the peek's content and under a focus card, so the + never covers either.
    static let peekBottomRoom: CGFloat = 30
    static let footerBottomRoom: CGFloat = 34

    /// The time tabs wrap onto more lines at the accessibility sizes instead of being cut off.
    static func timeTabsWrap(_ size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// The first-run privacy line stays on the resting peek, where the subtitle goes, so it shows
    /// at every text size without making the peek taller. It stays there as the sheet is raised (it
    /// used to jump into the list under your finger); under an open night it isn't shown.
    static func pinsFirstRunNote(shown: Bool, cardOpen: Bool) -> Bool {
        shown && !cardOpen
    }

    private var notePinned: Bool {
        Self.pinsFirstRunNote(shown: firstRunNote, cardOpen: focusOpen)
    }

    /// The low sheet's height, or the open night's.
    private func lowHeight(total: CGFloat) -> CGFloat {
        if focusOpen { return min(max(focusHeight ?? peekHeight, peekFloor), peekCap(total)) }
        let cap = Self.restingCap(total: total, accessibility: typeSize.isAccessibilitySize, topBar: topBarHeight)
        return CGFloat(ExploreRestingSheet.height(fit: Double(max(peekHeight, peekFloor)), cap: Double(cap),
                                                  ceiling: Double(peekCap(total)),
                                                  bottomRoom: Double(Self.peekBottomRoom)))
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
                        // Clear of the Map button.
                        .padding(.bottom, 104)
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
        .onChange(of: detent) { _, new in panel.go(to: new) }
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

    @ViewBuilder private var peek: some View {
        liveLine
            .padding(.horizontal, Theme.spaceXL)
        timeControl
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD)
        if !browseRoutes.isEmpty {
            nightRow
                .padding(.top, Theme.spaceMD)
        }
    }

    /// One line that says what the map shows; it rotates through the trends. Under it: a failed
    /// load's way to try again, the first-run privacy line, or the subtitle.
    private var liveLine: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            liveHeadline
            liveSubline
        }
        .tabSkyScrim()
    }

    private var liveText: String {
        let lines = liveLines
        return lines.isEmpty ? peekCopy.title : lines[liveIndex % lines.count]
    }

    /// The sheet's headline, in the facelift's lowercase Gelasio italic. VoiceOver reads the
    /// line as it's written.
    private var liveHeadline: some View {
        let line = liveText
        let glow = Color(uiColor: ExploreInk.glow(scheme == .dark))
        return HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
            // Beside the first line, also when the line wraps.
            Circle().fill(glow)
                .frame(width: 8, height: 8)
                .shadow(color: glow, radius: 4)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + liveDotLift }
                .accessibilityHidden(true)
            Text(SpruceTitle.text(line))
                .font(Self.liveFont)
                .foregroundColor(Theme.text)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                // One Text that changes its words: never two lines drawn over each other.
                .contentTransition(.identity)
                .opacity(liveShown ? 1 : 0)
                .accessibilityLabel(line)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var liveSubline: some View {
        if loadPhase == .failed {
            retryRow
        } else if notePinned {
            firstRunNoteRow
        } else {
            Text(peekCopy.subtitle)
                .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A failed load, where the subtitle goes: what happened and the way to try again. It used
    /// to sit under the whole raised list, so the resting sheet read as "nobody posted".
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

    /// "Only posted nights. Never where anyone is right now.", dismissible once.
    private var firstRunNoteRow: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            Image(systemName: "lock").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            Text(ExplorePeekCopy.firstRunNote)
                .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: {
                ExploreFirstRun.dismissNote()
                firstRunNote = false
            }) {
                // A whole 44 pt target (it was 44 by 32).
                Image(systemName: "xmark").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
    }

    /// One row of pills. They wrap onto more lines at the accessibility sizes, and wherever a
    /// row of them is wider than the phone, never cut off.
    @ViewBuilder private var timeControl: some View {
        if Self.timeTabsWrap(typeSize) {
            WrapHStack(spacing: 6) { timeButtonItems }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    timeButtonItems
                    Spacer(minLength: 0)
                }
                WrapHStack(spacing: 6) { timeButtonItems }
            }
        }
    }

    @ViewBuilder private var timeButtonItems: some View {
        ForEach(ExploreTimeWindow.allCases) { w in
            timeButton(w)
        }
    }

    /// A 44 pt pill (it was 36); the picked one wears the pastel gradient with ink on it.
    private func timeButton(_ w: ExploreTimeWindow) -> some View {
        let on = explore.window == w
        // `choose`, not a plain set: a load that lands afterwards leaves the window you picked.
        return Button(action: { explore.choose(w) }) {
            Text(w.label)
                .font(Facelift.Fonts.meta.weight(on ? .semibold : .regular))
                .foregroundColor(on ? Facelift.Colors.ink : Theme.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 13)
                .frame(minHeight: Facelift.minTarget)
                .background { timePill(on) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.window.\(w.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func timePill(_ on: Bool) -> some View {
        if on {
            Capsule().fill(Facelift.Gradients.pastel)
        } else {
            Capsule().fill(Facelift.Colors.fill)
        }
    }

    /// The night browser: one row of compact cards (was "Browse nights"). Tapping one opens it,
    /// flies to its neighbourhood and draws its route.
    private var nightRow: some View {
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
        .scrollTargetBehavior(ExploreCardSnap(count: browseRoutes.count, card: compactCardWidth))
        // The lead's height, also once it's swiped away, so the sheet never changes size under a finger.
        .frame(minHeight: lists.lead == nil || typeSize.isAccessibilitySize ? nil : Self.leadPhotoSide + 2 * Theme.spaceSM)
        // Another tab is another row, from its first card.
        .id(explore.window)
        // The sheet turns its scrolling off under an open night; its rows aren't part of that.
        .environment(\.isScrollEnabled, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browse nights")
    }

    /// Wide enough for "WV Holiday Bar Crawl" beside its photo.
    private var compactCardWidth: CGFloat { typeSize.isAccessibilitySize ? 300 : 288 }

    private var settleProbe: some View {
        ExploreRowSettleProbe { offset, viewport in rowStopped(at: offset, viewport: viewport) }
    }

    /// A swipe stopped on another card in the low sheet: a light tick, and the map glides to its
    /// night and draws its route. Nothing opens; that's still a tap.
    private func rowStopped(at offset: CGFloat, viewport: CGFloat) {
        guard detent == .low, !focusOpen else { return }
        let routes = browseRoutes
        let row = ExploreCardRow(count: routes.count, card: compactCardWidth, viewport: viewport)
        guard let i = row.index(at: Double(offset)), routes.indices.contains(i) else { return }
        let route = routes[i]
        guard route.id != (stoppedCard ?? routes.first?.id) else { return }
        stoppedCard = route.id
        FaceliftHaptics.selection()
        dropPlaceLookup()
        explore.settleWindow()
        atPlace = false
        // A load that lands now leaves the map here.
        movedByHand = true
        glide(to: route, animated: true)
    }

    /// The map on a card's night, with nothing open.
    private func glide(to route: ExploreRoute, animated: Bool) {
        cardsMovedMap = true
        glidedId = route.id
        let areaId = ExploreNeighbourhoods.area(of: route)?.id
        draw(route, in: highlights.first { $0.id == areaId }, animate: animated)
    }

    /// The cards on screen when Explore opens rise in one after another, as on the feed; each
    /// dips under a finger, and opening one taps lightly (the mockups' "open").
    private var nightRowCards: some View {
        ForEach(Array(browseRoutes.enumerated()), id: \.element.id) { i, r in
            Button(action: { openNightCard(r.id) }) { compactCard(r) }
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

    /// The resting sheet's card: small, so the sheet stays under a third of the map. Raised,
    /// the same nights are the feed's full card (`nightTile`).
    ///
    /// The first one leads (`ExploreLead`): a bigger picture, and why it's there.
    private func compactCard(_ r: ExploreRoute) -> some View {
        let large = typeSize.isAccessibilitySize
        let leads = r.id == lists.lead?.id
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous)
        return HStack(spacing: Theme.spaceMD) {
            if !large { compactPhoto(r, side: leads ? Self.leadPhotoSide : 56) }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(Self.nameFont)
                    .foregroundColor(Theme.text).lineLimit(large ? 3 : 1)
                    .minimumScaleFactor(0.9)
                if leads, let why = ExploreLead.reason(r, now: explore.now()) {
                    Text(why).font(Self.smallFont).foregroundColor(Theme.text)
                        .lineLimit(large ? 3 : 1).minimumScaleFactor(0.9)
                } else {
                    kindLine(r, short: true).lineLimit(large ? 3 : 1)
                        .minimumScaleFactor(0.9)
                }
                if leads {
                    Text(ExploreLead.stopsLine(r)).font(Self.smallFont).foregroundColor(Theme.textSecondary)
                        .lineLimit(large ? 3 : 1).minimumScaleFactor(0.9)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .padding(Theme.spaceSM)
        .frame(width: compactCardWidth, alignment: .leading)
        .frame(maxHeight: large ? .infinity : nil, alignment: .topLeading)
        .background(Theme.surface, in: shape)
        .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        .contentShape(shape)
    }

    static let leadPhotoSide: CGFloat = 80

    private func compactPhoto(_ r: ExploreRoute, side: CGFloat) -> some View {
        ExploreNightPhoto(route: r)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Facelift.Radius.chip, style: .continuous))
            .overlay(alignment: .bottomTrailing) { scoreBadge(r) }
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

    /// "Sam · Last night · with Kemi", or a Pick's or a crowd route's label. `short`: on the cards
    /// and tiles, where a Pick's whole label doesn't fit.
    @ViewBuilder private func kindLine(_ r: ExploreRoute, short: Bool = false) -> some View {
        switch r.kind {
        case .pick:
            Text(short ? ExplorePeekCopy.pickShortLabel : ExplorePeekCopy.pickLabel)
                .font(Self.smallFont).foregroundColor(Color(uiColor: ExploreInk.pickText(scheme == .dark)))
        case .crowd:
            Text(ExplorePeekCopy.crowdLabel(explore.window) + (r.note.map { " · " + $0 } ?? ""))
                .font(Self.smallFont).foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark)))
        case .friend, .mine:
            OnlyMeDated(nightId: r.kind == .mine ? r.nightId : nil) {
                Text(exploreCardByline(route: r, now: explore.now()))
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
            }
        }
    }

    // MARK: Raised

    /// Your open plans and the first-run line, then the four sections (`ExploreSection`).
    @ViewBuilder private var list: some View {
        let week: WeekExploreData? = LaunchFlags.weekRhythm ? weekData : nil
        VStack(alignment: .leading, spacing: 0) {
            if let week { weekPiece(.plans, week) }
            if firstRunNote && !notePinned {
                firstRunNoteRow.tabSkyScrim().padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceSM)
            }
            if loadPhase == .loading { ScreenLoading(screen: .explore, padding: Theme.spaceXL) }
            ForEach(ExploreSection.allCases, id: \.self) { listSection($0, week) }
            if week != nil {
                Text(WeekCopy.exploreFoot)
                    .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30).padding(.horizontal, 40)
            }
        }
        .loaderFades(loadPhase == .loading)
    }

    private var tagRow: some View {
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous)
        return Button(action: onLogNight) {
            HStack(spacing: Theme.spaceMD) {
                // At the accessibility sizes the words take the whole width: beside them the icon
                // sat halfway down an empty column.
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "person.2").foregroundColor(Theme.text)
                        .accessibilityHidden(true)
                }
                Text(ExplorePeekCopy.tagRow)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceLG).padding(.vertical, Theme.spaceMD)
            .frame(minHeight: Facelift.minTarget)
            .background(Theme.surface, in: shape)
            .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceLG)
    }

    @ViewBuilder private func listSection(_ which: ExploreSection, _ week: WeekExploreData?) -> some View {
        switch which {
        case .nearby:
            nearbySection(week)
        case .people:
            if !peopleListed.isEmpty {
                section(which.title(explore.window))
                nightTiles(peopleListed)
            } else if ExplorePeekCopy.showsTagRow(friendRoutes: friendRoutes.count, phase: loadPhase) {
                // Not while the first load is out or failed: an empty map then isn't "none of your
                // people posted".
                tagRow
            }
        case .places:
            placesSection(week)
        case .yours:
            if !yoursListed.isEmpty {
                section(which.title(explore.window))
                nightTiles(yoursListed)
            }
        }
    }

    /// What the area has been up to: where people went (the weekend's), the popular places and the
    /// crowd's favorite nights. Places are busiest first in buckets, nearest within one: the order
    /// isn't a ranking, so no numbers. Only places with a spot on the map, each once, keyed by the
    /// place: keyed by position, a new window's tile kept the last one's picture.
    @ViewBuilder private func nearbySection(_ week: WeekExploreData?) -> some View {
        let places = explore.modules.listedHotPlaces()
        let went = explore.window == .weekend && !(week?.hoods.isEmpty ?? true)
        // The trends rotate in the live line; with Reduce Motion they stay put here.
        let trends = reduceMotion ? Array(explore.modules.trends.prefix(2)) : []
        if went || !places.isEmpty || !crowd.isEmpty || !trends.isEmpty {
            section(ExploreSection.nearby.title(explore.window))
            ForEach(trends, id: \.self) { line in
                Text(line).font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.spaceXL).padding(.bottom, Theme.spaceMD)
            }
            if went, let week { weekPiece(.went, week).padding(.bottom, Theme.spaceLG) }
            if !places.isEmpty {
                photoRow(places, id: \.id) { place in
                    placeTile(name: place.name, line: place.area, type: place.placeType) {
                        ExplorePlacePhoto(coordinate: place.coordinate, type: place.placeType)
                    } action: {
                        openPlace(WeekPlace(name: place.name, area: place.area, latitude: place.coordinate?.latitude,
                                            longitude: place.coordinate?.longitude))
                    }
                }
            }
            if !crowd.isEmpty { nightTiles(crowd).padding(.top, places.isEmpty ? 0 : Theme.spaceLG) }
        }
    }

    /// A night built from your saved places and the day's ideas, Lore's picks, and the first of the
    /// curated shelves, led by the open neighbourhood's (or the one the map is over).
    @ViewBuilder private func placesSection(_ week: WeekExploreData?) -> some View {
        let area = focusArea?.name ?? (center ?? home.center).nearestNeighborhood
        let shelves = ExploreShelves.make(catalog: explore.nearbyRecommendations, area: area).prefix(Self.shelfLimit)
        section(ExploreSection.places.title(explore.window))
        if let week {
            weekPiece(.build, week)
            weekPiece(.ideas, week)
        }
        if !picks.isEmpty {
            ExploreSubhead(text: "Nights to try")
            nightTiles(picks)
        }
        ForEach(shelves) { shelf in
            ExploreSubhead(text: shelf.title)
            if typeSize.isAccessibilitySize {
                ForEach(shelf.places.prefix(6)) { rec in recRow(rec) }
            } else {
                photoRow(shelf.places, id: \.id) { rec in
                    placeTile(name: rec.name, line: "\(rec.neighborhood) · \(rec.category.label)",
                              type: ExplorePlaceType(rec.category)) {
                        ExploreRecPhoto(rec: rec)
                    } action: { openPlace(WeekPlace(name: rec.name, area: rec.neighborhood)) }
                }
            }
        }
    }

    /// Enough to browse without burying your own nights under them.
    static let shelfLimit = 3

    // MARK: The week's rhythm

    /// Today's lens over what Explore has loaded: friends' nights (the feed's cards and Explore's
    /// own), the crowd's busy places, the curated picks and your saved places.
    private var weekData: WeekExploreData {
        let now = explore.now()
        let cal = Calendar.current
        let indexed = cache.weekNights(WeekNightIndex.shared.nights, in: reach)
        let ids = Set(indexed.map { $0.id.lowercased() })
        let routes = explore.nearbyFriendRoutes.map(\.weekNight).filter { !ids.contains($0.id.lowercased()) }
        let crowd = explore.modules.hotPlaces.map {
            WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude, longitude: $0.coordinate?.longitude)
        }
        let picks = explore.nearbyRecommendations.all.filter { $0.collections.contains(.popularTonight) }
            .map { WeekPlace(name: $0.name, area: $0.neighborhood) }
        return WeekExploreData.make(lens: WeekRhythm.lens(at: now, calendar: cal),
                                    weekday: WeekRhythm.weekdayName(at: now, calendar: cal),
                                    nights: indexed + routes, weekend: WeekRhythm.lastWeekend(before: now, calendar: cal),
                                    crowd: crowd, picks: picks, saved: weekSaved.places,
                                    photos: WeekNightIndex.shared.placePhotos)
    }

    private func weekPiece(_ part: WeekExploreSections.Part, _ data: WeekExploreData) -> some View {
        let now = explore.now()
        return WeekExploreSections(only: part, data: data, start: $weekStart, added: weekAddedNow, focusedArea: focusArea?.name,
                            onArea: { name in openWeekArea(name) },
                            onAdd: { plan in addWeekPlan(plan, data: data) },
                            onOpenPlace: { openPlace($0.place) },
                            onSave: { savePlace($0.place) },
                            sentPlans: skipsLoad ? [] : weekPlans.sent.filter { $0.isActive(at: now) },
                            joinedPlans: skipsLoad ? [] : weekPlans.joined.filter { $0.isActive(at: now) },
                            onOpenPlan: { weekOpenPlan = $0 })
    }

    /// A neighbourhood's row or pill: its glow when it has one, else the map around it. One that
    /// wasn't glowing used to do nothing.
    private func openWeekArea(_ name: String) {
        switch ExploreAreaOpen.action(name: name, highlightIds: Set(highlights.map(\.id))) {
        case .area(let id): openArea(id)
        case .region(let region): show(region)
        case .nothing: break
        }
    }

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

    /// The plans in your draft night: none once that draft was discarded or logged, so a plan can be
    /// added again.
    private var weekAddedNow: Set<String> { LogDraftStore.shared.hasDraft ? weekAdded : [] }

    @MainActor
    private func addWeekPlan(_ plan: NightPlan, data: WeekExploreData) {
        let now = explore.now()
        let draft = WeekDraft.tonight(plan, favorites: data.favorites, photos: data.photos, now: now)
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

    /// A section's name, big and lowercase (Gelasio italic). VoiceOver reads it as it's written.
    private func section(_ title: String) -> some View {
        Text(SpruceTitle.text(title))
            .font(Self.sectionFont).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceMD)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    /// A row of nights: Explore's night card (`SharedNightCard`) in a row, 6 pt from the
    /// screen's edge so its words line up with the section's name; plain rows at the
    /// accessibility sizes.
    @ViewBuilder private func nightTiles(_ routes: [ExploreRoute]) -> some View {
        if typeSize.isAccessibilitySize {
            ForEach(routes) { routeRow($0) }
        } else {
            photoRow(routes, id: \.id, edge: CGFloat(SpruceCard.screenEdge)) { r in nightTile(r) }
        }
    }

    /// One night as the feed draws it: the cover with its chip, the title, who and when, the
    /// route. The whole card opens the night on the map: it dips under a finger, taps lightly as
    /// it opens, and rises in with the sheet (the motion pass, carried onto the shared card).
    private func nightTile(_ r: ExploreRoute) -> some View {
        let content = cardContent(r)
        return Button(action: { openNightCard(r.id) }) {
            SharedNightCard(content: content, cover: .route(r), face: cardFace(r), titleLines: 2)
                .frame(width: Self.nightCardWidth, alignment: .leading)
                // One sentence for the whole card, without the dots between its parts.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(content.spoken)
        }
        .buttonStyle(.pressResponse)
        .accessibilityHint("Opens the night on the map")
        .riseIn(0, scope: "explore")
    }

    /// What the shared card says for a route (`NightCardContent`, the shape a feed post takes).
    private func cardContent(_ r: ExploreRoute) -> NightCardContent {
        NightCardContent.explore(route: r, window: explore.window, scoreVisible: scoreVisible(r),
                                 photoCount: photoCount(r), now: explore.now())
    }

    /// A friend's score shows once yours unlock; your own by your own setting; a Pick or a crowd
    /// route has none.
    private func scoreVisible(_ r: ExploreRoute) -> Bool {
        switch r.kind {
        case .friend: return friendScoresVisible
        case .mine: return model.nightScoresVisible
        case .pick, .crowd: return false
        }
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
            .padding(.horizontal, edge)
        }
        .environment(\.isScrollEnabled, true)
    }

    /// A place tile: its picture with the name and the area under it.
    @ViewBuilder private func placeTile<Photo: View>(name: String, line: String?, type: ExplorePlaceType,
                                                     @ViewBuilder photo: () -> Photo,
                                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                photo()
                    .frame(width: Self.placeTileWidth, height: Self.placeTileWidth)
                    .clipShape(RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if type != .other { ExplorePlaceGlyph(type: type, size: 28).padding(Theme.spaceSM) }
                    }
                Text(name).font(Self.nameFont)
                    .foregroundColor(Theme.text).lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let line {
                    Text(line).font(Self.smallFont).foregroundColor(Theme.textSecondary).lineLimit(1)
                }
            }
            .frame(width: Self.placeTileWidth, alignment: .leading)
            .tabSkyScrim()
            .contentShape(Rectangle())
        }
        // A tile dips under a finger.
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .combine)
    }

    private func recRow(_ rec: NightRecommendation) -> some View {
        Button(action: { openPlace(WeekPlace(name: rec.name, area: rec.neighborhood)) }) {
            HStack(spacing: Theme.spaceMD) {
                ExplorePlaceGlyph(type: ExplorePlaceType(rec.category), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rec.name).font(Self.nameFont).foregroundColor(Theme.text)
                    Text("\(rec.neighborhood) · \(rec.category.label)")
                        .font(Self.smallFont).foregroundColor(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .tabSkyScrim()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Facelift.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func routeRow(_ r: ExploreRoute) -> some View {
        Button(action: { select(r.id) }) {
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
        }
        .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceSM)
    }

    /// The area's name, lowercase in Gelasio italic like the sheet's headline, and "2 of 4
    /// nights" under it in mono.
    private func focusTitleBlock(_ r: ExploreRoute?, ids: [String], lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SpruceTitle.text(focusTitle))
                .font(Self.liveFont).foregroundColor(Theme.text)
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

    /// The open night: its photo, title, who and when, and its stops numbered with their glyphs.
    @ViewBuilder private func focusCard(_ r: ExploreRoute) -> some View {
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

    /// An area that glows only from the city's heat (no posted nights to show): its places and the
    /// recommendations for it.
    @ViewBuilder private var areaIdeas: some View {
        // Each place once, keyed by the place (`listedHotPlaces`), with its own type's glyph.
        let places = explore.modules.listedHotPlaces(limit: 60).filter { p in
            guard let c = p.coordinate, let h = focusedHighlight else { return false }
            return c.distance(to: h.center) <= h.radiusMeters + 300
        }
        let recs = ExploreShelves.make(catalog: explore.recommendations, area: focusArea?.name)
            .first { if case .bestIn = $0.kind { return true } else { return false } }?.places ?? []
        Text("Nights from here show up once they're posted. Some ideas:")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, Theme.spaceXL)
        ForEach(Array(places.prefix(3))) { p in ideaRow(p) }
        ForEach(recs.prefix(3)) { recRow($0) }
    }

    private func ideaRow(_ p: ExploreServerModules.HotPlace) -> some View {
        Button(action: {
            if let c = p.coordinate { fly(to: ExploreRegion(center: c, latitudeDelta: 0.008, longitudeDelta: 0.008)) }
        }) {
            HStack(spacing: Theme.spaceMD) {
                ExplorePlaceGlyph(type: p.placeType, size: 36)
                Text(p.name).font(Self.nameFont).foregroundColor(Theme.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Facelift.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        explore.settleWindow()
        atPlace = false
        openSpot = nil
        areaPaging = true
        focusArea = ExploreArea(id: h.id, name: h.name)
        detent = .low
        let nights = ExploreHighlights.routes(in: h, from: lists.everyInOrder)
        if let first = nights.first(where: { $0.id == night }) ?? nights.first {
            select(first.id, animate: animate, area: h)
        } else {
            revealTask?.cancel()
            selectedId = nil
            glidedId = nil
            cardsMovedMap = false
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
        explore.settleWindow()
        atPlace = false
        openSpot = nil
        if area == nil && !(areaPaging && areaRoutes.contains { $0.id == id }) {
            // From the sheet's row or list: the pager swipes every night, and the map focuses
            // each one's neighbourhood.
            areaPaging = false
            focusArea = ExploreNeighbourhoods.area(of: route)
        }
        openPick = route.kind == .pick ? route : nil
        if route.kind == .friend { explore.leadStore.opened(route.nightId, now: explore.now()) }
        glidedId = nil
        cardsMovedMap = false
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
        cardsMovedMap = false
        openPick = nil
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

    /// Every place opens here, from the feed, search, a tile or a shelf: the map goes to it at street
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
        explore.settleWindow()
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
            cardsMovedMap = false
            return frameMap(animated: animated)
        }
        atPlace = false
        movedByHand = false
        stoppedCard = nil
        glide(to: lead, animated: animated)
    }

    /// The map is on the night the row leads with, and nothing is open.
    private var showsLead: Bool { !focusOpen && glidedId != nil && glidedId == lists.lead?.id }

    /// The first load brought a night to lead with, or the one on the map can't lead any more (its
    /// person was blocked, or it's another day): the map follows, unless it's in use.
    private func leadChanged(from old: String?) {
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

/// The peek's live line: its title, then the trends, one at a time.
enum ExploreLiveLine {
    static func lines(peek: String, trends: [String]) -> [String] {
        var seen = Set<String>()
        return ([peek] + trends.prefix(2)).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
