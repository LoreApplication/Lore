import Foundation

// Explore's city view: instead of every route at once, soft glowing areas where nights are. The glow
// says two things: brighter where you've logged a night than where only others have (Noah, Dec 23), and
// a step brighter with more nights there (`ExploreGlow`, Dec 24). A few of yours have a gently pulsing light.
// Tap one and the map focuses that neighbourhood and the sheet pages through its nights.
//
// Computed on the phone from what Explore already loads (your people's posted nights, the
// server's unnamed crowd routes and its heat cells): no new server call.
//
// Rules (docs/emotion-guardrails.md, Map / Tonight / explore):
// - Only posted nights and the server's aggregates feed the glow. Recommendations are
//   suggestions, never drawn as heat, so they never light an area.
// - A highlight is yours or it isn't: never a count of people or nights, or how busy it is: the glow
//   has a few fixed steps, and no number is written anywhere.

// MARK: - Neighbourhoods

/// A named neighbourhood: where people say they went. Centres are approximate.
public struct ExploreNeighbourhood: Equatable, Hashable {
    public let name: String
    public let center: ExploreCoordinate

    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.center = ExploreCoordinate(latitude: latitude, longitude: longitude)
    }
}

/// The area a place belongs to: a named neighbourhood, or a ~1 km square of the map.
public struct ExploreArea: Equatable, Hashable {
    /// "hood:East Village" or "grid:4072,-5690".
    public let id: String
    /// Nil for a square with no neighbourhood near it.
    public let name: String?

    public init(id: String, name: String?) {
        self.id = id
        self.name = name
    }
}

public enum ExploreNeighbourhoods {
    /// New York, where Lore launches: the nightlife neighbourhoods people name.
    public static let newYork: [ExploreNeighbourhood] = [
        .init(name: "West Village", latitude: 40.7350, longitude: -74.0035),
        .init(name: "Greenwich Village", latitude: 40.7305, longitude: -73.9990),
        .init(name: "East Village", latitude: 40.7265, longitude: -73.9840),
        .init(name: "Lower East Side", latitude: 40.7195, longitude: -73.9880),
        .init(name: "SoHo", latitude: 40.7235, longitude: -74.0005),
        .init(name: "Nolita", latitude: 40.7225, longitude: -73.9955),
        .init(name: "Chinatown", latitude: 40.7155, longitude: -73.9975),
        .init(name: "Tribeca", latitude: 40.7165, longitude: -74.0085),
        .init(name: "FiDi", latitude: 40.7075, longitude: -74.0105),
        .init(name: "Chelsea", latitude: 40.7465, longitude: -74.0015),
        .init(name: "Flatiron", latitude: 40.7410, longitude: -73.9895),
        .init(name: "Gramercy", latitude: 40.7370, longitude: -73.9830),
        .init(name: "Murray Hill", latitude: 40.7480, longitude: -73.9760),
        .init(name: "Midtown", latitude: 40.7550, longitude: -73.9840),
        .init(name: "Hell's Kitchen", latitude: 40.7640, longitude: -73.9920),
        .init(name: "Upper West Side", latitude: 40.7870, longitude: -73.9755),
        .init(name: "Upper East Side", latitude: 40.7735, longitude: -73.9565),
        .init(name: "Harlem", latitude: 40.8115, longitude: -73.9465),
        .init(name: "Williamsburg", latitude: 40.7160, longitude: -73.9570),
        .init(name: "Greenpoint", latitude: 40.7300, longitude: -73.9540),
        .init(name: "Bushwick", latitude: 40.6960, longitude: -73.9170),
        .init(name: "DUMBO", latitude: 40.7033, longitude: -73.9880),
        .init(name: "Brooklyn Heights", latitude: 40.6960, longitude: -73.9955),
        .init(name: "Cobble Hill", latitude: 40.6860, longitude: -73.9960),
        .init(name: "Fort Greene", latitude: 40.6890, longitude: -73.9740),
        .init(name: "Prospect Heights", latitude: 40.6775, longitude: -73.9690),
        .init(name: "Park Slope", latitude: 40.6710, longitude: -73.9815),
        .init(name: "Gowanus", latitude: 40.6735, longitude: -73.9900),
        .init(name: "Bed-Stuy", latitude: 40.6870, longitude: -73.9420),
        .init(name: "Crown Heights", latitude: 40.6695, longitude: -73.9420),
        .init(name: "Long Island City", latitude: 40.7445, longitude: -73.9485),
        .init(name: "Astoria", latitude: 40.7645, longitude: -73.9235),
    ]

    /// A place belongs to the nearest neighbourhood centre within this distance.
    public static let matchMeters = 1_400.0
    /// Past every neighbourhood, a place falls in a square this many degrees on a side (about
    /// 1.1 km north to south and 1.1 km east to west at New York's latitude).
    public static let gridLatitude = 0.01
    public static let gridLongitude = 0.013

    /// The area `c` is in: the nearest named neighbourhood within `matchMeters`, else its square.
    public static func area(for c: ExploreCoordinate, in table: [ExploreNeighbourhood] = newYork) -> ExploreArea {
        var best: (hood: ExploreNeighbourhood, meters: Double)?
        for hood in table {
            let d = hood.center.distance(to: c)
            if d <= matchMeters, d < (best?.meters ?? .infinity) { best = (hood, d) }
        }
        if let best { return ExploreArea(id: "hood:" + best.hood.name, name: best.hood.name) }
        let row = Int((c.latitude / gridLatitude).rounded(.down))
        let col = Int((c.longitude / gridLongitude).rounded(.down))
        return ExploreArea(id: "grid:\(row),\(col)", name: nil)
    }

    /// The area a night is in: where most of its stops are; on a tie, its first stop's.
    public static func area(of route: ExploreRoute, in table: [ExploreNeighbourhood] = newYork) -> ExploreArea? {
        let areas = route.stops.map { area(for: $0.coordinate, in: table) }
        guard let first = areas.first else { return nil }
        var tally: [ExploreArea: Int] = [:]
        for a in areas { tally[a, default: 0] += 1 }
        let top = tally.values.max() ?? 0
        if tally[first] == top { return first }
        return areas.first { tally[$0] == top }
    }
}

// MARK: - Highlights

/// One glowing area on the city map.
public struct ExploreHighlight: Identifiable, Equatable {
    /// The area's id: the same area keeps its id as nights come and go, so its glow cross-fades.
    public let id: String
    /// The neighbourhood's name; nil for an unnamed square.
    public let name: String?
    /// Where the glow sits: the middle of the places in it.
    public let center: ExploreCoordinate
    /// How far the glow spreads, in meters.
    public let radiusMeters: Double
    /// You've logged a night here: it glows brighter than the rest.
    public let isYours: Bool
    /// How bright, 0 to 1 (`ExploreGlow`).
    public let glow: Double
    /// The nights in this area, in the order they were given.
    public let routeIds: [String]
    /// One of the areas you go to most: it gets a pulsing light.
    public let isLit: Bool

    public init(id: String, name: String?, center: ExploreCoordinate, radiusMeters: Double, isYours: Bool,
                glow: Double? = nil, routeIds: [String], isLit: Bool) {
        self.id = id
        self.name = name
        self.center = center
        self.radiusMeters = radiusMeters
        self.isYours = isYours
        self.glow = glow ?? ExploreGlow.strength(nights: routeIds.count, isYours: isYours)
        self.routeIds = routeIds
        self.isLit = isLit
    }

    /// The sheet's title for it.
    public var title: String { name ?? ExploreHighlights.unnamedTitle }

    /// VoiceOver: the name, and what the bright glow says.
    public var accessibilityLabel: String {
        isYours ? "\(title). You've been out here. Shows its nights." : "\(title). Shows its nights."
    }
}

public enum ExploreHighlights {
    /// The most areas that get a pulsing light.
    public static let maxLights = 4
    /// The glow's size: from the spread of its places, within these bounds.
    public static let minRadius = 350.0
    public static let maxRadius = 900.0
    /// What an area with no neighbourhood name is called.
    public static let unnamedTitle = "Around here"

    /// The glowing areas, the ones with the most nights first.
    ///
    /// - `routes`: every night of yours, and the area's posted nights (your friends', crowd
    ///   routes). A night adds once to each area its stops touch, and a night of yours makes it
    ///   yours. Picks are skipped: suggestions are never heat.
    /// - `heat`: the server's lit squares; each adds its strength (1...3) to its area.
    public static func make(routes: [ExploreRoute], heat: [ExploreServerModules.HeatCell] = [],
                            table: [ExploreNeighbourhood] = ExploreNeighbourhoods.newYork) -> [ExploreHighlight] {
        struct Pool {
            var area: ExploreArea
            var weight = 0.0
            /// The strongest of the server's squares here (1...3).
            var heat = 0
            var points: [(ExploreCoordinate, Double)] = []
            var routeIds: [String] = []
            var isYours = false
            var order: Int
        }
        var pools: [String: Pool] = [:]
        func pool(_ area: ExploreArea) -> Pool { pools[area.id] ?? Pool(area: area, order: pools.count) }

        for route in routes where route.kind != .pick {
            var touched = Set<String>()
            for stop in route.stops {
                let area = ExploreNeighbourhoods.area(for: stop.coordinate, in: table)
                var p = pool(area)
                p.points.append((stop.coordinate, 1))
                if route.kind == .mine { p.isYours = true }
                if touched.insert(area.id).inserted {
                    p.weight += 1
                    p.routeIds.append(route.id)
                }
                pools[area.id] = p
            }
        }
        for cell in heat where cell.coordinate.isValid {
            let area = ExploreNeighbourhoods.area(for: cell.coordinate, in: table)
            var p = pool(area)
            p.weight += Double(cell.strength)
            p.heat = max(p.heat, cell.strength)
            p.points.append((cell.coordinate, Double(cell.strength)))
            pools[area.id] = p
        }

        let ranked = pools.values.filter { $0.weight > 0 }.sorted { a, b in
            a.weight != b.weight ? a.weight > b.weight : a.order < b.order
        }
        let lit = Set(ranked.filter(\.isYours).prefix(maxLights).map(\.area.id))

        return ranked.map { p in
            let total = p.points.reduce(0) { $0 + $1.1 }
            let center = ExploreCoordinate(
                latitude: p.points.reduce(0) { $0 + $1.0.latitude * $1.1 } / total,
                longitude: p.points.reduce(0) { $0 + $1.0.longitude * $1.1 } / total)
            let spread = p.points.map { $0.0.distance(to: center) }.max() ?? 0
            return ExploreHighlight(id: p.area.id, name: p.area.name, center: center,
                                    radiusMeters: min(max(spread + 150, minRadius), maxRadius),
                                    isYours: p.isYours,
                                    glow: ExploreGlow.strength(nights: p.routeIds.count + p.heat, isYours: p.isYours),
                                    routeIds: p.routeIds, isLit: lit.contains(p.area.id))
        }
    }

    /// The highlight a tap at `c` lands on: the nearest whose glow (plus `slackMeters`, about a
    /// fingertip) covers it.
    public static func hit(_ c: ExploreCoordinate, in highlights: [ExploreHighlight],
                           slackMeters: Double = 0) -> ExploreHighlight? {
        highlights
            .map { ($0, $0.center.distance(to: c)) }
            .filter { $0.1 <= $0.0.radiusMeters + slackMeters }
            .min { $0.1 < $1.1 }?.0
    }

    /// The map when a highlight is open: the area and the night shown, with room around them.
    public static func focusRegion(_ highlight: ExploreHighlight?, route: ExploreRoute?) -> ExploreRegion? {
        var coords = route?.stops.map(\.coordinate) ?? []
        if let h = highlight {
            // The glow's edge north and south, so the whole area is in view.
            let dLat = h.radiusMeters / 111_000
            coords += [ExploreCoordinate(latitude: h.center.latitude + dLat, longitude: h.center.longitude),
                       ExploreCoordinate(latitude: h.center.latitude - dLat, longitude: h.center.longitude)]
        }
        return ExploreRegion.fitting(coords, padding: 1.5, minimumDelta: 0.012)
    }

    /// The nights in a highlight, in `order` (the sheet's browse order), then any others.
    public static func routes(in highlight: ExploreHighlight, from order: [ExploreRoute]) -> [ExploreRoute] {
        let ids = Set(highlight.routeIds)
        return order.filter { ids.contains($0.id) }
    }

    /// When each light starts its pulse, in seconds, so they twinkle rather than beat together.
    public static func lightDelays(count: Int, period: Double = 2.4) -> [Double] {
        guard count > 0 else { return [] }
        // Spread over one period in an order that never puts two neighbours in step: 0, ½, ¼, ¾ …
        let steps: [Double] = [0, 0.5, 0.25, 0.75, 0.125, 0.625, 0.375, 0.875]
        return (0..<count).map { steps[$0 % steps.count] * period }
    }
}

// MARK: - Place types

/// A place's type, for its glyph and colour on map badges, numbered stops and cards. The bundled
/// recommendations' categories (`NightRecommendation.Category`) are the shared vocabulary, so a
/// cocktail bar looks the same on a shelf and on the map; stops add coffee and activities.
public enum ExplorePlaceType: String, CaseIterable {
    case cocktailBar, wineBar, pub, dive, club, rooftop, restaurant, lateNight, coffee, activity, other

    public init(_ rec: NightRecommendation.Category) {
        self = ExplorePlaceType(rawValue: rec.rawValue) ?? .other
    }

    /// The kind of stop it is, for the picture that stands in for a missing photo.
    public var category: Category {
        switch self {
        case .cocktailBar, .wineBar, .pub, .dive, .rooftop: return .drinks
        case .club: return .club
        case .restaurant, .lateNight: return .dinner
        case .coffee: return .coffee
        case .activity: return .activity
        case .other: return .other
        }
    }

    /// The SF Symbol: the recommendations' own for their categories.
    public var symbolName: String {
        if let rec = NightRecommendation.Category(rawValue: rawValue) { return rec.symbolName }
        switch self {
        case .coffee: return "cup.and.saucer.fill"
        case .activity: return "ticket.fill"
        default: return "mappin"
        }
    }

    public var label: String {
        if let rec = NightRecommendation.Category(rawValue: rawValue) { return rec.label }
        switch self {
        case .coffee: return "Coffee"
        case .activity: return "Activity"
        default: return "Place"
        }
    }

    /// A stop's type from its stored category ("Drinks") and subtype ("Wine bar"), a MapKit
    /// point-of-interest category ("MKPOICategoryNightlife"), or a type's own raw value.
    public static func from(category raw: String?, subtype: String? = nil) -> ExplorePlaceType {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return .other }
        if let own = ExplorePlaceType(rawValue: raw) { return own }
        let sub = (subtype ?? "").lowercased()
        if sub.contains("rooftop") { return .rooftop }
        let key = (raw.hasPrefix("MKPOICategory") ? String(raw.dropFirst("MKPOICategory".count)) : raw).lowercased()
        switch key {
        case "drinks", "nightlife", "bar":
            if sub.contains("wine") { return .wineBar }
            if sub.contains("pub") || sub.contains("beer") || sub.contains("brew") { return .pub }
            if sub.contains("dive") { return .dive }
            return .cocktailBar
        case "dinner", "restaurant", "foodmarket", "food":
            return sub.contains("late") || sub.contains("pizza") || sub.contains("slice") ? .lateNight : .restaurant
        case "brewery": return .pub
        case "winery": return .wineBar
        case "distillery": return .cocktailBar
        case "club", "musicvenue", "music": return .club
        case "coffee", "cafe", "bakery", "dessert": return .coffee
        case "activity", "theater", "movietheater", "museum", "stadium", "bowling", "amusementpark", "park",
             "planetarium", "zoo", "aquarium", "conventioncenter", "fairground", "comedy":
            return .activity
        default: return .other
        }
    }
}
