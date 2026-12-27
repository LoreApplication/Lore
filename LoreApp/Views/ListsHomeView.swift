import SwiftUI
import MapKit
import LoreCore

// Profile v2's Lists tab (behind `LaunchFlags.profileV2`), layout A "Shelves" with a small map
// (mockup ListsA.dc.html, Noah's pick on Dec 16), in the Launch 1.1 revamp's option A look: the
// big lowercase title, mono section labels and one kind of card, 6 pt from the screen's edge.
// - "saved" first: the Want to try card, its newest places as pictures. A picture opens its place;
//   the card's title opens the whole list.
// - "lists" and a + (New list), then a small map strip of the shelf in view: its top 10 as
//   numbered pins. A glance, not a browser: no panning, no search, no sheet. Apple's Maps logo
//   and Legal link stay in its bottom corners (nothing is drawn over them). It hides when no
//   ranked spot has a location.
// - "your top 10s": a shelf each for bars, restaurants and clubs (the Drinks, Dinner and Club
//   rankings): a count, the top 3 and "See all N", which opens the whole list; each row there
//   opens the place page (PlacePageView.swift).
// - "your lists" (Lists v2): one card of the person's own lists, each with a picture from it, its
//   count of places and nights and a line of what's on it, then New list.
// Left out on purpose: "From friends" (friends' rankings aren't loaded anywhere without new
// server work) and anything sponsored.
// The pure parts (shelves, order, pins, framing, copy) are LoreCore's `ListsShelves` and
// `ListsMap` (ListsShelvesTests); the card states, previews and counts are ListsRevamp.swift
// (ListsRevampTests).

struct ListsHomeView: View {
    @ObservedObject var model: AppModel
    /// "Log a night" while every shelf is empty.
    var onLogLastNight: () -> Void = {}
    /// Screenshots only: a shelf's full list, opened on appear.
    var openOnAppear: ListShelfKind? = nil

    @StateObject private var saved: WantToTryModel
    /// Lists v2 (`LaunchFlags.listsV2`): the person's own lists.
    @StateObject private var userLists: UserListsModel
    /// The nights and photos at each place.
    @ObservedObject private var placeNights: PlaceNightsStore
    @ObservedObject private var blocks = BlockList.shared
    /// The shelf scrolled into view; the map strip follows it.
    @State private var shelfInView: ListShelfKind? = nil
    @State private var sheet: ListsSheet? = nil
    /// A list just made in New list, opened once that sheet has gone.
    @State private var madeListId: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum ListsSheet: Identifiable {
        case shelf(ListShelfKind)
        case wantToTry
        case newList
        case userList(String)
        case place(PlaceRef)
        case night(String)
        var id: String {
            switch self {
            case .shelf(let kind): return "shelf-\(kind.rawValue)"
            case .wantToTry: return "want-to-try"
            case .newList: return "new-list"
            case .userList(let listId): return "list-\(listId)"
            case .place(let place): return "place-\(place.id)"
            case .night(let nightId): return "night-\(nightId)"
            }
        }
    }

    /// `saved`, `userLists` and `placeNights` are for tests and screenshots.
    @MainActor
    init(model: AppModel, onLogLastNight: @escaping () -> Void = {}, openOnAppear: ListShelfKind? = nil,
         saved: WantToTryModel? = nil, userLists: UserListsModel? = nil, placeNights: PlaceNightsStore? = nil) {
        _model = ObservedObject(wrappedValue: model)
        self.onLogLastNight = onLogLastNight
        self.openOnAppear = openOnAppear
        _saved = StateObject(wrappedValue: saved ?? WantToTryModel())
        _userLists = StateObject(wrappedValue: userLists ?? UserListsModel())
        _placeNights = ObservedObject(wrappedValue: placeNights ?? PlaceNightsStore.shared)
    }

    /// Cards side by side in a row that scrolls, or one under the other at accessibility sizes,
    /// where a 230 pt card holds a word per line.
    static func shelvesStack(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// Layout spruce-up 2: every card on the tab reaches 6 pt from the screen's edge.
    static let cardEdge = CGFloat(SpruceCard.screenEdge)

    /// What the Want to try card knows: loading, failed, empty or its open count. Places already
    /// loaded stay up through a later failed refresh (`ListsSavedState`).
    private var savedState: ListsSavedState {
        let open = saved.items.filter { !$0.isDone }.count
        return ListsSavedState.make(loaded: saved.loaded, failed: saved.loadError != nil,
                                    openCount: open, knownCount: saved.items.count)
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
        let shelves = ListsShelves.shelves(db: model.db, scores: model.venueScores)
        let index = placeIndex()
        let listItems = userLists.lists.flatMap { pictured($0) }
        let places = savedShown.map(\.placeRef) + listItems.map(\.placeRef)
        let nightIds = (savedShown.map(\.sourceNightId) + listItems.map(\.sourceNightId)).compactMap { $0 }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                header
                FirstTipSlot(.lists).padding(.horizontal, Self.cardEdge)
                savedSection(index)
                mapStrip(shelves)
                topTensSection(shelves)
                if LaunchFlags.listsV2 { userListsSection(index) }
            }
            .padding(.bottom, 90)
        }
        .background { TabSkyGround(tab: .lists) }
        .task { await saved.refresh() }
        .task { if LaunchFlags.listsV2 { await userLists.refresh() } }
        .task { await placeNights.refresh() }
        .signedPhotoReload(id: PlaceCoversKey(places: places, nightIds: nightIds, index: index)) {
            await placeNights.loadCovers(places: places, nightIds: nightIds, index: index)
        }
        .onAppear {
            if let openOnAppear { sheet = .shelf(openOnAppear) }
        }
        .sheet(item: $sheet, onDismiss: afterSheet) { shown in
            sheetContent(shown)
        }
    }

    // MARK: Header and map

    /// Layout spruce-up 1: the big lowercase title. No + beside it: "New list" is a row under your
    /// lists, in words, and the one + on the screen logs a night.
    private var header: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            SpruceScreenTitle(title: "Lists")
                .layoutPriority(1)
                // Leaving Lists lets its cards rise in again next time.
                .riseInScope("lists")
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.pageEdge).padding(.trailing, 16).padding(.top, Theme.spaceSM)
    }

    @ViewBuilder
    private func mapStrip(_ shelves: [ListShelf]) -> some View {
        if let mapShelf = ListsMap.shelfForMap(shelves, preferred: shelfInView) {
            ListsMapStrip(shelf: mapShelf) { sheet = .shelf(mapShelf.kind) }
                .padding(.horizontal, Self.cardEdge)
        }
    }

    // MARK: Sections

    /// The facelift's section label (`.sec .lbl`): DM Mono 13, lowercase, `text2`, with an
    /// optional count at the trailing edge. It lines up with the big title.
    private func sectionTitle(_ text: String, trailing: String? = nil) -> some View {
        FaceliftSectionLabel(title: text, trailing: trailing, onSky: true)
            .padding(.horizontal, Theme.pageEdge)
    }

    private func topTensSection(_ shelves: [ListShelf]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            sectionTitle("Your top 10s")
            // A shelf shows once it has a ranked place; the empty ones fold into one line.
            shelvesRow(ListsShelves.shown(shelves))
            foldedLine(shelves)
            logLastNight(shelves)
        }
    }

    @ViewBuilder
    private func foldedLine(_ shelves: [ListShelf]) -> some View {
        if let folded = ListsShelves.foldedLine(shelves) {
            Text(folded)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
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
        return VStack(alignment: .leading, spacing: Theme.spaceMD) {
            sectionTitle("Saved")
            ListsSavedCard(state: savedState, tiles: tiles, onOpen: { sheet = .wantToTry }, onOpenTile: openSaved)
                .padding(.horizontal, Self.cardEdge)
        }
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
                          onNew: { sheet = .newList })
                .padding(.horizontal, Self.cardEdge)
        }
    }

    @ViewBuilder
    private func shelvesRow(_ shelves: [ListShelf]) -> some View {
        // One shelf takes the row's width: as a 230 pt card it left a gap with nothing to scroll to.
        if Self.shelvesStack(at: typeSize) || shelves.count == 1 {
            VStack(spacing: Theme.spaceMD) {
                ForEach(shelves) { shelf in
                    card(shelf, width: nil)
                        .riseIn(shelves.firstIndex { $0.id == shelf.id } ?? 0, scope: "lists")
                }
            }
            .padding(.horizontal, Self.cardEdge)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(shelves) { shelf in
                        // `.shelf`: 262 pt wide.
                        card(shelf, width: 262)
                            .riseIn(shelves.firstIndex { $0.id == shelf.id } ?? 0, scope: "lists")
                    }
                }
                .scrollTargetLayout()
                .fixedSize(horizontal: false, vertical: true)
            }
            .contentMargins(.horizontal, Self.cardEdge, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $shelfInView, anchor: .leading)
        }
    }

    private func card(_ shelf: ListShelf, width: CGFloat?) -> some View {
        ListShelfCard(shelf: shelf, model: model, onOpen: { sheet = .shelf(shelf.kind) })
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
            .id(shelf.kind)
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

// MARK: - Card pieces

/// The type on the Lists cards' rows: a list's name in the card serif, its count in mono.
enum ListsType {
    static let rowTitle = Facelift.Fonts.card(17, relativeTo: .body)
    static let count = Facelift.Fonts.mono(12.5, relativeTo: .caption)
}

/// What sits at a card row's trailing edge.
enum ListsRowAccessory: Equatable {
    case nothing
    case chevron
    /// A count in mono before the chevron ("18").
    case count(String)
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
            PlaceThumb(face: picture.face, isNight: picture.isNight)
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
            chevron
        case .count(let text):
            HStack(spacing: 6) {
                Text(text)
                    .font(ListsType.count).foregroundColor(Theme.textSecondary)
                    .lineLimit(1).fixedSize()
                chevron
            }
        case .spinner:
            ProgressView()
        }
    }

    private var chevron: some View {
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
    /// The ground of a Lists card that holds rows: the facelift card at the shelf cards' radius,
    /// its rows 16 pt in.
    func listsRowsCard() -> some View {
        self
            .padding(.horizontal, 16).padding(.vertical, Theme.spaceSM)
            .frame(maxWidth: .infinity, alignment: .leading)
            .faceliftCard(radius: ListShelfCard.radius)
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

/// The "saved" card: Want to try, its count, and the newest places on it as pictures in a row that
/// scrolls (one under the other at accessibility sizes). The title opens Want to try; a picture
/// opens its place. While the count loads it shows a spinner (never "Places you want to go"
/// to someone who has saved some); a failed load says so and what to do.
struct ListsSavedCard: View {
    let state: ListsSavedState
    let tiles: [ListsSavedTile]
    var onOpen: () -> Void
    var onOpenTile: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Pictures on the card. The title opens the rest.
    static let shownCount = 8
    /// At accessibility sizes each is a row, so fewer.
    static let stackedCount = 3
    static let tileSize = CGSize(width: 124, height: 140)

    static func stacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The same as a shelf card: a light tap as it opens, and it dips under a finger.
            Button(action: { FaceliftHaptics.play(.open); onOpen() }) {
                ListsCardRow(icon: "bookmark", title: "Want to try", subtitle: state.subtitle, accessory: accessory)
            }
            .buttonStyle(.pressResponse)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ListsSaved.wantToTrySpoken(state.count))
            .accessibilityHint(state.subtitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("lists.wantToTry")
            if !tiles.isEmpty { pictures }
        }
        .listsRowsCard()
    }

    private var accessory: ListsRowAccessory {
        if state == .loading { return .spinner }
        if let count = ListsSaved.wantToTryCount(state.count) { return .count(count) }
        return .chevron
    }

    @ViewBuilder
    private var pictures: some View {
        if Self.stacks(at: typeSize) {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                ForEach(tiles.prefix(Self.stackedCount)) { tile in button(tile) { stackedLabel(tile) } }
            }
            .padding(.vertical, Theme.spaceSM)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(tiles) { tile in button(tile) { tileLabel(tile) } }
                }
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            // To the card's edges, past its rows' 16 pt.
            .padding(.horizontal, -16)
            .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceSM)
        }
    }

    private func button<Label: View>(_ tile: ListsSavedTile, @ViewBuilder label: () -> Label) -> some View {
        Button { FaceliftHaptics.play(.open); onOpenTile(tile.id) } label: { label() }
            .buttonStyle(.pressResponse)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((tile.isNight ? ListItemKind.night : .place).spoken(name: tile.name))
            .accessibilityHint(tile.isNight ? "Opens the night" : "Opens the place")
            .accessibilityAddTraits(.isButton)
    }

    private func tileLabel(_ tile: ListsSavedTile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PlaceThumb(face: tile.face, isNight: tile.isNight, looksAround: true)
                .frame(width: Self.tileSize.width, height: Self.tileSize.height)
                .clipShape(RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous))
            // Two lines' room under every picture, so the row's height doesn't follow its names.
            Text(tile.name)
                .font(Theme.meta).foregroundColor(Theme.text)
                .multilineTextAlignment(.leading)
                .lineLimit(2, reservesSpace: true)
                .frame(width: Self.tileSize.width, alignment: .topLeading)
        }
        .contentShape(Rectangle())
    }

    private func stackedLabel(_ tile: ListsSavedTile) -> some View {
        HStack(spacing: Theme.spaceMD) {
            PlaceThumb(face: tile.face, isNight: tile.isNight)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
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

// MARK: - A shelf card

/// "Top bars", its count, the top 3 and "See all N" ("See list" when those are all of them). The
/// whole card opens the full list; an empty shelf is a plain card with an invitation and opens
/// nothing.
struct ListShelfCard: View {
    let shelf: ListShelf
    @ObservedObject var model: AppModel
    var onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Room for the widest digit at any text size, so every name starts at the same place.
    @ScaledMetric(relativeTo: .body) private var rankWidth: CGFloat = 10

    var body: some View {
        if shelf.isEmpty {
            content
                .accessibilityElement(children: .combine)
        } else {
            // Opening a card: light (the mockup's tag).
            Button(action: { FaceliftHaptics.play(.open); onOpen() }) { content }
                // A shelf card dips under a finger.
                .buttonStyle(.pressResponse)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenCard)
                .accessibilityHint("Opens the full list")
                .accessibilityAddTraits(.isButton)
        }
    }

    // The facelift's shelf card (facelift-v2 `.shelf`): the name in Gelasio 19 with its count in
    // mono under it, then the top 3 as 38 pt rows (the #1's number on the pastel gradient), on a
    // 28 pt card. No stickers.
    static let titleFont = Facelift.Fonts.card(19, relativeTo: .title3)
    static let countFont = Facelift.Fonts.mono(11.5, relativeTo: .caption2)
    static let scoreFont = Facelift.Fonts.mono(12.5, relativeTo: .caption)
    static let radius: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .caption) private var numberSide: CGFloat = 24

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(shelf.kind.title)
                    .font(Self.titleFont).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if shelf.countBadge != nil {
                    Text(shelf.countSpoken)
                        .font(Self.countFont).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 6)
            if shelf.isEmpty {
                Text(shelf.kind.emptyLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shelf.preview) { spot in row(spot) }
                }
            }
            Spacer(minLength: 0)
            if let seeAll = shelf.seeAllLabel {
                Text(seeAll)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.top, 6)
            }
        }
        .padding(.top, 14).padding(.horizontal, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .faceliftCard(radius: Self.radius)
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    /// What the row's score says: the number once stop scores unlock, Loved it / It was fine /
    /// Not great until then (as on Spots), or nothing for a spot with no score.
    private func pill(_ spot: ListShelfSpot) -> ScorePillContent? {
        let bucket = model.db.items[spot.venueId]?.bucket
        guard spot.score != nil || bucket != nil else { return nil }
        return .stop(score: spot.score, bucket: bucket, scoresVisible: model.stopScoresVisible)
    }

    @ViewBuilder
    private func row(_ spot: ListShelfSpot) -> some View {
        let p = pill(spot)
        // `.li i`: the number on a 24 pt disc, the #1's on the pastel gradient.
        let rank = Text("\(spot.rank)")
            .font(.system(size: 11.5, weight: .bold))
            .foregroundColor(spot.rank == 1 ? Facelift.Colors.ink : Theme.text)
            .frame(width: numberSide, height: numberSide)
            .background { FaceliftAccentGround(shape: Circle(), on: spot.rank == 1) }
        let name = Text(spot.name)
            .font(Theme.meta).foregroundColor(Theme.text)
        let score = p.map { content in
            Text(content.text)
                .font(Self.scoreFont).foregroundColor(Theme.textSecondary)
                .lineLimit(1).fixedSize()
        }
        if typeSize.isAccessibilitySize {
            HStack(alignment: .center, spacing: 10) {
                rank
                VStack(alignment: .leading, spacing: 2) {
                    name.fixedSize(horizontal: false, vertical: true)
                    score
                }
            }
            .padding(.vertical, 6)
        } else {
            HStack(alignment: .center, spacing: 10) {
                rank
                name.lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                score
            }
            .frame(minHeight: rowHeight)
        }
    }

    private var spokenCard: String {
        let rows = shelf.preview.map { ListsShelves.spokenRow($0, scoreText: pill($0)?.text) }
        return ([shelf.kind.title, shelf.countSpoken] + rows + [shelf.seeAllLabel].compactMap { $0 })
            .joined(separator: ". ")
    }
}

// MARK: - The map strip

/// A small, still map of one shelf's top 10, numbered like the shelf. Nothing covers its bottom
/// edge, where Apple's Maps logo and Legal link sit (MapKit's terms keep them visible). The chip
/// at the top left (above the map at accessibility sizes) names the shelf and opens its full list.
struct ListsMapStrip: View {
    let shelf: ListShelf
    var onOpen: () -> Void
    @State private var position: MapCameraPosition
    @Environment(\.dynamicTypeSize) private var typeSize

    init(shelf: ListShelf, onOpen: @escaping () -> Void) {
        self.shelf = shelf
        self.onOpen = onOpen
        _position = State(initialValue: Self.camera(for: ListsMap.pins(for: shelf)))
    }

    /// Taller at accessibility sizes, in step with the words around it.
    static func height(at size: DynamicTypeSize) -> CGFloat { size.isAccessibilitySize ? 170 : 132 }

    static func camera(for pins: [ListsMapPin]) -> MapCameraPosition {
        guard let r = ListsMap.region(for: pins) else { return .automatic }
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: r.centerLatitude, longitude: r.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta)))
    }

    /// Whether the chip sits above the map instead of on it: at accessibility sizes it's half the
    /// map wide and covered the pins.
    static func chipAboveMap(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// The night page's map card's corners (`NightRouteMapCard.radius`), so the strip sits with
    /// the cards under it. Apple's marks stay inside them, as they do there.
    static let radius: CGFloat = 28
    /// The chip's distance from the map's corner: inside the rounded corner.
    static let chipInset: CGFloat = 10

    var body: some View {
        if Self.chipAboveMap(at: typeSize) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                chip(inset: 0)
                map
            }
        } else {
            map.overlay(alignment: .topLeading) { chip(inset: Self.chipInset) }
        }
    }

    private var map: some View {
        let pins = ListsMap.pins(for: shelf)
        // About the strip's width on an iPhone (6 pt from each edge); only the pins' nudges use it.
        let nudges = ListsMap.nudges(for: pins, width: 370, height: Double(Self.height(at: typeSize)))
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return Map(position: $position, interactionModes: []) {
            ForEach(pins) { pin in
                Annotation(pin.name, coordinate: CLLocationCoordinate2D(latitude: pin.latitude,
                                                                        longitude: pin.longitude)) {
                    ListsPin(number: pin.number)
                        .offset(x: CGFloat(nudges[pin.venueId]?.dx ?? 0), y: CGFloat(nudges[pin.venueId]?.dy ?? 0))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(pin.accessibilityLabel)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .frame(height: Self.height(at: typeSize))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        .onChange(of: pins) { _, newPins in
            withAnimation(.easeInOut(duration: 0.35)) { position = Self.camera(for: newPins) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ListsMap.accessibilitySummary(shelf))
    }

    private func chip(inset: CGFloat) -> some View {
        Button(action: { FaceliftHaptics.play(.open); onOpen() }) {
            HStack(spacing: 4) {
                Text(ListsMap.chipTitle(shelf))
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.background.opacity(0.94))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
            .padding(inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: Theme.minTarget)
        .accessibilityLabel(ListsMap.chipTitle(shelf))
        .accessibilityHint("Opens the full list")
    }
}

/// A small numbered pin in the accent color.
struct ListsPin: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(Facelift.Colors.ink)
            .frame(width: 22, height: 22)
            .background { FaceliftAccentGround(shape: Circle()) }
            .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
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
                    }
                    ForEach(shelf.spots) { spot in
                        if let v = model.db.items[spot.venueId] {
                            SpotRow(index: spot.rank, v: v, ev: model.db.evenings[v.eveningId],
                                    score: spot.score, showScore: model.stopScoresVisible)
                                .contentShape(Rectangle())
                                .onTapGesture { FaceliftHaptics.play(.open); openedPlace = v.placeRef }
                                .accessibilityAddTraits(.isButton)
                                .contextMenu {
                                    if LaunchFlags.listsV2 {
                                        Button { saveSpot = v } label: {
                                            Label("Save to a list", systemImage: "text.badge.plus")
                                        }
                                    }
                                }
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
                loadError = nil
            } catch {
                guard generation == refreshGeneration else { return }
                loadError = plainMessage(error, fallback: "Couldn't load your lists. Try again.")
            }
            break
        }
        loaded = true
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { rows }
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
                                                  blocked: blocks.ids), isNight: kind == .night)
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

/// Save, the same from every screen that shows a place: Want to try first, then your lists, then a
/// new one. A tap saves (a tick, and the haptic); another takes it off. A screen that already has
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
                saveRow(PlacePage.wantToTry, isOn: savedRow != nil) { toggleWantToTry() }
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

    private func toggleWantToTry() {
        run {
            if let row = savedRow {
                // Taking it off here would lose what was written on it.
                guard (row.note ?? "").isEmpty else {
                    message = PlacePage.hasNoteLine
                    return
                }
                if let error = await wantToTry.delete(row) { failure = "Couldn't take it off. \(error)" }
                return
            }
            let draft = WantToTryDraft(placeName: placeName, placeId: placeId, lat: lat, lng: lng,
                                       sourceNightId: sourceNightId)
            switch await wantToTry.add(draft) {
            case .added:
                saved(to: PlacePage.wantToTry)
            case .alreadyOpen(let row):
                // The server keeps one open place per name: this can be the other bar called that.
                if UserLists.nightId(sourceNightId) != nil || PlaceMatch.same(place, row.placeRef) {
                    saved(to: PlacePage.wantToTry)
                } else {
                    failure = PlacePage.otherPlaceLine(placeName)
                }
            case .failed(let error):
                failure = "\(placeName) wasn't saved. \(error)"
            }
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
/// - `lists`: Want to try's pictures, shelves for bars, restaurants and clubs, the map strip and a list.
/// - `lists-dark`: the same in dark mode.
/// - `lists-all`: Top bars' full list, open over it.
/// - `lists-want-to-try`: the whole Want to try list (and `-dark`).
/// - `lists-empty`: a new account: one warm empty shelf, no map, no count on Want to try.
/// - `lists-bars-only`: only bars ranked so far: one shelf, then "No restaurants or clubs yet".
/// - `lists-detail-empty-dark`: a new list's page, with "+ Add places".
/// - `lists-detail-dark`: the same list with places on it.
/// - `lists-add-places-dark`: the picker, with those places ticked.
enum ListsShots {
    static let screens = ["lists", "lists-dark", "lists-all", "lists-empty", "lists-bars-only"]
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
        db.eveningRank = nights.map { $0.0 }
        db.eveningBucket = ["ln1": .loved, "ln2": .loved, "ln3": .fine]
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
        VStack(spacing: 0) {
            ListsHomeView(model: model, openOnAppear: name == "lists-all" ? .bars : nil,
                          saved: saved, userLists: lists, placeNights: store)
            TabBarView(tab: .lists, onTab: { _ in }, onAdd: {}, profileV2: true)
        }
        .modifier(TabSkyHost(following: 5))
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .onAppear {
            var db = name == "lists-empty" ? emptyDatabase() : ListsShots.database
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
