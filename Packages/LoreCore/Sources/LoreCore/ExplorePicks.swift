import Foundation

// Explore v1's auto "Picks" (mockups/people-search, "Picks"): suggested nights built from a small
// list of well-known spots, by category, then neighborhood, then time. They fill the map before
// your people's nights do, and step back wherever your people log nights.
//
// Honest by construction:
// - Every Pick is labelled "A pick · suggested from well-known spots" (`ExplorePeekCopy.pickLabel`).
// - A Pick has no score, no person, no crowd count, and is never drawn as heat. Nothing here
//   says or implies that anyone went.
// - No user data goes in: only the bundled venue list, the date and the window.

/// A well-known public venue: a business anyone can look up. Coordinates are approximate.
public struct PickVenue: Equatable {
    public enum Kind: String, CaseIterable {
        case dinner, drinks, music, comedy, lateFood, dessert

        /// The place-type glyph's type.
        public var placeType: ExplorePlaceType {
            switch self {
            case .dinner: return .restaurant
            case .lateFood: return .lateNight
            case .drinks: return .cocktailBar
            case .music: return .club
            case .comedy: return .activity
            case .dessert: return .coffee
            }
        }
    }
    public let name: String
    public let kind: Kind
    public let neighborhood: String
    public let coordinate: ExploreCoordinate

    public init(name: String, kind: Kind, neighborhood: String, latitude: Double, longitude: Double) {
        self.name = name
        self.kind = kind
        self.neighborhood = neighborhood
        self.coordinate = ExploreCoordinate(latitude: latitude, longitude: longitude)
    }
}

/// A night shape: the kinds of stop in order, with loose times.
public struct PickTemplate: Equatable {
    public let title: String
    public let kinds: [PickVenue.Kind]
    /// Loose times, one per stop, in words ("around 9", "after 11").
    public let times: [String]

    public init(title: String, kinds: [PickVenue.Kind], times: [String]) {
        self.title = title
        self.kinds = kinds
        self.times = times
    }
}

public enum ExplorePicks {
    /// New York, where Lore launches. Long-running spots people already know by name.
    public static let newYork: [PickVenue] = [
        // West Village
        PickVenue(name: "Smalls", kind: .music, neighborhood: "West Village", latitude: 40.7346, longitude: -74.0027),
        PickVenue(name: "Village Vanguard", kind: .music, neighborhood: "West Village", latitude: 40.7360, longitude: -74.0017),
        PickVenue(name: "Employees Only", kind: .drinks, neighborhood: "West Village", latitude: 40.7334, longitude: -74.0061),
        PickVenue(name: "Bar Pisellino", kind: .drinks, neighborhood: "West Village", latitude: 40.7330, longitude: -74.0034),
        PickVenue(name: "Corner Bistro", kind: .lateFood, neighborhood: "West Village", latitude: 40.7380, longitude: -74.0049),
        PickVenue(name: "Joe's Pizza", kind: .lateFood, neighborhood: "West Village", latitude: 40.7305, longitude: -74.0021),
        PickVenue(name: "Magnolia Bakery", kind: .dessert, neighborhood: "West Village", latitude: 40.7359, longitude: -74.0050),
        // Greenwich Village
        PickVenue(name: "Comedy Cellar", kind: .comedy, neighborhood: "Greenwich Village", latitude: 40.7302, longitude: -74.0004),
        PickVenue(name: "Blue Note", kind: .music, neighborhood: "Greenwich Village", latitude: 40.7308, longitude: -74.0007),
        PickVenue(name: "Minetta Tavern", kind: .dinner, neighborhood: "Greenwich Village", latitude: 40.7300, longitude: -74.0006),
        PickVenue(name: "The Up & Up", kind: .drinks, neighborhood: "Greenwich Village", latitude: 40.7301, longitude: -74.0004),
        PickVenue(name: "Mamoun's Falafel", kind: .lateFood, neighborhood: "Greenwich Village", latitude: 40.7303, longitude: -74.0003),
        // East Village and the Lower East Side
        PickVenue(name: "Death & Co", kind: .drinks, neighborhood: "East Village", latitude: 40.7259, longitude: -73.9846),
        PickVenue(name: "Please Don't Tell", kind: .drinks, neighborhood: "East Village", latitude: 40.7271, longitude: -73.9837),
        PickVenue(name: "Veselka", kind: .lateFood, neighborhood: "East Village", latitude: 40.7290, longitude: -73.9871),
        PickVenue(name: "Lucien", kind: .dinner, neighborhood: "East Village", latitude: 40.7232, longitude: -73.9878),
        PickVenue(name: "Katz's Delicatessen", kind: .lateFood, neighborhood: "Lower East Side", latitude: 40.7223, longitude: -73.9874),
        PickVenue(name: "Mercury Lounge", kind: .music, neighborhood: "Lower East Side", latitude: 40.7222, longitude: -73.9866),
        PickVenue(name: "Bowery Ballroom", kind: .music, neighborhood: "Lower East Side", latitude: 40.7204, longitude: -73.9935),
        PickVenue(name: "Russ & Daughters", kind: .dessert, neighborhood: "Lower East Side", latitude: 40.7226, longitude: -73.9882),
        // SoHo
        PickVenue(name: "Balthazar", kind: .dinner, neighborhood: "SoHo", latitude: 40.7226, longitude: -73.9981),
        PickVenue(name: "Fanelli Cafe", kind: .drinks, neighborhood: "SoHo", latitude: 40.7247, longitude: -73.9984),
        PickVenue(name: "Prince Street Pizza", kind: .lateFood, neighborhood: "SoHo", latitude: 40.7231, longitude: -73.9945),
        // Williamsburg
        PickVenue(name: "Lilia", kind: .dinner, neighborhood: "Williamsburg", latitude: 40.7176, longitude: -73.9524),
        PickVenue(name: "Maison Premiere", kind: .drinks, neighborhood: "Williamsburg", latitude: 40.7143, longitude: -73.9614),
        PickVenue(name: "Union Pool", kind: .music, neighborhood: "Williamsburg", latitude: 40.7151, longitude: -73.9516),
        PickVenue(name: "Westlight", kind: .drinks, neighborhood: "Williamsburg", latitude: 40.7221, longitude: -73.9573),
        PickVenue(name: "Music Hall of Williamsburg", kind: .music, neighborhood: "Williamsburg", latitude: 40.7192, longitude: -73.9617),
        PickVenue(name: "L'industrie Pizzeria", kind: .lateFood, neighborhood: "Williamsburg", latitude: 40.7118, longitude: -73.9580),
        PickVenue(name: "The Commodore", kind: .lateFood, neighborhood: "Williamsburg", latitude: 40.7140, longitude: -73.9555),
    ]

    /// Night shapes, in the order they're tried.
    public static let templates: [PickTemplate] = [
        PickTemplate(title: "Jazz, then a late plate", kinds: [.music, .lateFood], times: ["around 9", "after 11"]),
        PickTemplate(title: "Dinner, a cocktail, a slice", kinds: [.dinner, .drinks, .lateFood],
                     times: ["at 7", "around 9", "after midnight"]),
        PickTemplate(title: "A set, then a nightcap", kinds: [.comedy, .drinks], times: ["at 8", "after 10"]),
        PickTemplate(title: "Cocktails and a show", kinds: [.drinks, .music], times: ["around 8", "after 10"]),
        PickTemplate(title: "Dinner and something sweet", kinds: [.dinner, .dessert], times: ["at 7", "around 9"]),
    ]

    /// Picks only show around a catalogue's city: within this distance of the map's center.
    public static let cityRadiusMeters = 40_000.0
    /// A Pick steps back when one of your people's routes passes this close to any of its stops.
    public static let stepBackMeters = 800.0

    /// The center of the New York catalogue.
    public static let newYorkCenter = ExploreCoordinate(latitude: 40.7230, longitude: -73.9800)

    /// "Music around 9, a late plate after 11".
    public static func note(for template: PickTemplate, venues: [PickVenue]) -> String {
        let parts = zip(template.kinds, template.times).map { kind, time in "\(phrase(kind)) \(time)" }
        guard let first = parts.first else { return "" }
        let head = first.prefix(1).uppercased() + first.dropFirst()
        return ([head] + parts.dropFirst()).joined(separator: ", ")
    }

    private static func phrase(_ kind: PickVenue.Kind) -> String {
        switch kind {
        case .dinner: return "dinner"
        case .drinks: return "a cocktail"
        case .music: return "music"
        case .comedy: return "a comedy set"
        case .lateFood: return "a late plate"
        case .dessert: return "something sweet"
        }
    }

    /// Up to `limit` Picks: each template filled from one neighborhood (every stop in the same
    /// neighborhood, no venue used twice), rotating with the night and the window so the map
    /// changes from day to day. A Pick near one of your people's routes (`avoiding`) steps back.
    /// None when the map is far from New York.
    public static func picks(night: String, window: ExploreTimeWindow, near center: ExploreCoordinate?,
                             avoiding friendStops: [ExploreCoordinate] = [], limit: Int = 3,
                             venues: [PickVenue] = newYork, templates: [PickTemplate] = templates) -> [ExploreRoute] {
        if let center, center.distance(to: newYorkCenter) > cityRadiusMeters { return [] }
        guard limit > 0, !templates.isEmpty else { return [] }
        let neighborhoods = orderedUnique(venues.map(\.neighborhood))
        guard !neighborhoods.isEmpty else { return [] }
        let seed = stableHash(night + "|" + window.rawValue)
        var used = Set<String>()
        var usedHoods = Set<String>()
        var out: [ExploreRoute] = []
        for t in 0..<templates.count where out.count < limit {
            let template = templates[(seed + t) % templates.count]
            for h in 0..<neighborhoods.count {
                let hood = neighborhoods[(seed / 7 + t * 3 + h) % neighborhoods.count]
                guard !usedHoods.contains(hood) else { continue }
                var stops: [PickVenue] = []
                for kind in template.kinds {
                    let options = venues.filter { $0.neighborhood == hood && $0.kind == kind && !used.contains($0.name) }
                    guard !options.isEmpty else { break }
                    stops.append(options[(seed + stops.count) % options.count])
                }
                guard stops.count == template.kinds.count else { continue }
                let near = stops.contains { v in friendStops.contains { $0.distance(to: v.coordinate) < stepBackMeters } }
                if near { continue }
                stops.forEach { used.insert($0.name) }
                usedHoods.insert(hood)
                out.append(ExploreRoute(
                    // Named for its places, not its position: when a Pick ahead of it steps
                    // back, this one keeps its id, so an open card never turns into another.
                    id: "pick:\(night):\(window.rawValue):" + stops.map(\.name).joined(separator: "|"), kind: .pick,
                    title: template.title,
                    stops: stops.map { ExploreStop(name: $0.name, coordinate: $0.coordinate, category: $0.kind.placeType.rawValue) },
                    note: note(for: template, venues: stops) + " · " + hood))
                break
            }
        }
        return out
    }

    private static func orderedUnique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    /// A small, stable hash (Swift's `hashValue` changes from launch to launch).
    static func stableHash(_ s: String) -> Int {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 {
            h ^= UInt32(b)
            h = h &* 16_777_619
        }
        return Int(h % 1_000_003)
    }
}
