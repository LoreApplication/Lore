import Foundation

// A venue page: the place page of a bar or restaurant that signed the permission form
// (docs/venue-pilot.md), with its own logo, photos, hours and links. Pure logic only: reading a row,
// which place it belongs to, and what shows. The table and its rules are
// supabase/migrations/20261228121000_venue_pages.sql.

/// One row of `venues`. What isn't safe to show or open is left out, never guessed.
public struct VenueInfo: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let applePlaceId: String?
    /// Paths in the `venue-media` bucket.
    public let logoPath: String?
    public let photoPaths: [String]
    /// "Mon to Thu, 5 PM to 2 AM", one line each, as the venue writes them.
    public let hours: [String]
    public let website: URL?
    public let booking: URL?
    public let instagram: String?

    /// The bucket its files are in.
    public static let bucket = "venue-media"
    /// The columns the app asks for: the ones it may read.
    public static let columns = "id,name,latitude,longitude,apple_place_id,logo_path,photo_paths,hours,website_url,booking_url,instagram"
    static let mostPhotos = 10
    static let mostHours = 7

    enum CodingKeys: String, CodingKey {
        case id, name, latitude, longitude, hours, instagram
        case applePlaceId = "apple_place_id"
        case logoPath = "logo_path"
        case photoPaths = "photo_paths"
        case website = "website_url"
        case booking = "booking_url"
    }

    public init(id: String, name: String, latitude: Double, longitude: Double, applePlaceId: String? = nil,
                logoPath: String? = nil, photoPaths: [String] = [], hours: [String] = [], website: String? = nil,
                booking: String? = nil, instagram: String? = nil) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.applePlaceId = applePlaceId
        self.logoPath = logoPath
        self.photoPaths = Array(photoPaths.filter { !$0.isEmpty }.prefix(Self.mostPhotos))
        self.hours = Array(hours.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(Self.mostHours))
        self.website = Self.link(website)
        self.booking = Self.link(booking)
        self.instagram = instagram.flatMap(Self.handle)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id),
                  name: try c.decode(String.self, forKey: .name),
                  latitude: try c.decode(Double.self, forKey: .latitude),
                  longitude: try c.decode(Double.self, forKey: .longitude),
                  applePlaceId: try c.decodeIfPresent(String.self, forKey: .applePlaceId),
                  logoPath: try c.decodeIfPresent(String.self, forKey: .logoPath),
                  photoPaths: try c.decodeIfPresent([String].self, forKey: .photoPaths) ?? [],
                  hours: try c.decodeIfPresent([String].self, forKey: .hours) ?? [],
                  website: try c.decodeIfPresent(String.self, forKey: .website),
                  booking: try c.decodeIfPresent(String.self, forKey: .booking),
                  instagram: try c.decodeIfPresent(String.self, forKey: .instagram))
    }

    /// Only https opens.
    private static func link(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func handle(_ text: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._")
        return (1...30).contains(text.count) && text.allSatisfy(allowed.contains) ? text : nil
    }

    public var placeRef: PlaceRef {
        PlaceRef(name: name, placeId: applePlaceId, latitude: latitude, longitude: longitude)
    }
}

/// A link on a venue page.
public struct VenueLink: Equatable, Identifiable, Sendable {
    public let title: String
    /// Its SF Symbol.
    public let symbol: String
    public let url: URL
    public var id: String { title }
}

public enum VenuePage {
    public static let hoursTitle = "Hours"
    public static let goesWithTitle = "Goes well with"
    /// The most places in "Goes well with".
    public static let mostPairs = 3

    /// Whose photos, hours and links these are.
    public static func sourceLine(_ venue: VenueInfo) -> String { "Photos, hours and links from \(venue.name)" }

    /// The venue this place is: its Apple Maps id, or its name within a short walk (`PlaceMatch`). A name
    /// alone is never enough: another bar may have it. Someone's home is never a venue.
    public static func venue(for place: PlaceRef, in venues: [VenueInfo]) -> VenueInfo? {
        guard !place.isPrivate else { return nil }
        if let id = place.placeId, let hit = venues.first(where: { $0.applePlaceId == id }) { return hit }
        guard let at = place.coordinate else { return nil }
        return venues.compactMap { venue -> (venue: VenueInfo, meters: Double)? in
            guard let spot = venue.placeRef.coordinate, PlaceMatch.same(place, venue.placeRef) else { return nil }
            return (venue, spot.distance(to: at))
        }.min { $0.meters < $1.meters }?.venue
    }

    /// Booking first: it's what someone planning a night needs.
    public static func links(_ venue: VenueInfo) -> [VenueLink] {
        let instagram = venue.instagram.flatMap { URL(string: "https://www.instagram.com/\($0)/") }
        let all: [(title: String, symbol: String, url: URL?)] = [
            ("Book a table", "calendar", venue.booking), ("Website", "globe", venue.website),
            ("Instagram", "camera", instagram),
        ]
        return all.compactMap { link in link.url.map { VenueLink(title: link.title, symbol: link.symbol, url: $0) } }
    }

    /// The places people go right before or after, from `venue_goes_with`: each once, on the map, and
    /// never the venue itself.
    public static func goesWith(_ rows: [PopularSpotRow], venue: VenueInfo) -> [PlaceRef] {
        var out: [PlaceRef] = []
        for row in rows {
            guard let lat = row.latitude, let lng = row.longitude else { continue }
            let at = ExploreCoordinate(latitude: lat, longitude: lng)
            let place = PlaceRef(name: row.name, latitude: lat, longitude: lng,
                                 area: at.isValid ? at.nearestNeighborhood ?? ExploreServerData.shortArea(row.area) : nil)
            guard place.coordinate != nil, !PlaceMatch.same(place, venue.placeRef),
                  !out.contains(where: { PlaceMatch.same($0, place) }) else { continue }
            out.append(place)
        }
        return Array(out.prefix(mostPairs))
    }
}

/// "Loved this week in the West Village": up to 3 places several people loved in the last 7 days, from
/// `city_pulse`. The server sends none until enough different people are behind each one
/// (supabase/migrations/20261228121000_venue_pages.sql); then there's no row at all.
public struct CityPulse: Equatable {
    /// "West Village".
    public let area: String
    public let places: [ExploreServerModules.HotPlace]

    public static let mostPlaces = 3

    public init(area: String, places: [ExploreServerModules.HotPlace]) {
        self.area = area
        self.places = places
    }

    /// "Loved", not "most loved": the server sorts in buckets, so it never says which was loved most.
    public var title: String { "Loved this week " + WeekRhythm.inArea(area) }

    /// The neighborhood asked about, and where its middle is: never where you are.
    public static func neighborhood(near center: ExploreCoordinate) -> ExploreNeighbourhood? {
        let name = center.nearestNeighborhood
        return ExploreNeighbourhoods.newYork.first { $0.name == name }
    }

    /// Only places in that neighborhood, by Lore's own map of them, so the title is true. Nil with none.
    public static func make(_ rows: [PopularSpotRow], in hood: ExploreNeighbourhood) -> CityPulse? {
        var seen = Set<String>()
        let places = ExploreServerData.modules(spots: rows, heat: [], routes: []).hotPlaces.filter { place in
            place.coordinate?.nearestNeighborhood == hood.name && seen.insert(place.id).inserted
        }
        guard !places.isEmpty else { return nil }
        return CityPulse(area: hood.name, places: Array(places.prefix(mostPlaces)))
    }
}
