import Foundation
import MapKit
import Combine
import LoreCore
import DeepvisionVision

struct PlaceResult {
    let name: String
    let category: Category
    let tag: String?
    let area: String?
    let price: Int?
    /// kept so we can resolve a typed suggestion straight to a full place without re-searching
    let completion: MKLocalSearchCompletion?
    /// Where the place is, once MapKit has resolved it. A typed name that never resolves keeps nil.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Same coordinate, under the names the want-to-try list uses.
    var lat: Double? = nil
    var lng: Double? = nil
    /// MapKit has no stable place id on iOS 17 (`MKMapItem.identifier` is iOS 18),
    /// so this stays nil for now.
    var placeId: String? = nil
    /// True once `MKLocalSearch` matched a real place. False for a bare suggestion, and for a
    /// lookup that failed, timed out, or found nothing (search down, no signal).
    var resolved: Bool = false
    /// "79 MacDougal St", for telling same-name places apart in stop search. A bare suggestion
    /// carries Apple's own address line here.
    var street: String? = nil
    /// "Greenwich Village".
    var neighborhood: String? = nil
}

extension PlaceResult {
    /// What stop search's map and its rows need (`StopSearchMapModel`).
    var mapSpot: StopSearchMapModel.Spot {
        StopSearchMapModel.Spot(name: name, street: street, neighborhood: neighborhood, area: area,
                                latitude: latitude, longitude: longitude)
    }
}

extension StopDraft {
    /// Fills in what a finished lookup found, and clears `pending` either way.
    /// `chosen` and `chosenSubtype` are the category chips the person had picked. They're kept
    /// when search has nothing better: the lookup failed, or (for a typed name) the match
    /// isn't one of our categories.
    mutating func apply(_ place: PlaceResult, chosen: Category, chosenSubtype: String? = nil,
                        typed: Bool) {
        pending = false
        // Apple Maps has no club category: a club comes back as nightlife, which maps to Drinks.
        let clubAsBar = chosen == .club && place.category == .drinks
        let known = place.resolved && !(typed && place.category == .other) && !clubAsBar
        guard known else {
            category = chosen
            subtype = chosen == .activity ? chosenSubtype : nil
            if place.resolved {
                area = place.area
                latitude = place.latitude
                longitude = place.longitude
            }
            return
        }
        // A typed name stays as typed; a picked suggestion takes the place's own name.
        if !typed, !place.name.isEmpty { name = place.name }
        category = place.category
        subtype = place.tag ?? (place.category == .activity ? chosenSubtype : nil)
        area = place.area
        price = place.price
        latitude = place.latitude
        longitude = place.longitude
    }
}

/// Maps Apple's point-of-interest categories onto our six app categories.
private func mapCategory(_ poi: MKPointOfInterestCategory?) -> (Category, String?) {
    guard let poi = poi else { return (.other, nil) }
    switch poi {
    case .restaurant, .bakery, .foodMarket:
        return (.dinner, "Restaurant")
    case .cafe:
        return (.coffee, "Cafe")
    case .nightlife, .brewery, .winery:
        return (.drinks, "Bar")
    // Activity tags reuse the words in `ACTIVITY_TYPES` where one fits.
    case .movieTheater: return (.activity, "Movie")
    case .museum: return (.activity, "Museum")
    case .theater: return (.activity, "Theater")
    case .stadium: return (.activity, "Sporting event")
    case .park, .nationalPark, .beach, .campground, .marina:
        return (.activity, "Outdoors")
    case .amusementPark: return (.activity, "Amusement park")
    case .aquarium: return (.activity, "Aquarium")
    case .zoo: return (.activity, "Zoo")
    case .fitnessCenter: return (.activity, "Fitness")
    default:
        return (.other, nil)
    }
}

private func areaString(from placemark: CLPlacemark) -> String? {
    placeAreaLabel(city: placemark.locality, region: placemark.administrativeArea,
                   country: placemark.country, countryCode: placemark.isoCountryCode)
}

private func mapItemToResult(_ item: MKMapItem, completion: MKLocalSearchCompletion? = nil) -> PlaceResult {
    let (cat, tag) = mapCategory(item.pointOfInterestCategory)
    let coord = item.placemark.coordinate
    let hasCoord = CLLocationCoordinate2DIsValid(coord)
    let lat = hasCoord ? coord.latitude : nil
    let lng = hasCoord ? coord.longitude : nil
    return PlaceResult(
        name: item.name ?? completion?.title ?? "",
        category: cat,
        tag: tag,
        area: areaString(from: item.placemark),
        price: nil,
        completion: completion,
        latitude: lat,
        longitude: lng,
        lat: lat,
        lng: lng,
        resolved: true,
        street: streetLine(item.placemark),
        neighborhood: item.placemark.subLocality
    )
}

/// "79 MacDougal St": the house number and the street, or whichever of them there is.
private func streetLine(_ placemark: CLPlacemark) -> String? {
    let line = [placemark.subThoroughfare, placemark.thoroughfare].compactMap { $0 }.joined(separator: " ")
    return line.isEmpty ? nil : line
}

/// How long a lookup may run before the stop is added without it.
private let placeLookupTimeout: TimeInterval = 8

private final class LookupState { var finished = false }

/// Runs one `MKLocalSearch` and returns its first match, or nil when it fails, finds nothing,
/// or takes longer than `placeLookupTimeout`. A stop waits on this before it can be ranked,
/// so it must always come back.
@MainActor
private func firstMapItem(_ request: MKLocalSearch.Request) async -> MKMapItem? {
    let perf = PerfSignpost.begin("place.lookup")
    defer { PerfSignpost.end(perf) }
    let search = MKLocalSearch(request: request)
    let state = LookupState()
    return await withCheckedContinuation { (cont: CheckedContinuation<MKMapItem?, Never>) in
        // MapKit calls this back on the main thread, the same one the timeout uses.
        search.start { response, _ in
            guard !state.finished else { return }
            state.finished = true
            cont.resume(returning: response?.mapItems.first)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + placeLookupTimeout) {
            guard !state.finished else { return }
            state.finished = true
            search.cancel()
            cont.resume(returning: nil)
        }
    }
}

/// Looks up places for a suggested past night (docs/onboarding-imports-plan.md). Tests use a fake.
@MainActor
protocol ImportPlaceSearching {
    /// Places people go at night around a spot.
    func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace]
    /// The same within `radius` meters (`photoStopRadius`: wider for a vague photo location). A
    /// requirement, so a call through the protocol reaches Apple Maps' own version.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace]
    /// Places with this name: in `city` when the event names one, otherwise around `near`.
    func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace]
}

extension ImportPlaceSearching {
    /// Stand-ins answer the same whatever the radius.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude)
    }
}

/// Places from two lookups as one list, each place once: the nightlife lookup's first, so a busy
/// block's restaurants can't crowd its bars out of Apple's capped answer.
func mergedPlaces<P>(_ first: [P], _ second: [P], name: (P) -> String,
                     spot: (P) -> (latitude: Double, longitude: Double)) -> [P] {
    var out = first
    for p in second where !out.contains(where: { o in
        name(o).lowercased() == name(p).lowercased()
            && distanceMeters(spot(o).latitude, spot(o).longitude, spot(p).latitude, spot(p).longitude) <= 30
    }) {
        out.append(p)
    }
    return out
}

/// Apple Maps. Gets a coordinate, or a place's name and city, never photos, times or event names.
@MainActor
struct AppleMapsImportPlaces: ImportPlaceSearching {
    struct TimedOut: Error {}

    /// The kinds of place a photo can be matched to: where a night out goes, and the hotels,
    /// landmarks and places of worship people visit. The same list the Deepvision test harness
    /// uses (`DeepvisionMapKinds`). Shops, banks and grocery stores would only be noise.
    private static var nightKinds: [MKPointOfInterestCategory] { DeepvisionMapKinds.photoStop }

    func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude,
                         radius: NightImportConfig.standard.maxPlaceMeters)
    }

    /// Bars first, then everything a night out goes to: Apple caps each answer, and in a dense
    /// block one lookup of every kind can come back all restaurants.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace] {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        func lookup(_ kinds: [MKPointOfInterestCategory]) async throws -> [ImportPlace] {
            let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
            return try await find(MKLocalSearch(request: request))
        }
        let bars = try await lookup(nightlifeKinds)
        let all = try await lookup(Self.nightKinds)
        return mergedPlaces(bars, all, name: \.name, spot: { (latitude: $0.latitude, longitude: $0.longitude) })
    }

    func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
        try await find(MKLocalSearch(request: Self.request(named: name, city: city, near: near)))
    }

    /// The city goes in the words, so a dinner in Austin isn't looked up around home.
    static func request(named name: String, city: String?, near: ImportSpot?) -> MKLocalSearch.Request {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = [name, city].compactMap { $0 }.joined(separator: ", ")
        request.resultTypes = .pointOfInterest
        if city == nil, let near {
            let across = NightImportConfig.standard.cityMeters * 2
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude),
                latitudinalMeters: across, longitudinalMeters: across)
        }
        return request
    }

    /// Every match, or none when Apple found nothing. Throws when it couldn't look (offline, too
    /// many lookups, or past `placeLookupTimeout`), so a night isn't passed over for that.
    private func find(_ search: MKLocalSearch) async throws -> [ImportPlace] {
        let state = LookupState()
        let items: [MKMapItem] = try await withCheckedThrowingContinuation { cont in
            search.start { response, error in
                guard !state.finished else { return }
                state.finished = true
                if let response {
                    cont.resume(returning: response.mapItems)
                } else if let error, (error as? MKError)?.code != .placemarkNotFound {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: [])
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + placeLookupTimeout) {
                guard !state.finished else { return }
                state.finished = true
                search.cancel()
                cont.resume(throwing: TimedOut())
            }
        }
        return items.compactMap { item in
            let r = mapItemToResult(item)
            guard !r.name.isEmpty, let lat = r.latitude, let lng = r.longitude else { return nil }
            // A hotel, a landmark or a place of worship keeps its kind (`PlaceKind`), so the
            // scorer knows it from an office filed under Other, and it isn't called Dinner.
            let visitable = DeepvisionMapKinds.visitableKind(item.pointOfInterestCategory)
            return ImportPlace(name: r.name, category: visitable?.category ?? r.category,
                               subtype: visitable?.subtype ?? r.tag, area: r.area, latitude: lat, longitude: lng)
        }
    }
}

/// The part of `MKLocalSearchCompleter` that `VenueSearcher` drives, so tests can hand it a fake.
@MainActor
protocol PlaceCompleting: AnyObject {
    var queryFragment: String { get set }
}

extension MKLocalSearchCompleter: PlaceCompleting {}

/// Stop search's map: places for the typed text, each with its map spot and address. One search
/// per query (the completer's suggestions have neither). Tests and screenshots pass a fake.
@MainActor
protocol PlaceSpotFinding {
    /// Up to `limit` places, nearest the coordinate first when one is given. Empty when the
    /// search fails, finds nothing or is cancelled.
    func spots(for query: String, nearLatitude: Double?, longitude: Double?, limit: Int) async -> [PlaceResult]
}

/// Apple Maps: one `MKLocalSearch`, biased to your area when we know it.
@MainActor
struct AppleMapsSpotFinder: PlaceSpotFinding {
    func spots(for query: String, nearLatitude: Double?, longitude: Double?, limit: Int) async -> [PlaceResult] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        if let nearLatitude, let longitude {
            request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: nearLatitude, longitude: longitude),
                                                latitudinalMeters: 20_000, longitudinalMeters: 20_000)
        }
        let search = MKLocalSearch(request: request)
        let state = LookupState()
        let items: [MKMapItem] = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[MKMapItem], Never>) in
                search.start { response, _ in
                    guard !state.finished else { return }
                    state.finished = true
                    cont.resume(returning: response?.mapItems ?? [])
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + placeLookupTimeout) {
                    guard !state.finished else { return }
                    state.finished = true
                    search.cancel()
                    cont.resume(returning: [])
                }
            }
        } onCancel: {
            // A newer query took over. MapKit's callback (with an error), or the timeout, then
            // ends the wait.
            Task { @MainActor in search.cancel() }
        }
        return items.prefix(limit).map { mapItemToResult($0) }.filter { !$0.name.isEmpty }
    }
}

/// Drives the live autocomplete dropdown as the person types.
@MainActor
final class VenueSearcher: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    /// What the list shows: places with a map spot once stop search's own search has found them
    /// (`spotFinder`), else the completer's suggestions.
    @Published var results: [PlaceResult] = []
    @Published var isSearching = false
    @Published var hasError = false

    /// Stop search's map: at most this many places.
    static let spotLimit = 8

    private let completer: PlaceCompleting
    /// Nil everywhere but stop search, which shows its results on a map.
    private let spotFinder: PlaceSpotFinding?
    /// Typing pauses this long (ns) before the map's search runs: 300 ms in the app.
    private let spotDebounce: UInt64
    /// The text suggestions are wanted for. Empty once the field is cleared, so a late
    /// answer from MapKit can't reopen the list under an empty field.
    private var activeQuery = ""
    /// The completer's latest answer.
    private var suggestions: [PlaceResult] = []
    /// The map search's latest answer for some recent text. Kept while the next one runs, so the
    /// list doesn't flicker back to bare suggestions on every key.
    private var spots: [PlaceResult] = []
    private var spotTask: Task<Void, Never>?
    /// Where you are, if Location is already allowed: biases the map search. Never asks.
    var near: (latitude: Double, longitude: Double)?

    /// Tests pass a fake; the app uses `init()`, which makes the real MapKit completer.
    init(completer: PlaceCompleting, spotFinder: PlaceSpotFinding? = nil,
         spotDebounce: UInt64 = 300_000_000) {
        self.completer = completer
        self.spotFinder = spotFinder
        self.spotDebounce = spotDebounce
        super.init()
    }

    override convenience init() {
        self.init(findsSpots: false)
    }

    /// `findsSpots`: also run stop search's map search (coordinates and addresses).
    convenience init(findsSpots: Bool) {
        #if DEBUG
        // Simulator tests: made-up places, no MapKit and no network (FakeServerSeed.swift). The
        // made-up places already have their map spots.
        if FakeServer.isActive {
            let fake = FakePlaceCompleter()
            self.init(completer: fake)
            fake.owner = self
            return
        }
        #endif
        let mapKit = MKLocalSearchCompleter()
        mapKit.resultTypes = .pointOfInterest
        self.init(completer: mapKit, spotFinder: findsSpots ? AppleMapsSpotFinder() : nil)
        mapKit.delegate = self
    }

    func update(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            activeQuery = ""
            completer.queryFragment = ""
            spotTask?.cancel()
            spotTask = nil
            suggestions = []
            spots = []
            results = []
            isSearching = false
            hasError = false
            return
        }
        // Same text as the search already asked for (e.g. a trailing space was typed): MapKit
        // sends no new callback for an unchanged fragment, so turning the spinner on here would
        // leave it spinning for good.
        guard q != activeQuery else { return }
        activeQuery = q
        isSearching = true
        hasError = false
        completer.queryFragment = q
        findSpots(q)
    }

    /// One map search per pause in typing: the last one is cancelled when the text changes.
    private func findSpots(_ q: String) {
        guard let spotFinder else { return }
        spotTask?.cancel()
        let wait = spotDebounce
        let near = self.near
        spotTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard !Task.isCancelled else { return }
            let found = await spotFinder.spots(for: q, nearLatitude: near?.latitude, longitude: near?.longitude,
                                               limit: Self.spotLimit)
            guard !Task.isCancelled, let self, self.activeQuery == q else { return }
            self.showSpots(Array(found.prefix(Self.spotLimit)))
        }
    }

    /// The map search answered for the current text. Internal so tests can play an answer.
    func showSpots(_ places: [PlaceResult]) {
        guard !activeQuery.isEmpty else { return }
        spots = places
        if !places.isEmpty {
            isSearching = false
            hasError = false
        }
        refresh()
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results
        Task { @MainActor in
            self.showSuggestions(items.prefix(6).map { c in
                PlaceResult(name: c.title, category: .other, tag: c.subtitle.isEmpty ? nil : c.subtitle,
                            area: nil, price: nil, completion: c,
                            street: c.subtitle.isEmpty ? nil : c.subtitle)
            })
        }
    }

    /// The completer answered. Internal, not private, so tests can play a MapKit answer.
    func showSuggestions(_ places: [PlaceResult]) {
        guard !activeQuery.isEmpty else { return }
        suggestions = places
        isSearching = false
        refresh()
    }

    private func refresh() {
        results = spots.isEmpty ? suggestions : spots
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        ErrorReporter.shared.report(error, source: "place_search.complete")
        Task { @MainActor in
            guard !self.activeQuery.isEmpty else { return }
            self.suggestions = []
            self.isSearching = false
            self.refresh()
            // The map search may still have places; only say search is down when nothing shows.
            self.hasError = self.results.isEmpty
        }
    }

    /// Resolve a tapped autocomplete suggestion into a full, tagged place. A place from the map
    /// search is already resolved and comes back as it is.
    func resolve(_ result: PlaceResult) async -> PlaceResult {
        guard let completion = result.completion else { return result }
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .pointOfInterest
        guard let item = await firstMapItem(request) else { return result }
        return mapItemToResult(item, completion: completion)
    }
}

/// One-off lookup for a name the person typed by hand (no suggestion picked).
func classifyVenue(_ name: String) async -> PlaceResult {
    #if DEBUG
    if FakeServer.isActive { return FakePlaces.classify(name) }
    #endif
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = name
    request.resultTypes = .pointOfInterest
    guard let item = await firstMapItem(request) else {
        return PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }
    let resolved = mapItemToResult(item)
    // keep the name the person actually typed rather than the matched venue's official name
    return PlaceResult(name: name, category: resolved.category, tag: resolved.tag, area: resolved.area, price: resolved.price, completion: nil,
                       latitude: resolved.latitude, longitude: resolved.longitude,
                       lat: resolved.lat, lng: resolved.lng, placeId: resolved.placeId, resolved: true)
}

// MARK: - Nearby places for the morning draft

/// The kinds of place the morning draft looks for around a stop: everything `mapCategory` gives
/// one of our categories, and the hotels, landmarks and places of worship people visit
/// (`DeepvisionMapKinds`), so a pharmacy or a bank never becomes a stop. Not grocery stores or
/// gyms: they're everywhere in a city and never the night out.
private var nightDraftPlaceKinds: [MKPointOfInterestCategory] { DeepvisionMapKinds.morningDraft }

/// Bars, looked up on their own first (see `mergedPlaces`).
private var nightlifeKinds: [MKPointOfInterestCategory] { DeepvisionMapKinds.bars }

/// How long the morning draft waits for one stop's lookup before going on without it.
private let nearbyLookupTimeout: TimeInterval = 6

/// The places within `radius` meters of a stop ("the night writes itself"), from Apple Maps
/// (`MKLocalPointsOfInterestRequest`): bars first, then every kind (see `mergedPlaces`). Empty
/// when the lookups fail, find nothing or time out. `NightDraftRules.pickVenue` chooses among
/// them; the rest feed the stop's "Change" control.
@MainActor
func nearbyPlaces(latitude: Double, longitude: Double, radius: CLLocationDistance = 150) async -> [DraftPlaceCandidate] {
    let bars = await nearbyPlaces(latitude: latitude, longitude: longitude, radius: radius, kinds: nightlifeKinds)
    let all = await nearbyPlaces(latitude: latitude, longitude: longitude, radius: radius, kinds: nightDraftPlaceKinds)
    return mergedPlaces(bars, all, name: \.name, spot: { (latitude: $0.latitude, longitude: $0.longitude) })
}

@MainActor
private func nearbyPlaces(latitude: Double, longitude: Double, radius: CLLocationDistance,
                          kinds: [MKPointOfInterestCategory]) async -> [DraftPlaceCandidate] {
    let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard CLLocationCoordinate2DIsValid(center) else { return [] }
    let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
    request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
    let search = MKLocalSearch(request: request)
    let state = LookupState()
    let items: [MKMapItem] = await withCheckedContinuation { (cont: CheckedContinuation<[MKMapItem], Never>) in
        search.start { response, _ in
            guard !state.finished else { return }
            state.finished = true
            cont.resume(returning: response?.mapItems ?? [])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nearbyLookupTimeout) {
            guard !state.finished else { return }
            state.finished = true
            search.cancel()
            cont.resume(returning: [])
        }
    }
    return items.compactMap { item in
        let place = mapItemToResult(item)
        guard let lat = place.latitude, let lon = place.longitude, !place.name.isEmpty else { return nil }
        let visitable = DeepvisionMapKinds.visitableKind(item.pointOfInterestCategory)
        return DraftPlaceCandidate(name: place.name, category: visitable?.category ?? place.category,
                                   latitude: lat, longitude: lon, area: place.area,
                                   subtype: visitable?.subtype ?? place.tag)
    }
}
