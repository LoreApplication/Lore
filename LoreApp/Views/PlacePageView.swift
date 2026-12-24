import SwiftUI
import MapKit
import LoreCore

/// The one page about a place, wherever it's opened from: its photos (or its map), its name and
/// neighborhood, where it stands with you once scores are unlocked, Save, Apple Maps, and the
/// nights you and your friends had there. A part with nothing in it isn't drawn.
///
/// Inside a `NavigationStack`, push `PlacePageView`. From anywhere else, present `PlaceSheet`.
/// What shows and which nights count are LoreCore's (PlacePage.swift).
struct PlacePageView: View {
    let place: PlaceRef
    @ObservedObject var model: AppModel
    @ObservedObject private var store: PlaceNightsStore
    @ObservedObject private var blocks = BlockList.shared
    @StateObject private var wantToTry: WantToTryModel
    @StateObject private var lists: UserListsModel

    /// Nil until the photos have been asked for once.
    @State private var photos: [PlacePhoto]? = nil
    /// The nights those photos were asked for. Friends' nights can still add to them.
    @State private var askedFor: [String]? = nil
    @State private var saving = false
    @State private var opened: OpenedNight? = nil
    @State private var pager: PhotoPage? = nil
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `wantToTry` and `lists`: the screen's own, so what's saved here shows there at once. A
    /// screen without them leaves them out. `store` is for tests and screenshots.
    @MainActor
    init(place: PlaceRef, model: AppModel, wantToTry: WantToTryModel? = nil, lists: UserListsModel? = nil,
         store: PlaceNightsStore? = nil) {
        self.place = place
        _model = ObservedObject(wrappedValue: model)
        _store = ObservedObject(wrappedValue: store ?? PlaceNightsStore.shared)
        _wantToTry = StateObject(wrappedValue: wantToTry ?? WantToTryModel())
        _lists = StateObject(wrappedValue: lists ?? UserListsModel())
    }

    var body: some View {
        let index = store.index(for: model, blocked: blocks.ids)
        let visits = index.visits(to: place)
        let shown = index.filled(place)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                let state = topState(shown, visits: visits)
                top(state, shown, type: index.type(of: place))
                VStack(alignment: .leading, spacing: Theme.spaceXL) {
                    heading(shown, visits: visits)
                    if !place.isPrivate { actions(state, shown, type: index.type(of: place)) }
                    nights(PlacePage.nights(visits))
                }
                .padding(.horizontal, Theme.pageEdge)
            }
            .padding(.bottom, Theme.spaceXXL)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(PlacePage.title)
        .navigationBarTitleDisplayMode(.inline)
        // Someone who can see a night now may not in a minute: friends' nights are asked for again.
        .task { await store.refresh(maxAge: 60) }
        .task { if !place.isPrivate { await wantToTry.refresh() } }
        .task { if !place.isPrivate, LaunchFlags.listsV2 { await lists.refresh() } }
        // Signed links: loads the photos, and again before the links run out.
        .signedPhotoReload(id: visits.map(\.night.id)) { await loadPhotos(visits) }
        .sheet(isPresented: $saving) {
            SaveToListSheet(placeName: shown.name, placeId: shown.placeId, lat: shown.latitude, lng: shown.longitude,
                            isPresented: $saving, lists: lists, wantToTry: wantToTry)
        }
        .nightSheet($opened, model: model)
        .fullScreenCover(item: $pager) { page in
            PhotoPagerView(urls: shownPhotos.map(\.url), startIndex: page.index)
        }
    }

    // MARK: Photos

    /// Without anyone blocked since they loaded. Until they load, the picture the list had.
    private var shownPhotos: [PlacePhoto] {
        let known = photos ?? store.cover(of: place, blocked: blocks.ids).map { [$0] } ?? []
        return known.filter { photo in !blocks.contains(photo.ownerId) }
    }

    /// A failed read keeps the photos already showing; with none, the page goes on without them.
    private func loadPhotos(_ visits: [PlaceVisit]) async {
        do {
            let fresh = try await store.photos(of: visits)
            guard !Task.isCancelled else { return }
            photos = fresh
            askedFor = visits.map(\.night.id)
        } catch {
            guard !Task.isCancelled else { return }
            if photos == nil { photos = store.cover(of: place, blocked: blocks.ids).map { [$0] } ?? [] }
            askedFor = visits.map(\.night.id)
        }
    }

    // MARK: The top

    static let photoHeight: CGFloat = 320
    static let mapHeight: CGFloat = 240
    static let smallMapHeight: CGFloat = 140
    static let radius: CGFloat = 28

    private func topState(_ shown: PlaceRef, visits: [PlaceVisit]) -> PlacePage.Top {
        let nightsLoading = !place.isPrivate && store.friendsLoad == .loading
        return PlacePage.top(photoCount: shownPhotos.count,
                             loading: nightsLoading || askedFor != visits.map(\.night.id),
                             hasSpot: shown.coordinate != nil)
    }

    @ViewBuilder
    private func top(_ state: PlacePage.Top, _ shown: PlaceRef, type: ExplorePlaceType) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        Group {
            switch state {
            case .photos:
                photoPages(shownPhotos.map(\.url), type: type).frame(height: Self.photoHeight)
            case .loading:
                ExplorePhotoPlaceholder(type: type, glyphSize: 40).frame(height: Self.mapHeight)
                    .accessibilityHidden(true)
            case .map:
                map(shown, type: type, height: Self.mapHeight)
            case .mark:
                ExplorePhotoPlaceholder(type: type, glyphSize: 40).frame(height: Self.mapHeight)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1).allowsHitTesting(false))
        .padding(.horizontal, CGFloat(SpruceCard.screenEdge))
        .padding(.top, Theme.spaceSM)
    }

    /// Swipe for more; a tap opens the photo full screen, as everywhere else.
    private func photoPages(_ urls: [String], type: ExplorePlaceType) -> some View {
        TabView {
            ForEach(Array(urls.enumerated()), id: \.element) { i, url in
                Button { FaceliftHaptics.play(.open); pager = PhotoPage(index: i) } label: {
                    PlaceThumb(face: PlaceFace(url: url, type: type), glyphSize: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))
    }

    /// Still: a tap opens Apple Maps. VoiceOver has the button under it instead.
    @ViewBuilder
    private func map(_ shown: PlaceRef, type: ExplorePlaceType, height: CGFloat) -> some View {
        if let at = shown.coordinate {
            let center = CLLocationCoordinate2D(latitude: at.latitude, longitude: at.longitude)
            Map(initialPosition: .region(MKCoordinateRegion(
                    center: center, span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))),
                interactionModes: []) {
                Marker(shown.name, systemImage: type.symbolName, coordinate: center)
                    .tint(Color(uiColor: ExploreInk.place(type)))
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .frame(height: height)
            // A spot learned after the page opened: a new map, framed on it.
            .id("\(at.latitude),\(at.longitude)")
            .onTapGesture { openMaps(shown) }
            .accessibilityHidden(true)
        }
    }

    private func openMaps(_ shown: PlaceRef) {
        guard let url = AppleMapsLink.url(for: shown) else { return }
        openURL(url)
    }

    // MARK: Name

    private func heading(_ shown: PlaceRef, visits: [PlaceVisit]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(shown.name)
                .font(Facelift.Fonts.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let area = shown.area {
                Text(area)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let standing = Self.standing(visits, model: model) { standingRow(standing) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Your score and rank here: hidden until stop scores unlock, as everywhere.
    static func standing(_ visits: [PlaceVisit], model: AppModel) -> PlacePage.Standing? {
        let mine = Set(visits.filter(\.night.isYours).flatMap { $0.stops.compactMap(\.stopId) })
        return PlacePage.standing(stopIds: mine, db: model.db, scores: model.venueScores,
                                  scoresVisible: model.stopScoresVisible)
    }

    private func standingRow(_ standing: PlacePage.Standing) -> some View {
        let layout = Self.stacks(at: typeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return layout {
            if let score = standing.score {
                ScorePill(.stop(score: score, bucket: nil, scoresVisible: true), small: true)
            }
            if let line = standing.line {
                Text(line)
                    .font(Theme.meta).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// At accessibility sizes things side by side go one under the other.
    static func stacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    // MARK: Save and Apple Maps

    private func actions(_ state: PlacePage.Top, _ shown: PlaceRef, type: ExplorePlaceType) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            saveButton(shown)
            VStack(spacing: 0) {
                if PlacePage.showsSmallMap(state, hasSpot: shown.coordinate != nil) {
                    map(shown, type: type, height: Self.smallMapHeight)
                }
                mapsRow(shown)
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .faceliftCard(radius: Self.radius)
        }
    }

    private func savedOn(_ shown: PlaceRef) -> [String] {
        let open: [PlaceRef] = wantToTry.openItems(sortedBy: .added)
            .filter { ListItemKind.of(sourceNightId: $0.sourceNightId) == .place }.map(\.placeRef)
        var onLists: [(name: String, places: [PlaceRef])] = []
        for list in lists.lists {
            let items = lists.items(in: list).filter { ListItemKind.of(sourceNightId: $0.sourceNightId) == .place }
            onLists.append((name: list.name, places: items.map(\.placeRef)))
        }
        return PlacePage.savedOn(shown, wantToTry: open, lists: onLists)
    }

    private func saveButton(_ shown: PlaceRef) -> some View {
        let savedOn = self.savedOn(shown)
        let isSaved = !savedOn.isEmpty
        return Button { FaceliftHaptics.play(.open); saving = true } label: {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark").accessibilityHidden(true)
                Text(PlacePage.saveTitle(savedOn: savedOn))
            }
            .font(Theme.body.weight(.semibold))
            .foregroundColor(isSaved ? Theme.text : Facelift.Colors.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background { FaceliftAccentGround(shape: Capsule(), on: !isSaved) }
            .contentShape(Capsule())
        }
        .buttonStyle(.pressResponse)
        .accessibilityLabel(PlacePage.saveSpoken(savedOn: savedOn))
        .accessibilityHint("Choose where to save it")
        .accessibilityIdentifier("place.save")
    }

    private func mapsRow(_ shown: PlaceRef) -> some View {
        Button { openMaps(shown) } label: {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: "map").foregroundColor(Theme.accent).accessibilityHidden(true)
                Text(PlacePage.mapsTitle)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.spaceSM)
                Image(systemName: "arrow.up.right")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary).accessibilityHidden(true)
            }
            .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16).padding(.vertical, Theme.spaceMD)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PlacePage.mapsTitle)
        .accessibilityIdentifier("place.maps")
    }

    // MARK: Nights here

    @ViewBuilder
    private func nights(_ nights: [PlaceNight]) -> some View {
        let failed = !place.isPrivate && store.friendsLoad == .failed
        if !nights.isEmpty || failed {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                FaceliftSectionLabel(title: PlacePage.nightsTitle)
                if !nights.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(nights) { night in
                            if night.id != nights.first?.id {
                                Rectangle().fill(Facelift.Colors.line).frame(height: 1).accessibilityHidden(true)
                            }
                            nightRow(night)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, Theme.spaceXS)
                    .faceliftCard(radius: Self.radius)
                }
                if failed {
                    Text(PlacePage.friendsFailed)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextLinkButton(title: "Try again") { Task { await store.refresh(maxAge: 0) } }
                }
            }
        }
    }

    private func nightRow(_ night: PlaceNight) -> some View {
        Button {
            FaceliftHaptics.play(.open)
            opened = OpenedNight(id: night.id)
        } label: {
            HStack(spacing: Theme.spaceMD) {
                if let owner = night.owner {
                    MatteFace(id: owner.id, name: owner.name, photoURL: owner.photoURL.flatMap { URL(string: $0) },
                              size: 36, ring: false)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(night.title)
                        .font(ListsType.rowTitle).foregroundColor(Theme.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    OnlyMeDated(nightId: night.owner == nil ? night.id : nil) {
                        Text(PlacePage.nightLine(night))
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary).accessibilityHidden(true)
            }
            .padding(.vertical, Theme.spaceMD)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the night")
    }
}

/// The place page as a sheet, with Done: for a screen that isn't in a `NavigationStack`.
struct PlaceSheet: View {
    let place: PlaceRef
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    var wantToTry: WantToTryModel? = nil
    var lists: UserListsModel? = nil
    /// Tests and screenshots only.
    var placeNights: PlaceNightsStore? = nil

    var body: some View {
        NavigationStack {
            PlacePageView(place: place, model: model, wantToTry: wantToTry, lists: lists, store: placeNights)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                    }
                }
        }
    }
}
