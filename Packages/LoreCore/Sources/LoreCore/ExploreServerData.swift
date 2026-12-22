import Foundation

// Explore's v2 layers from Ben's read-only RPCs (#240, docs/explore-v2-data.md, live as
// 20261214045056): `popular_spots`, `heat_cells`, `hot_routes` and `trend_lines`. Each returns no
// rows until enough real people are behind an answer; an empty answer means "Picks here". This
// file reads their rows and words the trends. None of them carries ids, names of people, dates or
// counts, and nothing here adds any.

/// The request side: windows are named, the coordinate is sent rounded to 2 decimals.
public enum ExploreServerRequest {
    public static func coordinate(_ c: ExploreCoordinate) -> (lat: Double, lng: Double) {
        ((c.latitude * 100).rounded() / 100, (c.longitude * 100).rounded() / 100)
    }

    /// `p_window`: "tonight", "weekend" or "month".
    public static func window(_ w: ExploreTimeWindow) -> String { w.rawValue }
}

/// One `popular_spots` row.
public struct PopularSpotRow: Decodable, Equatable {
    public let name: String
    public let area: String?
    public let category: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(name: String, area: String? = nil, category: String? = nil, latitude: Double? = nil,
                longitude: Double? = nil) {
        self.name = name
        self.area = area
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// One `heat_cells` row: a ~500 m square's centre and its strength (1...3).
public struct HeatCellRow: Decodable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public let strength: Int
}

/// One `hot_routes` row: 2–4 stops in order and a bucket ("3+", "10+", "20+").
public struct HotRouteRow: Decodable, Equatable {
    public let stops: [PopularSpotRow]
    public let peopleBucket: String?

    enum CodingKeys: String, CodingKey {
        case stops
        case peopleBucket = "people_bucket"
    }
}

/// One `trend_lines` row.
public struct TrendLineRow: Decodable, Equatable {
    public let period: String
    public let kind: String
    public let label: String
    public let direction: String
    public let strength: Int

    public init(period: String, kind: String, label: String, direction: String, strength: Int) {
        self.period = period
        self.kind = kind
        self.label = label
        self.direction = direction
        self.strength = strength
    }
}

/// One row that may not decode; nil then, so one bad row doesn't sink the answer.
private struct LenientRow<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public enum ExploreServerData {
    /// Rows of one RPC's answer; an unreadable row is skipped, not fatal.
    public static func rows<T: Decodable>(_ type: T.Type, from data: Data) -> [T] {
        ((try? JSONDecoder().decode([LenientRow<T>].self, from: data)) ?? []).compactMap(\.value)
    }

    /// The four answers as the map's layers. Places and stops without a valid coordinate are
    /// left off the map; a route needs at least 2 drawable stops. Trends are worded, at most 2.
    public static func modules(spots: [PopularSpotRow], heat: [HeatCellRow], routes: [HotRouteRow],
                               trends: [TrendLineRow]) -> ExploreServerModules {
        let places = spots.map { s -> ExploreServerModules.HotPlace in
            let c = coordinate(s.latitude, s.longitude)
            return .init(name: s.name, coordinate: c, area: shortArea(s.area), category: s.category)
        }
        let cells = heat.compactMap { h -> ExploreServerModules.HeatCell? in
            guard let c = coordinate(h.latitude, h.longitude) else { return nil }
            return .init(coordinate: c, strength: h.strength)
        }
        let crowd = routes.compactMap { r -> ExploreServerModules.CrowdRoute? in
            let stops = r.stops.compactMap { s -> ExploreStop? in
                guard let c = coordinate(s.latitude, s.longitude) else { return nil }
                return ExploreStop(name: s.name, coordinate: c, category: s.category)
            }
            guard stops.count >= 2 else { return nil }
            return .init(stops: stops, bucket: r.peopleBucket, title: crowdTitle(r.stops.map(\.category)))
        }
        var seen = Set<String>()
        let lines = trends.compactMap(trendText).filter { seen.insert($0).inserted }
        return ExploreServerModules(hotPlaces: places, heat: cells, crowdRoutes: crowd,
                                    trends: Array(lines.prefix(2)))
    }

    private static func coordinate(_ lat: Double?, _ lng: Double?) -> ExploreCoordinate? {
        guard let lat, let lng else { return nil }
        let c = ExploreCoordinate(latitude: lat, longitude: lng)
        return c.isValid ? c : nil
    }

    /// "Dinner, a bar, then a club": a crowd route's shape from its stops' categories. Nil when a
    /// stop's category doesn't say what it was.
    public static func crowdTitle(_ categories: [String?]) -> String? {
        let words = categories.map { c -> String? in
            switch c?.lowercased() {
            case "dinner": return "dinner"
            case "drinks": return "a bar"
            case "club": return "a club"
            case "activity": return "a show"
            case "coffee": return "coffee"
            default: return nil
            }
        }
        guard words.count >= 2, words.allSatisfy({ $0 != nil }) else { return nil }
        // The same kind twice in a row: "a bar, then another bar".
        var w: [String] = []
        for word in words.compactMap({ $0 }) {
            if let last = w.last, last == word || last == "another " + word.dropFirst(2) {
                w.append(word.hasPrefix("a ") ? "another " + word.dropFirst(2) : "more " + word)
            } else {
                w.append(word)
            }
        }
        let head = w.dropLast().joined(separator: ", ")
        let line = head + ", then " + w.last!
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// "Brooklyn, NY" → "Brooklyn": the area as people say it.
    public static func shortArea(_ area: String?) -> String? {
        guard let a = area?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty else { return nil }
        return a.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? a
    }

    /// A trend in words, without numbers: "Clubs are up this week", "Greenpoint is new this
    /// month". Nil for a row this build can't word.
    public static func trendText(_ t: TrendLineRow) -> String? {
        let when: String
        switch t.period {
        case "week": when = "this week"
        case "month": when = "this month"
        default: return nil
        }
        let what: String
        switch t.direction {
        case "up": what = "up"
        case "new": what = "new"
        default: return nil
        }
        switch t.kind {
        case "category":
            let noun: (word: String, plural: Bool)
            switch t.label.lowercased() {
            case "dinner": noun = ("Dinners out", true)
            case "drinks": noun = ("Drinks", true)
            case "club": noun = ("Clubs", true)
            case "activity": noun = ("Activities", true)
            case "coffee": noun = ("Coffee", false)
            default: return nil
            }
            return "\(noun.word) \(noun.plural ? "are" : "is") \(what) \(when)"
        case "area":
            guard let area = shortArea(t.label) else { return nil }
            return "\(area) is \(what) \(when)"
        default:
            return nil
        }
    }
}

extension ExploreServerModules {
    /// The popular places the list shows: the ones with a place on the map (a tile opens it
    /// there, so one without was a tile that did nothing), each once, in the server's order.
    public func listedHotPlaces(limit: Int = 8) -> [HotPlace] {
        var seen = Set<String>()
        let placed = hotPlaces.filter { $0.coordinate != nil && seen.insert($0.id).inserted }
        return Array(placed.prefix(max(0, limit)))
    }

    /// Every place the real layers cover, so Picks step back there (module by module, area by
    /// area) and stay everywhere else.
    public var coveredCoordinates: [ExploreCoordinate] {
        heat.map(\.coordinate) + crowdRoutes.flatMap { $0.stops.map(\.coordinate) } + hotPlaces.compactMap(\.coordinate)
    }

    /// The crowd routes as unnamed map routes: no person, no face, no score. The note is the
    /// server's bucket ("10+ people did this one this weekend"), never a raw count.
    public func crowdMapRoutes(window: ExploreTimeWindow) -> [ExploreRoute] {
        let when: String
        switch window {
        case .tonight: when = ""
        case .weekend: when = " this weekend"
        case .month: when = " this month"
        }
        // Keyed by the places, each once: keyed by position, the open route closed (or turned
        // into its neighbor) when a fresh answer came in another order.
        var seen = Set<String>()
        return crowdRoutes.compactMap { r in
            let id = Self.crowdRouteId(r.stops)
            guard seen.insert(id).inserted else { return nil }
            return ExploreRoute(id: id, kind: .crowd,
                         title: r.title ?? r.stops.map(\.name).joined(separator: " → "), stops: r.stops,
                         note: r.bucket.map { "\($0) people did this one\(when)" })
        }
    }

    /// "crowd:Lilia@40.7180,-73.9520|Union Pool@40.7150,-73.9520": the same for the same places.
    static func crowdRouteId(_ stops: [ExploreStop]) -> String {
        "crowd:" + stops.map { s in
            s.name + String(format: "@%.4f,%.4f", s.coordinate.latitude, s.coordinate.longitude)
        }.joined(separator: "|")
    }
}
