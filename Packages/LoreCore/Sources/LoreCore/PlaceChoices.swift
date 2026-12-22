import Foundation

/// The places offered for one stop, as names to tap: when two are the same choice to the person
/// looking at them, only one is listed.
public enum PlaceChoices {
    /// Two listings of one name this close (meters) read as one place. Further apart they're two
    /// branches, and both stay.
    static let sameNameMeters = 250.0

    /// The same place to the person picking: one name, close together. Someone's place is the same
    /// by name alone, since it has no map spot.
    public static func isSame<P: GuessablePlace>(_ a: P, _ b: P) -> Bool {
        let x = NightDraftRules.placeKey(a.name), y = NightDraftRules.placeKey(b.name)
        guard a.name == b.name || (!x.isEmpty && x == y) else { return false }
        let homeA = PrivatePlace.isPrivate(subtype: a.subtype), homeB = PrivatePlace.isPrivate(subtype: b.subtype)
        if homeA || homeB { return homeA && homeB }
        return ImportSpot(latitude: a.latitude, longitude: a.longitude)
            .isWithin(sameNameMeters, of: ImportSpot(latitude: b.latitude, longitude: b.longitude))
    }

    /// `places` in order, each choice once, without the one the stop has now (`current`).
    public static func distinct<P: GuessablePlace>(_ places: [P], besides current: P) -> [P] {
        var out: [P] = []
        for place in places where !isSame(place, current) && !out.contains(where: { isSame($0, place) }) {
            out.append(place)
        }
        return out
    }
}
