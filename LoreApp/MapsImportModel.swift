import Foundation
import SwiftUI
import LoreCore

// Maps import (Dec 19 Growth bits, "Share to Lore"): Google Maps saves and shared Maps places come
// into Want to try. The rules (reading the Takeout zip, matching, dedupe, copy) are in LoreCore's
// MapsImport.swift and MapsLink.swift; this file keeps the on-phone state and runs the import.
// Screens: Views/MapsImportViews.swift.
//
// Nothing here uploads the download. It's read in memory; only spots that match a place are
// written to Want to try (the existing `want_to_do` table). Unmatched spots wait in Review, in
// this phone's UserDefaults, per account.

/// What this phone remembers about Maps import, per account.
struct MapsImportStore {
    let defaults: UserDefaults
    let userId: String?

    init(defaults: UserDefaults = .standard, userId: String? = SupabaseAPI.shared.userId) {
        self.defaults = defaults
        self.userId = userId
    }

    private func key(_ name: String) -> String { "lore.mapsImport.\(name).\((userId ?? "").lowercased())" }

    /// The Want to try card was closed ("Got it").
    var cardDismissed: Bool {
        get { defaults.bool(forKey: key("cardDismissed")) }
        nonmutating set { defaults.set(newValue, forKey: key("cardDismissed")) }
    }

    /// An import has finished at least once.
    var importDone: Bool {
        get { defaults.bool(forKey: key("done")) }
        nonmutating set { defaults.set(newValue, forKey: key("done")) }
    }

    var showsCard: Bool { MapsImportCard.shows(dismissed: cardDismissed, importDone: importDone) }

    /// How many wait in Review, without reading them all: Want to try asks as you type.
    var reviewCount: Int {
        defaults.object(forKey: key("reviewCount")) as? Int ?? review.count
    }

    /// Spots that had no match, waiting in Review.
    var review: [SavedSpot] {
        get {
            guard let data = defaults.data(forKey: key("review")),
                  let spots = try? JSONDecoder().decode([SavedSpot].self, from: data) else { return [] }
            return spots
        }
        nonmutating set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: key("review"))
                defaults.set(0, forKey: key("reviewCount"))
            } else if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: key("review"))
                defaults.set(newValue.count, forKey: key("reviewCount"))
            }
        }
    }

    /// Adds to Review, once per spot.
    func addToReview(_ spots: [SavedSpot]) {
        var current = review
        let known = Set(current.map(\.id))
        current += spots.filter { !known.contains($0.id) }
        review = current
    }

    func removeFromReview(_ spot: SavedSpot) {
        review = review.filter { $0.id != spot.id }
    }
}

/// Runs one import: read the file, match each spot, save the matches to Want to try.
@MainActor
final class MapsImportModel: ObservableObject {
    enum Phase: Equatable {
        case steps
        case matching(done: Int, total: Int)
        case result(added: Int, unmatched: Int)
        /// Stop was tapped, or some of the places found couldn't be saved (offline, or over the
        /// server's hourly limit): `waiting` spots, tried or not, are in Review.
        case stopped(added: Int, waiting: Int)
    }

    @Published var phase: Phase = .steps
    /// A file that couldn't be read, shown under the buttons.
    @Published var errorText: String? = nil
    /// Spots waiting in Review (`MapsImportStore.review`), for the Review screen.
    @Published var review: [SavedSpot] = []
    /// Stop was tapped and the lookup that was out is finishing.
    @Published private(set) var stopping = false
    /// The import that is running, for Stop.
    private var running: Task<Void, Never>? = nil

    /// One of your own spots, the curated list, then Apple Maps.
    private let knownPlaces: [MapsKnownPlace]
    /// Where to look for a spot with no place of its own: around your own spots, else New York.
    private let usualSpot: ImportSpot
    private let store: MapsImportStore
    private let lookup: ImportPlaceSearching
    /// Apple Maps limits how fast an app may search; this keeps a long list under it.
    private let lookupSpacing: UInt64

    init(knownSpots: [Venue] = [], store: MapsImportStore = MapsImportStore(),
         lookup: ImportPlaceSearching? = nil, lookupSpacing: UInt64 = 1_200_000_000) {
        self.knownPlaces = Self.knownPlaces(spots: knownSpots)
        let placed = knownSpots.compactMap { v in v.latitude.flatMap { lat in v.longitude.map { (latitude: lat, longitude: $0) } } }
        self.usualSpot = MapsImportMatcher.middle(of: placed).map { ImportSpot(latitude: $0.latitude, longitude: $0.longitude) }
            ?? ImportSpot(latitude: 40.7230, longitude: -73.9700)
        self.store = store
        self.lookup = lookup ?? AppleMapsImportPlaces()
        self.lookupSpacing = lookupSpacing
        self.review = store.review
    }

    /// Your own spots (with their map spot when MapKit had one) and the curated NYC list.
    static func knownPlaces(spots: [Venue]) -> [MapsKnownPlace] {
        let yours = spots.map { MapsKnownPlace(name: $0.name, latitude: $0.latitude, longitude: $0.longitude, address: $0.area) }
        let curated = NightRecommendationCatalog.newYork.all.map { MapsKnownPlace(name: $0.name, address: $0.address) }
        return yours + curated
    }

    /// Imports the picked file, one at a time.
    func start(fileAt url: URL) {
        start { await $0.importFile(at: url) }
    }

    /// Runs `work` as the import `stop` stops.
    func start(_ work: @escaping @MainActor (MapsImportModel) async -> Void) {
        guard running == nil else { return }
        stopping = false
        running = Task { @MainActor in
            await work(self)
            self.running = nil
            self.stopping = false
        }
    }

    /// Ends the import after the spot it's on. What was added stays in Want to try and the rest is
    /// in Review already.
    func stop() {
        guard let running, !stopping else { return }
        stopping = true
        running.cancel()
    }

    /// Returns once no import is running (tests).
    func finished() async { await running?.value }

    /// The picked file, from the Files picker (a security-scoped URL).
    func importFile(at url: URL) async {
        errorText = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let read: Result<[SavedSpot], MapsImportError> = await Task.detached(priority: .userInitiated) { () -> Result<[SavedSpot], MapsImportError> in
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                return .success(try GoogleTakeout.spots(fromFile: data, named: name))
            } catch let error as MapsImportError {
                return .failure(error)
            } catch {
                return .failure(.unreadable)
            }
        }.value
        switch read {
        case .success(let spots): await run(spots)
        case .failure(let error): errorText = MapsImportCopy.readError(error)
        }
    }

    /// Matches and saves. Already in Want to try: left alone and not counted.
    ///
    /// Every spot to match goes to Review first and leaves it as it's saved. A long list takes many
    /// minutes, so stopping it, or iOS closing Lore part way, loses nothing.
    func run(_ spots: [SavedSpot]) async {
        // The account these places are for. A session the server ended leaves this running, and the
        // rest used to be saved to whoever signed in next.
        let owner = SupabaseAPI.shared.userId
        // Before the first wait: the sheet stayed on its steps meanwhile, and could be closed.
        phase = .matching(done: 0, total: spots.count)
        let wantToTry: [MapsKnownPlace]
        do {
            wantToTry = try await SupabaseAPI.shared.fetchWantToTry()
                .filter { !$0.isDone }
                .map { MapsKnownPlace(name: $0.placeName, latitude: $0.lat, longitude: $0.lng) }
        } catch {
            wantToTry = []  // The server still refuses a second open row with the same name.
        }
        // Off the main thread: a long list is compared with itself, and the page froze meanwhile.
        let plan = await Task.detached(priority: .userInitiated) { [wantToTry] in
            MapsImportMatcher.plan(spots, wantToTry: wantToTry)
        }.value
        guard isStillSignedIn(as: owner) else {
            phase = .stopped(added: 0, waiting: 0)
            return
        }
        let total = plan.toMatch.count
        var added = 0
        var waiting = total
        var unsaved = 0
        store.addToReview(plan.toMatch)
        phase = .matching(done: 0, total: total)

        for (i, spot) in plan.toMatch.enumerated() {
            if Task.isCancelled || !isStillSignedIn(as: owner) { break }
            if let place = await match(spot), isStillSignedIn(as: owner) {
                let draft = WantToTryDraft(placeName: place.name, placeId: nil,
                                           lat: place.latitude ?? spot.latitude, lng: place.longitude ?? spot.longitude)
                switch await draft.save() {
                case .added:
                    added += 1
                    waiting -= 1
                    store.removeFromReview(spot)
                case .alreadyOpen:
                    waiting -= 1
                    store.removeFromReview(spot)
                // Not lost: it stays in Review, where Find it saves it again.
                case .failed: unsaved += 1
                }
            }
            phase = .matching(done: i + 1, total: total)
        }

        store.importDone = true
        review = store.review
        // "Had no match" isn't true of a place that was found and couldn't be saved.
        phase = Task.isCancelled || unsaved > 0 || !isStillSignedIn(as: owner) ? .stopped(added: added, waiting: waiting)
                                 : .result(added: added, unmatched: waiting)
    }

    /// A place Lore knows, else the Apple Maps place the spot is (`MapsImportMatcher.bestMatch`).
    private func match(_ spot: SavedSpot) async -> MapsKnownPlace? {
        if let known = MapsImportMatcher.bestMatch(for: spot, among: knownPlaces) { return known }
        let near = (spot.latitude).flatMap { lat in spot.longitude.map { ImportSpot(latitude: lat, longitude: $0) } }
            ?? usualSpot
        for attempt in 0..<2 {
            try? await Task.sleep(nanoseconds: lookupSpacing * UInt64(attempt * 2 + 1))
            if Task.isCancelled { return nil }
            do {
                let found = try await lookup.places(named: MapsImportMatcher.searchQuery(for: spot), city: nil, near: near)
                let candidates = found.map { MapsKnownPlace(name: $0.name, latitude: $0.latitude, longitude: $0.longitude, address: $0.area) }
                return MapsImportMatcher.bestMatch(for: spot, among: candidates)
            } catch {
                continue  // Offline, timed out or too many lookups: one more try, a bit later.
            }
        }
        return nil
    }

    // MARK: Review

    func skip(_ spot: SavedSpot) {
        store.removeFromReview(spot)
        review = store.review
    }

    func resolved(_ spot: SavedSpot) {
        store.removeFromReview(spot)
        review = store.review
    }
}

// MARK: - One shared place

/// A place to save, from a lore://save link or a pasted Maps link.
struct MapsSaveRequest: Identifiable {
    let id = UUID()
    let place: SharedMapsPlace
}

/// Holds a lore://save link until RootView shows "Save to Want to try" (signed in, on screen).
/// Used on the main thread only (like `RankTooRouter`).
final class MapsSaveRouter: ObservableObject {
    static let shared = MapsSaveRouter()
    @Published var request: MapsSaveRequest? = nil

    func open(_ place: SharedMapsPlace) { request = MapsSaveRequest(place: place) }
}

/// Short links (maps.app.goo.gl) carry no place: follow the redirect to the full link and read it.
enum MapsLinkResolver {
    static func resolve(_ place: SharedMapsPlace) async -> SharedMapsPlace {
        guard place.needsResolving, let link = place.link, let url = URL(string: link) else { return place }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              var final = response.url else { return place }
        // Google's cookie page carries the real link in `continue`.
        if final.host?.lowercased().hasPrefix("consent.") == true,
           let next = URLComponents(url: final, resolvingAgainstBaseURL: false)?
               .queryItems?.first(where: { $0.name == "continue" })?.value,
           let nextURL = URL(string: next) {
            final = nextURL
        }
        guard var full = MapsLink.parse(final), !full.needsResolving else { return place }
        if full.name == nil { full.name = place.name }
        return full
    }
}
