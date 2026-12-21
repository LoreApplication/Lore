import Foundation

// MARK: - Asking Apple Maps in words
//
// A lookup by kind ("restaurants and bars within 100 m") only finds what Apple gave a kind, and only
// as the one kind it gave it. Two sorts of place fall through:
//
// - Some venues have no kind at all: a warehouse that holds parties, a health club on a pier. No
//   list of kinds can ask for them. Asked in words ("event space", "gym"), Apple finds them.
// - A restaurant people go to for the bar is filed as a restaurant, like the noodle counter beside
//   it. Asked for a "bar", Apple finds the first and not the second.
//
// Each question costs a lookup, and Apple allows a phone about fifty a minute, so they're only asked
// where they can matter: for venues without a kind, when the lookups by kind found next to nothing,
// and only for the sort that's missing; for bars, late at night. The words are always the ones
// below: nothing read from a photo is ever in them. Asking for bars at all does say the stop was
// late.
//
// This file decides what to ask and what an answer means. The asking is DeepvisionVision's
// (`DeepvisionMapLookup`), the same for the app and the test harness.

public enum DeepvisionWordSearch {
    /// One question: the words, and what a place that answers and has no kind of its own is taken to
    /// be (a `PlaceKind` subtype).
    public struct Ask: Equatable, Sendable {
        public let words: String
        public let subtype: String

        public init(words: String, subtype: String) {
            self.words = words
            self.subtype = subtype
        }

        var isForGyms: Bool { subtype == PlaceKind.fitnessSubtype }
    }

    /// A place a lookup by kind found, as far as `venueAsks` needs to know.
    public struct Nearby: Equatable, Sendable {
        public let name: String
        /// A bar, a club, a theater, a music venue, an arena: somewhere an event could have been.
        public let isNightVenue: Bool
        public let isGym: Bool

        public init(name: String, isNightVenue: Bool = false, isGym: Bool = false) {
            self.name = name
            self.isNightVenue = isNightVenue
            self.isGym = isGym
        }
    }

    /// Asked, in this order, around a spot with next to nothing on it. The first to find a place
    /// says what it is.
    public static let venueAsks = [
        Ask(words: "music venue", subtype: PlaceKind.musicVenueSubtype),
        Ask(words: "event space", subtype: PlaceKind.eventSpaceSubtype),
        Ask(words: "gym", subtype: PlaceKind.fitnessSubtype),
    ]
    /// Asked late at night, for the restaurants that are bars too.
    public static let barWords = "bar"

    /// Fewer places to go than this around a stop is next to nothing: a pier, a warehouse district,
    /// a parking lot. A block with a few restaurants on it is never asked about.
    public static let sparseBelow = 4

    /// What to ask in words around a spot where lookups by kind found `nearby`: nothing when there's
    /// plenty there, and otherwise only the sort of place that's missing. A club on its own in a
    /// warehouse district needs no other venue looked for: the unsorted listings at its address are
    /// the acts that play there. Offices and promoters don't count, they aren't somewhere to go.
    public static func venueAsks(nearby: [Nearby]) -> [Ask] {
        let places = nearby.filter {
            let kind = PlaceKind.read(name: $0.name, category: .activity)
            return kind != .office && kind != .business
        }
        guard Set(places.map { NightDraftRules.placeKey($0.name) }).count < sparseBelow else { return [] }
        let hasNightVenue = places.contains(where: \.isNightVenue), hasGym = places.contains(where: \.isGym)
        return venueAsks.filter { $0.isForGyms ? !hasGym : !hasNightVenue }
    }

    /// From 9 PM until 5 AM, a restaurant that's still busy is busy at its bar.
    public static func isLate(_ hour: Int) -> Bool { hour >= 21 || hour < 5 }

    /// Whether to ask for bars in words, for a stop that started at `hour` (local, 0 to 23; nil: not
    /// known).
    public static func asksForBars(hour: Int?) -> Bool { hour.map(isLate) ?? false }

    /// Whether two answers are one place: the same name, a few doors apart at most.
    public static func isSame(_ name: String, _ latitude: Double, _ longitude: Double,
                              as other: String, _ otherLatitude: Double, _ otherLongitude: Double) -> Bool {
        name.lowercased() == other.lowercased()
            && distanceMeters(latitude, longitude, otherLatitude, otherLongitude) <= sameMeters
    }

    static let sameMeters = 30.0
}
