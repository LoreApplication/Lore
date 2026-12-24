import Foundation

// The one quiet row of suggested spots at the bottom of Explore (Noah, Dec 23 2026: "more friend
// focused and less suggested spots"). It leads only when no friend's night is there to show.
//
// Honest by construction (docs/emotion-guardrails.md): a suggestion never says people went.

/// A suggested spot.
public struct ExploreSuggestion: Identifiable, Equatable {
    public let place: WeekPlace
    public let type: ExplorePlaceType
    public var id: String { place.key }

    public init(place: WeekPlace, type: ExplorePlaceType) {
        self.place = place
        self.type = type
    }
}

public enum ExploreSuggestions {
    /// Enough to browse sideways once.
    public static let limit = 10

    /// The server's popular places, then Lore's list: `area`'s own spots first. Each place once, and
    /// none a friend has been to already (`leaving`, by `WeekPlace.key`): those are above.
    public static func make(popular: [ExploreServerModules.HotPlace], catalog: NightRecommendationCatalog,
                            area: String?, leaving: Set<String> = [], limit: Int = limit) -> [ExploreSuggestion] {
        let near = area.map { name in catalog.all.filter { ExploreNeighbourhoods.matches($0.neighborhood, name) } } ?? []
        let hot: [ExploreSuggestion] = popular.map {
            ExploreSuggestion(place: WeekPlace(name: $0.name, area: $0.area, latitude: $0.coordinate?.latitude,
                                               longitude: $0.coordinate?.longitude), type: $0.placeType)
        }
        let listed: [ExploreSuggestion] = (near + catalog.all).map {
            ExploreSuggestion(place: WeekPlace(name: $0.name, area: $0.neighborhood), type: ExplorePlaceType($0.category))
        }
        var seen = leaving
        return Array((hot + listed).filter { seen.insert($0.id).inserted }.prefix(max(0, limit)))
    }
}

extension ExploreNeighbourhoods {
    /// Whether two names are one neighbourhood ("FiDi" and "Financial District"), case and accents aside.
    public static func matches(_ catalogName: String, _ area: String) -> Bool {
        let a = fold(catalogName), b = fold(area)
        if a == b { return true }
        let aliases: [String: String] = ["financial district": "fidi", "lower east side": "les"]
        return aliases[a] == b || aliases[b] == a
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
