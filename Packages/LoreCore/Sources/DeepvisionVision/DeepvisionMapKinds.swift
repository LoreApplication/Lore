import Foundation
import LoreCore
import MapKit

// MARK: - The kinds of place Deepvision asks Apple Maps for
//
// One list for the app ("Add past nights" and the morning draft, LoreApp/VenueSearch.swift) and the
// test harness (Sources/DeepvisionHarness), so both weigh the same candidates. A photo stop is
// matched to the places a night out goes to, and to somewhere people visit that Lore's six
// categories don't cover: hotels, landmarks and places of worship. Those keep the kind Apple gave
// them as a subtype (`PlaceKind`), so the scorer knows a hotel from an office filed under Other.
// Shops, banks, spas and offices are never asked for.

public enum DeepvisionMapKinds {
    /// Bars, looked up on their own first: Apple caps each answer, and in a dense block one lookup
    /// of every kind can come back all restaurants.
    public static let bars: [MKPointOfInterestCategory] = [.nightlife, .brewery, .winery]

    /// Places of worship. MapKit returns this kind and takes it in a filter, but has no constant
    /// for it.
    public static let religiousSite = MKPointOfInterestCategory(rawValue: "MKPOICategoryReligiousSite")

    /// Somewhere people visit that isn't one of Lore's six categories.
    public static var visitable: [MKPointOfInterestCategory] {
        var kinds: [MKPointOfInterestCategory] = [.hotel, religiousSite]
        if #available(iOS 18.0, macOS 15.0, *) {
            kinds += [.landmark, .nationalMonument, .castle, .fortress]
        }
        return kinds
    }

    /// The kinds a past night's photo stop is matched to ("Add past nights", and the harness).
    public static var photoStop: [MKPointOfInterestCategory] {
        [.restaurant, .cafe, .nightlife, .brewery, .winery, .movieTheater, .museum, .theater, .stadium,
         .amusementPark, .aquarium] + visitable
    }

    /// The kinds the morning draft looks for around a stop: everything with a category of its own,
    /// and the places people visit.
    public static var morningDraft: [MKPointOfInterestCategory] {
        [.nightlife, .brewery, .winery, .restaurant, .bakery, .cafe, .movieTheater, .museum, .theater, .stadium,
         .park, .beach, .marina, .amusementPark, .aquarium, .zoo] + visitable
    }

    /// Lore's category and subtype for one of the `visitable` kinds, or nil for any other kind (the
    /// caller's own mapping stands). A hotel and a place of worship are Other; a landmark is
    /// something you go to see, an Activity. None of them is Dinner.
    public static func visitableKind(_ kind: MKPointOfInterestCategory?) -> (category: LoreCore.Category, subtype: String)? {
        guard let kind else { return nil }
        if kind == .hotel { return (.other, PlaceKind.hotelSubtype) }
        if kind == religiousSite { return (.other, PlaceKind.worshipSubtype) }
        if #available(iOS 18.0, macOS 15.0, *) {
            if [.landmark, .nationalMonument, .castle, .fortress].contains(kind) {
                return (.activity, PlaceKind.landmarkSubtype)
            }
        }
        return nil
    }
}
