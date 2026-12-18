import Foundation

// Explore's recommendation shelves (Noah, Dec 18): plenty to browse for someone new, before
// their people have posted anything. The shelves are fixed here; the places come from any
// `ExploreRecsSource` (the bundled dataset on claude/explore-recs plugs in as one).
//
// Honest by construction (docs/emotion-guardrails.md): a recommendation is a suggestion. Only
// "Popular tonight" says people went, so it's filled only from the server's aggregate
// (`popular_spots`), never from a bundled list.

/// One shelf on Explore's list.
public enum ExploreRecShelf: Hashable {
    /// From `popular_spots` only (real, above its privacy floor).
    case popularTonight
    case dateNight
    case cheapAndCheerful
    case lateNight
    case rooftops
    case classicBars
    /// "Best in Williamsburg": the open neighbourhood's, else the one the map is over.
    case bestIn(String)

    public var title: String {
        switch self {
        case .popularTonight: return "Popular tonight"
        case .dateNight: return "Date night"
        case .cheapAndCheerful: return "Cheap and cheerful"
        case .lateNight: return "Late night"
        case .rooftops: return "Rooftops"
        case .classicBars: return "Classic NYC bars"
        case .bestIn(let area): return "Best in \(area)"
        }
    }

    /// The fixed shelves, in the list's order (Best in … is added when there's an area).
    public static let standard: [ExploreRecShelf] = [.popularTonight, .dateNight, .cheapAndCheerful,
                                                     .lateNight, .rooftops, .classicBars]
}

/// A recommended place: a public business anyone can look up.
public struct ExploreRecPlace: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let area: String?
    /// "Dinner", "Drinks", …, or a MapKit point-of-interest category, for the glyph.
    public let category: String?
    public let coordinate: ExploreCoordinate?
    /// One short line: "Natural wine, candlelit" or "Open till 4".
    public let note: String?

    public init(id: String, name: String, area: String? = nil, category: String? = nil,
                coordinate: ExploreCoordinate? = nil, note: String? = nil) {
        self.id = id
        self.name = name
        self.area = area
        self.category = category
        self.coordinate = coordinate
        self.note = note
    }

    public var placeKind: Category { ExplorePlaceKind.category(category) }
}

/// A shelf and its places.
public struct ExploreRecSection: Identifiable, Equatable {
    public let shelf: ExploreRecShelf
    public let places: [ExploreRecPlace]
    public var id: String { shelf.title }

    public init(shelf: ExploreRecShelf, places: [ExploreRecPlace]) {
        self.shelf = shelf
        self.places = places
    }
}

/// Where the shelves' places come from. The bundled dataset conforms; `PickVenueRecs` stands in
/// until it lands. Return any shelves you have; the layout orders, trims and drops empty ones.
public protocol ExploreRecsSource {
    /// Places for `shelf`, best first. `area` is set for `.bestIn`.
    func places(for shelf: ExploreRecShelf, window: ExploreTimeWindow, near: ExploreCoordinate?) -> [ExploreRecPlace]
    /// The neighbourhoods this source can fill a "Best in" shelf for.
    var areas: [String] { get }
}

public enum ExploreRecsLayout {
    /// Places shown per shelf.
    public static let perShelf = 10

    /// The shelves to show, in order: Popular tonight from the server's popular places, then the
    /// source's shelves, then "Best in <area>" for `area` (the open neighbourhood, or the one the
    /// map is over) when the source knows it. A shelf with nothing in it isn't shown; a place
    /// appears once per shelf.
    public static func sections(source: ExploreRecsSource, popular: [ExploreServerModules.HotPlace],
                                window: ExploreTimeWindow, near: ExploreCoordinate?,
                                area: String?) -> [ExploreRecSection] {
        var shelves = ExploreRecShelf.standard
        if let area, source.areas.contains(where: { $0.caseInsensitiveCompare(area) == .orderedSame }) {
            // The open neighbourhood's shelf leads.
            shelves.insert(.bestIn(area), at: 0)
        }
        return shelves.compactMap { shelf -> ExploreRecSection? in
            let raw: [ExploreRecPlace]
            if shelf == .popularTonight {
                raw = popular.map { p in
                    ExploreRecPlace(id: "popular:" + p.name, name: p.name, area: p.area, coordinate: p.coordinate)
                }
            } else {
                raw = source.places(for: shelf, window: window, near: near)
            }
            var seen = Set<String>()
            let places = raw.filter { seen.insert($0.name.lowercased()).inserted }.prefix(perShelf)
            return places.isEmpty ? nil : ExploreRecSection(shelf: shelf, places: Array(places))
        }
    }
}

/// No recommendations.
public struct NoExploreRecs: ExploreRecsSource {
    public init() {}
    public func places(for shelf: ExploreRecShelf, window: ExploreTimeWindow, near: ExploreCoordinate?) -> [ExploreRecPlace] { [] }
    public var areas: [String] { [] }
}

/// A stand-in from the Picks' well-known spots (`ExplorePicks.newYork`) until the bundled
/// dataset lands: date night, late night, classic bars and the neighbourhood shelves.
public struct PickVenueRecs: ExploreRecsSource {
    public let venues: [PickVenue]
    public init(venues: [PickVenue] = ExplorePicks.newYork) { self.venues = venues }

    public var areas: [String] {
        var seen = Set<String>()
        return venues.map(\.neighborhood).filter { seen.insert($0).inserted }
    }

    public func places(for shelf: ExploreRecShelf, window: ExploreTimeWindow, near: ExploreCoordinate?) -> [ExploreRecPlace] {
        let picked: [PickVenue]
        switch shelf {
        case .popularTonight, .rooftops, .cheapAndCheerful:
            // Popular is the server's; the Picks' list has no rooftops or prices to say "cheap".
            picked = shelf == .cheapAndCheerful ? venues.filter { $0.kind == .lateFood } : []
        case .dateNight: picked = venues.filter { $0.kind == .dinner || $0.kind == .dessert }
        case .lateNight: picked = venues.filter { $0.kind == .lateFood || $0.kind == .music }
        case .classicBars: picked = venues.filter { $0.kind == .drinks }
        case .bestIn(let area): picked = venues.filter { $0.neighborhood.caseInsensitiveCompare(area) == .orderedSame }
        }
        let ordered: [PickVenue]
        if let near, near.isValid {
            ordered = picked.enumerated().sorted { a, b in
                let da = a.element.coordinate.distance(to: near), db = b.element.coordinate.distance(to: near)
                return da != db ? da < db : a.offset < b.offset
            }.map(\.element)
        } else {
            ordered = picked
        }
        return ordered.map { v in
            ExploreRecPlace(id: "pickvenue:" + v.name, name: v.name, area: v.neighborhood,
                            category: v.kind.category.rawValue, coordinate: v.coordinate)
        }
    }
}
