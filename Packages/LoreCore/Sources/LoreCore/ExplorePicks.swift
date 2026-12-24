import Foundation

// Well-known New York spots with where they are, so one opens on the map offline
// (`ExploreOpenPlace.bundled`).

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

    /// Within this distance of the center is New York.
    public static let cityRadiusMeters = 40_000.0
    /// The center of the New York catalogue.
    public static let newYorkCenter = ExploreCoordinate(latitude: 40.7230, longitude: -73.9800)
}
