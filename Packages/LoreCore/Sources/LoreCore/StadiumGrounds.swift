import Foundation

// A photo from the stands is at the ballpark, not at one of the food stands inside it (Noah, Dec 28
// 2026: "if it's a restaurant within a stadium, it just needs to be the stadium"). Apple Maps lists
// every stand as a restaurant of its own, a few steps from your seat, while the stadium's one pin is
// out on the field: by distance alone a stand always won, and an evening at one game could come out
// as three restaurants.

public enum StadiumGrounds {
    /// How far a stadium goes from its pin (meters): a ballpark, and an arena, which fills one block
    /// with other places right across the street.
    static let ballparkMeters = 130.0
    static let arenaMeters = 75.0
    /// How far around a spot to ask for stadiums.
    public static let lookupMeters = ballparkMeters
    /// What being on its grounds adds to a stadium's score.
    static let boost = 1.0

    static let ballparkWords: Set<String> = ["park", "stadium", "field", "ballpark", "coliseum", "bowl", "speedway",
                                             "raceway", "racetrack", "grounds", "dome"]

    static func reach(_ name: String) -> Double {
        ballparkWords.isDisjoint(with: nameWords(name)) ? arenaMeters : ballparkMeters
    }

    /// Filed as a stadium by Apple Maps.
    static func isStadium<P: GuessablePlace>(_ place: P) -> Bool {
        place.subtype?.lowercased() == PlaceKind.stadiumSubtype.lowercased()
    }

    /// The stadium a spot is in, if it's in one: the nearest.
    public static func around<P: GuessablePlace>(latitude: Double, longitude: Double, in places: [P]) -> P? {
        places.filter(isStadium)
            .map { (place: $0, meters: distanceMeters(latitude, longitude, $0.latitude, $0.longitude)) }
            .filter { $0.meters <= reach($0.place.name) }
            .min { ($0.meters, $0.place.name) < ($1.meters, $1.place.name) }?.place
    }

    /// Food and drink on the stadium's grounds.
    static func isStand<P: GuessablePlace>(_ place: P, in stadium: P) -> Bool {
        guard !isStadium(place), [.dinner, .drinks, .coffee, .club].contains(place.category),
              !PrivatePlace.isPrivate(subtype: place.subtype) else { return false }
        return distanceMeters(place.latitude, place.longitude, stadium.latitude, stadium.longitude) <= reach(stadium.name)
    }

    /// `places` without the stands of the stadium the spot is in. Everything, anywhere else.
    public static func withoutStands<P: GuessablePlace>(_ places: [P], latitude: Double, longitude: Double) -> [P] {
        guard let stadium = around(latitude: latitude, longitude: longitude, in: places) else { return places }
        return places.filter { !isStand($0, in: stadium) }
    }
}
