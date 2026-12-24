import Foundation

/// The place open on Explore: from a pick on the feed, a tile, a shelf or search (Noah, Dec 23:
/// "it should take you to that specific place on the map").
public struct ExploreOpenPlace: Equatable {
    public enum Spot: Equatable {
        /// Being looked up. The map shows its neighborhood meanwhile.
        case looking
        case found(ExploreCoordinate)
        /// Not found, or offline.
        case missing
    }

    public let place: WeekPlace
    public var spot: Spot
    public var name: String { place.name }

    /// `known`: where the place is, when the phone already knows. One far from the neighborhood it
    /// came with is another branch with the same name, so it's looked up instead.
    public init(place: WeekPlace, known: ExploreCoordinate?) {
        self.place = place
        spot = .looking
        guard let known, known.isValid else { return }
        if let hood, hood.center.distance(to: known) > Self.branchMeters { return }
        spot = .found(known)
    }

    static let branchMeters = 2_500.0

    public var coordinate: ExploreCoordinate? {
        if case .found(let c) = spot { return c }
        return nil
    }

    /// Street level: a few blocks around the place.
    public static let streetDelta = 0.006
    /// How wide the map is framed around its neighborhood.
    static let areaDelta = 0.022

    private var hood: ExploreNeighbourhood? {
        guard let area = place.area else { return nil }
        return ExploreNeighbourhoods.newYork.first { ExploreNeighbourhoods.matches(area, $0.name) }
    }

    /// Its neighborhood, for the card: the one it came with, else the one it's in.
    public var area: String? { place.area ?? coordinate.flatMap { ExploreNeighbourhoods.area(for: $0).name } }

    /// What the map frames: the place, else its neighborhood, else `home` (your home area).
    public func region(home: ExploreRegion) -> ExploreRegion {
        if let coordinate {
            return ExploreRegion(center: coordinate, latitudeDelta: Self.streetDelta, longitudeDelta: Self.streetDelta)
        }
        guard let hood else { return home }
        return ExploreRegion(center: hood.center, latitudeDelta: Self.areaDelta,
                             longitudeDelta: Self.areaDelta)
    }

    /// Said on the card when the place couldn't be found; tapping it tries again.
    public var missingLine: String {
        guard let hood else { return "Couldn't find its spot on the map. Try again." }
        return "Couldn't find its exact spot, so this is \(WeekRhythm.withArticle(hood.name)). Try again."
    }

    /// What to add to the name when asking Apple Maps, so it's looked for in the right city.
    public var searchCity: String? { hood.map { $0.name + ", New York, NY" } ?? place.area }

    /// The answer that is this place. Apple Maps always answers something: another place's spot is
    /// worse than none.
    public func match(in found: [ImportPlace]) -> ExploreCoordinate? {
        found.first { PlaceGuess.sameName($0.name, name) }
            .map { ExploreCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
            .flatMap { $0.isValid ? $0 : nil }
    }

    /// Where the bundled picks are, for a place Explore has nothing else on: it works offline.
    public static let bundled: [WeekPlace] = ExplorePicks.newYork.map {
        WeekPlace(name: $0.name, area: $0.neighborhood, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
    }
}
