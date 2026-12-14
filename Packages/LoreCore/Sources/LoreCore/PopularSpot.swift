import Foundation

/// A place several people on Lore have logged, for the first-run "Been to any of these?" grid.
/// Only the place: the server never says who logged it or how many did (docs/popular-spots.md).
public struct PopularSpot: Identifiable, Equatable, Sendable {
    public let name: String
    public let category: Category
    public let area: String?
    public let latitude: Double
    public let longitude: Double

    /// The same key the map and Spots group by, so a spot picked here is the one logged later.
    public var id: String { placeKey(name: name, latitude: latitude, longitude: longitude) }

    /// Nil without a name. A category this build doesn't know becomes Other, and an empty area nil.
    public init?(name: String, category: String?, area: String?, latitude: Double, longitude: Double) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let area = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name
        self.category = category.flatMap(Category.init(rawValue:)) ?? .other
        self.area = area.isEmpty ? nil : area
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// One card per place, in the server's order. The server keeps "Café Rose" and "Cafe Rose" apart;
/// `placeKey` doesn't, and a grid needs unique ids.
public func uniquePopularSpots(_ spots: [PopularSpot]) -> [PopularSpot] {
    var seen = Set<String>()
    return spots.filter { seen.insert($0.id).inserted }
}

/// A coordinate to two decimals (about 1 km): near enough to ask for spots within 25 km, without
/// telling the server exactly where someone is.
public func coarseCoordinate(_ degrees: Double) -> Double {
    (degrees * 100).rounded() / 100
}
