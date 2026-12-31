import SwiftUI
import LoreCore

// What the place page and Lists know about places: the nights there (yours from the library, your
// friends' from the read the places map already uses) and the photos taken there. No new server
// call: row level security decides what comes back, and `PlacePrivacy` checks it again here. The
// matching and the order are LoreCore's (PlacePage.swift).

extension Venue {
    var placeRef: PlaceRef {
        PlaceRef(name: name, latitude: latitude, longitude: longitude, area: area, stopId: id,
                 isPrivate: PrivatePlace.isPrivate(subtype: subtype))
    }
}

extension SBWantToTry {
    var placeRef: PlaceRef { PlaceRef(name: placeName, placeId: placeId, latitude: lat, longitude: lng) }
}

extension SBListItem {
    var placeRef: PlaceRef { PlaceRef(name: placeName, placeId: placeId, latitude: lat, longitude: lng) }
}

extension SBNight {
    /// A friend's night as the place page reads it.
    func placeNight(owner profile: SBProfile?) -> PlaceNight {
        let person = NightLink.Person(id: userId, displayName: profile?.displayName, username: profile?.username,
                                      isPrivate: false)
        let sorted = (stops ?? []).enumerated().sorted {
            ($0.element.sortOrder ?? $0.offset) < ($1.element.sortOrder ?? $1.offset)
        }.map(\.element)
        return PlaceNight(
            id: id,
            owner: PlaceNight.Owner(id: userId, name: NightLink.shownName(person) ?? "", photoURL: profile?.avatarUrl),
            title: title, date: date, isPrivate: visibility == "private",
            stops: sorted.enumerated().map { i, s in
                PlaceStop(stopId: s.id, order: s.sortOrder ?? i, name: s.name, category: s.category,
                          subtype: s.subtype, area: s.area, latitude: s.latitude, longitude: s.longitude)
            })
    }
}

/// What a place's or a saved night's small picture shows.
struct PlaceFace {
    var url: String? = nil
    var type: ExplorePlaceType = .other
    var coordinate: ExploreCoordinate? = nil
    /// The curated place with this name, for one saved without its spot: Explore looks it up in
    /// Apple Maps once, and this shows the same picture.
    var curated: NightRecommendation? = nil
}

@MainActor
final class PlaceNightsStore: ObservableObject {
    static let shared = PlaceNightsStore()

    enum Load: Equatable { case loading, loaded, failed }

    /// Your friends' nights, newest 300, before the privacy check (`index` does it each time, so a
    /// block takes effect at once).
    @Published private(set) var friendNights: [PlaceNight] = [] {
        didSet { revision &+= 1 }
    }
    @Published private(set) var friendsLoad: Load = .loading
    /// Each place's newest photo, by `PlaceRef.id`.
    @Published private var covers: [String: PlacePhoto] = [:]
    /// Each saved night's first photo, by lowercased night id.
    @Published private var nightCovers: [String: String] = [:]

    private var revision = 0
    private var loadedAt: Date?
    private var inFlight: Task<Void, Never>?
    /// Goes up when the account changes: an answer asked for before that is dropped.
    private var generation = 0

    // The server, swapped in tests and screenshots.
    var fetchFriends: () async throws -> [PlaceNight] = {
        let nights = try await SupabaseAPI.shared.fetchMapNights(friends: true, named: false)
        // Without the names it isn't an answer: it would go over the nights the phone has kept.
        let profiles = try await SupabaseAPI.shared.publicProfilesOrThrow(ids: nights.map(\.userId))
        return nights.map { $0.placeNight(owner: profiles[$0.userId.lowercased()]) }
    }
    var fetchPhotos: ([String]) async throws -> [PlacePhotoRow] = { ids in
        try await SupabaseAPI.shared.fetchNightPhotoRows(nightIds: ids, withStops: true)
            .map { PlacePhotoRow(nightId: $0.nightId, stopId: $0.stopId, url: $0.url) }
    }
    var fetchStops: ([String]) async throws -> [PlaceStopRow] = { ids in
        try await SupabaseAPI.shared.fetchStopRefs(nightIds: ids).map {
            PlaceStopRow(id: $0.id, nightId: $0.nightId ?? "", name: $0.name ?? "", order: $0.sortOrder)
        }
    }
    /// Stored photo → a link that loads. A value that isn't in our own bucket gets none.
    var sign: ([String]) async -> [String: String] = { await SupabaseAPI.shared.resolveNightPhotoURLs($0) }
    var me: () -> String? = { SupabaseAPI.shared.userId }

    private var follows: NSObjectProtocol?

    init() {
        // Someone followed, or unfollowed: their nights belong here now, or don't.
        follows = NotificationCenter.default.addObserver(forName: SupabaseAPI.followStateChanged, object: nil,
                                                         queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.followsChanged() }
        }
    }

    deinit { if let follows { NotificationCenter.default.removeObserver(follows) } }

    /// Reads friends' nights again, if they were read before. What's here stays until the answer.
    func followsChanged() async {
        guard loadedAt != nil || inFlight != nil else { return }
        // A read already out may have been asked before the follow.
        if let inFlight { await inFlight.value }
        await refresh(maxAge: 0)
    }

    /// Signing out: the next account starts with none of this one's nights.
    func clear() {
        generation += 1
        inFlight?.cancel()
        inFlight = nil
        loadedAt = nil
        friendNights = []
        friendsLoad = .loading
        covers = [:]
        nightCovers = [:]
    }

    // MARK: Friends' nights

    /// Loads friends' nights, unless they're newer than `maxAge` seconds. What's already here
    /// stays through a failed reload.
    func refresh(maxAge: TimeInterval = 300) async {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < maxAge { return }
        if let inFlight {
            await inFlight.value
            return
        }
        let started = generation
        let owner = me()
        if loadedAt == nil {
            friendsLoad = .loading
        }
        let task = Task { @MainActor in
            // Last time's, until the server's are in.
            if self.loadedAt == nil, self.friendNights.isEmpty, OfflineCopies.store != nil {
                let saved = await Task.detached(priority: .userInitiated) { Self.savedNights() }.value
                guard started == self.generation else { return }
                self.friendNights = saved
            }
            do {
                let fresh = try await self.fetchFriends()
                guard started == self.generation else { return }
                self.friendNights = fresh
                self.friendsLoad = .loaded
                self.loadedAt = Date()
                OfflineCopies.save(fresh.filter { !OfflineCopies.isGone($0.owner?.id) }, .friends, owner: owner)
            } catch {
                guard started == self.generation else { return }
                if self.loadedAt == nil { self.friendsLoad = .failed }
            }
        }
        inFlight = task
        await task.value
        if started == generation { inFlight = nil }
    }

    /// Friends' nights this phone has without asking: loaded, or kept from the last week.
    var nightsOnPhone: [PlaceNight] {
        friendNights.isEmpty ? Self.savedNights() : friendNights
    }

    private nonisolated static func savedNights() -> [PlaceNight] {
        (OfflineCopies.load([PlaceNight].self, .friends, maxAge: OfflineCopy.friendsMaxAge) ?? [])
            .filter { !OfflineCopies.isGone($0.owner?.id) }
    }

    private struct IndexKey: Equatable {
        let model: ObjectIdentifier
        let db: Int
        let friends: Int
        let blocked: Set<String>
        let me: String?
    }
    private let keptIndex = LastAnswer<IndexKey, PlaceIndex>()

    /// Every night this person may see here, theirs and their friends', ready to match places to.
    func index(for model: AppModel, blocked: Set<String>) -> PlaceIndex {
        let me = self.me()
        let key = IndexKey(model: ObjectIdentifier(model), db: model.dbRevision, friends: revision,
                           blocked: blocked, me: me)
        return keptIndex.value(for: key) {
            PlaceIndex(nights: PlaceNight.own(model.db)
                       + PlacePrivacy.friendsNights(friendNights, me: me, blocked: blocked))
        }
    }

    // MARK: Photos

    /// The place's photos, newest first, with links that load. Throws when they couldn't be asked for.
    func photos(of visits: [PlaceVisit]) async throws -> [PlacePhoto] {
        let ids = visits.map(\.night.id)
        guard !ids.isEmpty else { return [] }
        let rows = try await fetchPhotos(ids)
        guard !rows.isEmpty else { return [] }
        let stops = try await fetchStops(ids)
        let found = PlacePhotos.newestFirst(visits: visits, rows: rows, stops: stops).prefix(PlacePhotos.pageLimit)
        let links = await sign(found.map(\.url))
        return found.compactMap { photo in links[photo.url].map { PlacePhoto(url: $0, ownerId: photo.ownerId) } }
    }

    /// The newest photo of each of `places` and the first of each saved night, in one pass. A
    /// failed read keeps the pictures already showing.
    func loadCovers(places: [PlaceRef], nightIds: [String], index: PlaceIndex) async {
        let started = generation
        var visits: [String: [PlaceVisit]] = [:]
        // A place's photo is on one of its last few nights, or it can wait for its page.
        for place in places where visits[place.id] == nil { visits[place.id] = Array(index.visits(to: place).prefix(8)) }
        let saved = WantToTryPhotos.nightIds(nightIds)
        let ids = Set(visits.values.flatMap { $0.map(\.night.id) }).union(saved).sorted()
        var foundPlaces: [String: PlacePhoto] = [:]
        var foundNights: [String: String] = [:]
        if !ids.isEmpty {
            guard let rows = try? await fetchPhotos(ids) else { return }
            var stops: [PlaceStopRow] = []
            if !rows.isEmpty {
                guard let known = try? await fetchStops(ids) else { return }
                stops = known
            }
            for (key, nights) in visits {
                foundPlaces[key] = PlacePhotos.newestFirst(visits: nights, rows: rows, stops: stops).first
            }
            let first = WantToTryPhotos.firstPhotos(rows.map { (nightId: $0.nightId, url: $0.url) })
            foundNights = first.filter { saved.contains($0.key) }
            let links = await sign(Array(Set(foundPlaces.values.map(\.url)).union(foundNights.values)))
            foundPlaces = foundPlaces.compactMapValues { photo in
                links[photo.url].map { PlacePhoto(url: $0, ownerId: photo.ownerId) }
            }
            foundNights = foundNights.compactMapValues { links[$0] }
        }
        guard !Task.isCancelled, started == generation else { return }
        var nextCovers = covers, nextNights = nightCovers
        for key in visits.keys { nextCovers[key] = foundPlaces[key] }
        for key in saved { nextNights[key] = foundNights[key] }
        if nextCovers != covers { covers = nextCovers }
        if nextNights != nightCovers { nightCovers = nextNights }
    }

    /// The photo a place already has from a list, while its page loads the rest.
    func cover(of place: PlaceRef, blocked: Set<String>) -> PlacePhoto? {
        guard let photo = covers[place.id] else { return nil }
        if let owner = photo.ownerId, blocked.contains(owner.lowercased()) { return nil }
        return photo
    }

    /// A place's picture on a list, or a saved night's when `sourceNightId` is set.
    func face(of place: PlaceRef, sourceNightId: String?, index: PlaceIndex, blocked: Set<String>) -> PlaceFace {
        if ListItemKind.of(sourceNightId: sourceNightId) == .night {
            return PlaceFace(url: WantToTryPhotos.photo(forNight: sourceNightId, in: nightCovers))
        }
        let at = index.filled(place).coordinate
        let curated = at == nil && !place.isPrivate
            ? ExplorePlaceFinder.recommendation(name: place.name, area: place.area,
                                                in: NightRecommendationCatalog.newYork.all) : nil
        return PlaceFace(url: cover(of: place, blocked: blocked)?.url, type: index.type(of: place),
                         coordinate: at, curated: curated)
    }
}

/// What a list's pictures depend on: when it changes they load again.
struct PlaceCoversKey: Equatable {
    let places: [String]
    let nights: [String]

    /// The nights behind `places` (so a night logged, or a friend's that has now loaded, counts)
    /// and the saved nights.
    init(places: [PlaceRef], nightIds: [String], index: PlaceIndex) {
        self.places = places.map { place in
            ([place.id] + index.visits(to: place).prefix(8).map(\.night.id)).joined(separator: ",")
        }
        self.nights = WantToTryPhotos.nightIds(nightIds)
    }
}

/// A place's picture on a list: a photo someone took there, else Apple's Look Around where the
/// tile is big enough to carry its "Apple Maps" tag, else a night sky with the place's kind (`LNSkyArt`). The
/// same fallback, in the same order, as Explore's cards. Fills the frame it's given.
struct PlaceThumb: View {
    let face: PlaceFace
    var isNight = false
    var looksAround = false
    /// Too small for the usual tag: "Apple Maps" goes across the picture's foot. 64 pt at least.
    var isSmall = false
    /// The longer side of a small frame (`CachedImage`).
    var tile: CGFloat? = nil
    /// A link that ran out: falls back until the list signs its photos again.
    @State private var failedURL: String? = nil

    var body: some View {
        Color.clear
            .overlay {
                if let link = face.url, link != failedURL, let url = URL(string: link) {
                    ZStack {
                        placeholder
                        CachedImage(url: url, tile: tile) { phase in
                            switch phase {
                            case .success(let image):
                                Color.clear.overlay { image.resizable().scaledToFill() }.clipped()
                            case .failure:
                                Color.clear.onAppear {
                                    SignedPhotoFailure.report(link)
                                    failedURL = link
                                }
                            default:
                                Color.clear
                            }
                        }
                    }
                } else if looksAround, !isNight, face.coordinate != nil {
                    ExplorePlacePhoto(coordinate: face.coordinate, type: face.type, isSmall: isSmall)
                } else if looksAround, !isNight, let rec = face.curated {
                    ExploreRecPhoto(rec: rec, isSmall: isSmall)
                } else {
                    placeholder
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    @ViewBuilder private var placeholder: some View {
        if isNight {
            LNSkyArt(seed: "", category: nil)
        } else {
            LNSkyArt(place: face.type, name: face.curated?.name, at: face.coordinate)
        }
    }
}

/// A night opened from a place or a list: your own night's page, or a friend's.
struct PlaceNightSheet: View {
    let nightId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        if let own = model.db.evenings[nightId] ?? model.db.evenings[nightId.lowercased()] {
            NightRecapView(eveningId: own.id, model: model, isPresented: $isPresented)
        } else {
            FriendNightPage(nightId: nightId)
        }
    }
}

/// The night to open, for `.sheet(item:)`.
struct OpenedNight: Identifiable, Equatable {
    let id: String
}

extension View {
    /// Opens `night` over this screen (`PlaceNightSheet`).
    func nightSheet(_ night: Binding<OpenedNight?>, model: AppModel) -> some View {
        sheet(item: night) { shown in
            PlaceNightSheet(nightId: shown.id, model: model,
                            isPresented: Binding(get: { night.wrappedValue != nil },
                                                 set: { if !$0 { night.wrappedValue = nil } }))
        }
    }
}
