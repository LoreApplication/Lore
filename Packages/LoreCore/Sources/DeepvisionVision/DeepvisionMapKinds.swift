import Foundation
import LoreCore
import MapKit

// MARK: - The kinds of place Deepvision asks Apple Maps for
//
// One list for the app ("Add past nights" and the morning draft, LoreApp/VenueSearch.swift) and the
// test harness (Sources/DeepvisionHarness), so both weigh the same candidates. A photo stop is
// matched to the places a night out goes to, to somewhere people visit that Lore's six categories
// don't cover (hotels, landmarks and places of worship), and to the gyms, concert halls, event
// spaces and games places that are all an "Activity" and keep nothing like the same hours. Those
// keep the kind Apple gave them as a subtype (`PlaceKind`), so the scorer knows a hotel from an
// office filed under Other, and a gym from a concert. Shops, banks, spas and offices are never
// asked for.

public enum DeepvisionMapKinds {
    /// Bars, looked up on their own first: Apple caps each answer, and in a dense block one lookup
    /// of every kind can come back all restaurants.
    public static let bars: [MKPointOfInterestCategory] = [.nightlife, .brewery, .winery]

    /// Places of worship. MapKit returns this kind and takes it in a filter, but has no constant
    /// for it.
    public static let religiousSite = MKPointOfInterestCategory(rawValue: "MKPOICategoryReligiousSite")

    /// Somewhere to work out. Everywhere in a city, and rarely the night out, so the scorer keeps
    /// them under a bar or a restaurant until a photo looks like one (`PlaceKind.fitness`).
    public static var fitness: [MKPointOfInterestCategory] {
        if #available(iOS 18.0, macOS 15.0, *) { return [.fitnessCenter, .rockClimbing] }
        return [.fitnessCenter]
    }

    /// Somewhere to see something: concert halls, arenas, halls that hold events. Before iOS 18
    /// Apple has no kind for most of them, and they come back as nightlife or a theater, or not at
    /// all.
    public static var events: [MKPointOfInterestCategory] {
        if #available(iOS 18.0, macOS 15.0, *) { return [.theater, .stadium, .musicVenue, .conventionCenter] }
        return [.theater, .stadium]
    }

    /// Somewhere to play, and what each is called.
    static var recreation: [(kind: MKPointOfInterestCategory, subtype: String)] {
        guard #available(iOS 18.0, macOS 15.0, *) else { return [] }
        return [(.bowling, "Bowling"), (.miniGolf, "Mini golf"), (.goKart, "Go-karts"), (.skating, "Skating"),
                (.fairground, "Fairground"), (.planetarium, "Planetarium")]
    }

    /// Somewhere people visit that isn't one of Lore's six categories.
    public static var visitable: [MKPointOfInterestCategory] {
        var kinds: [MKPointOfInterestCategory] = [.hotel, religiousSite]
        if #available(iOS 18.0, macOS 15.0, *) {
            kinds += [.landmark, .nationalMonument, .castle, .fortress]
        }
        return kinds
    }

    /// Where one evening photo makes a night (`NightImportConfig.venueHour`): bars and clubs,
    /// restaurants, and where concerts are.
    public static var nightVenues: [MKPointOfInterestCategory] {
        if #available(iOS 18.0, macOS 15.0, *) { return bars + [.restaurant, .theater, .stadium, .musicVenue] }
        return bars + [.restaurant, .theater, .stadium]
    }

    /// The kinds a past night's photo stop is matched to ("Add past nights", and the harness).
    public static var photoStop: [MKPointOfInterestCategory] {
        [.restaurant, .cafe, .nightlife, .brewery, .winery, .movieTheater, .museum, .amusementPark, .aquarium]
            + events + fitness + recreation.map(\.kind) + visitable
    }

    /// The kinds the morning draft looks for around a stop: everything with a category of its own,
    /// and the places people visit.
    public static var morningDraft: [MKPointOfInterestCategory] {
        [.nightlife, .brewery, .winery, .restaurant, .bakery, .cafe, .movieTheater, .museum, .park, .beach, .marina,
         .amusementPark, .aquarium, .zoo] + events + fitness + recreation.map(\.kind) + visitable
    }

    /// Lore's category and subtype for one of the kinds the scorer tells apart (`visitable`,
    /// `fitness`, a music venue, an event space, a stadium, `recreation`), or nil for any other kind
    /// (the caller's own mapping stands). A hotel and a place of worship are Other; the rest are
    /// something you go to do or see, an Activity. None of them is Dinner.
    public static func visitableKind(_ kind: MKPointOfInterestCategory?) -> (category: LoreCore.Category, subtype: String)? {
        guard let kind else { return nil }
        if kind == .hotel { return (.other, PlaceKind.hotelSubtype) }
        if kind == religiousSite { return (.other, PlaceKind.worshipSubtype) }
        if fitness.contains(kind) { return (.activity, PlaceKind.fitnessSubtype) }
        if kind == .stadium { return (.activity, PlaceKind.stadiumSubtype) }
        if let game = recreation.first(where: { $0.kind == kind }) { return (.activity, game.subtype) }
        if #available(iOS 18.0, macOS 15.0, *) {
            if kind == .musicVenue { return (.activity, PlaceKind.musicVenueSubtype) }
            if kind == .conventionCenter { return (.activity, PlaceKind.eventSpaceSubtype) }
            if [.landmark, .nationalMonument, .castle, .fortress].contains(kind) {
                return (.activity, PlaceKind.landmarkSubtype)
            }
        }
        return nil
    }
}
