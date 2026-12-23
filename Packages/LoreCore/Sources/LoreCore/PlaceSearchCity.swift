import Foundation

// MARK: - The city a place search stays in
//
// "Search another place" is asked about a night that already happened somewhere. Apple Maps treats a
// region as a hint, and answers a name it can't find nearby from anywhere in the world, so what it
// sends back is checked here against the night's city. Pure logic: the app hands over a place's city
// line and coordinate (`StopSearchMapModel.Spot`), or for a bare suggestion its address in words.
//
// - The city is the one on the place's city line ("Austin, TX"), as Apple names it.
// - New York is all five boroughs. Apple calls a place there "New York", "Brooklyn", "Astoria" or
//   "Flushing", so with a coordinate the city's own outline decides, and Hoboken stays out.
// - In Australia and Japan that line names a suburb or a ward ("Surry Hills", "Shibuya"), and some
//   stops have no line at all. There it's whatever is within `aroundMeters`.

public struct PlaceSearchCity: Equatable, Sendable {
    /// "New York", "Austin". Nil when only the coordinate is known.
    public let name: String?
    /// "TX", or the country where people say that instead ("France").
    let region: String?
    /// Where in the city the night was. Nil when only the name is known.
    public let latitude: Double?
    public let longitude: Double?
    public let isNewYork: Bool

    /// How far "around here" goes when there's no city line to go by.
    public static let aroundMeters = 20_000.0
    /// Two places with the same city line are in the same city up to this far apart. Past it they're
    /// two cities with one name.
    static let sameNameMeters = 80_000.0

    /// The city of a place, from its city line and its coordinate. Nil when it has neither.
    public init?(area: String?, latitude: Double?, longitude: Double?) {
        var spot: (latitude: Double, longitude: Double)?
        if let latitude, let longitude, ListsMap.isUsable(latitude: latitude, longitude: longitude) {
            spot = (latitude, longitude)
        }
        let line = Self.parts(ofArea: area)
        guard spot != nil || line.name != nil else { return nil }
        isNewYork = NewYorkCity.contains(name: line.name, region: line.region, spot: spot)
        name = isNewYork ? NewYorkCity.name : line.name
        region = isNewYork ? "NY" : line.region
        self.latitude = spot?.latitude
        self.longitude = spot?.longitude
    }

    public init?(_ spot: StopSearchMapModel.Spot) {
        self.init(area: spot.area, latitude: spot.latitude, longitude: spot.longitude)
    }

    /// The city a search on a night stays in: the city of the stop being replaced when it's known,
    /// else the one most of the night was in (the earlier one, when tied). Nil when no stop says.
    public static func ofNight(_ stops: [StopSearchMapModel.Spot],
                               replacing stop: StopSearchMapModel.Spot? = nil) -> PlaceSearchCity? {
        if let stop, let city = PlaceSearchCity(stop) { return city }
        var best: (city: PlaceSearchCity, count: Int)?
        for city in stops.compactMap({ PlaceSearchCity($0) }) {
            let count = stops.filter { city.contains($0) }.count
            if count > (best?.count ?? 0) { best = (city, count) }
        }
        return best?.city
    }

    // MARK: What's in it

    /// The place is in this city. A bare suggestion has no coordinate and no city line, only an
    /// address in words, and is in the city when the address says so.
    public func contains(_ place: StopSearchMapModel.Spot) -> Bool {
        guard let other = PlaceSearchCity(place) else { return isNamed(inAddress: place.street) }
        if isNewYork || other.isNewYork { return isNewYork && other.isNewYork }
        let apart = distance(to: other)
        guard let name, let otherName = other.name, !isSuburbNamed, !other.isSuburbNamed else {
            // Without two city names to compare, only near counts.
            return apart.map { $0 <= Self.aroundMeters } ?? false
        }
        guard Self.key(name) == Self.key(otherName) else { return false }
        if let region, let otherRegion = other.region, Self.key(region) != Self.key(otherRegion) { return false }
        return apart.map { $0 <= Self.sameNameMeters } ?? true
    }

    /// "79 MacDougal St, New York, NY 10012, United States" says New York. The street's own name
    /// ("New York Ave") and another state's city ("Brooklyn, MI") don't.
    func isNamed(inAddress address: String?) -> Bool {
        guard let address, let name else { return false }
        let parts = address.split(separator: ",").map { Self.key(Self.withoutPostcode(String($0))) }.filter { !$0.isEmpty }
        let names = isNewYork ? NewYorkCity.names : [Self.key(name)]
        // A state goes after its city everywhere people say one. A country may be left out, or be
        // said another way ("England").
        let state = region.flatMap { Self.isStateCode($0) ? Self.key($0) : nil }
        return parts.indices.contains { i in
            guard names.contains(parts[i]) else { return false }
            let rest = parts[(i + 1)...]
            guard let state, !rest.isEmpty else { return true }
            return rest.contains(state) || (isNewYork && rest.contains(Self.key(NewYorkCity.name)))
        }
    }

    // MARK: Where to look

    /// The region Apple Maps is asked to look in: all of New York, or around the stop.
    public var searchRegion: ListsMapRegion? {
        if isNewYork { return NewYorkCity.region }
        guard let latitude, let longitude else { return nil }
        return Self.region(latitude, longitude, metersTall: (name == nil ? Self.aroundMeters : 30_000) * 2, square: true)
    }

    /// How much of the city the search's map shows, top to bottom: about lower Manhattan to midtown
    /// and across to Brooklyn, with places a few blocks apart still told apart.
    static let mapMeters = 10_000.0

    /// Where the search's map sits: around the night's stop, or the middle of New York.
    public var mapRegion: ListsMapRegion? {
        if let latitude, let longitude {
            return Self.region(latitude, longitude, metersTall: Self.mapMeters, square: false)
        }
        guard isNewYork else { return nil }
        return Self.region(NewYorkCity.middle.latitude, NewYorkCity.middle.longitude, metersTall: Self.mapMeters, square: false)
    }

    private static func region(_ latitude: Double, _ longitude: Double, metersTall: Double, square: Bool) -> ListsMapRegion {
        let tall = metersTall / 111_000
        // A degree of longitude is shorter away from the equator.
        let wide = square ? min(360, tall / max(cos(latitude * .pi / 180), 0.01)) : tall
        return ListsMapRegion(centerLatitude: latitude, centerLongitude: longitude, latitudeDelta: tall, longitudeDelta: wide)
    }

    // MARK: Reading a city line

    /// "New York, NY" as its city and state (`placeAreaLabel`). One word alone ("Singapore") is a
    /// city, but a lone state code ("NY", a park with no city) isn't.
    private static func parts(ofArea area: String?) -> (name: String?, region: String?) {
        let parts = (area ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = parts.first else { return (nil, nil) }
        if parts.count == 1 { return isStateCode(first) ? (nil, first) : (first, nil) }
        return (first, parts.last)
    }

    private static func isStateCode(_ text: String) -> Bool {
        (2...3).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    /// Case, accents and dots don't make another city: "São Paulo" is "Sao Paulo".
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: ".", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "NY 10012" and "75004 Paris" without the numbers.
    private static func withoutPostcode(_ part: String) -> String {
        part.split(whereSeparator: \.isWhitespace).filter { !$0.contains(where: \.isNumber) }.joined(separator: " ")
    }

    /// Australia and Japan, where Apple's city line is a suburb's or a ward's.
    private var isSuburbNamed: Bool {
        guard let latitude, let longitude else { return false }
        let australia = (-44.0 ... -10.0).contains(latitude) && (112.0...154.0).contains(longitude)
        let japan = (30.0...46.0).contains(latitude) && (129.5...146.0).contains(longitude)
        return australia || japan
    }

    private func distance(to other: PlaceSearchCity) -> Double? {
        guard let latitude, let longitude, let lat = other.latitude, let lng = other.longitude else { return nil }
        return StopSearchMapModel.distanceMeters(fromLatitude: latitude, longitude: longitude, toLatitude: lat, longitude: lng)
    }
}

/// The five boroughs.
enum NewYorkCity {
    static let name = "New York"
    static let middle = (latitude: 40.7230, longitude: -73.9800)

    /// What an address calls the city as a whole or one of its boroughs.
    static let boroughs: Set<String> = ["new york", "new york city", "nyc", "manhattan", "brooklyn", "queens",
                                        "bronx", "the bronx", "staten island"]
    /// Queens addresses name the neighborhood instead. Those shared with Nassau County ("Floral
    /// Park") are left out: only a coordinate can tell.
    static let names: Set<String> = boroughs.union([
        "arverne", "astoria", "bayside", "bellerose", "breezy point", "briarwood", "cambria heights", "college point",
        "corona", "douglaston", "east elmhurst", "elmhurst", "far rockaway", "flushing", "forest hills", "fresh meadows",
        "glendale", "glen oaks", "hollis", "howard beach", "jackson heights", "jamaica", "jamaica estates", "kew gardens",
        "kew gardens hills", "laurelton", "little neck", "long island city", "maspeth", "middle village", "oakland gardens",
        "ozone park", "queens village", "rego park", "richmond hill", "ridgewood", "rockaway beach", "rockaway park",
        "rosedale", "saint albans", "south ozone park", "south richmond hill", "springfield gardens", "st albans",
        "sunnyside", "whitestone", "woodhaven", "woodside",
    ])

    /// The city's edge, clockwise from Staten Island's south-west tip: up the Arthur Kill, the middle
    /// of the harbor and the Hudson, along the Yonkers and Nassau lines, and out over the beaches.
    /// Good to a few blocks.
    static let outline: [(latitude: Double, longitude: Double)] = [
        (40.492, -74.262), (40.520, -74.252), (40.556, -74.221), (40.600, -74.206), (40.636, -74.190), (40.645, -74.150),
        (40.645, -74.085), (40.660, -74.060), (40.700, -74.030), (40.740, -74.019), (40.768, -74.010), (40.820, -73.968),
        (40.850, -73.952), (40.880, -73.936), (40.916, -73.921), (40.911, -73.897), (40.902, -73.862), (40.906, -73.848),
        (40.889, -73.822), (40.886, -73.780), (40.850, -73.765), (40.800, -73.760), (40.776, -73.738), (40.750, -73.708),
        (40.739, -73.700), (40.724, -73.713), (40.712, -73.727), (40.695, -73.726), (40.650, -73.726), (40.635, -73.745),
        (40.612, -73.747), (40.604, -73.738), (40.585, -73.737), (40.530, -73.940), (40.480, -74.200),
    ]

    static let region: ListsMapRegion = {
        let lats = outline.map(\.latitude), lngs = outline.map(\.longitude)
        let south = lats.min() ?? 0, north = lats.max() ?? 0, west = lngs.min() ?? 0, east = lngs.max() ?? 0
        return ListsMapRegion(centerLatitude: (south + north) / 2, centerLongitude: (west + east) / 2,
                              latitudeDelta: north - south, longitudeDelta: east - west)
    }()

    /// With a coordinate the outline decides, and the city line can only rule a place out (New
    /// Jersey) or keep one that's a block over the edge. Without one the names have to do.
    static func contains(name: String?, region: String?, spot: (latitude: Double, longitude: Double)?) -> Bool {
        let state = region.map(PlaceSearchCity.key)
        if let state, state != "ny", state != "new york" { return false }
        let named = name.map(PlaceSearchCity.key) ?? ""
        guard let spot else { return names.contains(named) }
        if isInside(spot) { return true }
        guard state != nil, boroughs.contains(named) else { return false }
        return StopSearchMapModel.distanceMeters(fromLatitude: middle.latitude, longitude: middle.longitude,
                                                 toLatitude: spot.latitude, longitude: spot.longitude) < 40_000
    }

    static func isInside(_ spot: (latitude: Double, longitude: Double)) -> Bool {
        var inside = false
        var j = outline.count - 1
        for i in outline.indices {
            let a = outline[i], b = outline[j]
            if (a.latitude > spot.latitude) != (b.latitude > spot.latitude),
               spot.longitude < (b.longitude - a.longitude) * (spot.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

// MARK: - What a search is limited to

/// How far a place search reaches.
public enum PlaceSearchScope: Equatable, Sendable {
    /// The night's city, and nothing outside it.
    case night(PlaceSearchCity)
    /// No stop says where the night was, but the phone does say where you are. That's only a guess
    /// (you may be adding last month's trip), so places around you win and others show when there
    /// are none.
    case around(PlaceSearchCity)
    /// Nothing says where: every answer shows.
    case anywhere

    public init(night: PlaceSearchCity?, userLatitude: Double? = nil, userLongitude: Double? = nil) {
        if let night {
            self = .night(night)
        } else if let here = PlaceSearchCity(area: nil, latitude: userLatitude, longitude: userLongitude) {
            self = .around(here)
        } else {
            self = .anywhere
        }
    }

    public var city: PlaceSearchCity? {
        switch self {
        case .night(let city), .around(let city): return city
        case .anywhere: return nil
        }
    }

    /// Nothing outside the city may show.
    public var isStrict: Bool {
        if case .night = self { return true }
        return false
    }

    /// For looking up a suggestion that was tapped. The person chose it, so a guess about where they
    /// are doesn't swap a bar in Austin for its namesake down the street.
    public var forPicked: PlaceSearchScope { isStrict ? self : .anywhere }

    /// The results that may show, in the order they came.
    public func filter<Place>(_ places: [Place], spot: (Place) -> StopSearchMapModel.Spot) -> [Place] {
        guard let city else { return places }
        let inCity = places.filter { city.contains(spot($0)) }
        return inCity.isEmpty && !isStrict ? places : inCity
    }

    /// Said when the city has nothing by that name.
    public var nothingFoundLine: String {
        "Nothing by that name \(city?.name.map { "in \($0)" } ?? "nearby"). Tap + to add it anyway."
    }
}
