import Foundation

// Curated New York recommendations for Explore, so someone with no friends on Lore yet still
// gets a full, photo-led page (docs/emotion-guardrails.md: honest by construction).
//
// - The list ships in the app as `Resources/nyc-recommendations.json`. No database, no network.
// - It holds no photos and no logos. The app finds each place in Apple Maps at runtime and shows
//   its Look Around view, or guests' night photos once there are some.
// - A recommendation has no score, no person and no crowd count. Nothing here says anyone went.

/// One well-known public venue: a business anyone can look up.
public struct NightRecommendation: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case cocktailBar, wineBar, pub, dive, club, rooftop, restaurant, lateNight
    }

    /// The shelves on Explore. A venue can sit on several.
    public enum Collection: String, Codable, CaseIterable, Sendable {
        case popularTonight, dateNight, cheapAndCheerful, lateNight, rooftops, classicNYC
    }

    /// Stable slug ("employees-only").
    public let id: String
    public let name: String
    /// "West Village", "Williamsburg". The JSON key is `neighbourhood`.
    public let neighborhood: String
    /// Street address, no city ("510 Hudson St").
    public let address: String
    public let category: Category
    public let collections: [Collection]
    /// One factual line, at most `NightRecommendation.blurbLimit` characters.
    public let blurb: String

    public static let blurbLimit = 60

    public init(id: String, name: String, neighborhood: String, address: String,
                category: Category, collections: [Collection], blurb: String) {
        self.id = id
        self.name = name
        self.neighborhood = neighborhood
        self.address = address
        self.category = category
        self.collections = collections
        self.blurb = blurb
    }

    enum CodingKeys: String, CodingKey {
        case id, name, address, category, collections, blurb
        case neighborhood = "neighbourhood"
    }

    /// What to ask Apple Maps for: the name and street, pinned to the city, so "Diner" finds
    /// the one on Broadway in Williamsburg and not any diner.
    public func mapSearchQuery(city: String = "New York, NY") -> String {
        [name, address, city].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension NightRecommendation.Category {
    /// SF Symbol for the category's badge and the no-photo fallback.
    public var symbolName: String {
        switch self {
        case .cocktailBar: return "sparkles"
        case .wineBar: return "wineglass"
        case .pub: return "mug.fill"
        case .dive: return "8.circle.fill"
        case .club: return "music.note"
        case .rooftop: return "building.2.fill"
        case .restaurant: return "fork.knife"
        case .lateNight: return "moon.stars.fill"
        }
    }

    /// Short label for a badge ("Cocktails").
    public var label: String {
        switch self {
        case .cocktailBar: return "Cocktails"
        case .wineBar: return "Wine bar"
        case .pub: return "Pub"
        case .dive: return "Dive"
        case .club: return "Club"
        case .rooftop: return "Rooftop"
        case .restaurant: return "Restaurant"
        case .lateNight: return "Late-night food"
        }
    }
}

extension NightRecommendation.Collection {
    /// Shelf title. `popularTonight` is a hand-picked list, not live data, so its title doesn't
    /// claim anything about tonight's crowds.
    public var title: String {
        switch self {
        case .popularTonight: return "Local favorites"
        case .dateNight: return "Date night"
        case .cheapAndCheerful: return "Cheap and cheerful"
        case .lateNight: return "Late night"
        case .rooftops: return "Rooftops"
        case .classicNYC: return "Classic New York"
        }
    }
}

/// A city's recommendations, with the filters Explore needs. Order is the file's order.
public struct NightRecommendationCatalog: Equatable, Sendable {
    public let city: String
    public let all: [NightRecommendation]

    public init(city: String, recommendations: [NightRecommendation]) {
        self.city = city
        self.all = recommendations
    }

    private struct File: Codable {
        let version: Int
        let city: String
        let recommendations: [NightRecommendation]
    }

    /// Decodes a catalog file. Throws on malformed JSON or an unknown category or collection.
    public static func decode(_ data: Data) throws -> NightRecommendationCatalog {
        let file = try JSONDecoder().decode(File.self, from: data)
        return NightRecommendationCatalog(city: file.city, recommendations: file.recommendations)
    }

    /// The bundled resource's URL, for tests that check the raw file.
    public static var newYorkResourceURL: URL? {
        Bundle.module.url(forResource: "nyc-recommendations", withExtension: "json")
    }

    /// The bundled New York list, decoded once. Empty (never a crash) if the file is missing or
    /// broken; `NightRecommendationsTests` makes sure it isn't.
    public static let newYork: NightRecommendationCatalog = {
        guard let url = newYorkResourceURL,
              let data = try? Data(contentsOf: url),
              let catalog = try? decode(data) else {
            return NightRecommendationCatalog(city: "New York", recommendations: [])
        }
        return catalog
    }()

    public func inCollection(_ collection: NightRecommendation.Collection) -> [NightRecommendation] {
        all.filter { $0.collections.contains(collection) }
    }

    /// Case- and accent-insensitive ("soho" finds "SoHo").
    public func inNeighborhood(_ neighborhood: String) -> [NightRecommendation] {
        let key = Self.fold(neighborhood)
        return all.filter { Self.fold($0.neighborhood) == key }
    }

    public func inCategory(_ category: NightRecommendation.Category) -> [NightRecommendation] {
        all.filter { $0.category == category }
    }

    public func recommendation(id: String) -> NightRecommendation? {
        all.first { $0.id == id }
    }

    /// Every neighborhood, in first-seen order, for a chip row.
    public var neighborhoods: [String] {
        var seen = Set<String>()
        return all.compactMap { seen.insert($0.neighborhood).inserted ? $0.neighborhood : nil }
    }

    /// Collections that have at least one venue, in `Collection.allCases` order.
    public var nonEmptyCollections: [NightRecommendation.Collection] {
        NightRecommendation.Collection.allCases.filter { !inCollection($0).isEmpty }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
