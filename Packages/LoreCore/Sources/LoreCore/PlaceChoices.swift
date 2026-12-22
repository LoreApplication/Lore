import Foundation

/// The places offered for one stop, as names to tap: when two are the same choice to the person
/// looking at them, only one is listed.
public enum PlaceChoices {
    /// Two listings of one name this close (meters) read as one place. Further apart they're two
    /// branches, and both stay.
    static let sameNameMeters = 250.0

    /// A name as a choice is told apart by: `NightDraftRules.placeKey`, or the name itself when that
    /// has nothing left of it ("!!!", a bar), so two such places are never taken for one.
    static func key(_ name: String) -> String {
        let key = NightDraftRules.placeKey(name)
        return key.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : key
    }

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

    /// What a stop keeps on offer once it's made someone's place, so a mis-tap is one tap back:
    /// the one-tap choices it had (`options`), or else the place it was (`current`, nil when it had
    /// none) and the next best, `Deepvision.optionCount` at most; and `alternatives` with the place
    /// it was in front. Someone's place is never among them: tapped, it would come back with a map
    /// spot.
    public static func keptForSomeonesPlace<P: GuessablePlace>(options: [DeepvisionOption<P>], current: P?,
                                                               alternatives: [P])
        -> (options: [DeepvisionOption<P>], alternatives: [P]) {
        var places: [P] = []
        for place in (current.map { [$0] } ?? []) + alternatives
        where !PrivatePlace.isPrivate(subtype: place.subtype) && !places.contains(where: { isSame($0, place) }) {
            places.append(place)
        }
        let offered = options.filter { !PrivatePlace.isPrivate(subtype: $0.place.subtype) }
        return (offered.isEmpty ? places.prefix(Deepvision.optionCount).map { DeepvisionOption(place: $0) } : offered,
                places)
    }

    /// Where a name typed in the search goes when no lookup could place it: where the stop was, but
    /// nowhere (0,0, which is never drawn or saved) when the stop is someone's place. Its photos
    /// were taken at a home, and the typed name must not put that home on a map.
    public static func spotForTypedName(latitude: Double, longitude: Double, isPrivate: Bool) -> (latitude: Double, longitude: Double) {
        isPrivate ? (0, 0) : (latitude, longitude)
    }

    /// `picked` has no pin of its own: it sits exactly on the pin of a differently named place the
    /// stop has or had (`others`), which is what a typed name no lookup could place does. It may be
    /// "Sam's apartment", so nothing about it is told to Lore's crowd data. Never true of a place
    /// Lore offered (`offered`, by name): those come with their own pins.
    static func borrowsItsPin<P: GuessablePlace>(_ picked: P, from others: [P], offered: [String]) -> Bool {
        !offered.contains { key($0) == key(picked.name) } && others.contains {
            $0.latitude == picked.latitude && $0.longitude == picked.longitude && key($0.name) != key(picked.name)
        }
    }
}
