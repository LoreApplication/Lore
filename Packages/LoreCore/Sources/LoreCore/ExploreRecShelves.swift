import Foundation

// Explore's recommendation shelves (Noah, Dec 18): plenty to browse for someone new, from the
// bundled New York list (`NightRecommendationCatalog`, NightRecommendations.swift).
//
// Honest by construction (docs/emotion-guardrails.md): a recommendation is a suggestion. The
// shelf titles never say people went ("Local favorites", not "Popular tonight"); only the
// server's `popular_spots` section may say "Popular".

/// One shelf on Explore's list.
public struct ExploreShelf: Identifiable, Equatable {
    public enum Kind: Equatable {
        case collection(NightRecommendation.Collection)
        /// "Best in Williamsburg": the open neighbourhood's, else the one the map is over.
        case bestIn(String)
    }

    public let kind: Kind
    public let places: [NightRecommendation]

    public init(kind: Kind, places: [NightRecommendation]) {
        self.kind = kind
        self.places = places
    }

    public var title: String {
        switch kind {
        case .collection(let c): return c.title
        // "the Lower East Side", "the Upper West Side": a Side takes its article in a sentence.
        case .bestIn(let area): return area.hasSuffix(" Side") ? "Best in the \(area)" : "Best in \(area)"
        }
    }

    public var id: String { title }
}

public enum ExploreShelves {
    /// Places per shelf.
    public static let perShelf = 12
    /// Shelves with fewer places than this go to the end (Rooftops has 5).
    public static let thinShelf = 8

    /// The shelves, in order: "Best in <area>" first when the catalogue knows `area` (the open
    /// neighbourhood, or the one the map is over), then the collections, fuller ones first in the
    /// catalogue's order, thin ones last. Empty shelves aren't shown.
    public static func make(catalog: NightRecommendationCatalog, area: String?) -> [ExploreShelf] {
        var out: [ExploreShelf] = []
        if let area, let name = catalog.neighborhoods.first(where: { matches($0, area) }) {
            let places = catalog.inNeighborhood(name)
            if !places.isEmpty { out.append(ExploreShelf(kind: .bestIn(name), places: Array(places.prefix(perShelf)))) }
        }
        let collections = catalog.nonEmptyCollections.map { c in
            ExploreShelf(kind: .collection(c), places: Array(catalog.inCollection(c).prefix(perShelf)))
        }
        out += collections.filter { $0.places.count >= thinShelf } + collections.filter { $0.places.count < thinShelf }
        return out
    }

    /// The catalogue's name for a neighbourhood ("FiDi" for "Financial District"), case and
    /// accents aside.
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
