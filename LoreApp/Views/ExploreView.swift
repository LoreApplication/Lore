import SwiftUI
import LoreCore

// Explore (behind `LaunchFlags.exploreTab`; mockups/people-search R7–R9, fire-proto): a
// full-bleed night map with one floating search bar and a bottom sheet (peek, half, full).
// Your people's public posted nights are routes with their face at the first stop; tapping one
// draws it stop by stop and raises one card with "Try this night". Your own nights are faint
// lines, and Picks are dotted gold suggestions. Always dark: it's a night map.
//
// docs/emotion-guardrails.md, Map / Tonight / explore: only posted nights, never anyone's
// location or "out right now", no counts of people, and copy that invites.

enum ExploreDetent: CaseIterable { case peek, half, full }

struct ExploreView: View {
    @ObservedObject var model: AppModel
    /// Owned by RootView, so the window and the loaded nights survive switching tabs.
    @ObservedObject var explore: ExploreModel
    /// Opens the add flow (the quiet "Tag your crew" row).
    var onLogNight: () -> Void = {}
    /// Screenshots: start with a route picked, the search open, or the sheet up.
    private let initialSelection: String?
    private let initialDetent: ExploreDetent
    private let initialSearch: PeopleSearchFixture?
    private let skipsLoad: Bool

    @State private var selectedId: String?
    /// What the map frames: where you are, or your people's nights. Near me when location is on.
    @State private var scope: ExploreScope = .friends
    /// Your blue dot's latest fix, for Near me. Kept on the phone, never sent anywhere.
    @State private var userCoordinate: ExploreCoordinate?
    /// The night the swipeable card shows; follows `selectedId`.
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
    /// The search bar and the Near me switch, measured from the top: the sheet stops below them.
    @State private var topBarHeight: CGFloat = 0
    /// The peek's floor at this text size, so large text never squeezes it before it's measured.
    @ScaledMetric(relativeTo: .body) private var peekFloor: CGFloat = 170
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var footerHeight: CGFloat = 0
    @State private var noteHeight: CGFloat = 0
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nightScoresVisible) private var friendScoresVisible

    init(model: AppModel, explore: ExploreModel, loads: Bool = true, onLogNight: @escaping () -> Void = {},
         selected: String? = nil, detent: ExploreDetent = .peek, search: PeopleSearchFixture? = nil,
         firstRunNote: Bool? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self._explore = ObservedObject(wrappedValue: explore)
        self.onLogNight = onLogNight
        self.initialSelection = selected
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
    /// near you and Picks lead the list.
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
    /// The window's nights for the map, plus the open night when it came from another window
    /// (`peopleListed` fills the list from other windows): the map draws only the routes it is
    /// handed, so that night opened with no line, pins or faces.
    private var mapFriendRoutes: [ExploreRoute] {
        ExploreBrowse.withSelected(friendRoutes, from: peopleListed, selectedId: selectedId)
    }
    private var allRoutes: [ExploreRoute] { peopleListed + ownRoutes + picks + crowd }
    private var selected: ExploreRoute? { allRoutes.first { $0.id == selectedId } }
    /// The nights the card swipes through: the sheet's list order, nearest first on Near me.
    private var browseRoutes: [ExploreRoute] {
        ExploreBrowse.order(ExploreListOrder.browseGroups(postingFriends: postingFriends, people: peopleListed,
                                                          crowd: crowd, picks: picks, yours: yoursListed),
                            near: scope == .nearMe ? userCoordinate : nil)
    }
    private var browseIds: [String] { browseRoutes.map(\.id) }
    private var locationAllowed: Bool { LocationManager.shared.hasPermission }

    private var peekCopy: ExplorePeekCopy {
        ExplorePeekCopy.make(window: explore.window, friendRoutes: friendRoutes.count,
                             ownRoutes: ownRoutes.count, picks: picks.count)
    }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.height
            ZStack(alignment: .top) {
                ExploreMapView(friendRoutes: mapFriendRoutes, ownRoutes: ownRoutes, picks: picks,
                               crowdRoutes: crowd, heat: explore.modules.heat, dark: scheme == .dark,
                               selectedId: selectedId, revealCount: revealCount, camera: camera,
                               showsUserLocation: LocationManager.shared.hasPermission,
                               // Keeps Apple's Maps logo and Legal link above the sheet.
                               bottomInset: ExploreView.legalInset(sheet: height(selected == nil ? detent : .peek, total: total),
                                                                   total: total,
                                                                   topBar: topBarHeight > 0 ? topBarHeight : nil),
                               onSelect: { select($0) },
                               onCenterChange: { c in
                                   if center == nil || center!.distance(to: c) > 2000 { center = c }
                               },
                               onUserLocation: { c in
                                   // Only a real move (200 m) reorders the nights, so cards don't
                                   // shuffle while you swipe.
                                   if let old = userCoordinate, old.distance(to: c) < 200 { return }
                                   let reframe = ExploreBrowse.shouldReframe(previous: userCoordinate, new: c)
                                   userCoordinate = c
                                   // The first fix, or one far from the cached fix the map opened on
                                   // (the phone last was in another city): open on you, unless a
                                   // night is already open.
                                   if reframe && scope == .nearMe && selectedId == nil { frameMap(animated: true) }
                               })
                    .ignoresSafeArea(edges: .top)
                    .accessibilityLabel("Map of nights")

                // A soft scrim under the status bar and the search bar.
                LinearGradient(colors: [(scheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7)), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 90)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 10) {
                    searchBar
                    if locationAllowed { scopeControl }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { topBarHeight = g.size.height }
                        .onChange(of: g.size.height) { _, h in topBarHeight = h }
                })

                sheet(total: total)
                    .frame(maxHeight: .infinity, alignment: .bottom)

                if searchOpen {
                    PeopleSearchView(nights: LibrarySearch.nights(model.db), places: LibrarySearch.places(model.db),
                                     onClose: { searchOpen = false },
                                     onNight: { id in recapId = id },
                                     onPlace: { place in
                                         searchOpen = false
                                         if let c = place.coordinate { fly(to: ExploreRegion(center: c, latitudeDelta: 0.012, longitudeDelta: 0.012)) }
                                     },
                                     fixture: initialSearch)
                        .transition(.opacity)
                }
            }
        }
        .friendProfileHost()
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
            if let initialSelection { select(initialSelection, animate: false) } else { frameMap(animated: false) }
        }
        .onChange(of: scope) { _, _ in
            select(nil)
            frameMap(animated: true)
        }
        .onChange(of: explore.window) { _, _ in
            select(nil)
            frameMap(animated: true)
            if !skipsLoad { Task { await explore.reloadModules(near: center) } }
        }
    }

    // MARK: Search bar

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
            .padding(.horizontal, 16).padding(.vertical, 13)
            // A solid box, so the hint keeps 4.5:1 whatever the map shows under it.
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ExplorePeekCopy.searchPlaceholder)
        .accessibilityAddTraits(.isSearchField)
    }

    /// Near me or Friends' nights: what the map frames. Shown only when location is allowed.
    private var scopeControl: some View {
        HStack(spacing: 2) {
            ForEach(ExploreScope.allCases) { s in
                let on = scope == s
                Button(action: { scope = s }) {
                    Text(s.label)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundColor(on ? Theme.text : Theme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(minHeight: 36)
                        .background(on ? Theme.textSecondary.opacity(0.22) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().stroke(Theme.border))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }

    // MARK: The sheet

    /// The tallest the peek (or a card) gets: most of the screen at the accessibility sizes, so
    /// the first-run tips and a card's button are all on screen, and 62% otherwise.
    private func peekCap(_ total: CGFloat) -> CGFloat {
        Self.peekCap(total: total, accessibility: typeSize.isAccessibilitySize, topBar: topBarHeight)
    }

    /// The map's bottom margin: the sheet's height, so Apple's Maps logo and Legal link (required
    /// by MapKit's terms) sit just above the sheet. At most the strip under the search bar and the
    /// Near me switch once they're measured (`topBar`), else 70% of the screen, so it's never
    /// pushed off screen.
    static func legalInset(sheet: CGFloat, total: CGFloat, topBar: CGFloat? = nil) -> CGFloat {
        let ceiling = topBar.map { total - max(96, $0 + attributionRoom) } ?? total * 0.7
        return max(0, min(sheet, ceiling))
    }

    /// The strip of map kept open between the search bar (and the Near me switch) and the
    /// tallest peek, for Apple's Maps logo and Legal link.
    static let attributionRoom: CGFloat = 36

    /// `topBar`: the search bar and the Near me switch, measured. At the accessibility sizes the
    /// switch wraps to two lines, and a peek that grew to `total - 96` covered it (and the Maps
    /// logo), so the peek stops `attributionRoom` below whatever the top bar takes.
    static func peekCap(total: CGFloat, accessibility: Bool, topBar: CGFloat = 0) -> CGFloat {
        let underTopBar = total - max(96, topBar + attributionRoom)
        return accessibility ? underTopBar : min(total * 0.62, underTopBar)
    }

    /// How far the tab bar's + rises into the sheet: its 22 pt offset plus its 6 pt ring.
    static let plusOverhang: CGFloat = 28
    /// Room under the peek's content and under a card's footer, so the + never covers either.
    static let peekBottomRoom: CGFloat = 30
    static let footerBottomRoom: CGFloat = 34

    /// The time tabs wrap onto more lines at the accessibility sizes instead of being cut off.
    static func timeTabsWrap(_ size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// On the peek the first-run privacy line is pinned under the scrolling content, above the
    /// raised +, like a card's footer: at XL the tips above it fill the peek, and as the last
    /// scrolled row the line ended under the tab bar with the + over "posted" (#239).
    static func pinsFirstRunNote(shown: Bool, cardOpen: Bool, detent: ExploreDetent) -> Bool {
        shown && !cardOpen && detent == .peek
    }

    private var notePinned: Bool {
        Self.pinsFirstRunNote(shown: firstRunNote, cardOpen: selected != nil, detent: detent)
    }

    /// What's pinned below the sheet's scroll view: a card's footer, or the privacy line.
    private var pinnedHeight: CGFloat {
        selected != nil ? footerHeight : (notePinned ? noteHeight : 0)
    }

    private func height(_ d: ExploreDetent, total: CGFloat) -> CGFloat {
        let fit = max(peekHeight + pinnedHeight, peekFloor)
        switch d {
        case .peek: return min(fit, peekCap(total))
        case .half: return max(total * 0.5, min(fit, peekCap(total)))
        case .full: return max(total - 72, total * 0.5)
        }
    }

    private func sheet(total: CGFloat) -> some View {
        let base = height(selected == nil ? detent : .peek, total: total)
        let h = min(max(base - drag, height(.peek, total: total) * 0.85), total - 40)
        return VStack(spacing: 0) {
            Capsule().fill(Theme.textSecondary.opacity(0.4)).frame(width: 36, height: 5)
                .padding(.top, 8).padding(.bottom, 6)
                .accessibilityHidden(true)
            // One scroll view for the sheet's content: at peek it only scrolls when the content is
            // taller than the peek can be (large text), so a button is never cut off.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let route = selected { cardArea(route) } else { peek }
                    }
                    // Room at the bottom for the + that rises out of the tab bar (a card's room is
                    // under its footer, the privacy line's under the line).
                    .padding(.bottom, selected == nil && detent == .peek && !notePinned ? Self.peekBottomRoom : 0)
                    .background(GeometryReader { g in
                        // Measured directly (not through a preference), so the sheet always fits
                        // the card or the peek, raised + included.
                        Color.clear
                            .onAppear { peekHeight = g.size.height + 19 }
                            .onChange(of: g.size.height) { _, h in peekHeight = h + 19 }
                    })
                    if selected == nil && detent != .peek {
                        list.padding(.bottom, 40)
                    }
                }
            }
            .scrollDisabled((selected != nil || detent == .peek) && height(.peek, total: total) >= peekHeight + pinnedHeight)
            // A card's actions, or on the peek the privacy line, stay pinned at the bottom, above
            // the raised +, however tall what scrolls above them.
            if notePinned {
                firstRunNoteRow
                    .padding(.bottom, Self.peekBottomRoom)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { noteHeight = g.size.height }
                            .onChange(of: g.size.height) { _, h in noteHeight = h }
                    })
            } else if let route = selected {
                cardFooter(route)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { footerHeight = g.size.height }
                            .onChange(of: g.size.height) { _, h in footerHeight = h }
                    })
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: h, alignment: .top)
        .background(Theme.background.opacity(0.97))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 16, y: -2)
        .gesture(DragGesture(minimumDistance: 8)
            .updating($drag) { v, state, _ in state = v.translation.height }
            .onEnded { v in settle(predicted: v.predictedEndTranslation.height, total: total) })
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: detent)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: selectedId)
        .accessibilityAction(named: Text(detent == .peek ? "Show more" : "Show less")) {
            detent = detent == .peek ? .half : .peek
        }
    }

    private func settle(predicted: CGFloat, total: CGFloat) {
        if selected != nil {
            if predicted > 60 { select(nil) }
            return
        }
        let current = height(detent, total: total) - predicted
        detent = ExploreDetent.allCases.min { abs(height($0, total: total) - current) < abs(height($1, total: total) - current) } ?? .peek
    }

    // MARK: Peek

    @ViewBuilder private var peek: some View {
        timeControl
            .padding(.horizontal, 20)
        VStack(alignment: .leading, spacing: 4) {
            Text(peekCopy.title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(peekCopy.subtitle)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24).padding(.top, 14)
        if let first = browseRoutes.first {
            Button(action: { select(first.id) }) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.stack").accessibilityHidden(true)
                    Text("Browse nights").fixedSize(horizontal: false, vertical: true)
                }
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Theme.textSecondary.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24).padding(.top, 12)
        }
        if ExplorePeekCopy.showsTagRow(friendRoutes: friendRoutes.count) {
            Button(action: onLogNight) {
                HStack(spacing: 10) {
                    Image(systemName: "person.2").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .accessibilityHidden(true)
                    Text(ExplorePeekCopy.tagRow)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24).padding(.top, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        // Pinned under the scroll view on the peek (see `pinsFirstRunNote`); in the list otherwise.
        if firstRunNote {
            if !notePinned { firstRunNoteRow }
        } else {
            Spacer().frame(height: 16)
        }
    }

    /// "Only posted nights. Never where anyone is right now.", dismissible once, with the 16 pt
    /// gap the peek ends with.
    private var firstRunNoteRow: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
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
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 24).padding(.top, 10)
            Spacer().frame(height: 16)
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
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(on ? Theme.textSecondary.opacity(0.18) : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
    }

    // MARK: Half and full

    /// Under 3 people with posted nights, Popular near you and Picks lead; then your people do
    /// (`ExploreListOrder`). A section with nothing in it isn't shown.
    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ExploreListOrder.sections(postingFriends: postingFriends), id: \.self) { listSection($0) }
            if explore.loadFailed {
                Button("Couldn't load your people's nights. Try again.") { Task { await explore.load() } }
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .padding(.horizontal, 24).padding(.top, 16)
            }
        }
    }

    @ViewBuilder private func listSection(_ which: ExploreSection) -> some View {
        switch which {
        case .people:
            if !peopleListed.isEmpty {
                section("From your people")
                ForEach(peopleListed) { routeRow($0) }
            }
        case .trends:
            // v2 seams: these light up when the server sends them.
            if !explore.modules.trends.isEmpty {
                section("Trends")
                ForEach(Array(explore.modules.trends.prefix(2)), id: \.self) { line in
                    Text(line).font(Theme.body).foregroundColor(Theme.text)
                        .padding(.horizontal, 24).padding(.vertical, 6)
                }
            }
        case .popular:
            if !explore.modules.hotPlaces.isEmpty {
                // Busiest first in buckets, nearest within one: the order isn't a ranking, so no numbers.
                section(ExploreListOrder.popularTitle)
                ForEach(Array(explore.modules.hotPlaces.prefix(6).enumerated()), id: \.offset) { _, place in
                    Button(action: {
                        if let c = place.coordinate {
                            fly(to: ExploreRegion(center: c, latitudeDelta: 0.012, longitudeDelta: 0.012))
                            detent = .peek
                        }
                    }) {
                        HStack(spacing: 12) {
                            Circle().fill(Color(uiColor: ExploreInk.heat).opacity(0.22))
                                .overlay(Image(systemName: "flame").foregroundColor(Color(uiColor: ExploreInk.heat)))
                                .frame(width: 40, height: 40)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name).font(.system(.body, design: .serif, weight: .semibold))
                                    .foregroundColor(Theme.text)
                                if let area = place.area {
                                    Text(area).font(Theme.caption).foregroundColor(Theme.textSecondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 24).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .crowd:
            if !crowd.isEmpty {
                section("Crowd favorites")
                ForEach(crowd) { routeRow($0) }
            }
        case .picks:
            if !picks.isEmpty {
                section("Picks")
                ForEach(picks) { routeRow($0) }
            }
        case .yours:
            if !yoursListed.isEmpty {
                section("Your nights")
                ForEach(yoursListed) { routeRow($0) }
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(Theme.caption).foregroundColor(Theme.textSecondary)
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func routeRow(_ r: ExploreRoute) -> some View {
        Button(action: { select(r.id) }) {
            HStack(spacing: 12) {
                routeBadge(r, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.system(.body, design: .serif, weight: .semibold))
                        .foregroundColor(Theme.text).lineLimit(2)
                    Text(r.kind == .pick || r.kind == .crowd ? (r.note ?? r.stopsLine)
                                                             : exploreCardByline(route: r, now: explore.now()))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if let s = scoreText(r) {
                    Text(s).font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 8)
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

    // MARK: The card

    /// The open night's card. With more than one night, the cards swipe sideways and each swipe
    /// flies the map to that night's route; "See all" goes back to every night.
    @ViewBuilder private func cardArea(_ r: ExploreRoute) -> some View {
        let routes = browseRoutes
        let ids = routes.map(\.id)
        browseHeader(r, ids: ids)
        if ids.count > 1, ids.contains(r.id) {
            ExploreCardPager(routes: routes, page: $pageId, start: r.id) { route in card(route) }
            .onChange(of: pageId) { _, id in
                if let id, id != selectedId { select(id) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Next night")) { step(1) }
            .accessibilityAction(named: Text("Previous night")) { step(-1) }
        } else {
            card(r)
        }
    }

    /// "2 of 9" and See all, over the card.
    private func browseHeader(_ r: ExploreRoute, ids: [String]) -> some View {
        HStack(spacing: 12) {
            if let pos = ExploreBrowse.position(of: r.id, in: ids) {
                Text(pos).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityLabel("Night \(pos)")
            }
            Spacer(minLength: 0)
            Button(action: seeAll) {
                HStack(spacing: 6) {
                    Image(systemName: "map").accessibilityHidden(true)
                    Text("See all")
                }
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Theme.textSecondary.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("See all nights on the map")
        }
        .padding(.horizontal, 24).padding(.bottom, 2)
    }

    private func step(_ n: Int) {
        if let id = ExploreBrowse.neighbor(of: selectedId, in: browseIds, step: n) { select(id) }
    }

    /// Closes the card and frames every night.
    private func seeAll() {
        select(nil)
        if scope == .friends { fitWindow(animated: true) } else { scope = .friends }
    }

    @ViewBuilder private func card(_ r: ExploreRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if r.kind == .pick {
                Text(ExplorePeekCopy.pickLabel)
                    .font(Theme.caption).foregroundColor(Color(uiColor: ExploreInk.pickText(scheme == .dark)))
            } else if r.kind == .crowd {
                Text(ExplorePeekCopy.crowdLabel(explore.window))
                    .font(Theme.caption).foregroundColor(Color(uiColor: ExploreInk.crowdText(scheme == .dark)))
            }
            HStack(alignment: .top, spacing: 12) {
                if r.kind == .friend {
                    ProfileLink(ref: ownerRef(r)) { routeBadge(r, size: 52) }
                } else if r.kind == .mine {
                    routeBadge(r, size: 52)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.title)
                        .font(.system(.title3, design: .serif, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if r.kind == .friend {
                        ProfileLink(ref: ownerRef(r)) {
                            Text(exploreCardByline(route: r, now: explore.now())).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                    } else if r.kind == .mine {
                        Text(exploreCardByline(route: r, now: explore.now())).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if let s = scoreText(r) {
                    Text(s).font(.system(.title2, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                }
            }
            Text(r.stopsLine).font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if r.kind == .pick || r.kind == .crowd, let note = r.note {
                Text(note).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 8)
    }

    /// Try this night (and See the night on your own), pinned under the card. The bottom padding
    /// keeps it clear of the + that rises out of the tab bar.
    private func cardFooter(_ r: ExploreRoute) -> some View {
        VStack(spacing: 8) {
            Button(action: { share = ExploreShareItem(text: exploreTryThisNightText(route: r)) }) {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane")
                    Text("Try this night")
                }
                .font(Theme.body.weight(.semibold))
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent, in: Capsule())
            }
            if r.kind == .mine, let id = r.nightId {
                Button("See the night") { recapId = id }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, Self.footerBottomRoom)
    }

    private func ownerRef(_ r: ExploreRoute) -> FriendRef? {
        guard let id = r.ownerId else { return nil }
        return FriendRef(id: id, username: r.ownerUsername ?? "", displayName: r.ownerDisplayName,
                         avatarURL: r.ownerAvatarURL)
    }

    // MARK: Selecting and the camera

    private func select(_ id: String?, animate: Bool = true) {
        revealTask?.cancel()
        guard let id, let route = allRoutes.first(where: { $0.id == id }) else {
            selectedId = nil
            pageId = nil
            revealCount = 0
            return
        }
        selectedId = id
        if pageId != id { pageId = id }
        if let region = ExploreRegion.fitting(route.stops.map(\.coordinate), padding: 2.0, minimumDelta: 0.014) {
            // Up a little, so the route sits above the card.
            let lifted = ExploreRegion(center: ExploreCoordinate(latitude: region.center.latitude - region.latitudeDelta * 0.22,
                                                                 longitude: region.center.longitude),
                                       latitudeDelta: region.latitudeDelta * 1.3, longitudeDelta: region.longitudeDelta)
            fly(to: lifted, animated: animate)
        }
        let steps = ExploreRouteBuilder.revealSteps(stopCount: route.stops.count, reduceMotion: reduceMotion || !animate)
        revealCount = steps.first ?? route.stops.count
        guard steps.count > 1 else { return }
        revealTask = Task { @MainActor in
            for step in steps.dropFirst() {
                try? await Task.sleep(nanoseconds: 380_000_000)
                guard !Task.isCancelled, selectedId == id else { return }
                revealCount = step
            }
        }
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

    /// Frames this window's nights; with none, your own nights and the Picks; else New York.
    private func fitWindow(animated: Bool) {
        let coords: [ExploreCoordinate]
        if !friendRoutes.isEmpty {
            coords = friendRoutes.flatMap { $0.stops.map(\.coordinate) }
        } else {
            coords = (picks + ownInWindow).flatMap { $0.stops.map(\.coordinate) }
        }
        guard let fit = ExploreRegion.fitting(coords, padding: 1.4, minimumDelta: 0.03) else {
            fly(to: .newYork, animated: animated)
            return
        }
        // Leave room for the sheet: shift the frame down so the routes sit in the open map.
        let region = ExploreRegion(center: ExploreCoordinate(latitude: fit.center.latitude - fit.latitudeDelta * 0.18,
                                                             longitude: fit.center.longitude),
                                   latitudeDelta: fit.latitudeDelta * 1.35, longitudeDelta: fit.longitudeDelta)
        fly(to: region, animated: animated)
    }
}

/// The open night's card and the nights around it, one page each, swiped sideways.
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

struct ExploreShareItem: Identifiable {
    let id = UUID()
    let text: String
}
