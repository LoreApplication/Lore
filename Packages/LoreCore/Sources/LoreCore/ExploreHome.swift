import Foundation

// Explore's home area (Noah, Dec 23): it opens on the neighborhoods you go out in, Manhattan until
// you've logged a night (or your friends' city, for someone clearly not in New York), and shows
// nights from there. A far-away friend's nights stay in the home feed. It never flies to where you are by itself: only the location button does, and then Explore
// is about the area around you. Foundation only (ExploreHomeTests).

/// The boroughs `ExploreNeighbourhoods.newYork` covers.
public enum ExploreBorough: String, CaseIterable, Hashable, Sendable {
    case manhattan, brooklyn, queens

    /// Past this far from every neighborhood Lore knows, a place is in none of them.
    static let matchMeters = 7_000.0

    private static let brooklynHoods: Set<String> = [
        "Williamsburg", "Greenpoint", "Bushwick", "DUMBO", "Brooklyn Heights", "Cobble Hill", "Fort Greene",
        "Prospect Heights", "Park Slope", "Gowanus", "Bed-Stuy", "Crown Heights",
    ]
    private static let queensHoods: Set<String> = ["Long Island City", "Astoria"]

    static func of(hood: String) -> ExploreBorough {
        brooklynHoods.contains(hood) ? .brooklyn : queensHoods.contains(hood) ? .queens : .manhattan
    }

    /// The borough of the nearest neighborhood. Nil away from New York.
    public static func of(_ c: ExploreCoordinate) -> ExploreBorough? {
        guard c.isValid, c.distance(to: ExplorePicks.newYorkCenter) < ExplorePicks.cityRadiusMeters else { return nil }
        var best: (hood: ExploreNeighbourhood, meters: Double)?
        for hood in ExploreNeighbourhoods.newYork {
            let d = hood.center.distance(to: c)
            if d <= matchMeters, d < (best?.meters ?? .infinity) { best = (hood, d) }
        }
        return best.map { of(hood: $0.hood.name) }
    }
}

extension ExploreCoordinate {
    /// The neighborhood it's in, by name. Nil past the ones Lore knows.
    public var nearestNeighborhood: String? { ExploreNeighbourhoods.area(for: self).name }
}

/// What Explore is about: whose nights are near enough to show, on the map and in the list.
public struct ExploreReach: Equatable {
    public let center: ExploreCoordinate
    /// In New York: the boroughs you go out in, whole.
    public let boroughs: Set<ExploreBorough>
    /// Elsewhere, and around you once the location button was tapped: within `spotMeters` of these.
    public let spots: [ExploreCoordinate]

    /// About a borough.
    public static let spotMeters = 8_000.0

    public init(center: ExploreCoordinate, boroughs: Set<ExploreBorough> = [], spots: [ExploreCoordinate] = []) {
        self.center = center
        self.boroughs = boroughs
        self.spots = spots
    }

    /// Around you, after a tap on the location button.
    public func around(_ you: ExploreCoordinate) -> ExploreReach {
        ExploreReach(center: you, spots: [you])
    }

    public func includes(_ c: ExploreCoordinate) -> Bool {
        guard c.isValid else { return false }
        if spots.contains(where: { $0.distance(to: c) <= Self.spotMeters }) { return true }
        guard !boroughs.isEmpty, let borough = ExploreBorough.of(c) else { return false }
        return boroughs.contains(borough)
    }

    public func includes(_ route: ExploreRoute) -> Bool {
        route.stops.contains { includes($0.coordinate) }
    }

    /// A friend's night from the feed. One whose places have no spot on the map counts by its
    /// neighborhood's name; one that says neither isn't shown.
    public func includes(_ night: WeekNight) -> Bool {
        night.stops.contains { stop in
            if let lat = stop.latitude, let lng = stop.longitude {
                let c = ExploreCoordinate(latitude: lat, longitude: lng)
                if c.isValid { return includes(c) }
            }
            guard let area = stop.area else { return false }
            return includes(hood: area)
        }
    }

    /// A neighborhood by name.
    public func includes(hood name: String) -> Bool {
        guard let hood = ExploreNeighbourhoods.newYork.first(where: { ExploreNeighbourhoods.matches(name, $0.name) })
        else { return false }
        return includes(hood.center)
    }

    /// The server's layers for this area: places, light and crowd routes in it.
    public func layers(_ m: ExploreServerModules) -> ExploreServerModules {
        ExploreServerModules(
            hotPlaces: m.hotPlaces.filter { place in
                guard let c = place.coordinate else { return false }
                return includes(c)
            },
            heat: m.heat.filter { includes($0.coordinate) },
            crowdRoutes: m.crowdRoutes.filter { route in route.stops.contains { includes($0.coordinate) } },
            loved: m.loved.flatMap { includes(hood: $0.area) ? $0 : nil })
    }

    /// The curated places in this area; the whole list where Lore has none (away from New York).
    public func places(_ catalog: NightRecommendationCatalog) -> NightRecommendationCatalog {
        let hoods = Set(catalog.neighborhoods.filter { includes(hood: $0) })
        guard !hoods.isEmpty else { return catalog }
        return NightRecommendationCatalog(city: catalog.city,
                                          recommendations: catalog.all.filter { hoods.contains($0.neighborhood) })
    }
}

/// Where Explore opens.
public struct ExploreHome: Equatable {
    public let reach: ExploreReach
    public var center: ExploreCoordinate { reach.center }

    /// No nights yet: Manhattan, from downtown to midtown.
    public static let manhattan = ExploreHome(reach: ExploreReach(
        center: ExploreCoordinate(latitude: 40.7330, longitude: -73.9930), boroughs: [.manhattan]))

    public init(reach: ExploreReach) { self.reach = reach }

    /// The opening view: your neighborhoods and the ones around them. Always this size: no night,
    /// near or far, stretches it.
    public var region: ExploreRegion {
        ExploreRegion(center: center, latitudeDelta: ExploreRegion.newYork.latitudeDelta,
                      longitudeDelta: ExploreRegion.newYork.longitudeDelta)
    }

    /// A night counts half as much after this many days.
    static let halfLifeDays = 120.0
    /// Nights this close together are in one city.
    static let cityMeters = 40_000.0
    /// The neighborhoods you go to most are the nights within this of each other.
    static let hoodMeters = 2_500.0
    /// A borough is yours once this share of your nights touched it.
    static let boroughShare = 0.15
    /// Only your latest nights are read: enough to know, and quick on a long history.
    static let nightLimit = 300

    private struct Night {
        let at: ExploreCoordinate
        let boroughs: Set<ExploreBorough>
        /// Days before now.
        let age: Double
        let weight: Double
    }

    /// The area from your own nights. With none on the map, the city your friends go out in most, but
    /// only when you're clearly not in New York: `you` (where the phone last was, when location is on)
    /// says so, else the phone's clock does. A New Yorker never gets a far friend's nights here.
    public static func make(own: [ExploreRoute], friends: [ExploreRoute], you: ExploreCoordinate?, now: Date,
                            timeZone: TimeZone = .current) -> ExploreHome {
        let mine = own.filter { route in route.kind == .mine && route.stops.contains { $0.coordinate.isValid } }
        guard mine.isEmpty, !mayBeInNewYork(you, now: now, timeZone: timeZone) else {
            return make(nights: mine, now: now, timeZone: timeZone)
        }
        let theirs = make(from: friends.filter { $0.kind == .friend }, now: now, timeZone: timeZone)
        return theirs.reach.boroughs.isEmpty ? theirs : .manhattan
    }

    private static func mayBeInNewYork(_ you: ExploreCoordinate?, now: Date, timeZone: TimeZone) -> Bool {
        if let you, you.isValid { return you.distance(to: ExplorePicks.newYorkCenter) < ExplorePicks.cityRadiusMeters }
        guard let newYork = TimeZone(identifier: "America/New_York") else { return true }
        return timeZone.secondsFromGMT(for: now) == newYork.secondsFromGMT(for: now)
    }

    /// The area from your own logged nights (`kind == .mine`).
    public static func make(nights routes: [ExploreRoute], now: Date, timeZone: TimeZone = .current) -> ExploreHome {
        make(from: routes.filter { $0.kind == .mine }, now: now, timeZone: timeZone)
    }

    /// The area these nights are in.
    ///
    /// First the city: the one you went out in on the most separate weeks, recent ones counting
    /// more. A trip's nights fall in the same week, so one trip counts once, however many nights
    /// you logged on it. Then, in that city, the neighborhoods you log most.
    private static func make(from routes: [ExploreRoute], now: Date, timeZone: TimeZone) -> ExploreHome {
        let logged: [Night] = routes
            .compactMap { night($0, now: now, timeZone: timeZone) }
        let nights: [Night] = Array(logged.sorted { $0.age < $1.age }.prefix(nightLimit))
        guard let latest = nights.first else { return .manhattan }

        var city: [Night] = [latest]
        var cityScore = 0.0
        var tried: [ExploreCoordinate] = []
        for seed in nights where !tried.contains(where: { $0.distance(to: seed.at) < cityMeters / 4 }) {
            tried.append(seed.at)
            let near = nights.filter { $0.at.distance(to: seed.at) <= cityMeters }
            let score = weeks(near)
            if score > cityScore { (city, cityScore) = (near, score) }
        }

        var hood: [Night] = [city[0]]
        var hoodScore = 0.0
        var seen = Set<String>()
        for seed in city where seen.insert(ExploreNeighbourhoods.area(for: seed.at).id).inserted {
            let near = city.filter { $0.at.distance(to: seed.at) <= hoodMeters }
            let score = total(near)
            if score > hoodScore { (hood, hoodScore) = (near, score) }
        }
        let share = total(hood)
        let center = ExploreCoordinate(latitude: hood.reduce(0.0) { $0 + $1.at.latitude * $1.weight } / share,
                                       longitude: hood.reduce(0.0) { $0 + $1.at.longitude * $1.weight } / share)

        let needed = total(city) * boroughShare
        var boroughs = Set<ExploreBorough>()
        for b in ExploreBorough.allCases where total(city.filter { $0.boroughs.contains(b) }) >= needed {
            boroughs.insert(b)
        }
        let own = ExploreBorough.of(center)
        if let own { boroughs.insert(own) }
        return ExploreHome(reach: ExploreReach(center: center, boroughs: boroughs, spots: own == nil ? [center] : []))
    }

    private static func total(_ nights: [Night]) -> Double { nights.reduce(0.0) { $0 + $1.weight } }

    private static func night(_ route: ExploreRoute, now: Date, timeZone: TimeZone) -> Night? {
        let stops = route.stops.map(\.coordinate).filter(\.isValid)
        let areas = stops.map { ExploreNeighbourhoods.area(for: $0).id }
        guard let first = areas.first else { return nil }
        // Where most of its stops were; on a tie, where it began.
        var most = first
        for id in areas where areas.filter({ $0 == id }).count > areas.filter({ $0 == most }).count { most = id }
        guard let i = areas.firstIndex(of: most) else { return nil }
        // A night with no date you can read counts as an old one.
        var age = 365.0
        if let day = route.nightDate, let date = storedDayDate(String(day.prefix(10)), timeZone: timeZone) {
            age = max(0, now.timeIntervalSince(date) / 86_400)
        }
        // Never quite nothing, so a history from long ago still has a middle.
        return Night(at: stops[i], boroughs: Set(stops.compactMap { ExploreBorough.of($0) }),
                     age: age, weight: max(pow(0.5, age / halfLifeDays), 1e-9))
    }

    /// How many separate weeks `nights` (newest first) fall in, each worth its newest night.
    private static func weeks(_ nights: [Night]) -> Double {
        var score = 0.0
        var start: Double?
        for n in nights {
            if let start, n.age - start < 7 { continue }
            start = n.age
            score += n.weight
        }
        return score
    }
}
