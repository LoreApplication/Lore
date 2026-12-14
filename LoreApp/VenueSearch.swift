import Foundation
import MapKit
import Combine
import LoreCore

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
    let parts = [placemark.locality, placemark.administrativeArea].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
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
        resolved: true
    )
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

/// The part of `MKLocalSearchCompleter` that `VenueSearcher` drives, so tests can hand it a fake.
@MainActor
protocol PlaceCompleting: AnyObject {
    var queryFragment: String { get set }
}

extension MKLocalSearchCompleter: PlaceCompleting {}

/// Drives the live autocomplete dropdown as the person types.
@MainActor
final class VenueSearcher: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [PlaceResult] = []
    @Published var isSearching = false
    @Published var hasError = false

    private let completer: PlaceCompleting
    /// The text suggestions are wanted for. Empty once the field is cleared, so a late
    /// answer from MapKit can't reopen the list under an empty field.
    private var activeQuery = ""

    /// Tests pass a fake; the app uses `init()`, which makes the real MapKit completer.
    init(completer: PlaceCompleting) {
        self.completer = completer
        super.init()
    }

    override convenience init() {
        #if DEBUG
        // Simulator tests: made-up places, no MapKit and no network (FakeServerSeed.swift).
        if FakeServer.isActive {
            let fake = FakePlaceCompleter()
            self.init(completer: fake)
            fake.owner = self
            return
        }
        #endif
        let mapKit = MKLocalSearchCompleter()
        mapKit.resultTypes = .pointOfInterest
        self.init(completer: mapKit)
        mapKit.delegate = self
    }

    func update(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            activeQuery = ""
            completer.queryFragment = ""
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
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results
        Task { @MainActor in
            self.showSuggestions(items.prefix(6).map { c in
                PlaceResult(name: c.title, category: .other, tag: c.subtitle.isEmpty ? nil : c.subtitle,
                            area: nil, price: nil, completion: c)
            })
        }
    }

    /// The completer answered. Internal, not private, so tests can play a MapKit answer.
    func showSuggestions(_ places: [PlaceResult]) {
        guard !activeQuery.isEmpty else { return }
        results = places
        isSearching = false
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        ErrorReporter.shared.report(error, source: "place_search.complete")
        Task { @MainActor in
            guard !self.activeQuery.isEmpty else { return }
            self.results = []
            self.isSearching = false
            self.hasError = true
        }
    }

    /// Resolve a tapped autocomplete suggestion into a full, tagged place.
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
/// one of our categories, so a pharmacy or a bank never becomes a stop.
private let nightDraftPlaceKinds: [MKPointOfInterestCategory] = [
    .nightlife, .brewery, .winery, .restaurant, .bakery, .foodMarket, .cafe,
    .movieTheater, .museum, .theater, .stadium, .park, .beach, .marina,
    .amusementPark, .aquarium, .zoo, .fitnessCenter,
]

/// How long the morning draft waits for one stop's lookup before going on without it.
private let nearbyLookupTimeout: TimeInterval = 6

/// The places within `radius` meters of a stop ("the night writes itself"), from Apple Maps
/// (`MKLocalPointsOfInterestRequest`). Empty when the lookup fails, finds nothing or times out.
/// `NightDraftRules.pickVenue` chooses among them; the rest feed the stop's "Change" control.
@MainActor
func nearbyPlaces(latitude: Double, longitude: Double, radius: CLLocationDistance = 150) async -> [DraftPlaceCandidate] {
    let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard CLLocationCoordinate2DIsValid(center) else { return [] }
    let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
    request.pointOfInterestFilter = MKPointOfInterestFilter(including: nightDraftPlaceKinds)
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
        return DraftPlaceCandidate(name: place.name, category: place.category, latitude: lat, longitude: lon,
                                   area: place.area)
    }
}
