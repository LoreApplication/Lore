import SwiftUI
import LoreCore

// Explore (behind `LaunchFlags.exploreTab`), v3 (Noah, Dec 18; prototype /explore-v2): a
// full-bleed night map with one floating search bar and a bottom sheet (peek, half, full).
//
// - The city: soft glows where nights are for the window, a few twinkling lights at the
//   liveliest, the areas' names and up to 4 of your people's faces. No routes at rest.
// - Tap a glow, a name, a face or a night: the map flies into that neighbourhood, shows its
//   places as type badges and draws the night's route with numbered stops. The sheet becomes a
//   pager of the area's nights; paging redraws the route. ✕ or a tap outside: back to the city.
// - The resting sheet stays low (about 30% of the screen): a live line, the time tabs and one
//   row of compact night cards, which is the night browser. Pull it up for photo rows and, for
//   someone new, shelves of recommendations.
//
// docs/emotion-guardrails.md, Map / Tonight / explore: only posted nights, never anyone's
// location or "out right now", no counts of people, and copy that invites.

enum ExploreDetent: CaseIterable { case peek, half, full }

struct ExploreView: View {
    @ObservedObject var model: AppModel
    /// Owned by RootView, so the window and the loaded nights survive switching tabs.
    @ObservedObject var explore: ExploreModel
    /// Opens the add flow (the quiet "Tag your people" row).
    var onLogNight: () -> Void = {}
    /// Screenshots: start with a route picked, an area open, the search open, or the sheet up.
    private let initialSelection: String?
    private let initialArea: String?
    private let initialDetent: ExploreDetent
    private let initialSearch: PeopleSearchFixture?
    private let skipsLoad: Bool

    @State private var selectedId: String?
    /// The neighbourhood the map is focused on: a glow that was tapped, or the open night's.
    @State private var focusArea: ExploreArea?
    /// The pager swipes through the open area's nights (opened from the map), rather than every
    /// night (opened from the sheet's row or list).
    @State private var areaPaging = false
    /// What the map frames at rest: where you are, or your people's nights.
    @State private var scope: ExploreScope = .friends
    /// Your blue dot's latest fix, for Near me. Kept on the phone, never sent anywhere.
    @State private var userCoordinate: ExploreCoordinate?
    /// The night the pager shows; follows `selectedId`.
    @State private var pageId: String?
    @State private var revealCount = 0
    @State private var revealTask: Task<Void, Never>?
    @State private var camera: ExploreCameraRequest?
    @State private var cameraCounter = 0
    @State private var center: ExploreCoordinate?
    @State private var detent: ExploreDetent = .peek
    @State private var searchOpen = false
    @State private var firstRunNote = !ExploreFirstRun.noteDismissed
    @State private var share: ExploreShareItem?
    @State private var recapId: String?
    @State private var peekHeight: CGFloat = 190
    /// The search bar, measured from the top: the sheet stops below it.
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
    /// The peek's floor at this text size, so large text never squeezes it before it's measured.
    @ScaledMetric(relativeTo: .body) private var peekFloor: CGFloat = 150
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nightScoresVisible) private var friendScoresVisible

    init(model: AppModel, explore: ExploreModel, loads: Bool = true, onLogNight: @escaping () -> Void = {},
         selected: String? = nil, area: String? = nil, detent: ExploreDetent = .peek,
         search: PeopleSearchFixture? = nil, firstRunNote: Bool? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self._explore = ObservedObject(wrappedValue: explore)
        self.onLogNight = onLogNight
        self.initialSelection = selected
        self.initialArea = area
        self.initialDetent = detent
        self.initialSearch = search
        self.skipsLoad = !loads
        // Opens on where you are when location is allowed (Near me), else on your people's nights.
        self._scope = State(initialValue: ExploreScope.start(locationAllowed: LocationManager.shared.hasPermission))
        if let firstRunNote { self._firstRunNote = State(initialValue: firstRunNote) }
    }

    // MARK: What's on the map

    private var friendRoutes: [ExploreRoute] { explore.routesInWindow }
    private var ownRoutes: [ExploreRoute] { ExploreModel.ownRoutes(model.db, scores: model.eveningScores) }
    private var picks: [ExploreRoute] { explore.picks(near: center) }
    private var ownInWindow: [ExploreRoute] { exploreRoutes(ownRoutes, in: explore.window, now: explore.now()) }
    private var crowd: [ExploreRoute] { explore.crowdRoutes }
    /// People you follow with a posted night: under `ExploreListOrder.friendsLeadAt`, Popular
    /// and Picks lead the list, and the New here shelves come up the list.
    private var postingFriends: Int { ExploreListOrder.postingFriends(explore.friendRoutes) }
    /// The city-wide layers have nothing for this window (below their privacy floors).
    private var cityLayersEmpty: Bool {
        explore.modules.hotPlaces.isEmpty && crowd.isEmpty && explore.modules.trends.isEmpty
    }
    /// "From your people" and "Your nights": the window's, filled from other windows while the
    /// city layers are empty (`ExploreListOrder.filled`).
    private var peopleListed: [ExploreRoute] {
        ExploreListOrder.filled(inWindow: friendRoutes, all: explore.friendRoutes, cityLayersEmpty: cityLayersEmpty)
    }
    private var yoursListed: [ExploreRoute] {
        Array(ExploreListOrder.filled(inWindow: ownInWindow, all: ownRoutes, cityLayersEmpty: cityLayersEmpty).prefix(10))
    }
    /// Every night on screen, and what the map can draw. `peopleListed` is in it, so a night the
    /// list filled in from another window opens with its line and pins.
    private var allRoutes: [ExploreRoute] { peopleListed + ownRoutes + picks + crowd }
    private var selected: ExploreRoute? { allRoutes.first { $0.id == selectedId } }
    /// Every night, in the sheet's order, nearest first on Near me: the peek's row and the pager.
    private var browseRoutes: [ExploreRoute] {
        ExploreBrowse.order(ExploreListOrder.browseGroups(postingFriends: postingFriends, people: peopleListed,
                                                          crowd: crowd, picks: picks, yours: yoursListed),
                            near: scope == .nearMe ? userCoordinate : nil)
    }
    private var locationAllowed: Bool { LocationManager.shared.hasPermission }

    /// The window's glowing areas: posted nights (your people's, yours, crowd routes) and the
    /// server's heat. Picks never light an area.
    private var highlights: [ExploreHighlight] {
        ExploreHighlights.make(routes: friendRoutes + ownInWindow + crowd, heat: explore.modules.heat)
    }
    private var focusedHighlight: ExploreHighlight? {
        guard let id = focusArea?.id else { return nil }
        return highlights.first { $0.id == id }
    }
    /// The open area's nights, in the sheet's order.
    private var areaRoutes: [ExploreRoute] {
        guard let h = focusedHighlight else { return [] }
        return ExploreHighlights.routes(in: h, from: ExploreBrowse.order([browseRoutes, allRoutes]))
    }
    /// What the pager swipes through.
    private var pagerRoutes: [ExploreRoute] { areaPaging ? areaRoutes : browseRoutes }
    /// A night or an area is open: the map is in focus mode and the sheet shows it.
    private var focusOpen: Bool { selected != nil || focusArea != nil }

    /// The map's focus: the open area's places (or the open night's), and how far it reaches.
    private var mapFocus: ExploreMapFocus? {
        guard focusOpen else { return nil }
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

    private var peekCopy: ExplorePeekCopy {
        ExplorePeekCopy.make(window: explore.window, friendRoutes: friendRoutes.count,
                             ownRoutes: ownRoutes.count, picks: picks.count)
    }

    /// The live line's turns: the peek's line, then each trend ("Rooftops are up this week").
    private var liveLines: [String] { ExploreLiveLine.lines(peek: peekCopy.title, trends: explore.modules.trends) }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.height
            let sheetHeight = height(focusOpen ? .peek : detent, total: total)
            let pinsFit = Self.showsPins(total: total, sheet: sheetHeight, topBar: topBarHeight)
            let mapTop: CGFloat = pinsFit ? geo.safeAreaInsets.top + topBarHeight : 0
            let faces: [ExploreFaceSpot] = pinsFit
                ? ExploreFaceSpot.make(highlights: highlights, order: browseRoutes) : []
            ZStack(alignment: .top) {
                ExploreMapView(routes: allRoutes, highlights: highlights, focus: mapFocus,
                               faces: faces,
                               dark: scheme == .dark, selectedId: selectedId, revealCount: revealCount, camera: camera,
                               showsUserLocation: LocationManager.shared.hasPermission,
                               // Decoration gives way to reading at the accessibility sizes.
                               showsLights: pinsFit && !typeSize.isAccessibilitySize,
                               animatesLights: !reduceMotion,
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
                                   if center == nil || center!.distance(to: c) > 2000 { center = c }
                               },
                               onUserLocation: { c in
                                   // Only a real move (200 m) reorders the nights, so cards don't
                                   // shuffle while you swipe.
                                   if let old = userCoordinate, old.distance(to: c) < 200 { return }
                                   let reframe = ExploreBrowse.shouldReframe(previous: userCoordinate, new: c)
                                   userCoordinate = c
                                   // The first fix, or one far from the cached fix the map opened on:
                                   // open on you, unless something is open.
                                   if reframe && scope == .nearMe && !focusOpen { frameMap(animated: true) }
                               })
                    .ignoresSafeArea(edges: .top)
                    .accessibilityLabel("Map of nights")

                // A soft scrim under the status bar and the search bar.
                LinearGradient(colors: [(scheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7)), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 90)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)

                searchBar
                    .padding(.horizontal, Theme.spaceLG)
                    .padding(.top, Theme.spaceSM)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { topBarHeight = g.size.height + Theme.spaceSM }
                            .onChange(of: g.size.height) { _, h in topBarHeight = h + Theme.spaceSM }
                    })

                if locationAllowed && !focusOpen {
                    locateButton
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, Theme.spaceLG)
                        .padding(.bottom, min(sheetHeight, total * 0.7) + Theme.spaceMD)
                        .transition(.opacity)
                }

                if LaunchFlags.weekRhythm && !weekSaved.dots.isEmpty && !focusOpen && !typeSize.isAccessibilitySize {
                    WeekMapLegend()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, Theme.spaceLG)
                        .padding(.bottom, min(sheetHeight, total * 0.7) + Theme.spaceMD)
                        .allowsHitTesting(false)
                }

                sheet(total: total)
                    .frame(maxHeight: .infinity, alignment: .bottom)

                if searchOpen {
                    PeopleSearchView(nights: LibrarySearch.nights(model.db), places: LibrarySearch.places(model.db),
                                     onClose: { searchOpen = false },
                                     onNight: { id in recapId = id },
                                     onPlace: { place in
                                         searchOpen = false
                                         if let c = place.coordinate { openPlace(c) }
                                     },
                                     fixture: initialSearch)
                        .transition(.opacity)
                }
            }
        }
        .friendProfileHost()
        // Leaving Explore lets its cards rise in again next time.
        .riseInScope("explore")
        // The week's rhythm: the draft night over Explore, its toast and Send the plan's sheets.
        .modifier(WeekExploreChrome(draft: $weekDraft, toast: weekToast, message: $weekMessage,
                                    onBack: { closeWeekDraft() }))
        .task { if LaunchFlags.weekRhythm && !skipsLoad { await weekSaved.refresh() } }
        .sheet(item: $share) { item in ShareSheet(items: [item.text]) }
        .sheet(item: Binding(get: { recapId.map { IdentifiableStr(value: $0) } }, set: { recapId = $0?.value })) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recapId != nil }, set: { if !$0 { recapId = nil } }))
        }
        .task {
            detent = initialDetent
            if initialSearch != nil { searchOpen = true }
            if locationAllowed, userCoordinate == nil {
                userCoordinate = LocationManager.shared.lastKnownCoordinate
            }
            if !skipsLoad { await explore.load() }
            if let initialArea {
                openArea(initialArea, animate: false)
            } else if let initialSelection {
                select(initialSelection, animate: false)
            } else {
                frameMap(animated: false)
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
            // The glows cross-fade to the new window's (ExploreMapView).
            closeFocus()
            frameMap(animated: true)
            if !skipsLoad { Task { await explore.reloadModules(near: center) } }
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
    }

    /// Near me (was a Near me / Friends' nights switch): frames the map around you.
    private var locateButton: some View {
        Button(action: {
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

    /// The least open map that still fits a face with its area's name above it.
    static let pinRoom: CGFloat = 100

    /// Whether the strip of map between the search bar and the sheet has room for the faces, names
    /// and lights. With less, they'd sit behind the search bar and the status bar, so only the
    /// glows stay.
    static func showsPins(total: CGFloat, sheet: CGFloat, topBar: CGFloat) -> Bool {
        total - sheet - topBar >= pinRoom
    }

    /// The raised sheet stops under the search bar at every text size.
    static func fullHeight(total: CGFloat, topBar: CGFloat) -> CGFloat {
        max(total - max(72, topBar), total * 0.5)
    }

    /// Half the screen, or the whole peek when that's taller. At the accessibility sizes it's as
    /// tall as the peek may get, so there's always something of the list to see.
    static func halfHeight(total: CGFloat, fit: CGFloat, peekCap: CGFloat, accessibility: Bool) -> CGFloat {
        max(total * 0.5, accessibility ? peekCap : min(fit, peekCap))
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
    /// at every text size without making the peek taller; in the half and full sheets it leads
    /// the list, and under an open night it isn't shown.
    static func pinsFirstRunNote(shown: Bool, cardOpen: Bool, detent: ExploreDetent) -> Bool {
        shown && !cardOpen && detent == .peek
    }

    private var notePinned: Bool {
        Self.pinsFirstRunNote(shown: firstRunNote, cardOpen: focusOpen, detent: detent)
    }

    private func height(_ d: ExploreDetent, total: CGFloat) -> CGFloat {
        let fit = max(peekHeight, peekFloor)
        switch d {
        case .peek:
            let cap = focusOpen ? peekCap(total)
                                : Self.restingCap(total: total, accessibility: typeSize.isAccessibilitySize,
                                                  topBar: topBarHeight)
            return min(fit, cap)
        case .half: return Self.halfHeight(total: total, fit: fit, peekCap: peekCap(total),
                                           accessibility: typeSize.isAccessibilitySize)
        case .full: return Self.fullHeight(total: total, topBar: topBarHeight)
        }
    }

    private func sheet(total: CGFloat) -> some View {
        let base = height(focusOpen ? .peek : detent, total: total)
        let h = min(max(base - drag, height(.peek, total: total) * 0.85), total - 40)
        let peekFits = height(.peek, total: total) >= peekHeight
        return VStack(spacing: 0) {
            Capsule().fill(Theme.textSecondary.opacity(0.4)).frame(width: 36, height: 5)
                .padding(.top, Theme.spaceSM).padding(.bottom, 6)
                .accessibilityHidden(true)
            // One scroll view for the sheet's content: at peek it only scrolls when the content is
            // taller than the peek can be (large text), so nothing is ever cut off.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        if focusOpen { focusSheet(selected) } else { peek }
                    }
                    .padding(.bottom, focusOpen ? Self.footerBottomRoom : (detent == .peek ? Self.peekBottomRoom : 0))
                    .background(GeometryReader { g in
                        // Measured directly (not through a preference), so the sheet always fits
                        // the peek or the open night, raised + included.
                        Color.clear
                            .onAppear { peekHeight = g.size.height + 19 }
                            .onChange(of: g.size.height) { _, h in peekHeight = h + 19 }
                    })
                    if !focusOpen && detent != .peek {
                        list.padding(.bottom, 40)
                    }
                }
            }
            .scrollDisabled((focusOpen || detent == .peek) && peekFits)
        }
        .frame(maxWidth: .infinity)
        .frame(height: h, alignment: .top)
        // Solid: at 97% the map's names showed through behind the words.
        .background(Theme.background)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 16, y: -2)
        .gesture(DragGesture(minimumDistance: 8)
            .updating($drag) { v, state, _ in state = v.translation.height }
            .onEnded { v in settle(predicted: v.predictedEndTranslation.height, total: total) })
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: detent)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: focusOpen)
        .accessibilityAction(named: Text(detent == .peek ? "Show more" : "Show less")) {
            detent = detent == .peek ? .half : .peek
        }
    }

    private func settle(predicted: CGFloat, total: CGFloat) {
        if focusOpen {
            if predicted > 60 { backToCity() }
            return
        }
        let current = height(detent, total: total) - predicted
        detent = ExploreDetent.allCases.min { abs(height($0, total: total) - current) < abs(height($1, total: total) - current) } ?? .peek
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

    /// One line that says what the map shows; it rotates through the trends. On first run the
    /// privacy line takes the subtitle's place.
    private var liveLine: some View {
        let lines = liveLines
        let line = lines.isEmpty ? peekCopy.title : lines[liveIndex % lines.count]
        return VStack(alignment: .leading, spacing: Theme.spaceXS) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                // Beside the first line, also when the line wraps.
                Circle().fill(Color(uiColor: ExploreInk.glow(scheme == .dark)))
                    .frame(width: 8, height: 8)
                    .shadow(color: Color(uiColor: ExploreInk.glow(scheme == .dark)), radius: 4)
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + liveDotLift }
                    .accessibilityHidden(true)
                Text(line)
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    // One Text that changes its words: never two lines drawn over each other.
                    .contentTransition(.identity)
                    .opacity(liveShown ? 1 : 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if notePinned {
                firstRunNoteRow
            } else {
                Text(peekCopy.subtitle)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Only posted nights. Never where anyone is right now.", dismissible once.
    private var firstRunNoteRow: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            Image(systemName: "lock").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            Text(ExplorePeekCopy.firstRunNote)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: {
                ExploreFirstRun.dismissNote()
                firstRunNote = false
            }) {
                Image(systemName: "xmark").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
    }

    /// One row; at the accessibility sizes the tabs wrap onto more lines, never cut off.
    @ViewBuilder private var timeControl: some View {
        if Self.timeTabsWrap(typeSize) {
            WrapHStack(spacing: 4) { timeButtonItems }
        } else {
            HStack(spacing: 4) {
                timeButtonItems
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var timeButtonItems: some View {
            ForEach(ExploreTimeWindow.allCases) { w in
                let on = explore.window == w
                Button(action: { explore.window = w }) {
                    Text(w.label)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundColor(on ? Theme.text : Theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
                        .frame(minHeight: 36)
                        .background(on ? Theme.textSecondary.opacity(0.18) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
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
            } else {
                LazyHStack(spacing: Theme.spaceMD) { nightRowCards }
                    .padding(.horizontal, Theme.spaceLG)
            }
        }
        // The sheet turns scrolling off while the peek fits; the row turns it back on for itself
        // (`ExploreCardPager`).
        .environment(\.isScrollEnabled, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browse nights")
    }

    /// The cards on screen when Explore opens rise in one after another, as on the feed; each
    /// dips under a finger, and opening one taps lightly (the mockups' "open").
    private var nightRowCards: some View {
        ForEach(Array(browseRoutes.enumerated()), id: \.element.id) { i, r in
            Button(action: { openNightCard(r.id) }) { compactCard(r) }
                .buttonStyle(.pressResponse)
                .accessibilityHint("Opens the night on the map")
                .riseIn(i, scope: "explore")
        }
    }

    /// A night card tapped: a light tap, then it opens.
    private func openNightCard(_ id: String) {
        FaceliftHaptics.play(.open)
        select(id)
    }

    private func compactCard(_ r: ExploreRoute) -> some View {
        HStack(spacing: Theme.spaceMD) {
            if !typeSize.isAccessibilitySize {
                ExploreNightPhoto(route: r)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { scoreBadge(r) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.system(.body, design: .serif, weight: .semibold))
                    .foregroundColor(Theme.text).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .minimumScaleFactor(0.9)
                kindLine(r, short: true).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .minimumScaleFactor(0.9)
            }
            .multilineTextAlignment(.leading)
        }
        .padding(Theme.spaceSM)
        // Wide enough for "WV Holiday Bar Crawl" beside its photo.
        .frame(width: typeSize.isAccessibilitySize ? 300 : 288, alignment: .leading)
        .frame(maxHeight: typeSize.isAccessibilitySize ? .infinity : nil, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous).stroke(Theme.border))
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
    }

    @ViewBuilder private func scoreBadge(_ r: ExploreRoute) -> some View {
        if let s = scoreText(r) {
            Text(s).font(.caption2.weight(.bold)).foregroundColor(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(4)
        }
    }

    /// "Sam · Last night · with Kemi", or a Pick's or a crowd route's label. `short`: on the cards
    /// and tiles, where a Pick's whole label doesn't fit.
    @ViewBuilder private func kindLine(_ r: ExploreRoute, short: Bool = false) -> some View {
        switch r.kind {
        case .pick:
            Text(short ? ExplorePeekCopy.pickShortLabel : ExplorePeekCopy.pickLabel)
                .font(Theme.caption).foregroundColor(Color(uiColor: ExploreInk.pickText(scheme == .dark)))
        case .crowd:
            Text(ExplorePeekCopy.crowdLabel(explore.window) + (r.note.map { " · " + $0 } ?? ""))
                .font(Theme.caption).foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark)))
        case .friend, .mine:
            Text(exploreCardByline(route: r, now: explore.now()))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
    }

    // MARK: Half and full

    /// The first-run line, Tag your people, then the sections in `ExploreListOrder`'s order as photo
    /// rows, and the New here shelves (they come up the list for someone new).
    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if LaunchFlags.weekRhythm { weekSections }
            if firstRunNote && !notePinned {
                firstRunNoteRow.padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceSM)
            }
            if ExplorePeekCopy.showsTagRow(friendRoutes: friendRoutes.count) { tagRow }
            let newHere = postingFriends < ExploreListOrder.friendsLeadAt
            ForEach(ExploreListOrder.sections(postingFriends: postingFriends), id: \.self) { s in
                listSection(s)
                if newHere && s == .picks { shelves }
            }
            if !newHere { shelves }
            if explore.loadFailed {
                Button("Couldn't load your people's nights. Try again.") { Task { await explore.load() } }
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceLG)
            }
        }
    }

    private var tagRow: some View {
        Button(action: onLogNight) {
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
            .frame(minHeight: 44)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceLG)
    }

    @ViewBuilder private func listSection(_ which: ExploreSection) -> some View {
        switch which {
        case .people:
            if !peopleListed.isEmpty { nightSection("From your people", peopleListed) }
        case .trends:
            // The trends rotate in the live line; with Reduce Motion they stay put here.
            if reduceMotion && !explore.modules.trends.isEmpty {
                section("Trends")
                ForEach(Array(explore.modules.trends.prefix(2)), id: \.self) { line in
                    Text(line).font(Theme.body).foregroundColor(Theme.text)
                        .padding(.horizontal, Theme.spaceXL).padding(.vertical, 6)
                }
            }
        case .popular:
            if !explore.modules.hotPlaces.isEmpty {
                // Busiest first in buckets, nearest within one: the order isn't a ranking, so no numbers.
                section(ExploreListOrder.popularTitle(explore.window))
                photoRow(Array(explore.modules.hotPlaces.prefix(8).enumerated()), id: \.offset) { _, place in
                    placeTile(name: place.name, line: place.area, type: .other) {
                        ExplorePlacePhoto(coordinate: place.coordinate, type: .other)
                    } action: {
                        if let c = place.coordinate { openPlace(c) }
                    }
                }
            }
        case .crowd:
            if !crowd.isEmpty { nightSection("Crowd favorites", crowd) }
        case .picks:
            if !picks.isEmpty { nightSection("Picks", picks) }
        case .yours:
            if !yoursListed.isEmpty { nightSection("Your nights", yoursListed) }
        }
    }

    // MARK: The week's rhythm

    /// Today's lens over what Explore has loaded: friends' nights (the feed's cards and Explore's
    /// own), the crowd's busy places, the curated picks and your saved places.
    private var weekData: WeekExploreData {
        let now = explore.now()
        let cal = Calendar.current
        let indexed = WeekNightIndex.shared.nights
        let ids = Set(indexed.map { $0.id.lowercased() })
        let routes = explore.friendRoutes.map(\.weekNight).filter { !ids.contains($0.id.lowercased()) }
        let crowd = explore.modules.hotPlaces.map {
            WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude, longitude: $0.coordinate?.longitude)
        }
        let picks = explore.recommendations.all.filter { $0.collections.contains(.popularTonight) }
            .map { WeekPlace(name: $0.name, area: $0.neighborhood) }
        return WeekExploreData.make(lens: WeekRhythm.lens(at: now, calendar: cal),
                                    weekday: WeekRhythm.weekdayName(at: now, calendar: cal),
                                    nights: indexed + routes, weekend: WeekRhythm.lastWeekend(before: now, calendar: cal),
                                    crowd: crowd, picks: picks, saved: weekSaved.places,
                                    photos: WeekNightIndex.shared.placePhotos)
    }

    @ViewBuilder private var weekSections: some View {
        let data = weekData
        WeekExploreSections(data: data, start: $weekStart, added: weekAdded, focusedArea: focusArea?.name,
                            onArea: { name in
                                let id = "hood:\(name)"
                                if highlights.contains(where: { $0.id == id }) { openArea(id) }
                            },
                            onAdd: { plan in addWeekPlan(plan, data: data) },
                            onOpenPlace: { _ in },
                            onSave: { place in
                                Task { @MainActor in showWeekToast(await weekSaved.toggle(name: place.name)) }
                            })
    }

    @MainActor
    private func addWeekPlan(_ plan: NightPlan, data: WeekExploreData) {
        let now = explore.now()
        let cal = Calendar.current
        let day = WeekRhythm.lensDay(now, calendar: cal)
        let draft = WeekDraft(plan: plan, favorites: data.favorites, weekday: data.weekday,
                              dateLabel: WeekRhythm.format("EEE, MMM d", day, cal),
                              hour: NightPlan.startHour(weekday: cal.component(.weekday, from: day)), photos: data.photos)
        let again = weekAdded.contains(plan.start.key)
        if !again {
            WeekDraftWriter.save(draft, date: WeekRhythm.dayString(now, calendar: cal))
            weekAdded.insert(plan.start.key)
            showWeekToast(WeekCopy.addedToast)
        }
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { weekDraft = draft }
    }

    private func closeWeekDraft() {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { weekDraft = nil }
    }

    private func showWeekToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.3)) { weekToast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if weekToast == text { withAnimation(.easeOut(duration: 0.3)) { weekToast = nil } }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(.title3, weight: .semibold)).foregroundColor(Theme.text)
            .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceSM)
            .accessibilityAddTraits(.isHeader)
    }

    /// A section of nights: photo tiles in a row, or plain rows at the accessibility sizes.
    @ViewBuilder private func nightSection(_ title: String, _ routes: [ExploreRoute]) -> some View {
        section(title)
        if typeSize.isAccessibilitySize {
            ForEach(routes) { routeRow($0) }
        } else {
            photoRow(routes, id: \.id) { r in
                Button(action: { openNightCard(r.id) }) {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        ExploreNightPhoto(route: r)
                            .frame(width: 200, height: 136)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if r.kind == .friend {
                                    routeBadge(r, size: 32)
                                        .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 2))
                                        .padding(Theme.spaceSM)
                                }
                            }
                            .overlay(alignment: .bottomTrailing) { scoreBadge(r) }
                        Text(r.title).font(.system(.body, design: .serif, weight: .semibold))
                            .foregroundColor(Theme.text).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        kindLine(r, short: true).lineLimit(1)
                    }
                    .frame(width: 200, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressResponse)
                .riseIn(0, scope: "explore")
            }
        }
    }

    /// A sideways row of tiles that scrolls on its own inside the sheet.
    private func photoRow<Data: RandomAccessCollection, ID: Hashable, Tile: View>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder tile: @escaping (Data.Element) -> Tile
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.spaceMD) {
                ForEach(data, id: id) { tile($0) }
            }
            .padding(.horizontal, Theme.spaceXL)
        }
        .environment(\.isScrollEnabled, true)
    }

    /// A place tile: its picture with the name and the area under it. Plain rows at the
    /// accessibility sizes.
    @ViewBuilder private func placeTile<Photo: View>(name: String, line: String?, type: ExplorePlaceType,
                                                     @ViewBuilder photo: () -> Photo,
                                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                photo()
                    .frame(width: 160, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if type != .other { ExplorePlaceGlyph(type: type, size: 28).padding(Theme.spaceSM) }
                    }
                Text(name).font(.system(.body, design: .serif, weight: .semibold))
                    .foregroundColor(Theme.text).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let line {
                    Text(line).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                }
            }
            .frame(width: 160, alignment: .leading)
            .contentShape(Rectangle())
        }
        // A tile dips under a finger.
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .combine)
    }

    /// New here: shelves of recommended places (NightRecommendations.swift), led by the open
    /// neighbourhood's (or the one the map is over).
    @ViewBuilder private var shelves: some View {
        let area = focusArea?.name ?? center.flatMap { ExploreNeighbourhoods.area(for: $0).name }
        ForEach(ExploreShelves.make(catalog: explore.recommendations, area: area)) { shelf in
            section(shelf.title)
            if typeSize.isAccessibilitySize {
                ForEach(shelf.places.prefix(6)) { rec in recRow(rec) }
            } else {
                photoRow(shelf.places, id: \.id) { rec in
                    placeTile(name: rec.name, line: "\(rec.neighborhood) · \(rec.category.label)",
                              type: ExplorePlaceType(rec.category)) {
                        ExploreRecPhoto(rec: rec)
                    } action: { openRecommendation(rec) }
                }
            }
        }
    }

    private func recRow(_ rec: NightRecommendation) -> some View {
        Button(action: { openRecommendation(rec) }) {
            HStack(spacing: Theme.spaceMD) {
                ExplorePlaceGlyph(type: ExplorePlaceType(rec.category), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rec.name).font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                    Text("\(rec.neighborhood) · \(rec.category.label)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func routeRow(_ r: ExploreRoute) -> some View {
        Button(action: { select(r.id) }) {
            HStack(spacing: Theme.spaceMD) {
                routeBadge(r, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.system(.body, design: .serif, weight: .semibold))
                        .foregroundColor(Theme.text)
                    Text(r.kind == .pick || r.kind == .crowd ? (r.note ?? r.stopsLine)
                                                             : exploreCardByline(route: r, now: explore.now()))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if let s = scoreText(r) {
                    Text(s).font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                }
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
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

    private func scoreText(_ r: ExploreRoute) -> String? {
        switch r.kind {
        case .friend: return friendScoresVisible ? r.score.map { String(format: "%.1f", $0) } : nil
        case .mine: return model.nightScoresVisible ? r.score.map { String(format: "%.1f", $0) } : nil
        case .pick, .crowd: return nil
        }
    }

    // MARK: Focus: a neighbourhood or a night open

    /// The header (✕, the area, "2 of 4 nights", Try this night), then the nights to swipe
    /// through; an area with no posted nights shows ideas for it instead.
    @ViewBuilder private func focusSheet(_ r: ExploreRoute?) -> some View {
        let routes = r == nil ? [] : pagerRoutes
        let ids = routes.map(\.id)
        focusHeader(r, ids: ids)
        if let r {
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
        } else {
            areaIdeas
        }
    }

    private var focusTitle: String {
        focusArea?.name ?? focusedHighlight?.title ?? ExploreHighlights.unnamedTitle
    }

    private func focusHeader(_ r: ExploreRoute?, ids: [String]) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Button(action: backToCity) {
                Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundColor(Theme.text)
                    // Stays inside its 44 pt circle at every text size.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .background(Theme.textSecondary.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("See all nights on the map")
            .accessibilityIdentifier("explore.focus.close")
            if let r, !typeSize.isAccessibilitySize {
                // "Try this night" is always whole: its icon goes first, then the name wraps.
                ViewThatFits(in: .horizontal) {
                    focusHeaderRow(r, ids: ids, titleLines: 1, icon: true)
                    focusHeaderRow(r, ids: ids, titleLines: 1, icon: false)
                    focusHeaderRow(r, ids: ids, titleLines: 2, icon: false)
                }
            } else {
                focusTitleBlock(r, ids: ids, lines: typeSize.isAccessibilitySize ? nil : 2)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceSM)
    }

    private func focusHeaderRow(_ r: ExploreRoute, ids: [String], titleLines: Int, icon: Bool) -> some View {
        HStack(spacing: Theme.spaceSM) {
            focusTitleBlock(r, ids: ids, lines: titleLines)
            Spacer(minLength: 0)
            tryButton(r, icon: icon)
        }
    }

    /// The area's name, and "2 of 4 nights" under it.
    private func focusTitleBlock(_ r: ExploreRoute?, ids: [String], lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(focusTitle)
                .font(.system(.title3, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                .lineLimit(lines)
                .accessibilityAddTraits(.isHeader)
            if let r, let pos = ExploreBrowse.position(of: r.id, in: ids) {
                Text(areaPaging ? "\(pos) nights" : pos)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityLabel("Night \(pos)")
            }
        }
    }

    /// Try this night: straight to the share sheet with the route (`exploreTryThisNightText`). The
    /// words are never cut: one whole line at the standard sizes, wrapping at the accessibility ones.
    private func tryButton(_ r: ExploreRoute, icon: Bool = true) -> some View {
        let large = typeSize.isAccessibilitySize
        return Button(action: { share = ExploreShareItem(text: exploreTryThisNightText(route: r)) }) {
            HStack(spacing: Theme.spaceSM) {
                if icon { Image(systemName: "paperplane") }
                Text("Try this night")
                    .lineLimit(large ? nil : 1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: !large, vertical: true)
            }
            .font(Theme.body.weight(.semibold))
            .foregroundColor(Theme.onAccent)
            .padding(.horizontal, Theme.spaceLG)
            .padding(.vertical, large ? 10 : 0)
            .frame(minHeight: 44)
            .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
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
                        .font(.system(.title3, design: .serif, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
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
                    Text(s).font(.system(.title2, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                }
            }
            if typeSize.isAccessibilitySize { tryButton(r) }
            if r.kind == .mine, let id = r.nightId {
                Button("See the night") { recapId = id }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44)
            }
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous)
            .stroke(Color(uiColor: ExploreInk.route(scheme == .dark)).opacity(0.8), lineWidth: 1.5))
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
                Text(r.stopsLine).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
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
        let places = explore.modules.hotPlaces.filter { p in
            guard let c = p.coordinate, let h = focusedHighlight else { return false }
            return c.distance(to: h.center) <= h.radiusMeters + 300
        }
        let recs = ExploreShelves.make(catalog: explore.recommendations, area: focusArea?.name)
            .first { if case .bestIn = $0.kind { return true } else { return false } }?.places ?? []
        Text("Nights from here show up once they're posted. Some ideas:")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.spaceXL)
        ForEach(Array(places.prefix(3).enumerated()), id: \.offset) { _, p in
            Button(action: { if let c = p.coordinate { fly(to: ExploreRegion(center: c, latitudeDelta: 0.008, longitudeDelta: 0.008)) } }) {
                HStack(spacing: Theme.spaceMD) {
                    ExplorePlaceGlyph(type: .other, size: 36)
                    Text(p.name).font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceSM)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        ForEach(recs.prefix(3)) { recRow($0) }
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
        areaPaging = true
        focusArea = ExploreArea(id: h.id, name: h.name)
        detent = .peek
        let nights = ExploreHighlights.routes(in: h, from: ExploreBrowse.order([browseRoutes, allRoutes]))
        if let first = nights.first(where: { $0.id == night }) ?? nights.first {
            select(first.id, animate: animate, area: h)
        } else {
            revealTask?.cancel()
            selectedId = nil
            pageId = nil
            revealCount = 0
            if let region = ExploreHighlights.focusRegion(h, route: nil) { fly(to: roomy(region), animated: animate) }
        }
    }

    /// Opens a night: the map flies into its neighbourhood and draws its route stop by stop.
    private func select(_ id: String, animate: Bool = true, area: ExploreHighlight? = nil) {
        revealTask?.cancel()
        guard let route = allRoutes.first(where: { $0.id == id }) else { return }
        if area == nil && !(areaPaging && areaRoutes.contains { $0.id == id }) {
            // From the sheet's row or list: the pager swipes every night, and the map focuses
            // each one's neighbourhood.
            areaPaging = false
            focusArea = ExploreNeighbourhoods.area(of: route)
        }
        selectedId = id
        if pageId != id { pageId = id }
        let areaId = area?.id ?? focusArea?.id
        let h = area ?? highlights.first { $0.id == areaId }
        if let region = ExploreHighlights.focusRegion(h, route: route) {
            fly(to: roomy(region), animated: animate)
        }
        let steps = ExploreRouteBuilder.revealSteps(stopCount: route.stops.count, reduceMotion: reduceMotion || !animate)
        revealCount = steps.first ?? route.stops.count
        guard steps.count > 1 else { return }
        revealTask = Task { @MainActor in
            for step in steps.dropFirst() {
                // The whole route in about 0.6 s.
                try? await Task.sleep(nanoseconds: UInt64(600_000_000 / max(steps.count - 1, 1)))
                guard !Task.isCancelled, selectedId == id else { return }
                revealCount = step
            }
        }
    }

    /// Closes whatever is open, leaving the camera where it is.
    private func closeFocus() {
        revealTask?.cancel()
        selectedId = nil
        pageId = nil
        revealCount = 0
        focusArea = nil
        areaPaging = false
    }

    /// ✕, a tap outside the area, or a drag down: back to the whole city.
    private func backToCity() {
        closeFocus()
        if scope == .friends { fitWindow(animated: true) } else { scope = .friends }
    }

    /// A place from search or a list: its glow when it's in one, else the map around it.
    private func openPlace(_ c: ExploreCoordinate) {
        let area = ExploreNeighbourhoods.area(for: c)
        if highlights.contains(where: { $0.id == area.id }) {
            openArea(area.id)
        } else {
            detent = .peek
            fly(to: ExploreRegion(center: c, latitudeDelta: 0.012, longitudeDelta: 0.012))
        }
    }

    /// A recommendation: found in Apple Maps (once, cached), then opened like any place.
    private func openRecommendation(_ rec: NightRecommendation) {
        Task { @MainActor in
            guard let item = await RecommendationPlaces.shared.mapItem(for: rec) else { return }
            let c = item.placemark.coordinate
            openPlace(ExploreCoordinate(latitude: c.latitude, longitude: c.longitude))
        }
    }

    /// Room above and below, so no pin touches the search bar or the sheet. The map's own insets
    /// center it between the two. At the accessibility sizes the open strip is too thin to share.
    private func roomy(_ region: ExploreRegion) -> ExploreRegion {
        guard !typeSize.isAccessibilitySize else { return region }
        return ExploreRegion(center: region.center, latitudeDelta: region.latitudeDelta * 1.3,
                             longitudeDelta: region.longitudeDelta)
    }

    private func fly(to region: ExploreRegion, animated: Bool = true) {
        cameraCounter += 1
        camera = ExploreCameraRequest(id: cameraCounter, region: region, animated: animated && !reduceMotion)
    }

    /// Near me: the map around you. Friends' nights (or no fix yet): this window's nights.
    private func frameMap(animated: Bool) {
        if scope == .nearMe, let c = userCoordinate, let region = ExploreBrowse.nearMe(c) {
            fly(to: region, animated: animated)
        } else {
            fitWindow(animated: animated)
        }
    }

    /// Frames this window's glows and nights; with none, your own nights and the Picks; else New York.
    private func fitWindow(animated: Bool) {
        var coords = highlights.map(\.center)
        if coords.isEmpty { coords = friendRoutes.flatMap { $0.stops.map(\.coordinate) } }
        if coords.isEmpty { coords = (picks + ownInWindow).flatMap { $0.stops.map(\.coordinate) } }
        guard let fit = ExploreRegion.fitting(coords, padding: 1.6, minimumDelta: 0.03) else {
            fly(to: .newYork, animated: animated)
            return
        }
        // The map's insets keep it between the search bar and the sheet (`ExploreMapView.topInset`).
        let region = ExploreRegion(center: fit.center, latitudeDelta: fit.latitudeDelta * 1.25,
                                   longitudeDelta: fit.longitudeDelta)
        fly(to: region, animated: animated)
    }
}

/// The open night and the nights around it, one page each, swiped sideways.
///
/// The sheet turns its own scrolling off while the card fits, so a vertical drag moves the sheet.
/// SwiftUI passes that setting down the environment to every scroll view inside, which froze
/// this row whenever the card fit (standard text), so the row turns scrolling back on for itself.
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

struct ExploreShareItem: Identifiable {
    let id = UUID()
    let text: String
}

/// The peek's live line: its title, then the trends, one at a time.
enum ExploreLiveLine {
    static func lines(peek: String, trends: [String]) -> [String] {
        var seen = Set<String>()
        return ([peek] + trends.prefix(2)).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

extension ExploreListOrder {
    /// The `popular_spots` section, named for the window ("Popular tonight"). It's the server's
    /// aggregate of real posted nights, above its privacy floor, so it may say "Popular".
    static func popularTitle(_ window: ExploreTimeWindow) -> String {
        switch window {
        case .tonight: return "Popular tonight"
        case .weekend: return "Popular this weekend"
        case .month: return "Popular this month"
        }
    }
}
