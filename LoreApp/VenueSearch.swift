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

extension Venue {
    /// Where the stop is, for the city a search stays in (`PlaceSearchCity`).
    var searchSpot: StopSearchMapModel.Spot {
        StopSearchMapModel.Spot(name: name, area: area, latitude: latitude, longitude: longitude)
    }
}

extension StopDraft {
    /// Where the stop is, for the city a search stays in (`PlaceSearchCity`).
    var searchSpot: StopSearchMapModel.Spot {
        StopSearchMapModel.Spot(name: name, area: area, latitude: latitude, longitude: longitude)
    }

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

/// Runs one `MKLocalSearch` and returns its first match in `scope`, or nil when it fails, finds
/// nothing there, or takes longer than `placeLookupTimeout`. A stop waits on this before it can be
/// ranked, so it must always come back.
@MainActor
private func firstMapItem(_ request: MKLocalSearch.Request, in scope: PlaceSearchScope) async -> MKMapItem? {
    let perf = PerfSignpost.begin("place.lookup")
    defer { PerfSignpost.end(perf) }
    let search = MKLocalSearch(request: request)
    let state = LookupState()
    return await withCheckedContinuation { (cont: CheckedContinuation<MKMapItem?, Never>) in
        // MapKit calls this back on the main thread, the same one the timeout uses.
        search.start { response, _ in
            guard !state.finished else { return }
            state.finished = true
            cont.resume(returning: scope.filter(response?.mapItems ?? []) { mapItemToResult($0).mapSpot }.first)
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
    /// The same for a stop that started at `hour` (its own clock, 0 to 23): late at night Apple Maps
    /// is also asked which restaurants are bars too (`DeepvisionWordSearch`). A requirement, as above.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double, hour: Int?) async throws -> [ImportPlace]
    /// Places with this name: in `city` when the event names one, otherwise around `near`.
    func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace]
}

extension ImportPlaceSearching {
    /// Stand-ins answer the same whatever the radius.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude)
    }

    /// And whatever the hour.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double, hour: Int?) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude, radius: radius)
    }
}

/// Whether a photo's spot was a bar, restaurant, club or concert venue, for the past nights only that
/// makes one (`NightFinds.settled`). Answers are kept while Lore is open, so "Rank a few" after
/// sign-up doesn't ask again. Apple Maps gets the spot, and nothing else.
@MainActor
enum NightVenueLookup {
    private static var answers: [VenueCheck: Bool] = [:]

    static func ask(_ check: VenueCheck) async -> Bool? {
        if let known = answers[check] { return known }
        let answer = await DeepvisionMapLookup.isNightVenue(check, timeout: 2.5)
        if let answer { answers[check] = answer }
        return answer
    }
}

/// Apple Maps. Gets a coordinate and fixed words ("bar", "music venue"), or a place's name and city,
/// never photos, times or event names.
@MainActor
struct AppleMapsImportPlaces: ImportPlaceSearching {
    func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude,
                         radius: NightImportConfig.standard.maxPlaceMeters)
    }

    func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace] {
        try await places(nearLatitude: latitude, longitude: longitude, radius: radius, hour: nil)
    }

    /// The kinds of place a photo can be matched to (`DeepvisionMapKinds.photoStop`), and what only
    /// a search in words finds: the lookup the Deepvision test harness uses too. Throws when Apple
    /// Maps couldn't be asked, so a night isn't passed over for that.
    func places(nearLatitude latitude: Double, longitude: Double, radius: Double, hour: Int?) async throws -> [ImportPlace] {
        try await DeepvisionMapLookup.near(latitude: latitude, longitude: longitude, radius: radius, hour: hour,
                                           timeout: placeLookupTimeout)
            .compactMap { Self.place($0.item, kind: $0.kind, isBarToo: $0.isBarToo) }
    }

    func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
        try await DeepvisionMapLookup.items(MKLocalSearch(request: Self.request(named: name, city: city, near: near)),
                                            timeout: placeLookupTimeout)
            .compactMap { Self.place($0, kind: DeepvisionMapKinds.visitableKind($0.pointOfInterestCategory)) }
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

    /// A hotel, a gym or a music venue keeps its kind (`PlaceKind`), so the scorer knows it from an
    /// office filed under Other, and it isn't called Dinner.
    private static func place(_ item: MKMapItem, kind: (category: LoreCore.Category, subtype: String)?,
                              isBarToo: Bool = false) -> ImportPlace? {
        let r = mapItemToResult(item)
        guard !r.name.isEmpty, let lat = r.latitude, let lng = r.longitude else { return nil }
        return ImportPlace(name: r.name, category: kind?.category ?? r.category, subtype: kind?.subtype ?? r.tag,
                           area: r.area, latitude: lat, longitude: lng, isBarToo: isBarToo)
    }
}

private extension MKCoordinateRegion {
    init(_ r: ListsMapRegion) {
        self.init(center: CLLocationCoordinate2D(latitude: r.centerLatitude, longitude: r.centerLongitude),
                  span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta))
    }
}

private extension MKLocalSearch.Request {
    /// Looks in the scope's city. A region is only a hint to Apple Maps unless it's required, which
    /// takes iOS 18, so the answers are still checked (`PlaceSearchScope.filter`).
    func look(in scope: PlaceSearchScope) {
        guard let area = scope.city?.searchRegion else { return }
        region = MKCoordinateRegion(area)
        if #available(iOS 18.0, *), scope.isStrict { regionPriority = .required }
    }
}

/// The part of `MKLocalSearchCompleter` that `VenueSearcher` drives, so tests can hand it a fake.
@MainActor
protocol PlaceCompleting: AnyObject {
    var queryFragment: String { get set }
    /// Suggest places in this city.
    func look(in scope: PlaceSearchScope)
}

extension PlaceCompleting {
    /// Stand-ins answer the same wherever they look.
    func look(in scope: PlaceSearchScope) {}
}

extension MKLocalSearchCompleter: PlaceCompleting {
    func look(in scope: PlaceSearchScope) {
        region = scope.city?.searchRegion.map { MKCoordinateRegion($0) } ?? MKCoordinateRegion(.world)
        if #available(iOS 18.0, *) {
            regionPriority = scope.isStrict && scope.city?.searchRegion != nil ? .required : .default
        }
    }
}

/// Stop search's map: places for the typed text, each with its map spot and address. One search
/// per query (the completer's suggestions have neither). Tests and screenshots pass a fake.
@MainActor
protocol PlaceSpotFinding {
    /// Up to `limit` places in `scope`, best first. Empty when the search fails, finds nothing
    /// there or is cancelled.
    func spots(for query: String, in scope: PlaceSearchScope, limit: Int) async -> [PlaceResult]
}

/// Apple Maps: one `MKLocalSearch`, in the night's city, or biased to your area when that's all we know.
@MainActor
struct AppleMapsSpotFinder: PlaceSpotFinding {
    func spots(for query: String, in scope: PlaceSearchScope, limit: Int) async -> [PlaceResult] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        request.look(in: scope)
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
        // Kept to the city before the cut, so places elsewhere don't use up the list.
        return Array(scope.filter(items.map { mapItemToResult($0) }.filter { !$0.name.isEmpty }, spot: \.mapSpot)
            .prefix(limit))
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
    /// Both searches answered, and the night's city has nothing by that name.
    @Published private(set) var foundNothing = false
    /// The completer couldn't answer for the text in the field.
    private var suggestionsFailed = false
    /// Apple Maps couldn't be reached (or is taking too long), and the list is places this phone
    /// already knows (`PlacesOnPhone`).
    @Published private(set) var showsPhonePlaces = false
    /// The places this phone knows, read once per search. Nil: never offered (tests).
    var phonePlaces: (@MainActor () -> [[PhonePlace]])?
    private lazy var knownPlaces: [[PhonePlace]] = phonePlaces?() ?? []
    private var phoneTask: Task<Void, Never>?
    /// How long Apple Maps gets before those are shown.
    static let phonePlacesWait: TimeInterval = 4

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
    /// Which of the two searches have answered for the current text.
    private var suggestionsAnswered = false
    private var spotsAnswered = false
    /// The city results have to be in (stop search). Anywhere for the other searches.
    private(set) var scope: PlaceSearchScope = .anywhere

    /// Fewer letters than this aren't searched.
    static let minimumLetters = 2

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
        phonePlaces = { PhonePlaces.groups }
        mapKit.delegate = self
    }

    /// The text is long enough to search for.
    static func searches(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespaces).count >= minimumLetters
    }

    /// Keeps results to a city. What's already in the list is checked again, and text already typed
    /// is looked up there.
    func look(in scope: PlaceSearchScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        completer.look(in: scope)
        guard !activeQuery.isEmpty else { return }
        spotsAnswered = false
        refresh()
        findSpots(activeQuery)
    }

    func update(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard Self.searches(q) else {
            activeQuery = ""
            completer.queryFragment = ""
            phoneTask?.cancel()
            showsPhonePlaces = false
            spotTask?.cancel()
            spotTask = nil
            suggestions = []
            spots = []
            results = []
            isSearching = false
            hasError = false
            foundNothing = false
            return
        }
        // Same text as the search already asked for (e.g. a trailing space was typed): MapKit
        // sends no new callback for an unchanged fragment, so turning the spinner on here would
        // leave it spinning for good.
        guard q != activeQuery else { return }
        // Other text altogether (pasted, or typed over a selection): the last search's places aren't
        // about it. While it is only being typed further they stay, so the list doesn't flicker.
        if !Self.continues(activeQuery, q) {
            suggestions = []
            spots = []
            results = []
        }
        activeQuery = q
        isSearching = true
        hasError = false
        suggestionsFailed = false
        suggestionsAnswered = false
        spotsAnswered = false
        foundNothing = false
        completer.queryFragment = q
        findSpots(q)
        waitForMaps(q)
    }

    /// With no network at all, or no answer in a few seconds, the places this phone knows.
    private func waitForMaps(_ q: String) {
        phoneTask?.cancel()
        guard phonePlaces != nil else { return }
        // Already on the phone's places: the next letters are too, until Apple Maps answers.
        let wait = showsPhonePlaces || ConnectionWatch.shared.hasNoNetwork ? 0 : Self.phonePlacesWait
        phoneTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, let self, self.activeQuery == q, !self.suggestionsAnswered, self.spots.isEmpty else { return }
            self.suggestionsFailed = true
            self.isSearching = false
            self.refresh()
            self.hasError = self.results.isEmpty
        }
    }

    /// One text is the other typed further, or with letters taken back.
    private static func continues(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// One map search per pause in typing: the last one is cancelled when the text changes.
    private func findSpots(_ q: String) {
        guard let spotFinder else { return }
        spotTask?.cancel()
        let wait = spotDebounce
        let scope = self.scope
        spotTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard !Task.isCancelled else { return }
            let found = await spotFinder.spots(for: q, in: scope, limit: Self.spotLimit)
            guard !Task.isCancelled, let self, self.activeQuery == q else { return }
            self.showSpots(found)
        }
    }

    /// The map search answered for the current text. Internal so tests can play an answer.
    func showSpots(_ places: [PlaceResult]) {
        guard !activeQuery.isEmpty else { return }
        spots = places
        spotsAnswered = true
        refresh()
        if !results.isEmpty {
            isSearching = false
            hasError = false
        }
        // The suggestions had already failed, and these were the last chance of a place: say so. The
        // list used to go blank with nothing said.
        if suggestionsFailed && results.isEmpty { hasError = true }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results
        let query = completer.queryFragment
        Task { @MainActor in
            guard self.isCurrent(query) else { return }
            self.showSuggestions(items.prefix(6).map { c in
                PlaceResult(name: c.title, category: .other, tag: c.subtitle.isEmpty ? nil : c.subtitle,
                            area: nil, price: nil, completion: c,
                            street: c.subtitle.isEmpty ? nil : c.subtitle)
            })
        }
    }

    /// Whether an answer is for the text searched now. It arrives a moment after MapKit sent it, when
    /// the field may already say something else. Internal so tests can ask.
    func isCurrent(_ query: String) -> Bool { !activeQuery.isEmpty && query == completer.queryFragment }

    /// The completer answered. Internal, not private, so tests can play a MapKit answer.
    func showSuggestions(_ places: [PlaceResult]) {
        guard !activeQuery.isEmpty else { return }
        suggestions = places
        suggestionsAnswered = true
        suggestionsFailed = false
        isSearching = false
        refresh()
    }

    /// The list, kept to the city whatever the two searches sent.
    private func refresh() {
        let places = scope.filter(spots, spot: \.mapSpot)
        results = places.isEmpty ? scope.filter(suggestions, spot: \.mapSpot) : Array(places.prefix(Self.spotLimit))
        let known = results.isEmpty && suggestionsFailed
            ? scope.filter(PlacesOnPhone.matches(activeQuery, in: knownPlaces, limit: Self.spotLimit).map { PlaceResult($0) },
                           spot: \.mapSpot) : []
        if !known.isEmpty { results = known }
        if showsPhonePlaces != !known.isEmpty { showsPhonePlaces = !known.isEmpty }
        foundNothing = results.isEmpty && scope.isStrict && suggestionsAnswered && (spotsAnswered || spotFinder == nil)
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        ErrorReporter.shared.report(error, source: "place_search.complete")
        let query = completer.queryFragment
        Task { @MainActor in
            if self.isCurrent(query) { self.suggestionsDidFail() }
        }
    }

    /// The completer couldn't answer. Internal, not private, so tests can play a failure.
    func suggestionsDidFail() {
        guard !activeQuery.isEmpty else { return }
        suggestions = []
        suggestionsFailed = true
        isSearching = false
        refresh()
        // The map search may still have places; only say search is down when nothing shows.
        hasError = results.isEmpty
    }

    /// Resolve a tapped autocomplete suggestion into a full, tagged place. A place from the map
    /// search is already resolved and comes back as it is. One that turns out to be outside the
    /// night's city stays a bare name.
    func resolve(_ result: PlaceResult) async -> PlaceResult {
        guard let completion = result.completion else { return result }
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .pointOfInterest
        guard let item = await firstMapItem(request, in: scope.forPicked) else { return result }
        return mapItemToResult(item, completion: completion)
    }
}

/// One-off lookup for a name the person typed by hand (no suggestion picked), in the night's city
/// when the search has one.
func classifyVenue(_ name: String, in scope: PlaceSearchScope = .anywhere) async -> PlaceResult {
    #if DEBUG
    if FakeServer.isActive { return FakePlaces.classify(name) }
    #endif
    // Nothing to ask with: a place you've been to by that name, else the name alone, at once.
    if ConnectionWatch.shared.hasNoNetwork {
        if let known = await PlacesOnPhone.named(name, in: PhonePlaces.groups) { return PlaceResult(known) }
        return PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = name
    request.resultTypes = .pointOfInterest
    request.look(in: scope)
    guard let item = await firstMapItem(request, in: scope) else {
        return PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }
    let resolved = mapItemToResult(item)
    // keep the name the person actually typed rather than the matched venue's official name
    return PlaceResult(name: name, category: resolved.category, tag: resolved.tag, area: resolved.area, price: resolved.price, completion: nil,
                       latitude: resolved.latitude, longitude: resolved.longitude,
                       lat: resolved.lat, lng: resolved.lng, placeId: resolved.placeId, resolved: true)
}

// MARK: - Nearby places for the morning draft

/// How long the morning draft waits for one stop's lookup before going on without it.
private let nearbyLookupTimeout: TimeInterval = 6

/// The places within `radius` meters of a stop ("the night writes itself"), from Apple Maps
/// (`DeepvisionMapLookup`): everything `mapCategory` gives one of our categories, and the hotels,
/// landmarks, gyms and event spaces people go to (`DeepvisionMapKinds.morningDraft`), so a pharmacy
/// or a bank never becomes a stop. `hour` is when the stop started, on its own clock. Empty when the
/// lookup fails, finds nothing or times out. `NightDraftRules.pickVenue` chooses among them; the
/// rest feed the stop's "Change" control.
@MainActor
func nearbyPlaces(latitude: Double, longitude: Double, radius: CLLocationDistance = 150,
                  hour: Int? = nil) async -> [DraftPlaceCandidate] {
    guard CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) else { return [] }
    let found = (try? await DeepvisionMapLookup.near(latitude: latitude, longitude: longitude, radius: radius, hour: hour,
                                                     kinds: DeepvisionMapKinds.morningDraft,
                                                     timeout: nearbyLookupTimeout, partial: true)) ?? []
    return found.compactMap { one in
        let place = mapItemToResult(one.item)
        guard let lat = place.latitude, let lon = place.longitude, !place.name.isEmpty else { return nil }
        return DraftPlaceCandidate(name: place.name, category: one.kind?.category ?? place.category,
                                   latitude: lat, longitude: lon, area: place.area,
                                   subtype: one.kind?.subtype ?? place.tag, isBarToo: one.isBarToo)
    }
}
