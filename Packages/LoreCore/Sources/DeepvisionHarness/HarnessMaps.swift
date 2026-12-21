import DeepvisionVision
import Foundation
import LoreCore
import MapKit

// Apple Maps, asked the way the app asks it (LoreApp/VenueSearch.swift, `AppleMapsImportPlaces`),
// through the same lookup (`DeepvisionMapLookup`). Only used when there's no venues fixture. It gets
// a coordinate and fixed words, or a place's name and city; never a photo.

@MainActor
enum HarnessMaps {
    /// The longest one lookup may take, in seconds.
    static let timeout: TimeInterval = 8

    /// Places people go at night within `radius` meters of a spot, for a stop that started at
    /// `hour` (local).
    static func near(latitude: Double, longitude: Double, radius: Double, hour: Int) async throws -> [DeepvisionVenue] {
        try await DeepvisionMapLookup.near(latitude: latitude, longitude: longitude, radius: radius, hour: hour,
                                           timeout: timeout)
            .map { venue($0.item, kind: $0.kind, isBarToo: $0.isBarToo) }
    }

    /// Places with this name: in `city` when the event names one, otherwise around `near`.
    static func named(_ name: String, city: String?, near: (latitude: Double, longitude: Double)?) async throws -> [DeepvisionVenue] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = [name, city].compactMap { $0 }.joined(separator: ", ")
        request.resultTypes = .pointOfInterest
        if city == nil, let near {
            let across = NightImportConfig.standard.cityMeters * 2
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude),
                latitudinalMeters: across, longitudinalMeters: across)
        }
        return try await DeepvisionMapLookup.items(MKLocalSearch(request: request), timeout: timeout)
            .map { venue($0, kind: DeepvisionMapKinds.visitableKind($0.pointOfInterestCategory)) }
    }

    /// `kind`: what it is for a guess, when Apple's own kind doesn't say, as in the app.
    private static func venue(_ item: MKMapItem, kind: (category: LoreCore.Category, subtype: String)?,
                              isBarToo: Bool = false) -> DeepvisionVenue {
        let mark = item.placemark
        let street = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let address = [street.isEmpty ? nil : street, mark.locality].compactMap { $0 }.joined(separator: ", ")
        let area = [mark.locality, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
        return DeepvisionVenue(name: item.name ?? "",
                               category: (kind?.category ?? category(item.pointOfInterestCategory)).rawValue,
                               latitude: mark.coordinate.latitude, longitude: mark.coordinate.longitude,
                               address: address.isEmpty ? nil : address, area: area.isEmpty ? nil : area,
                               kind: kind?.subtype, isBarToo: isBarToo ? true : nil)
    }

    /// Apple's kinds of place as Lore's six, as the app maps them.
    private static func category(_ kind: MKPointOfInterestCategory?) -> LoreCore.Category {
        guard let kind else { return .other }
        switch kind {
        case .restaurant, .bakery, .foodMarket: return .dinner
        case .cafe: return .coffee
        case .nightlife, .brewery, .winery: return .drinks
        case .movieTheater, .museum, .theater, .stadium, .park, .nationalPark, .beach, .campground, .marina,
             .amusementPark, .aquarium, .zoo, .fitnessCenter:
            return .activity
        default: return .other
        }
    }
}
