import SwiftUI
import MapKit
import LoreCore

// Profile v2's Lists tab (behind `LaunchFlags.profileV2`), layout A "Shelves" with a small map
// (mockup ListsA.dc.html, Noah's pick on Dec 16):
// - "Lists", then a small map strip of the shelf in view: its top 10 as numbered pins. A glance,
//   not a browser: no panning, no search, no sheet. Apple's Maps logo and Legal link stay in its
//   bottom corners (nothing is drawn over them). It hides when no ranked spot has a location.
// - "Your top 10s": a shelf each for bars, restaurants and clubs (the Drinks, Dinner and Club
//   rankings): a count, the top 3 and "See all N", which opens the whole list; each row there
//   opens Spot detail.
// - "Saved": Want to try, with its count, opening the existing WantToTryView.
// Left out on purpose: user-made lists (the app has no lists data), "From friends" (friends'
// rankings aren't loaded anywhere without new server work) and anything sponsored.
// The pure parts (shelves, order, pins, framing, copy) are LoreCore's `ListsShelves` and
// `ListsMap`, with tests in ListsShelvesTests.

struct ListsHomeView: View {
    @ObservedObject var model: AppModel
    /// "Log last night →" while every shelf is empty.
    var onLogLastNight: () -> Void = {}
    /// Screenshots only: the Want to try count to show instead of loading it.
    var wantToTryCountOverride: Int? = nil
    /// Screenshots only: a shelf's full list, opened on appear.
    var openOnAppear: ListShelfKind? = nil

    @StateObject private var saved = WantToTryModel()
    /// The shelf scrolled into view; the map strip follows it.
    @State private var shelfInView: ListShelfKind? = nil
    @State private var sheet: ListsSheet? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum ListsSheet: Identifiable {
        case shelf(ListShelfKind)
        case wantToTry
        var id: String {
            switch self {
            case .shelf(let kind): return "shelf-\(kind.rawValue)"
            case .wantToTry: return "want-to-try"
            }
        }
    }

    /// Cards side by side in a row that scrolls, or one under the other at accessibility sizes,
    /// where a 230 pt card holds a word per line.
    static func shelvesStack(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// Open Want to try items, or nil until they've loaded (no count is shown then).
    private var wantToTryCount: Int? {
        if let wantToTryCountOverride { return wantToTryCountOverride }
        guard saved.loaded, saved.loadError == nil else { return nil }
        return saved.items.filter { !$0.isDone }.count
    }

    var body: some View {
        let shelves = ListsShelves.shelves(db: model.db, scores: model.venueScores)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Lists")
                    .font(Theme.display).foregroundColor(Theme.text)
                    .padding(.horizontal, Theme.pageEdge).padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)

                if let mapShelf = ListsMap.shelfForMap(shelves, preferred: shelfInView) {
                    ListsMapStrip(shelf: mapShelf) { sheet = .shelf(mapShelf.kind) }
                        .padding(.horizontal, Theme.pageEdge)
                }

                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    sectionTitle("Your top 10s").padding(.horizontal, Theme.pageEdge)
                    // A shelf shows once it has a ranked place; the empty ones fold into one line.
                    shelvesRow(ListsShelves.shown(shelves))
                    if let folded = ListsShelves.foldedLine(shelves) {
                        Text(folded)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Theme.pageEdge)
                    }
                    if ListsShelves.allEmpty(shelves) {
                        PrimaryButton(title: "Log last night →", action: onLogLastNight)
                            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    sectionTitle("Saved")
                    wantToTryRow
                }
                .padding(.horizontal, Theme.pageEdge)
            }
            .padding(.bottom, 90)
        }
        .background(Theme.background)
        .task {
            if wantToTryCountOverride == nil { await saved.refresh() }
        }
        .onAppear {
            if let openOnAppear { sheet = .shelf(openOnAppear) }
        }
        .sheet(item: $sheet, onDismiss: {
            // Want to try may have changed in its sheet (or from a row's save button).
            if wantToTryCountOverride == nil { Task { await saved.refresh() } }
        }) { shown in
            switch shown {
            case .shelf(let kind):
                ListsShelfListView(kind: kind, model: model, isPresented: Binding(
                    get: { sheet != nil }, set: { if !$0 { sheet = nil } }))
            case .wantToTry:
                WantToTryView(isPresented: Binding(
                    get: { sheet != nil }, set: { if !$0 { sheet = nil } }))
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func shelvesRow(_ shelves: [ListShelf]) -> some View {
        if Self.shelvesStack(at: typeSize) {
            VStack(spacing: Theme.spaceMD) {
                ForEach(shelves) { shelf in
                    card(shelf, width: nil)
                }
            }
            .padding(.horizontal, Theme.pageEdge)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(shelves) { shelf in
                        card(shelf, width: 230)
                    }
                }
                .scrollTargetLayout()
                .fixedSize(horizontal: false, vertical: true)
            }
            .contentMargins(.horizontal, Theme.pageEdge, for: .scrollContent)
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

    private var wantToTryRow: some View {
        let count = wantToTryCount
        return Button(action: { sheet = .wantToTry }) {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: "bookmark")
                    .font(Theme.body).foregroundColor(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accentWash).clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    (Text("Want to try").fontWeight(.semibold).foregroundColor(Theme.text)
                     + Text(ListsSaved.wantToTryCount(count).map { " · \($0)" } ?? "")
                        .foregroundColor(Theme.textSecondary))
                        .font(Theme.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ListsSaved.wantToTrySubtitle(count))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ListsSaved.wantToTrySpoken(count))
        .accessibilityHint(ListsSaved.wantToTrySubtitle(count))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - A shelf card

/// "Top bars", its count, the top 3 and "See all N". The whole card opens the full list; an
/// empty shelf is a plain card with an invitation and opens nothing.
struct ListShelfCard: View {
    let shelf: ListShelf
    @ObservedObject var model: AppModel
    var onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if shelf.isEmpty {
            content
                .accessibilityElement(children: .combine)
        } else {
            Button(action: onOpen) { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenCard)
                .accessibilityHint("Opens the full list")
                .accessibilityAddTraits(.isButton)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                Text(shelf.kind.title)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let badge = shelf.countBadge {
                    Text(badge)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .accessibilityLabel(shelf.countSpoken)
                }
            }
            if shelf.isEmpty {
                Text(shelf.kind.emptyLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(shelf.preview) { spot in row(spot) }
                }
            }
            Spacer(minLength: 0)
            if let seeAll = shelf.seeAllLabel {
                Text(seeAll)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .cornerRadius(14)
        .contentShape(RoundedRectangle(cornerRadius: 14))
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
        let rank = Text("\(spot.rank)")
            .font(.system(.body, design: .serif)).foregroundColor(Theme.textSecondary)
            .frame(minWidth: 14, alignment: .leading)
        let name = Text(spot.name)
            .font(Theme.body).foregroundColor(Theme.text)
        let score = p.map { content in
            Text(content.text)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(content.band.color)
                .lineLimit(1).fixedSize()
        }
        if typeSize.isAccessibilitySize {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                rank
                VStack(alignment: .leading, spacing: 2) {
                    name.fixedSize(horizontal: false, vertical: true)
                    score
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                rank
                name.lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                score
            }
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
/// at the top left names the shelf and opens its full list.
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

    /// Taller at accessibility sizes, so the bigger chip leaves the pins room.
    static func height(at size: DynamicTypeSize) -> CGFloat { size.isAccessibilitySize ? 170 : 132 }

    static func camera(for pins: [ListsMapPin]) -> MapCameraPosition {
        guard let r = ListsMap.region(for: pins) else { return .automatic }
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: r.centerLatitude, longitude: r.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta)))
    }

    var body: some View {
        let pins = ListsMap.pins(for: shelf)
        Map(position: $position, interactionModes: []) {
            ForEach(pins) { pin in
                Annotation(pin.name, coordinate: CLLocationCoordinate2D(latitude: pin.latitude,
                                                                        longitude: pin.longitude)) {
                    ListsPin(number: pin.number)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(pin.accessibilityLabel)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .frame(height: Self.height(at: typeSize))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
        .overlay(alignment: .topLeading) { chip }
        .onChange(of: pins) { _, newPins in
            withAnimation(.easeInOut(duration: 0.35)) { position = Self.camera(for: newPins) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ListsMap.accessibilitySummary(shelf))
    }

    private var chip: some View {
        Button(action: onOpen) {
            HStack(spacing: 4) {
                Text(ListsMap.chipTitle(shelf))
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.background.opacity(0.94))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
            .padding(8)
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
            .foregroundColor(Theme.onAccent)
            .frame(width: 22, height: 22)
            .background(Circle().fill(Theme.accent))
            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
    }
}

// MARK: - A shelf's full list

/// Every place on one shelf, best first, as Spots rows. A row opens Spot detail.
struct ListsShelfListView: View {
    let kind: ListShelfKind
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var detailSpot: Venue? = nil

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
                                .onTapGesture { detailSpot = v }
                                .accessibilityAddTraits(.isButton)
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
            .sheet(item: $detailSpot) { v in
                SpotDetailView(spot: v, model: model, isPresented: Binding(
                    get: { detailSpot != nil }, set: { if !$0 { detailSpot = nil } }))
            }
        }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Debug builds only: the Lists tab for PR screenshots, opened with `-LoreShotScreen <name>`
/// like the rest of `ScreenshotHarness`. Made-up nights at real places, no network calls.
/// - `lists`: shelves for bars, restaurants and clubs, the map strip and Want to try · 18.
/// - `lists-dark`: the same in dark mode.
/// - `lists-all`: Top bars' full list, open over it.
/// - `lists-empty`: a new account: one warm empty shelf, no map, no count on Want to try.
/// - `lists-bars-only`: only bars ranked so far: one shelf, then "No restaurants or clubs yet".
enum ListsShots {
    static let screens = ["lists", "lists-dark", "lists-all", "lists-empty", "lists-bars-only"]

    /// Ten ranked stops (so stop scores show) on three nights.
    static var database: AppDatabase {
        var db = emptyDatabase()
        let nights: [(String, String, String)] = [
            ("ln1", "WV Holiday Bar Crawl", "2026-12-12"),
            ("ln2", "Friday in the Village", "2026-12-05"),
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

    private var isEmpty: Bool { name == "lists-empty" }

    var body: some View {
        VStack(spacing: 0) {
            ListsHomeView(model: model, wantToTryCountOverride: isEmpty ? 0 : 18,
                          openOnAppear: name == "lists-all" ? .bars : nil)
            TabBarView(tab: .lists, onTab: { _ in }, onAdd: {}, profileV2: true)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .onAppear {
            var db = isEmpty ? emptyDatabase() : ListsShots.database
            if name == "lists-bars-only" {
                db.catRanks[.dinner] = []
                db.catRanks[.club] = []
            }
            model.db = db
        }
    }
}
#endif
