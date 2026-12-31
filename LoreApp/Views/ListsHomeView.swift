import SwiftUI
import MapKit
import LoreCore

// Profile v2's Lists tab (behind `LaunchFlags.profileV2`): your own places, ranked, on your own map
// (Noah, Dec 27). Explore is everyone else's nights; this is where you've been.
// - The map runs edge to edge and up behind the status bar, and its foot fades into the page, so the
//   list under it is on the same surface. It hides when no ranked spot has a location.
// - Folded it's a still strip with the top 10 on screen as numbered pins. "Open map", or a tap on it,
//   unfolds it over most of the page and pushes the list down: it isn't a sheet, and nothing covers
//   it. Open, it pans and zooms, and a tapped pin says when you were last there on a line under the
//   map, which opens the place. "Close map" folds it back.
// - Under it: chips for bars, restaurants and clubs (the Drinks, Dinner and Club rankings), then that
//   top 10, its #1 on the pastel gradient, each with your nights there and its score at the trailing
//   edge. Swiping the list sideways, the chips and the pins always agree. A row opens the place page
//   (PlacePageView.swift); "See all N" opens the whole list.
// - Want to try, one row: how many are saved and its newest as pictures. A picture opens its place;
//   the rest of the row opens the whole list.
// - "your lists" (Lists v2): one card of the person's own lists, each with a picture from it, its
//   count of places and nights and a line of what's on it, then New list.
// The page behind it all is plain: the other tabs' star trails aren't on Lists (Ben, Dec 27).
// Left out on purpose: "From friends" (friends' rankings aren't loaded anywhere without new
// server work) and anything sponsored.
// The pure parts (shelves, order, pins, framing, your nights at a place, copy) are LoreCore's
// `ListsShelves`, `ListsMap` and `ListPlaceHistory` (ListsShelvesTests); the card states, previews and
// counts are ListsRevamp.swift (ListsRevampTests).

struct ListsHomeView: View {
    @ObservedObject var model: AppModel
    /// "Log a night" while every shelf is empty.
    var onLogLastNight: () -> Void = {}
    /// Screenshots only: a shelf's full list, opened on appear.
    var openOnAppear: ListShelfKind? = nil
    /// Screenshots only: start in the pick-a-place re-rank step.
    var rerankPickOnAppear: Bool = false

    @StateObject private var saved: WantToTryModel
    /// Lists v2 (`LaunchFlags.listsV2`): the person's own lists.
    @StateObject private var userLists: UserListsModel
    /// The nights and photos at each place.
    @ObservedObject private var placeNights: PlaceNightsStore
    @ObservedObject private var blocks = BlockList.shared
    /// The category picked, by its chip or by swiping the menu. What's on screen is
    /// `ListsShelves.selected`.
    @State private var picked: ListShelfKind? = nil
    /// The map is folded out, and the place whose pin was tapped on it.
    @State private var mapOpen: Bool
    @State private var pinnedId: String?
    /// The open map's line under it, which wraps at large text.
    @State private var placeLineHeight: CGFloat = 0
    /// Over the map for a moment as it changes size with Reduce Motion.
    @State private var mapVeil: Double = 0
    @State private var sheet: ListsSheet? = nil
    /// Re-rank is on: the list is waiting for a place to be tapped.
    @State private var pickingRerank: Bool
    /// The stop whose re-rank sheet is up.
    @State private var rerank: RerankTarget? = nil
    /// A list just made in New list, opened once that sheet has gone.
    @State private var madeListId: String? = nil
    /// How far the page is scrolled. Kept without observing it: scrolling redraws only the ground
    /// behind the status bar.
    @State private var scroll: ListsPageScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum ListsSheet: Identifiable {
        case shelf(ListShelfKind)
        case wantToTry
        case importMaps
        case newList
        case userList(String)
        case place(PlaceRef)
        case night(String)
        var id: String {
            switch self {
            case .shelf(let kind): return "shelf-\(kind.rawValue)"
            case .wantToTry: return "want-to-try"
            case .importMaps: return "import-maps"
            case .newList: return "new-list"
            case .userList(let listId): return "list-\(listId)"
            case .place(let place): return "place-\(place.id)"
            case .night(let nightId): return "night-\(nightId)"
            }
        }
    }

    /// `opensMap`, `pinned`, `saved`, `userLists` and `placeNights` are for tests and screenshots.
    @MainActor
    init(model: AppModel, onLogLastNight: @escaping () -> Void = {}, openOnAppear: ListShelfKind? = nil,
         opensMap: Bool = false, pinned: String? = nil, saved: WantToTryModel? = nil, userLists: UserListsModel? = nil, placeNights: PlaceNightsStore? = nil,
         rerankPickOnAppear: Bool = false) {
        _model = ObservedObject(wrappedValue: model)
        self.onLogLastNight = onLogLastNight
        self.openOnAppear = openOnAppear
        self.rerankPickOnAppear = rerankPickOnAppear
        _pickingRerank = State(initialValue: rerankPickOnAppear)
        _mapOpen = State(initialValue: opensMap)
        _pinnedId = State(initialValue: pinned)
        _saved = StateObject(wrappedValue: saved ?? WantToTryModel())
        _userLists = StateObject(wrappedValue: userLists ?? UserListsModel())
        _placeNights = ObservedObject(wrappedValue: placeNights ?? PlaceNightsStore.shared)
        _scroll = State(initialValue: ListsPageScroll())
    }

    /// Layout spruce-up 2: every card on the tab reaches 6 pt from the screen's edge.
    static let cardEdge = CGFloat(SpruceCard.screenEdge)

    /// What the Want to try card knows: loading, failed, empty or its open count. Places already
    /// loaded stay up through a later failed refresh (`ListsSavedState`).
    private var savedState: ListsSavedState {
        let open = saved.items.filter { !$0.isDone }.count
        return ListsSavedState.make(loaded: saved.loaded, failed: saved.loadError != nil,
                                    openCount: open, knownCount: saved.items.count)
    }

    /// Want to try is for what's already on it: nobody is offered an empty one.
    private var showsSaved: Bool {
        ListsSaved.isShown(rows: saved.items.count, failed: saved.loadError != nil, inReview: MapsImportStore().reviewCount)
    }

    /// The newest open rows on Want to try, for the card.
    private var savedShown: [SBWantToTry] {
        Array(saved.openItems(sortedBy: .added).prefix(ListsSavedCard.shownCount))
    }

    /// Each list's rows that can lend it a picture: its newest few.
    private func pictured(_ list: SBUserList) -> [SBListItem] { Array(userLists.items(in: list).prefix(4)) }

    private func placeIndex() -> PlaceIndex { placeNights.index(for: model, blocked: blocks.ids) }

    private func face(_ place: PlaceRef, _ nightId: String?, _ index: PlaceIndex) -> PlaceFace {
        placeNights.face(of: place, sourceNightId: nightId, index: index, blocked: blocks.ids)
    }

    /// A list's picture: its newest place with a photo, else its newest place's color and glyph.
    private func listFace(_ list: SBUserList, _ index: PlaceIndex) -> ListPicture? {
        let faces = pictured(list).map { item in
            ListPicture(face: face(item.placeRef, item.sourceNightId, index),
                        isNight: ListItemKind.of(sourceNightId: item.sourceNightId) == .night)
        }
        return faces.first { $0.face.url != nil } ?? faces.first
    }

    /// One binding for whichever sheet is up.
    private var sheetShown: Binding<Bool> {
        Binding(get: { sheet != nil }, set: { if !$0 { sheet = nil } })
    }

    var body: some View {
        GeometryReader { geo in
            page(safeTop: geo.safeAreaInsets.top, size: geo.size)
        }
    }

    /// Where the menu sits on the page, for keeping the page still as it changes.
    private struct PanelPlace {
        let top: CGFloat
        /// The page's offset with the chips just under the status bar.
        let menuTop: CGFloat
        /// How much of the page shows: from the status bar down to the nav.
        let visible: CGFloat
    }

    /// `size` is the room between the status bar (`safeTop` tall) and the nav.
    @ViewBuilder
    private func page(safeTop: CGFloat, size: CGSize) -> some View {
        let shelves = ListsShelves.shelves(db: model.db, scores: model.venueScores)
        let shown = ListsShelves.shown(shelves)
        let selected = ListsShelves.selected(shown, picked: picked)
        let area = ListsMapStage.area(width: size.width, visible: size.height, isOpen: mapOpen, at: typeSize)
        let scene = ListsMap.scene(shelves, selected: selected?.kind, in: area, above: Double(safeTop))
        // Where the menu starts: under the map (and the open map's line), or under the status bar with none.
        let panelTop = scene == nil ? Theme.spaceSM
            : CGFloat(area.height) + ListsMapStage.fade + (mapOpen ? placeLineHeight : 0)
        let place = PanelPlace(top: panelTop, menuTop: max(0, panelTop - Theme.spaceSM), visible: size.height)
        let index = placeIndex()
        let header = topTens(shown: shown, selected: selected, scene: scene, area: area, safeTop: safeTop,
                             place: place, histories: histories(shown, index), shelves: shelves)
        let listItems = userLists.lists.flatMap { pictured($0) }
        let places = savedShown.map(\.placeRef) + listItems.map(\.placeRef)
        let nightIds = (savedShown.map(\.sourceNightId) + listItems.map(\.sourceNightId)).compactMap { $0 }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                header
                FirstTipSlot(.lists).padding(.horizontal, Self.cardEdge)
                if showsSaved { savedSection(index) }
                if LaunchFlags.listsV2 { userListsSection(index) }
            }
            .padding(.bottom, 90)
            .frame(minHeight: CGFloat(ListsPage.minimumHeight(menuTop: Double(place.menuTop), visibleHeight: Double(place.visible),
                                                              categories: shown.count)), alignment: .top)
            .background(alignment: .top) { ListsScrollProbe(scroll: scroll).frame(height: 0).accessibilityHidden(true) }
            // Another category's menu can be shorter: what's under it slides rather than jumps.
            .animation(reduceMotion ? nil : Facelift.Motion.quick, value: selected?.kind)
        }
        .overlay(alignment: .top) { ListsStatusBarGround(scroll: scroll, safeTop: safeTop, overMap: scene != nil) }
        .background { Theme.background.ignoresSafeArea() }
        .task { await saved.refresh() }
        .task { if LaunchFlags.listsV2 { await userLists.refresh() } }
        .task { await placeNights.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
            Task {
                if saved.loadError != nil { await saved.refresh() }
                if LaunchFlags.listsV2, userLists.loadError != nil { await userLists.refresh() }
                await placeNights.refresh()
            }
        }
        .signedPhotoReload(id: PlaceCoversKey(places: places, nightIds: nightIds, index: index)) {
            await placeNights.loadCovers(places: places, nightIds: nightIds, index: index)
        }
        .onAppear {
            if let openOnAppear { sheet = .shelf(openOnAppear) }
        }
        .onChange(of: selected?.kind) { _, _ in
            pinnedId = nil
            pickingRerank = false
        }
        .sheet(item: $sheet, onDismiss: afterSheet) { shown in
            sheetContent(shown)
        }
        .sheet(item: $rerank, onDismiss: { pickingRerank = false }) { target in
            RerankView(target: target, model: model,
                       isPresented: Binding(
                        get: { rerank != nil },
                        set: { if !$0 { rerank = nil } }
                       ))
        }
    }

    // MARK: The map and the menu

    /// The map, then the menu on the page under it. With no map, the menu starts under the status bar.
    private func topTens(shown: [ListShelf], selected: ListShelf?, scene: ListsMapScene?, area: ListsMapArea,
                         safeTop: CGFloat, place: PanelPlace, histories: [String: ListPlaceHistory],
                         shelves: [ListShelf]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            VStack(spacing: 0) {
                ListsSpokenHeading(title: "Lists")
                if let selected {
                    if let scene {
                        ListsMapStage(shelf: selected, scene: scene, area: area, safeTop: safeTop, isOpen: mapOpen,
                                      pinnedId: $pinnedId, onToggle: toggleMap)
                            .overlay { Theme.background.opacity(mapVeil).allowsHitTesting(false) }
                            // Up behind the clock.
                            .padding(.top, -safeTop)
                        if mapOpen {
                            let spot = selected.topTen.first { $0.venueId == pinnedId }
                            ListsPlaceLine(spot: spot, lastLine: spot.flatMap { histories[$0.venueId]?.lastLine() },
                                           onOpen: openSpot)
                                .padding(.horizontal, Self.cardEdge + ListsMenuPanel.inset)
                                .background { ListsHeightProbe { placeLineHeight = $0 } }
                                .transition(.opacity)
                        }
                    }
                    ListsMenuPanel(shelves: shown, selected: selected.kind, picked: $picked, model: model,
                                   histories: histories,
                                   onOpenSpot: openSpot, onOpenAll: { sheet = .shelf($0) },
                                   pickingRerank: pickingRerank,
                                   onStartRerank: { pickingRerank = true },
                                   onCancelRerank: { pickingRerank = false },
                                   onPickRerank: startRerank,
                                   onSwitch: { old, new in menuSwitched(from: old, to: new, place) })
                        .padding(.top, scene == nil ? place.top : 0)
                        .riseIn(0, scope: "lists")
                        .padding(.horizontal, Self.cardEdge)
                }
            }
            // A category shows once it has a ranked place; the empty ones fold into one line.
            foldedLine(shelves)
            logLastNight(shelves)
        }
        // Leaving Lists lets the menu rise in again next time.
        .riseInScope("lists")
    }

    /// Your nights at each place on the menus, by its row's id.
    private func histories(_ shelves: [ListShelf], _ index: PlaceIndex) -> [String: ListPlaceHistory] {
        var found: [String: ListPlaceHistory] = [:]
        for spot in shelves.flatMap(\.topTen) {
            guard let venue = model.db.items[spot.venueId] else { continue }
            found[spot.venueId] = ListPlaceHistory.make(index.visits(to: venue.placeRef))
        }
        return found
    }

    /// Folds the map out over the page, or back. With Reduce Motion it's at its new size at once and
    /// fades in there.
    private func toggleMap() {
        FaceliftHaptics.play(.open)
        if reduceMotion {
            mapVeil = 1
            pinnedId = nil
            mapOpen.toggle()
            DispatchQueue.main.async { withAnimation(Facelift.Motion.quick) { mapVeil = 0 } }
        } else {
            withAnimation(Facelift.Motion.push) {
                pinnedId = nil
                mapOpen.toggle()
            }
        }
        if scroll.offset > 0 { scroll.glide(to: 0, animated: !reduceMotion) }
    }

    private func openSpot(_ spot: ListShelfSpot) {
        guard let venue = model.db.items[spot.venueId] else { return }
        sheet = .place(venue.placeRef)
    }

    /// Opens the same re-rank sheet Edit Night uses for a stop. Closing it leaves the ranking as it was.
    private func startRerank(_ spot: ListShelfSpot) {
        guard pickingRerank,
              let id = ListsShelves.rerankStopId(for: spot, db: model.db, rerankEnabled: model.rerankEnabled) else { return }
        FaceliftHaptics.play(.open)
        rerank = .stop(id)
    }

    /// Another category's menu is on the panel, `old` and `new` points tall: the page stays where it
    /// is, or goes to the start of a menu too short for where it's scrolled (`ListsPage`).
    private func menuSwitched(from old: CGFloat, to new: CGFloat, _ place: PanelPlace) {
        guard let offset = ListsPage.offsetAfterSwitch(offset: scroll.offset, visibleHeight: Double(place.visible),
                                                       menuTop: Double(place.menuTop),
                                                       oldFoot: Double(place.top + old), newFoot: Double(place.top + new))
        else { return }
        scroll.glide(to: offset, animated: !reduceMotion)
    }

    // MARK: Sections

    /// The facelift's section label (`.sec .lbl`): DM Mono 13, lowercase, `text2`, with an
    /// optional count at the trailing edge.
    private func sectionTitle(_ text: String, trailing: String? = nil) -> some View {
        FaceliftSectionLabel(title: text, trailing: trailing)
            .padding(.horizontal, Theme.pageEdge)
    }

    @ViewBuilder
    private func foldedLine(_ shelves: [ListShelf]) -> some View {
        if let folded = ListsShelves.foldedLine(shelves) {
            Text(folded)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.pageEdge)
        }
    }

    @ViewBuilder
    private func logLastNight(_ shelves: [ListShelf]) -> some View {
        if ListsShelves.allEmpty(shelves) {
            PrimaryButton(title: EmptyStateAction.logNight.buttonTitle, action: onLogLastNight)
                .padding(.horizontal, Theme.pageEdge)
        }
    }

    private func savedSection(_ index: PlaceIndex) -> some View {
        let tiles = savedShown.map { row in
            ListsSavedTile(id: row.id, name: row.placeName,
                           isNight: ListItemKind.of(sourceNightId: row.sourceNightId) == .night,
                           face: face(row.placeRef, row.sourceNightId, index))
        }
        return ListsSavedCard(state: savedState, tiles: tiles, onOpen: { sheet = .wantToTry }, onOpenTile: openSaved)
            .padding(.horizontal, Self.cardEdge)
    }

    /// A saved place opens its page; a saved night opens that night.
    private func openSaved(_ rowId: String) {
        guard let row = saved.items.first(where: { $0.id == rowId }) else { return }
        if let nightId = UserLists.nightId(row.sourceNightId) {
            sheet = .night(nightId)
        } else {
            sheet = .place(row.placeRef)
        }
    }

    private func userListsSection(_ index: PlaceIndex) -> some View {
        let count = ListsOverview.listsTrailing(count: userLists.lists.count, known: userLists.canEdit)
        return VStack(alignment: .leading, spacing: Theme.spaceMD) {
            sectionTitle("Your lists", trailing: count)
            UserListsRows(model: userLists, picture: { listFace($0, index) },
                          onOpen: { sheet = .userList($0.id) },
                          onNew: { sheet = .newList }, onImport: { sheet = .importMaps })
                .padding(.horizontal, Self.cardEdge)
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ shown: ListsSheet) -> some View {
        switch shown {
        case .shelf(let kind):
            ListsShelfListView(kind: kind, model: model, isPresented: sheetShown)
        case .wantToTry:
            WantToTryView(library: model, isPresented: sheetShown, saved: saved, lists: userLists,
                          placeNights: placeNights)
        case .importMaps:
            MapsImportSheet(knownSpots: Array(model.db.items.values), isPresented: sheetShown)
        case .newList:
            NewListSheet(model: userLists, isPresented: sheetShown, onCreated: openWhenClosed)
        case .userList(let listId):
            UserListDetailView(library: model, model: userLists, listId: listId, places: placesToAdd,
                               isPresented: sheetShown, wantToTry: saved, placeNights: placeNights)
        case .place(let place):
            PlaceSheet(place: place, model: model, isPresented: sheetShown, wantToTry: saved, lists: userLists,
                       placeNights: placeNights)
        case .night(let nightId):
            PlaceNightSheet(nightId: nightId, model: model, isPresented: sheetShown)
        }
    }

    /// What "+ Add places" offers inside a list.
    private var placesToAdd: [ListPlaceSection] {
        let want = saved.openItems(sortedBy: .added).map {
            ListSavedPlace(name: $0.placeName, placeId: $0.placeId, latitude: $0.lat, longitude: $0.lng,
                           sourceNightId: $0.sourceNightId)
        }
        return ListAddPlaces.sections(db: model.db, scores: model.venueScores, saved: want)
    }

    /// Closes New list and remembers the list it made. Not when the sheet was cancelled while
    /// the list was still being made.
    private func openWhenClosed(_ list: SBUserList) {
        guard case .newList = sheet else { return }
        madeListId = list.id
        sheet = nil
    }

    private func afterSheet() {
        refreshAfterSheet()
        if let listId = madeListId {
            madeListId = nil
            sheet = .userList(listId)
        }
    }

    /// Want to try may have changed in its sheet (or from a row's save button), and so may the
    /// lists.
    private func refreshAfterSheet() {
        Task { await saved.refresh() }
        if LaunchFlags.listsV2 { Task { await userLists.refresh() } }
    }
}

// MARK: - The page's scroll

/// Where the Lists page is scrolled. Its scroll view is found by `ListsScrollProbe` (SwiftUI only
/// reports an offset, or scrolls to one, from iOS 18).
@MainActor
final class ListsPageScroll: ObservableObject {
    /// How far down it is, for the ground behind the status bar (`ListsPage.statusBarBacking`). Changes only
    /// in the first points of a scroll.
    @Published private(set) var start: Double = 0
    fileprivate weak var scrollView: UIScrollView?

    /// Points down from the top, negative while pulled past it.
    var offset: Double {
        guard let s = scrollView else { return 0 }
        return Double(s.contentOffset.y + s.adjustedContentInset.top)
    }

    fileprivate func scrolled() {
        let now = min(ListsPage.mapBackingDistance, max(0, offset))
        if now != start { start = now }
    }

    /// Goes to `offset` along with the menu's own change of height. After this pass of layout, not in
    /// the middle of it.
    func glide(to offset: Double, animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let s = self?.scrollView else { return }
            // What's left of a flick would carry it on.
            s.setContentOffset(s.contentOffset, animated: false)
            let to = CGPoint(x: s.contentOffset.x, y: CGFloat(offset) - s.adjustedContentInset.top)
            // Its new place counts at once, so the page getting shorter meanwhile can't stop it.
            UIView.animate(withDuration: animated ? 0.3 : 0, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) { s.contentOffset = to }
        }
    }
}

/// Behind the top of the page's content: finds its scroll view and watches it.
private struct ListsScrollProbe: UIViewRepresentable {
    let scroll: ListsPageScroll

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.scroll = scroll
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {}

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    @MainActor
    final class ProbeView: UIView {
        weak var scroll: ListsPageScroll?
        private var watch: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let found = ancestor as? UIScrollView else { return }
            scroll?.scrollView = found
            watch = found.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scroll?.scrolled()
                }
            }
        }

        func detach() {
            watch?.invalidate()
            watch = nil
        }
    }
}

/// Behind the clock and battery once the page scrolls: solid down to the end of the status bar and a
/// short fade under it, so nothing passing there can be read through the clock. At rest only the
/// page's own ground is there, or the map.
private struct ListsStatusBarGround: View {
    @ObservedObject var scroll: ListsPageScroll
    let safeTop: CGFloat
    let overMap: Bool

    /// The fade under the solid part.
    private static let fade: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            Theme.background.frame(height: safeTop)
            LinearGradient(colors: [Theme.background, Theme.background.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fade)
        }
        .opacity(ListsPage.statusBarBacking(offset: scroll.start, overMap: overMap))
        .offset(y: -safeTop)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Card pieces

/// The type on the Lists cards' rows: a list's name in the card serif, its count in mono.
enum ListsType {
    static let rowTitle = Facelift.Fonts.card(17, relativeTo: .body)
    static let count = Facelift.Fonts.mono(12.5, relativeTo: .caption)
    /// Every card on the tab has these corners.
    static let cardRadius: CGFloat = 28
}

/// What sits at a card row's trailing edge.
enum ListsRowAccessory: Equatable {
    case nothing
    case chevron
    /// A request on its way, in place of what it will show.
    case spinner
}

/// A row inside a Lists card: its icon tile, the name, up to two quiet lines under it (a count
/// or a sentence, then a preview of what's inside) and its accessory. At least 44 pt tall; every
/// line wraps, except the preview at standard sizes, which is one line.
struct ListsCardRow: View {
    let icon: String
    /// A picture in the icon's place.
    var picture: ListPicture? = nil
    let title: String
    var subtitle: String? = nil
    var preview: String? = nil
    var accessory: ListsRowAccessory = .chevron
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            leading
            words
            accessoryView
        }
        .padding(.vertical, 6)
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leading: some View {
        if let picture {
            PlaceThumb(face: picture.face, isNight: picture.isNight, tile: 44)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
        } else {
            ListsRowIcon(name: icon)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(ListsType.rowTitle).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let preview {
                Text(preview)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch accessory {
        case .nothing:
            EmptyView()
        case .chevron:
            ListsChevron()
        case .spinner:
            ProgressView()
        }
    }
}

struct ListsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .accessibilityHidden(true)
    }
}

/// The hairline between two rows of a card, starting where the rows' words do.
struct ListsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Facelift.Colors.line)
            .frame(height: 1)
            .padding(.leading, 44 + Theme.spaceMD)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The ground of a Lists card that holds rows: the facelift card, its rows 16 pt in.
    func listsRowsCard() -> some View {
        self
            .padding(.horizontal, 16).padding(.vertical, Theme.spaceSM)
            .frame(maxWidth: .infinity, alignment: .leading)
            .faceliftCard(radius: ListsType.cardRadius)
    }
}

/// A heading for VoiceOver where the design draws none (the big "lists" title went on Dec 27): it
/// takes no room.
struct ListsSpokenHeading: View {
    let title: String

    var body: some View {
        Color.clear
            .frame(height: 1)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, -1)
    }
}

// MARK: - Want to try

/// A picture for a list's row.
struct ListPicture {
    let face: PlaceFace
    let isNight: Bool
}

/// One saved place or night on the Want to try card.
struct ListsSavedTile: Identifiable {
    let id: String
    let name: String
    let isNight: Bool
    let face: PlaceFace
}

/// Want to try in one row: its name, how many are saved, its newest as small pictures and a chevron.
/// At accessibility sizes the pictures go under it, each with its name. A picture opens its place;
/// the rest of the row opens Want to try. While the count loads it shows a spinner (never "Places
/// you want to go" to someone who has saved some); a failed load says so and what to do.
struct ListsSavedCard: View {
    let state: ListsSavedState
    let tiles: [ListsSavedTile]
    var onOpen: () -> Void
    var onOpenTile: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Pictures on the row. The list has the rest.
    static let shownCount = 3
    /// The smallest a picture can be with a readable "Apple Maps" across its foot, which a Look Around
    /// one has to have (`ExploreAppleMapsTag.Strip`), and three still leave the name its line on the
    /// narrowest phone.
    static let tileSide: CGFloat = 64
    /// At accessibility sizes, where the tag is bigger too.
    static let stackedSide: CGFloat = 80
    static let tileGap: CGFloat = 4

    static func stacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        Group {
            if Self.stacks(at: typeSize) { stacked } else { row }
        }
        .listsRowsCard()
    }

    private var row: some View {
        HStack(spacing: Theme.spaceMD) {
            opener {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(ListsType.rowTitle).foregroundColor(Theme.text)
                    Text(state.rowLine)
                        .font(state.count == nil ? Theme.caption : ListsType.count)
                        .foregroundColor(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            if !tiles.isEmpty {
                HStack(spacing: Self.tileGap) {
                    ForEach(tiles.prefix(Self.shownCount)) { tile in button(tile) { picture(tile, side: Self.tileSide) } }
                }
            }
            if state == .loading {
                ProgressView()
            } else {
                // The same as the name, for a finger that goes to the arrow. VoiceOver has the name.
                Button(action: open) {
                    ListsChevron()
                        .frame(minHeight: Theme.minTarget)
                        .padding(.horizontal, Theme.spaceMD)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, -Theme.spaceMD)
                .accessibilityHidden(true)
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            opener {
                ListsCardRow(icon: "bookmark", title: title, subtitle: state.rowLine,
                             accessory: state == .loading ? .spinner : .chevron)
            }
            if !tiles.isEmpty {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    ForEach(tiles.prefix(Self.shownCount)) { tile in button(tile) { stackedLabel(tile) } }
                }
                .padding(.vertical, Theme.spaceSM)
            }
        }
    }

    private var title: String { "Want to try" }

    private func open() {
        FaceliftHaptics.play(.open)
        onOpen()
    }

    /// The part of the row that opens Want to try.
    private func opener<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Button(action: open) { label() }
            .buttonStyle(.pressResponse)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ListsSaved.wantToTrySpoken(state.count))
            .accessibilityHint(state.subtitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("lists.wantToTry")
    }

    private func button<Label: View>(_ tile: ListsSavedTile, @ViewBuilder label: () -> Label) -> some View {
        Button { FaceliftHaptics.play(.open); onOpenTile(tile.id) } label: { label() }
            .buttonStyle(.pressResponse)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((tile.isNight ? ListItemKind.night : .place).spoken(name: tile.name))
            .accessibilityHint(tile.isNight ? "Opens the night" : "Opens the place")
            .accessibilityAddTraits(.isButton)
    }

    private func picture(_ tile: ListsSavedTile, side: CGFloat) -> some View {
        PlaceThumb(face: tile.face, isNight: tile.isNight, looksAround: true, isSmall: true, tile: side)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
            .contentShape(Rectangle())
    }

    private func stackedLabel(_ tile: ListsSavedTile) -> some View {
        HStack(spacing: Theme.spaceMD) {
            picture(tile, side: Self.stackedSide)
            Text(tile.name)
                .font(Theme.meta).foregroundColor(Theme.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// A row's icon on its tinted tile. The tile is a fixed size, so the icon stops growing with the
/// text before it fills it.
struct ListsRowIcon: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(Theme.body).foregroundColor(Theme.accent)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: 44, height: 44)
            .background(Theme.accentWash).clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
            .accessibilityHidden(true)
    }
}

// MARK: - The menu

/// On the page under the map: a chip per category, then its top 10. The menu swipes sideways
/// between them, and is as tall as the one on screen. VoiceOver hears only that one; the chips
/// change it.
struct ListsMenuPanel: View {
    /// The categories that show (`ListsShelves.shown`).
    let shelves: [ListShelf]
    let selected: ListShelfKind
    @Binding var picked: ListShelfKind?
    @ObservedObject var model: AppModel
    /// Your nights at each place, by its row's id.
    let histories: [String: ListPlaceHistory]
    var onOpenSpot: (ListShelfSpot) -> Void
    var onOpenAll: (ListShelfKind) -> Void
    /// The list is waiting for a place to re-rank.
    var pickingRerank: Bool = false
    var onStartRerank: () -> Void = {}
    var onCancelRerank: () -> Void = {}
    var onPickRerank: (ListShelfSpot) -> Void = { _ in }
    /// Another menu is on: how tall the panel was, and how tall it's going to be.
    var onSwitch: (_ old: CGFloat, _ new: CGFloat) -> Void = { _, _ in }
    /// Each menu's own height, once drawn.
    @State private var heights: [ListShelfKind: CGFloat] = [:]
    /// The chips over them, which wrap to more lines at large text.
    @State private var chipsHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The chips' and rows' distance from the cards' edge, so their words line up with the cards'.
    static let inset: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListsSpokenHeading(title: "Your top 10s")
            WrapHStack(spacing: 6) {
                ForEach(shelves) { shelf in
                    ListsCategoryChip(kind: shelf.kind, isOn: shelf.kind == selected) { pick(shelf.kind) }
                }
            }
            .padding(.horizontal, Self.inset)
            .background { ListsHeightProbe { chipsHeight = $0 } }
            menus
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: selected) { old, new in
            guard let was = heights[old], let now = heights[new] else { return }
            onSwitch(chipsHeight + was, chipsHeight + now)
        }
    }

    /// The menu on screen, for the sideways scroll. It can say there's none for a moment (a turn, a
    /// category gone), which would put the chips and pins back on the first one under another menu.
    private var paged: Binding<ListShelfKind?> {
        Binding(get: { picked }, set: { if let kind = $0 { picked = kind } })
    }

    private func pick(_ kind: ListShelfKind) {
        guard kind != selected else { return }
        FaceliftHaptics.play(.chip)
        withAnimation(reduceMotion ? nil : Facelift.Motion.quick) { picked = kind }
    }

    private var menus: some View {
        let height = heights[selected]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(shelves) { shelf in
                    ListsMenu(shelf: shelf, model: model, histories: histories, onOpenSpot: onOpenSpot,
                              onOpenAll: { onOpenAll(shelf.kind) },
                              pickingRerank: pickingRerank && shelf.kind == selected,
                              onStartRerank: onStartRerank, onCancelRerank: onCancelRerank,
                              onPickRerank: onPickRerank)
                        .padding(.horizontal, Self.inset)
                        .containerRelativeFrame(.horizontal)
                        .fixedSize(horizontal: false, vertical: true)
                        .background { ListsHeightProbe { heights[shelf.kind] = $0 } }
                        .frame(height: height, alignment: .top)
                        .accessibilityHidden(shelf.kind != selected)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        // Centered: the chips and pins change once the next menu is more than halfway in.
        .scrollPosition(id: paged, anchor: .center)
        .scrollDisabled(shelves.count < 2)
        .frame(height: height)
    }
}

/// Behind a view: says how tall it is, and again when that changes.
struct ListsHeightProbe: View {
    let onHeight: (CGFloat) -> Void

    init(_ onHeight: @escaping (CGFloat) -> Void) { self.onHeight = onHeight }

    var body: some View {
        GeometryReader { g in
            Color.clear
                .onAppear { onHeight(g.size.height) }
                .onChange(of: g.size.height) { _, now in onHeight(now) }
        }
        .accessibilityHidden(true)
    }
}

/// "bars": the pastel pill when it's the one on screen. Drawn 32 pt tall, with a 44 pt tap area.
struct ListsCategoryChip: View {
    let kind: ListShelfKind
    let isOn: Bool
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(kind.plural)
                .font(Theme.meta).fontWeight(.medium)
                .foregroundColor(isOn ? Facelift.Colors.ink : Theme.textSecondary)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background { FaceliftAccentGround(shape: Capsule(), on: isOn) }
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("lists.category.\(kind.rawValue)")
    }
}

/// One category's top 10, then "See all N" ("See list" when those are all of them). With nothing
/// ranked, an invitation and nothing to open.
struct ListsMenu: View {
    let shelf: ListShelf
    @ObservedObject var model: AppModel
    /// Your nights at each place, by its row's id.
    let histories: [String: ListPlaceHistory]
    var onOpenSpot: (ListShelfSpot) -> Void
    var onOpenAll: () -> Void
    /// Waiting for a place to re-rank. Rows then re-rank instead of opening the place.
    var pickingRerank: Bool = false
    var onStartRerank: () -> Void = {}
    var onCancelRerank: () -> Void = {}
    var onPickRerank: (ListShelfSpot) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if shelf.isEmpty {
                Text(shelf.kind.emptyLine)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceLG)
            } else if ListsShelves.offersRerank(on: shelf, db: model.db, rerankEnabled: model.rerankEnabled) {
                ListsRerankBar(picking: pickingRerank, onStart: onStartRerank, onCancel: onCancelRerank)
            }
            ForEach(shelf.topTen) { spot in
                let score = scoreText(spot)
                let history = histories[spot.venueId]?.line()
                Button(action: { tap(spot) }) {
                    ListsMenuRow(spot: spot, history: history, scoreText: score)
                }
                .buttonStyle(.pressResponse)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ListsShelves.spokenRow(spot, history: history, scoreText: score))
                .accessibilityHint(pickingRerank ? "Re-ranks this place" : "Opens the place")
                .accessibilityAddTraits(.isButton)
            }
            if let seeAll = shelf.seeAllLabel {
                Button(action: { FaceliftHaptics.play(.open); onOpenAll() }) {
                    Text(seeAll)
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressResponse)
                .accessibilityLabel("\(seeAll), \(shelf.countSpoken)")
                .accessibilityHint("Opens the full list")
                .accessibilityIdentifier("lists.seeAll")
                .padding(.bottom, Theme.spaceXS)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the row's score says: the number once stop scores unlock, Loved it / It was fine /
    /// Not great until then (as on Spots), or nothing for a spot with no score.
    private func scoreText(_ spot: ListShelfSpot) -> String? {
        let bucket = model.db.items[spot.venueId]?.bucket
        guard spot.score != nil || bucket != nil else { return nil }
        return ScorePillContent.stop(score: spot.score, bucket: bucket, scoresVisible: model.stopScoresVisible).text
    }

    private func tap(_ spot: ListShelfSpot) {
        FaceliftHaptics.play(.open)
        if pickingRerank { onPickRerank(spot) } else { onOpenSpot(spot) }
    }
}

/// Save to a list on a full-list row. Hidden while picking a place to re-rank, so a tap is the pick.
private struct ListsSaveToListMenu: ViewModifier {
    var enabled: Bool
    var onSave: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button(action: onSave) {
                    Label("Save to a list", systemImage: "text.badge.plus")
                }
            }
        } else {
            content
        }
    }
}

/// Visible Re-rank at the top of a Lists ranking. Tapping it asks which place; Cancel leaves the ranking as it was.
struct ListsRerankBar: View {
    var picking: Bool
    var onStart: () -> Void
    var onCancel: () -> Void

    var body: some View {
        if picking {
            HStack(alignment: .center, spacing: Theme.spaceMD) {
                Text("Tap a place to re-rank")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Cancel", action: onCancel)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .frame(minHeight: Theme.minTarget)
                    .accessibilityHint("Leaves the ranking as it is")
                    .accessibilityIdentifier("lists.rerank.cancel")
            }
            .padding(.top, Theme.spaceXS)
        } else {
            Button(action: onStart) {
                Text("Re-rank")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressResponse)
            .accessibilityHint("Pick a place to re-rank")
            .accessibilityIdentifier("lists.rerank")
        }
    }
}

/// A line of the menu: the rank, the name with its score at the trailing edge, and the
/// neighborhood and your nights there under it. The #1 is bigger, its rank on the pastel gradient. At accessibility sizes the score
/// goes under the name, so the name has the whole width.
struct ListsMenuRow: View {
    let spot: ListShelfSpot
    /// "3 nights, last Dec 18".
    var history: String? = nil
    let scoreText: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    static func stacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private var isTop: Bool { spot.rank == 1 }

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            ListsRank(number: spot.rank)
                // The disc stops growing before it takes the name's room.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            words
                .padding(.vertical, isTop ? Theme.spaceMD : Theme.spaceSM)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Facelift.Colors.line).frame(height: 1)
                }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            if Self.stacks(at: typeSize) {
                name.fixedSize(horizontal: false, vertical: true)
                area
                score
            } else {
                HStack(alignment: .lastTextBaseline, spacing: Theme.spaceMD) {
                    name.lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    score.lineLimit(1).fixedSize()
                }
                area
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var name: some View {
        Text(spot.name)
            .font(isTop ? Font.system(.title2, weight: .semibold) : Theme.body)
            .foregroundColor(Theme.text)
    }

    @ViewBuilder
    private var area: some View {
        let line = [spot.area, history].compactMap { $0 }.joined(separator: " \u{00B7} ")
        if !line.isEmpty {
            Text(line)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var score: some View {
        if let scoreText {
            Text(scoreText)
                .font(isTop ? Facelift.Fonts.mono(17, relativeTo: .body, medium: true)
                      : Facelift.Fonts.mono(13.5, relativeTo: .footnote))
                .foregroundColor(Theme.text)
        }
    }
}

/// A rank on its disc: the #1's bigger, in ink on the pastel gradient. Both take the same width, so
/// every name starts at the same place.
struct ListsRank: View {
    let number: Int
    @ScaledMetric(relativeTo: .caption) private var column: CGFloat = 38
    @ScaledMetric(relativeTo: .caption) private var small: CGFloat = 26

    var body: some View {
        let isTop = number == 1
        Text("\(number)")
            .scaledFont(size: isTop ? 19 : 12, weight: .bold)
            .foregroundColor(isTop ? Facelift.Colors.ink : Theme.text)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: isTop ? column : small, height: isTop ? column : small)
            .background { FaceliftAccentGround(shape: Circle(), on: isTop) }
            .frame(width: column)
    }
}

// MARK: - The map

/// The map at the top of the page, from one side of the screen to the other and up behind the status bar:
/// the top 10 on screen, numbered like the menu. Its foot fades into the page. Apple's Maps logo and Legal
/// link stay above the fade with nothing drawn over them (MapKit's terms keep them visible).
/// Folded it's still, and a tap anywhere but along the foot unfolds it; open, it pans and zooms and its
/// pins can be tapped.
struct ListsMapStage: View {
    /// The category on screen.
    let shelf: ListShelf
    let scene: ListsMapScene
    /// The part of the map between the status bar and the fade, which `scene` was framed in.
    let area: ListsMapArea
    let safeTop: CGFloat
    let isOpen: Bool
    /// The place whose pin was tapped.
    @Binding var pinnedId: String?
    var onToggle: () -> Void
    @State private var position: MapCameraPosition
    /// What the map shows once it's still.
    @State private var settled: ListsMapRegion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The map's foot, fading into the page.
    static let fade: CGFloat = 32
    /// Above the fade, where Apple's marks sit (their tops are 23 pt up): no pins, and nothing to tap there
    /// but Legal.
    static let marksHeight: CGFloat = 30

    /// Above the marks, where Open map is: no pins there either. Its words stop growing at the first
    /// accessibility size.
    static func buttonRow(at size: DynamicTypeSize) -> CGFloat { size.isAccessibilitySize ? 52 : 38 }

    /// What shows of a map this wide, on a page with `visible` points between the status bar and the nav.
    static func area(width: CGFloat, visible: CGFloat, isOpen: Bool, at size: DynamicTypeSize) -> ListsMapArea {
        let large = size.isAccessibilitySize
        return ListsMapArea(width: Double(width),
                            height: isOpen ? ListsMap.openHeight(visible: Double(visible), accessibilityText: large)
                                : ListsMap.stripHeight(accessibilityText: large),
                            marks: Double(marksHeight + buttonRow(at: size)))
    }

    init(shelf: ListShelf, scene: ListsMapScene, area: ListsMapArea, safeTop: CGFloat, isOpen: Bool,
         pinnedId: Binding<String?>, onToggle: @escaping () -> Void) {
        self.shelf = shelf
        self.scene = scene
        self.area = area
        self.safeTop = safeTop
        self.isOpen = isOpen
        _pinnedId = pinnedId
        self.onToggle = onToggle
        _position = State(initialValue: Self.camera(for: scene.region))
    }

    static func camera(for r: ListsMapRegion) -> MapCameraPosition {
        .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: r.centerLatitude, longitude: r.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta)))
    }

    var body: some View {
        map
            .safeAreaPadding(.bottom, Self.fade)
            .frame(height: safeTop + CGFloat(area.height) + Self.fade)
            .overlay(alignment: .top) {
                // Behind the clock and battery.
                shade(from: 0.75, to: 0).frame(height: safeTop + Theme.spaceLG)
            }
            .overlay(alignment: .bottom) { shade(from: 0, to: 1).frame(height: Self.fade) }
            .overlay {
                if !isOpen {
                    Button(action: onToggle) { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .padding(.bottom, Self.fade + Self.marksHeight)
                        // VoiceOver has the button.
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                ListsMapButton(isOpen: isOpen, onTap: onToggle)
                    .padding(.trailing, Theme.spaceMD)
                    // Its tap area ends just above Legal.
                    .padding(.bottom, Self.fade + Self.marksHeight - 6)
            }
    }

    private func shade(from: Double, to: Double) -> some View {
        LinearGradient(colors: [Theme.background.opacity(from), Theme.background.opacity(to)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// What the map shows when that isn't how `scene` framed it: moved by hand, or not quite what was
    /// asked for. The pins are kept apart for this.
    private var moved: ListsMapRegion? {
        guard let settled, abs(settled.longitudeDelta / scene.region.longitudeDelta - 1) > 0.03 else { return nil }
        return settled
    }

    private var map: some View {
        Map(position: $position, interactionModes: isOpen ? [.pan, .zoom] : []) {
            ForEach(ListsMap.drawnPins(scene.pins, in: area, shown: moved)) { pin in
                Annotation(pin.name, coordinate: CLLocationCoordinate2D(latitude: pin.latitude,
                                                                        longitude: pin.longitude)) {
                    if isOpen {
                        Button { tapped(pin) } label: {
                            ListsPin(number: pin.number, isSelected: pin.venueId == pinnedId)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(pin.accessibilityLabel)
                        .accessibilityHint("Shows when you were last there")
                        .accessibilityAddTraits(pin.venueId == pinnedId ? .isSelected : [])
                        .accessibilityIdentifier("lists.map.pin.\(pin.number)")
                    } else {
                        ListsPin(number: pin.number)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(pin.accessibilityLabel)
                    }
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { change in
            let r = change.region
            settled = ListsMapRegion(centerLatitude: r.center.latitude, centerLongitude: r.center.longitude,
                                     latitudeDelta: r.span.latitudeDelta, longitudeDelta: r.span.longitudeDelta)
        }
        .onChange(of: scene.region) { _, region in
            settled = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { position = Self.camera(for: region) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ListsMap.accessibilitySummary(shelf))
    }

    private func tapped(_ pin: ListsMapPin) {
        FaceliftHaptics.play(.chip)
        withAnimation(reduceMotion ? nil : Facelift.Motion.quick) { pinnedId = pin.venueId }
    }
}

/// "Open map" and "Close map", on the map's bottom corner. Drawn about 32 pt tall, with a 44 pt tap area.
struct ListsMapButton: View {
    let isOpen: Bool
    var onTap: () -> Void

    private var title: String { isOpen ? "Close map" : "Open map" }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.up" : "map").font(.caption.weight(.semibold))
                Text(title).font(Theme.meta).fontWeight(.semibold)
            }
            .foregroundColor(Theme.text)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Theme.surface))
            .overlay(Capsule().strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(title)
        .accessibilityIdentifier("lists.map.toggle")
    }
}

/// The line under the open map: the place whose pin was tapped, its rank and when you were last there. A
/// tap opens it. Until a pin is tapped, what tapping one does.
struct ListsPlaceLine: View {
    let spot: ListShelfSpot?
    let lastLine: String?
    var onOpen: (ListShelfSpot) -> Void

    var body: some View {
        Group {
            if let spot {
                Button(action: { FaceliftHaptics.play(.open); onOpen(spot) }) {
                    HStack(spacing: Theme.spaceMD) {
                        ListsRank(number: spot.rank).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(spot.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            if let lastLine, !lastLine.isEmpty {
                                Text(lastLine).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        ListsChevron()
                    }
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressResponse)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ListsShelves.spokenRow(spot, history: lastLine, scoreText: nil))
                .accessibilityHint("Opens the place")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("lists.map.place")
            } else {
                Text("Tap a pin to see when you were last there.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // As tall with a place as without: tapping a pin moves nothing under it.
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
    }
}

/// A numbered pin on the pastel gradient, the #1's a little bigger. Its outline is inside its size, so
/// it's drawn exactly as big as `ListsMap.pinGap` makes room for. The one tapped is bigger still.
struct ListsPin: View {
    let number: Int
    var isSelected = false

    private var side: CGFloat { CGFloat(ListsMap.pinSide(number)) }

    var body: some View {
        Text("\(number)")
            .font(.system(size: number == 1 ? 13 : 11, weight: .bold))
            .foregroundColor(Facelift.Colors.ink)
            .frame(width: side, height: side)
            .background { FaceliftAccentGround(shape: Circle()) }
            .overlay(Circle().strokeBorder(isSelected ? Theme.text : Theme.surface, lineWidth: 1.5))
            .scaleEffect(isSelected ? 1.4 : 1)
    }
}

// MARK: - A shelf's full list

/// Every place on one shelf, best first, as Spots rows. A row opens the place.
struct ListsShelfListView: View {
    let kind: ListShelfKind
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var openedPlace: PlaceRef? = nil
    /// Lists v2: the spot being saved to a list.
    @State private var saveSpot: Venue? = nil
    /// Waiting for a place to re-rank.
    @State private var pickingRerank = false
    /// The stop whose re-rank sheet is up.
    @State private var rerank: RerankTarget? = nil

    var body: some View {
        let shelf = ListsShelves.shelf(kind, db: model.db, scores: model.venueScores)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if shelf.isEmpty {
                        Text(kind.emptyLine)
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.spaceXL)
                    } else if ListsShelves.offersRerank(on: shelf, db: model.db, rerankEnabled: model.rerankEnabled) {
                        ListsRerankBar(picking: pickingRerank,
                                       onStart: { pickingRerank = true },
                                       onCancel: { pickingRerank = false })
                    }
                    ForEach(shelf.spots) { spot in
                        if let v = model.db.items[spot.venueId] {
                            SpotRow(index: spot.rank, v: v, ev: model.db.evenings[v.eveningId],
                                    score: spot.score, showScore: model.stopScoresVisible)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(spot, place: v.placeRef) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint(pickingRerank ? "Re-ranks this place" : "Opens the place")
                                .modifier(ListsSaveToListMenu(enabled: LaunchFlags.listsV2 && !pickingRerank,
                                                              onSave: { saveSpot = v }))
                        }
                    }
                }
                .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceXL)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
            .navigationDestination(item: $openedPlace) { PlacePageView(place: $0, model: model) }
            .sheet(item: $saveSpot) { v in
                SaveToListSheet(placeName: v.name, lat: v.latitude, lng: v.longitude,
                                isPresented: Binding(
                                    get: { saveSpot != nil }, set: { if !$0 { saveSpot = nil } }))
            }
            .sheet(item: $rerank, onDismiss: { pickingRerank = false }) { target in
                RerankView(target: target, model: model,
                           isPresented: Binding(
                            get: { rerank != nil },
                            set: { if !$0 { rerank = nil } }
                           ))
            }
        }
        .closesForRanking()
    }

    private func tap(_ spot: ListShelfSpot, place: PlaceRef) {
        FaceliftHaptics.play(.open)
        if pickingRerank {
            guard let id = ListsShelves.rerankStopId(for: spot, db: model.db, rerankEnabled: model.rerankEnabled) else { return }
            rerank = .stop(id)
        } else {
            openedPlace = place
        }
    }
}

// MARK: - Your lists (Lists v2, behind `LaunchFlags.listsV2`)

/// The person's own lists and what is on them. Private to them; the server enforces it.
@MainActor
final class UserListsModel: ObservableObject {
    @Published var lists: [SBUserList] = []
    @Published var items: [SBListItem] = []
    @Published var loaded = false
    @Published var loadError: String? = nil
    /// Saves on their way (`savingKey`), so a second tap can't send the same place twice.
    @Published var saving: Set<String> = []
    /// Screenshots: the lists handed in are all there is.
    var live = true
    /// Only the newest refresh's answer is kept: an older, slower one can't hide a list made since.
    private var refreshGeneration = 0
    /// Goes up when a change is saved: lists asked for before it don't have it, and used to undo
    /// it on screen.
    private var changes = 0

    /// Spinner, failure with Try again, or the lists (`UserLists.shown`).
    var shown: UserLists.Shown {
        UserLists.shown(loaded: loaded, loadError: loadError, listCount: lists.count)
    }
    var canEdit: Bool { UserLists.canEdit(loaded: loaded, loadError: loadError, listCount: lists.count) }

    func refresh() async {
        guard live else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let owner = SupabaseAPI.shared.userId
        // Last time's lists, until the server's are in.
        if !loaded, lists.isEmpty, let saved = OfflineCopies.load(SavedLists.self, .lists) {
            lists = saved.lists
            items = saved.items
        }
        // Asked again when a change was saved meanwhile; a few times at most.
        for _ in 0..<3 {
            let before = changes
            do {
                async let l = SupabaseAPI.shared.fetchUserLists()
                async let i = SupabaseAPI.shared.fetchUserListItems()
                let (newLists, newItems) = try await (l, i)
                guard generation == refreshGeneration else { return }
                guard before == changes else { continue }
                lists = newLists
                items = newItems
                OfflineCopies.save(SavedLists(lists: newLists, items: newItems), .lists, owner: owner)
                loadError = nil
            } catch {
                guard generation == refreshGeneration else { return }
                loadError = plainMessage(error, fallback: "Couldn't load your lists. Try again.")
            }
            break
        }
        loaded = true
    }

    /// The places on any of them, as `WeekPlace.key` names them.
    var placeKeys: Set<String> {
        Set(items.filter { UserLists.nightId($0.sourceNightId) == nil }.map { WeekPlace.key($0.placeName) })
    }

    var entries: [ListEntry] {
        items.map { ListEntry(listId: $0.listId, placeName: $0.placeName, sourceNightId: $0.sourceNightId) }
    }

    func items(in list: SBUserList) -> [SBListItem] { items.filter { $0.listId == list.id } }

    /// Makes a list. Returns the new list, or a short line to show.
    func create(_ raw: String) async -> (list: SBUserList?, message: String?) {
        switch UserLists.checkNewName(raw, existingNames: lists.map(\.name)) {
        case .ok(let name):
            do {
                let row = try await SupabaseAPI.shared.createUserList(name: name)
                changes += 1
                // A refresh that was out meanwhile may have brought it already.
                lists.removeAll { $0.id == row.id }
                lists.append(row)
                return (row, nil)
            } catch {
                // A list this phone didn't know about yet (the server's unique name index): reload.
                if (error as? SupabaseAPI.Err)?.isUniqueViolation == true {
                    await refresh()
                    // Usually this very list: an earlier try made it and only its reply was lost.
                    if let made = lists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                        return (made, nil)
                    }
                }
                return (nil, Self.message(for: error, savingTo: nil))
            }
        case let problem:
            return (nil, problem.message)
        }
    }

    /// Returns nil on success, or a short line to show.
    func delete(_ list: SBUserList) async -> String? {
        do {
            try await SupabaseAPI.shared.deleteUserList(id: list.id)
            changes += 1
            lists.removeAll { $0.id == list.id }
            items.removeAll { $0.listId == list.id }
            return nil
        } catch { return plainMessage(error, fallback: "Try again.") }
    }

    /// Puts a place on a list. Returns the line to show ("Saved to Next bar crawl").
    func save(placeName: String, placeId: String? = nil, lat: Double? = nil, lng: Double? = nil,
              sourceNightId: String? = nil, to list: SBUserList) async -> String {
        if UserLists.isOnList(list.id, placeName: placeName, sourceNightId: sourceNightId, entries: entries) {
            return UserLists.alreadyOnLine(listName: list.name)
        }
        guard UserLists.canAddItem(toListWith: items(in: list).count) else {
            return UserLists.fullLine
        }
        // A second tap while the first save is out: the first one answers. Another place can go
        // on the same list meanwhile.
        let key = Self.savingKey(listId: list.id, placeName: placeName, sourceNightId: sourceNightId)
        guard saving.insert(key).inserted else { return "Saving…" }
        defer { saving.remove(key) }
        do {
            let row = try await SupabaseAPI.shared.addToUserList(
                listId: list.id, placeName: placeName, placeId: placeId, lat: lat, lng: lng,
                sourceNightId: sourceNightId)
            changes += 1
            // A refresh that was out meanwhile may have brought it already: once, not twice.
            items.removeAll { $0.id == row.id }
            items.insert(row, at: 0)
            return UserLists.savedLine(listName: list.name)
        } catch {
            // Already there (saved earlier, or elsewhere): reload so this phone shows it.
            if (error as? SupabaseAPI.Err)?.isUniqueViolation == true { await refresh() }
            return Self.message(for: error, savingTo: list.name)
        }
    }

    static func savingKey(listId: String, placeName: String, sourceNightId: String?) -> String {
        "\(listId)|\(UserLists.nightId(sourceNightId) ?? UserLists.key(placeName))"
    }

    /// A refusal from one of the lists rules says which rule (already on it, full, 50 lists, same
    /// name); anything else is the usual plain line.
    private static func message(for error: Error, savingTo listName: String?) -> String {
        if case .http(_, let code, let serverMessage)? = error as? SupabaseAPI.Err,
           let line = UserLists.refusalLine(code: code, serverMessage: serverMessage, savingTo: listName) {
            return line
        }
        return plainMessage(error, fallback: "Try again.")
    }

    /// Returns nil on success, or a short line to show.
    func remove(_ item: SBListItem) async -> String? {
        do {
            try await SupabaseAPI.shared.removeFromUserList(itemId: item.id)
            changes += 1
            items.removeAll { $0.id == item.id }
            return nil
        } catch { return plainMessage(error, fallback: "Try again.") }
    }
}

/// The "your lists" card on the Lists tab: one row per list (its name, its count of places and
/// nights, and a line of what's on it), then "New list". While the lists load it holds a
/// spinner; a failed load is a row that tries again, never the "make your first list" invitation.
struct UserListsRows: View {
    @ObservedObject var model: UserListsModel
    /// A picture from a list, nil for an empty one.
    var picture: (SBUserList) -> ListPicture? = { _ in nil }
    var onOpen: (SBUserList) -> Void
    var onNew: () -> Void
    /// Places saved in Google or Apple Maps. Always there, whatever the lists are doing.
    var onImport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rows
            ListsRowDivider()
            row(icon: "map", title: MapsImportCopy.linkTitle, subtitle: MapsImportCopy.linkLine, action: onImport)
                .accessibilityIdentifier("lists.importMaps")
        }
            .listsRowsCard()
    }

    @ViewBuilder
    private var rows: some View {
        switch model.shown {
        case .loading:
            ScreenLoading(screen: .lists, compact: true)
        case .failed(let line):
            // Never the "make your first list" invitation when the lists just didn't load.
            row(icon: "arrow.clockwise", title: "Couldn't load your lists", subtitle: line,
                accessory: .nothing) {
                Task { await model.refresh() }
            }
        case .lists:
            ForEach(model.lists) { list in
                listRow(list)
                ListsRowDivider()
            }
            row(icon: "plus", title: "New list",
                subtitle: model.lists.isEmpty ? UserLists.emptyLine : "Add another", action: onNew)
        }
    }

    /// One list: "Next bar crawl", "3 places · 1 night", "Attaboy · Dante · Smalls · +1".
    private func listRow(_ list: SBUserList) -> some View {
        let items = model.items(in: list)
        let count = ListItems.countLine(sourceNightIds: items.map(\.sourceNightId))
        let preview = ListPreview.make(names: items.map(\.placeName), total: items.count)
        return row(icon: "list.bullet", picture: picture(list), title: list.name, subtitle: count,
                   preview: preview) { onOpen(list) }
    }

    private func row(icon: String, picture: ListPicture? = nil, title: String, subtitle: String, preview: ListPreview? = nil,
                     accessory: ListsRowAccessory = .chevron, action: @escaping () -> Void) -> some View {
        Button(action: { FaceliftHaptics.play(.open); action() }) {
            ListsCardRow(icon: icon, picture: picture, title: title, subtitle: subtitle, preview: preview?.line,
                         accessory: accessory)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityValue(preview?.spoken ?? "")
        .accessibilityAddTraits(.isButton)
        // Ignoring what's inside drops the button's own action too.
        .accessibilityAction { FaceliftHaptics.play(.open); action() }
    }
}

/// Name a new list: the form sheet's shape (a labeled field, one line of help, the button last).
/// Refusals are one calm line under the field.
struct NewListSheet: View {
    @ObservedObject var model: UserListsModel
    @Binding var isPresented: Bool
    /// The list was made: the caller closes this sheet and opens it.
    var onCreated: (SBUserList) -> Void
    @State private var name = ""
    @State private var message: String? = nil
    @State private var saving = false

    /// A name to send, and lists that are known (a check against lists that never loaded can't
    /// catch a duplicate name).
    private var canCreate: Bool {
        !saving && model.canEdit && !UserLists.cleanName(name).isEmpty
    }

    /// The refusal for what was typed, else why Create is off: the lists didn't load.
    private var shownMessage: String? {
        if let message { return message }
        if case .failed(let line) = model.shown { return line }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                form.padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("New list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            nameField
            PrimaryButton(title: ListsOverview.createTitle(saving: saving), disabled: !canCreate,
                          busy: saving) { create() }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: "Name")
            AppTextField(placeholder: "Next bar crawl", text: $name, label: "List name")
                .submitLabel(.done)
                .onSubmit { create() }
            helpLine
        }
    }

    /// The refusal takes the help's place, so the form never grows a third line.
    private var helpLine: some View {
        Text(shownMessage ?? ListsOverview.newListHelp)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func create() {
        guard canCreate else { return }
        FaceliftHaptics.answer()
        saving = true
        Task {
            let result = await model.create(name)
            saving = false
            if let list = result.list { onCreated(list) } else { message = result.message }
        }
    }
}

/// One list: its count, "+ Add places", its places and nights (swipe to remove), and Delete list.
struct UserListDetailView: View {
    @ObservedObject var library: AppModel
    @ObservedObject var model: UserListsModel
    let listId: String
    /// The person's own places, for "+ Add places".
    var places: [ListPlaceSection] = []
    @Binding var isPresented: Bool
    var wantToTry: WantToTryModel? = nil
    @ObservedObject var placeNights: PlaceNightsStore
    @ObservedObject private var blocks = BlockList.shared
    @State private var openedPlace: PlaceRef? = nil
    @State private var openedNight: OpenedNight? = nil
    @State private var adding = false
    @State private var message: String? = nil
    @State private var confirmDelete = false

    private var list: SBUserList? { model.lists.first { $0.id == listId } }

    var body: some View {
        NavigationStack {
            page
                .background(Theme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                    }
                }
        }
        .closesForRanking()
    }

    @ViewBuilder
    private var page: some View {
        if let list {
            listPage(list)
        } else {
            gone
        }
    }

    private func listPage(_ list: SBUserList) -> some View {
        let rows = model.items(in: list)
        let index = placeNights.index(for: library, blocked: blocks.ids)
        let places = rows.map(\.placeRef)
        let nightIds = rows.compactMap(\.sourceNightId)
        return List {
            if rows.isEmpty { emptyRow } else { countRow(rows) }
            addRow
            ForEach(rows) { item in itemRow(item, index) }
            messageRow
            Button("Delete list", role: .destructive) { confirmDelete = true }
                .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .task { await placeNights.refresh() }
        .signedPhotoReload(id: PlaceCoversKey(places: places, nightIds: nightIds, index: index)) {
            await placeNights.loadCovers(places: places, nightIds: nightIds, index: index)
        }
        .navigationDestination(item: $openedPlace) {
            PlacePageView(place: $0, model: library, wantToTry: wantToTry, lists: model, store: placeNights)
        }
        .nightSheet($openedNight, model: library)
        .sheet(isPresented: $adding) {
            AddPlacesToListSheet(model: model, listId: listId, places: self.places, isPresented: $adding)
        }
        .navigationTitle(list.name)
        .confirmationDialog("Delete \(list.name)?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete list", role: .destructive) { delete(list) }
        } message: { Text("The places on it stay wherever else you saved them.") }
    }

    private func delete(_ list: SBUserList) {
        FaceliftHaptics.answer(adds: false)
        Task {
            if let error = await model.delete(list) { message = error } else { isPresented = false }
        }
    }

    /// "3 places · 1 night", in the cards' mono.
    private func countRow(_ rows: [SBListItem]) -> some View {
        Text(ListItems.countLine(sourceNightIds: rows.map(\.sourceNightId)))
            .font(ListsType.count).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private var addRow: some View {
        PrimaryButton(title: ListAddPlaces.buttonTitle) { FaceliftHaptics.play(.open); adding = true }
            .buttonStyle(.plain)
            .accessibilityLabel(ListAddPlaces.title)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// The empty state's shape: a quiet symbol, then what to do.
    private var emptyRow: some View {
        VStack(spacing: Theme.spaceSM) {
            ScreenStateMark(screen: .lists)
            Text(ListsOverview.emptyListLine)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spaceLG)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// A place, which opens its page, or a whole night saved from the feed ("A whole night" under
    /// it), which opens that night.
    private func itemRow(_ item: SBListItem, _ index: PlaceIndex) -> some View {
        let kind = ListItemKind.of(sourceNightId: item.sourceNightId)
        return Button {
            FaceliftHaptics.play(.open)
            if let nightId = UserLists.nightId(item.sourceNightId) {
                openedNight = OpenedNight(id: nightId)
            } else {
                openedPlace = item.placeRef
            }
        } label: {
            HStack(spacing: Theme.spaceMD) {
                PlaceThumb(face: placeNights.face(of: item.placeRef, sourceNightId: item.sourceNightId, index: index,
                                                  blocked: blocks.ids), isNight: kind == .night, tile: 56)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
                itemWords(item, caption: kind.caption ?? index.filled(item.placeRef).area)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: Theme.minTarget, alignment: .leading)
        .accessibilityLabel(kind.spoken(name: item.placeName))
        .accessibilityHint(kind == .night ? "Opens the night" : "Opens the place")
        .swipeActions {
            Button(role: .destructive) {
                FaceliftHaptics.answer(adds: false)
                Task { message = await model.remove(item) }
            } label: { Text("Remove") }
        }
    }

    private func itemWords(_ item: SBListItem, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.placeName)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let caption {
                Text(caption)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private var messageRow: some View {
        if let message {
            Text(message)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .listRowBackground(Color.clear)
        }
    }

    private var gone: some View {
        Text(ListsOverview.goneLine)
            .font(Theme.body).foregroundColor(Theme.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "+ Add places" on a list: the person's own places (`ListAddPlaces`), each with a one-tap
/// add that turns into a tick (tap again to take it off), a search over them, and a typed name
/// for a place they haven't logged or saved. Saves and removes go through `UserListsModel`.
struct AddPlacesToListSheet: View {
    @ObservedObject var model: UserListsModel
    let listId: String
    let places: [ListPlaceSection]
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var message: String? = nil
    /// Places with an add or remove on its way.
    @State private var busy: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                if let message {
                    Text(message)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
                results
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: ListAddPlaces.searchPrompt)
            .autocorrectionDisabled()
            .navigationTitle(ListAddPlaces.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
    }

    private var offered: [ListPlaceSection] {
        ListAddPlaces.includingOnList(places, listId: listId, entries: model.entries)
    }

    @ViewBuilder
    private var results: some View {
        let shown = ListAddPlaces.filter(offered, query: query)
        if let new = ListAddPlaces.typedPlace(query, in: offered) {
            Section { row(new, title: ListAddPlaces.typedTitle(new.name)) }
        } else if shown.isEmpty {
            Text(ListAddPlaces.emptyLine)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .listRowBackground(Color.clear)
        }
        ForEach(shown) { section in
            Section {
                ForEach(section.places) { place in row(place, title: place.name) }
            } header: {
                Text(section.title).foregroundColor(Theme.textSecondary)
            }
        }
    }

    private func row(_ place: ListPlaceCandidate, title: String) -> some View {
        let added = ListAddPlaces.isAdded(place, to: listId, entries: model.entries)
        return Button {
            FaceliftHaptics.answer(adds: !added)
            toggle(place)
        } label: {
            HStack(spacing: Theme.spaceMD) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let area = place.area {
                        Text(area).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if busy.contains(place.id) {
                    ProgressView()
                } else {
                    Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3).foregroundColor(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy.contains(place.id))
        .accessibilityValue(added ? "On this list" : "")
        .accessibilityHint(ListAddPlaces.hint(added: added))
    }

    private func toggle(_ place: ListPlaceCandidate) {
        guard let list = model.lists.first(where: { $0.id == listId }) else {
            message = ListsOverview.goneLine
            return
        }
        guard busy.insert(place.id).inserted else { return }
        message = nil
        Task {
            defer { busy.remove(place.id) }
            let on = model.items(in: list).filter {
                ListAddPlaces.isSamePlace(place, itemName: $0.placeName, sourceNightId: $0.sourceNightId)
            }
            if on.isEmpty {
                let line = await model.save(placeName: place.name, placeId: place.placeId,
                                            lat: place.latitude, lng: place.longitude, to: list)
                // The tick says it saved; anything else gets its line.
                if line != UserLists.savedLine(listName: list.name) { message = line }
            } else {
                for item in on {
                    if let error = await model.remove(item) { message = error }
                }
            }
        }
    }
}

/// Opens the Save sheet from a bookmark that isn't on the place's own page.
struct SaveSheetHost: ViewModifier {
    @Binding var place: PlaceRef?
    let lists: UserListsModel
    let onClose: () -> Void

    func body(content: Content) -> some View {
        content.sheet(item: $place, onDismiss: onClose) { shown in
            SaveToListSheet(placeName: shown.name, placeId: shown.placeId, lat: shown.latitude, lng: shown.longitude,
                            isPresented: Binding(get: { place != nil }, set: { if !$0 { place = nil } }), lists: lists)
        }
    }
}

/// Save, the same from every screen that shows a place: your lists, then a new one, with Want to try
/// first for a place that's already on it. A tap saves (a tick, and the haptic); another takes it off. A screen that already has
/// the lists passes its own, so what changes here shows there at once.
struct SaveToListSheet: View {
    let placeName: String
    let placeId: String?
    let lat: Double?
    let lng: Double?
    let sourceNightId: String?
    @Binding var isPresented: Bool
    @StateObject private var model: UserListsModel
    @StateObject private var wantToTry: WantToTryModel
    @State private var newName = ""
    @State private var message: String? = nil
    /// What didn't work, in place of `message`.
    @State private var failure: String? = nil
    /// One save or create at a time: a double tap used to send two inserts, and the server's
    /// refusal of the second replaced "Saved to X" with an error though the place had saved.
    @State private var saving = false

    @MainActor
    init(placeName: String, placeId: String? = nil, lat: Double? = nil, lng: Double? = nil,
         sourceNightId: String? = nil, isPresented: Binding<Bool>, lists: UserListsModel? = nil,
         wantToTry: WantToTryModel? = nil) {
        self.placeName = placeName
        self.placeId = placeId
        self.lat = lat
        self.lng = lng
        self.sourceNightId = sourceNightId
        _isPresented = isPresented
        _model = StateObject(wrappedValue: lists ?? UserListsModel())
        _wantToTry = StateObject(wrappedValue: wantToTry ?? WantToTryModel())
    }

    private var place: PlaceRef { PlaceRef(name: placeName, placeId: placeId, latitude: lat, longitude: lng) }

    /// The open Want to try row for this place or night.
    private var savedRow: SBWantToTry? {
        wantToTry.items.first { row in
            guard !row.isDone else { return false }
            if let night = UserLists.nightId(sourceNightId) { return row.sourceNightId == night }
            return UserLists.nightId(row.sourceNightId) == nil && PlaceMatch.same(place, row.placeRef)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let savedRow { saveRow(PlacePage.wantToTry, isOn: true) { takeOffWantToTry(savedRow) } }
                listRows
                HStack {
                    TextField("New list", text: $newName).font(Theme.body)
                        .submitLabel(.done).onSubmit { makeList() }
                    Button("Create") { makeList() }
                        .foregroundColor(Theme.accent)
                        .disabled(saving || !model.canEdit || UserLists.cleanName(newName).isEmpty)
                }
                if let line = failure ?? message {
                    Text(line).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Save")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
            .task { await model.refresh() }
            .task { await wantToTry.refresh() }
        }
        .presentationDetents([.medium, .large])
        .failureHaptic(failure)
    }

    @ViewBuilder
    private var listRows: some View {
        let onIds = UserLists.listIds(containing: placeName, sourceNightId: sourceNightId, entries: model.entries)
        switch model.shown {
        case .loading:
            ScreenLoading(screen: .lists, compact: true)
        case .failed(let line):
            Button {
                Task { await model.refresh() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't load your lists").font(Theme.body).foregroundColor(Theme.text)
                    Text(line).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                .frame(minHeight: Theme.minTarget)
            }
        case .lists:
            EmptyView()
        }
        ForEach(model.lists) { list in
            saveRow(list.name, isOn: onIds.contains(list.id)) { toggle(list) }
        }
    }

    private func saveRow(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if !saving { FaceliftHaptics.answer(adds: !isOn) }
            action()
        } label: {
            HStack {
                Text(name).font(Theme.body).foregroundColor(Theme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").foregroundColor(Theme.accent).accessibilityHidden(true)
                }
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(ListAddPlaces.hint(added: isOn))
    }

    /// Runs one save at a time, with the last line cleared.
    private func run(_ work: @escaping @MainActor () async -> Void) {
        guard !saving else { return }
        saving = true
        message = nil
        failure = nil
        Task { @MainActor in
            await work()
            saving = false
        }
    }

    private func takeOffWantToTry(_ row: SBWantToTry) {
        run {
            // Taking it off here would lose what was written on it.
            guard (row.note ?? "").isEmpty else {
                message = PlacePage.hasNoteLine
                return
            }
            if let error = await wantToTry.delete(row) { failure = "Couldn't take it off. \(error)" }
        }
    }

    private func toggle(_ list: SBUserList) {
        run {
            let on = model.items(in: list).first { item in
                UserLists.isOnList(list.id, placeName: placeName, sourceNightId: sourceNightId,
                                   entries: [ListEntry(listId: item.listId, placeName: item.placeName,
                                                       sourceNightId: item.sourceNightId)])
            }
            if let on {
                if let error = await model.remove(on) { failure = "Couldn't take it off. \(error)" }
            } else {
                await save(to: list)
            }
        }
    }

    private func save(to list: SBUserList) async {
        let line = await model.save(placeName: placeName, placeId: placeId, lat: lat, lng: lng,
                                    sourceNightId: sourceNightId, to: list)
        if line == UserLists.savedLine(listName: list.name) { saved(to: list.name) } else { failure = line }
    }

    private func saved(to name: String) {
        message = UserLists.savedLine(listName: name)
    }

    private func makeList() {
        guard model.canEdit, !UserLists.cleanName(newName).isEmpty else { return }
        if !saving { FaceliftHaptics.answer() }
        run {
            let result = await model.create(newName)
            if let list = result.list {
                newName = ""
                await save(to: list)
            } else {
                failure = result.message
            }
        }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Debug builds only: the Lists tab for PR screenshots, opened with `-LoreShotScreen <name>`
/// like the rest of `ScreenshotHarness`. Made-up nights at real places, no network calls.
/// - `lists`: the map with the top bars' pins, their menu, Want to try's pictures and a list.
/// - `lists-dark`: the same in dark mode.
/// - `lists-map`: the map folded out, with a pin tapped (and `-dark`).
/// - `lists-all`: Top bars' full list, open over it.
/// - `lists-want-to-try`: the whole Want to try list (and `-dark`).
/// - `lists-empty`: a new account: one warm empty menu, no map, no count on Want to try.
/// - `lists-bars-only`: only bars ranked so far: one chip, then "No restaurants or clubs yet".
/// - `lists-ten-dark`: twelve bars ranked: all ten rows and pins, then "See all 12".
/// - `lists-detail-empty-dark`: a new list's page, with "+ Add places".
/// - `lists-detail-dark`: the same list with places on it.
/// - `lists-add-places-dark`: the picker, with those places ticked.
/// - `lists-rerank-dark`: Lists in dark mode, with Re-rank at the top of the list.
/// - `lists-rerank-pick-dark`: after Re-rank, waiting for a place, with Cancel.
enum ListsShots {
    static let screens = ["lists", "lists-dark", "lists-all", "lists-empty", "lists-bars-only", "lists-ten-dark",
                          "lists-map", "lists-map-dark", "lists-rerank-dark", "lists-rerank-pick-dark"]
        + detailScreens + wantToTryScreens
    static let wantToTryScreens = ["lists-want-to-try", "lists-want-to-try-dark"]
    static let detailScreens = ["lists-detail-empty-dark", "lists-detail-dark", "lists-add-places-dark"]

    static let listId = "shot-list"

    /// One made-up list, holding `places` of the fixture's bars.
    @MainActor
    static func userLists(places: [String]) -> UserListsModel {
        let model = UserListsModel()
        model.lists = [SBUserList(id: listId, userId: "shot", name: "Next bar crawl",
                                  createdAt: "2026-12-17T10:00:00Z")]
        model.items = places.enumerated().map { i, name in
            SBListItem(id: "shot-item-\(i)", listId: listId, userId: "shot", placeName: name, placeId: nil,
                       lat: nil, lng: nil, sourceNightId: nil, createdAt: "2026-12-17T10:00:00Z")
        }
        model.loaded = true
        model.live = false
        return model
    }

    @MainActor
    static func noLists() -> UserListsModel {
        let model = userLists(places: [])
        model.lists = []
        return model
    }

    /// Ten ranked stops (so stop scores show) on three nights.
    static var database: AppDatabase {
        var db = emptyDatabase()
        let nights: [(String, String, String)] = [
            ("ln1", "WV Holiday Bar Crawl", "2026-12-12"),
            ("ln2", "Friday in the Village", "2026-12-04"),
            ("ln3", "Late one at Le Bain", "2026-11-28"),
        ]
        for (id, title, date) in nights {
            db.evenings[id] = Evening(id: id, title: title, person: "Sam", date: date, stopIds: [])
        }
        typealias Spot = (id: String, name: String, cat: Category, night: String, bucket: Bucket,
                          subtype: String, area: String, lat: Double, lng: Double)
        let spots: [Spot] = [
            ("ls1", "Bar Pisellino", .drinks, "ln1", .loved, "Wine bar", "West Village", 40.7323, -74.0036),
            ("ls2", "Employees Only", .drinks, "ln1", .loved, "Cocktail bar", "West Village", 40.7337, -74.0060),
            ("ls3", "Attaboy", .drinks, "ln2", .loved, "Cocktail bar", "Lower East Side", 40.7193, -73.9897),
            ("ls4", "Dante", .drinks, "ln2", .loved, "Cocktail bar", "Greenwich Village", 40.7305, -74.0021),
            ("ls5", "Double Chicken Please", .drinks, "ln2", .fine, "Cocktail bar", "Lower East Side", 40.7197, -73.9888),
            ("ls6", "Via Carota", .dinner, "ln1", .loved, "Italian", "West Village", 40.7333, -74.0037),
            ("ls7", "Lilia", .dinner, "ln2", .loved, "Italian", "Williamsburg", 40.7177, -73.9525),
            ("ls8", "L'Artusi", .dinner, "ln3", .fine, "Italian", "West Village", 40.7337, -74.0050),
            ("ls9", "Le Bain", .club, "ln3", .loved, "Rooftop club", "Meatpacking", 40.7408, -74.0078),
            ("ls10", "Nebula", .club, "ln3", .fine, "Nightclub", "Midtown", 40.7546, -73.9879),
        ]
        for s in spots {
            db.items[s.id] = Venue(id: s.id, name: s.name, category: s.cat, eveningId: s.night,
                                   bucket: s.bucket, subtype: s.subtype, area: s.area, price: 3,
                                   latitude: s.lat, longitude: s.lng)
            db.evenings[s.night]?.stopIds.append(s.id)
            db.catRanks[s.cat, default: []].append(s.id)
        }
        // Two of the bars again on an earlier night, so a place has more than one.
        db.evenings["ln4"] = Evening(id: "ln4", title: "Dante, then Pisellino", person: "Sam", date: "2026-11-14", stopIds: [])
        for (id, first) in [("ls11", "ls4"), ("ls12", "ls1")] {
            guard let spot = db.items[first] else { continue }
            db.items[id] = Venue(id: id, name: spot.name, category: .drinks, eveningId: "ln4", bucket: .loved,
                                 subtype: spot.subtype, area: spot.area, price: 3,
                                 latitude: spot.latitude, longitude: spot.longitude)
            db.evenings["ln4"]?.stopIds.append(id)
        }
        db.eveningRank = nights.map { $0.0 }
        db.eveningBucket = ["ln1": .loved, "ln2": .loved, "ln3": .fine]
        return db
    }

    /// The same with seven more bars, for a menu longer than its ten rows.
    static var fullDatabase: AppDatabase {
        var db = database
        let more: [(name: String, area: String, lat: Double, lng: Double)] = [
            ("Death & Co", "East Village", 40.7259, -73.9846), ("Please Don't Tell", "East Village", 40.7271, -73.9837),
            ("Mace", "Greenwich Village", 40.7326, -73.9985), ("The Dead Rabbit", "Financial District", 40.7033, -74.0110),
            ("Amor y Amargo", "East Village", 40.7255, -73.9846), ("Westlight", "Williamsburg", 40.7223, -73.9569),
            ("Union Pool", "Williamsburg", 40.7149, -73.9514),
        ]
        for (i, bar) in more.enumerated() {
            let id = "ls-more-\(i)"
            db.items[id] = Venue(id: id, name: bar.name, category: .drinks, eveningId: "ln3", bucket: .fine,
                                 subtype: "Cocktail bar", area: bar.area, price: 3, latitude: bar.lat, longitude: bar.lng)
            db.evenings["ln3"]?.stopIds.append(id)
            db.catRanks[.drinks, default: []].append(id)
        }
        return db
    }
}

struct ListsShotScreen: View {
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var store: PlaceNightsStore
    @StateObject private var saved: WantToTryModel
    @StateObject private var lists: UserListsModel

    @MainActor
    init(name: String) {
        self.name = name
        let isEmpty = name == "lists-empty"
        let model = AppModel()
        var db = isEmpty ? emptyDatabase()
            : name == "lists-ten-dark" ? ListsShots.fullDatabase : ListsShots.database
        if name == "lists-bars-only" {
            db.catRanks[.dinner] = []
            db.catRanks[.club] = []
        }
        model.db = db
        _model = StateObject(wrappedValue: model)
        _store = StateObject(wrappedValue: PlaceShots.store(friends: !isEmpty))
        _saved = StateObject(wrappedValue: PlaceShots.saved(isEmpty ? [] : PlaceShots.savedRows))
        _lists = StateObject(wrappedValue: isEmpty ? ListsShots.noLists()
                             : ListsShots.userLists(places: ["Attaboy", "Dante", "Bar Pisellino"]))
    }

    var body: some View {
        if ListsShots.detailScreens.contains(name) {
            ListsDetailShot(name: name)
        } else if ListsShots.wantToTryScreens.contains(name) {
            WantToTryView(library: model, isPresented: .constant(true), saved: saved, lists: lists, placeNights: store)
                .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
                .onAppear { model.db = ListsShots.database }
        } else {
            tab
        }
    }

    private var tab: some View {
        ListsHomeView(model: model, openOnAppear: name == "lists-all" ? .bars : nil,
                      opensMap: name.hasPrefix("lists-map"), pinned: name.hasPrefix("lists-map") ? "ls2" : nil,
                      saved: saved, userLists: lists, placeNights: store,
                      rerankPickOnAppear: name == "lists-rerank-pick-dark")
            // An inset, as in RootView: the page runs under the nav's fade.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TabBarView(tab: .lists, onTab: { _ in }, onAdd: {}, profileV2: true)
            }
        .modifier(TabSkyHost(following: 5))
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .onAppear {
            var db = name == "lists-empty" ? emptyDatabase()
                : name == "lists-ten-dark" ? ListsShots.fullDatabase : ListsShots.database
            if name == "lists-bars-only" {
                db.catRanks[.dinner] = []
                db.catRanks[.club] = []
            }
            model.db = db
        }
    }
}

/// A list's page or its picker, drawn on its own from made-up rows.
private struct ListsDetailShot: View {
    let name: String
    @StateObject private var library = AppModel()
    @StateObject private var store = PlaceShots.store()
    @StateObject private var lists: UserListsModel

    init(name: String) {
        self.name = name
        let places = name == "lists-detail-empty-dark" ? [] : ["Bar Pisellino", "Attaboy"]
        _lists = StateObject(wrappedValue: ListsShots.userLists(places: places))
    }

    private var places: [ListPlaceSection] {
        ListAddPlaces.sections(db: ListsShots.database, scores: [:], saved: [ListSavedPlace(name: "Smalls")])
    }

    var body: some View {
        Group {
            if name == "lists-add-places-dark" {
                AddPlacesToListSheet(model: lists, listId: ListsShots.listId, places: places,
                                     isPresented: .constant(true))
            } else {
                UserListDetailView(library: library, model: lists, listId: ListsShots.listId, places: places,
                                   isPresented: .constant(true), placeNights: store)
            }
        }
        .onAppear { library.db = ListsShots.database }
        .preferredColorScheme(.dark)
    }
}
#endif
