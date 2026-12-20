import DeepvisionVision
import Foundation
import LoreCore
import MapKit

// Apple Maps, asked the way the app asks it (LoreApp/VenueSearch.swift, `AppleMapsImportPlaces`):
// bars first, then every kind of place a photo stop can be (`DeepvisionMapKinds.photoStop`: a night
// out's places, and hotels, landmarks and places of worship), within the same radius. Only used
// when there's no venues fixture. It gets a coordinate, or a place's name and city; never a photo.

@MainActor
enum HarnessMaps {
    struct TimedOut: Error, CustomStringConvertible {
        var description: String { "Apple Maps took too long" }
    }

    /// The longest one lookup may take, in seconds.
    static let timeout: TimeInterval = 8

    private static let barKinds = DeepvisionMapKinds.bars
    private static let nightKinds = DeepvisionMapKinds.photoStop

    /// Places people go at night within `radius` meters of a spot.
    static func near(latitude: Double, longitude: Double, radius: Double) async throws -> [DeepvisionVenue] {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        func lookup(_ kinds: [MKPointOfInterestCategory]) async throws -> [DeepvisionVenue] {
            let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
            return try await find(MKLocalSearch(request: request))
        }
        var out = try await lookup(barKinds)
        for venue in try await lookup(nightKinds) where !out.contains(where: {
            $0.name.lowercased() == venue.name.lowercased()
                && distanceMeters($0.latitude, $0.longitude, venue.latitude, venue.longitude) <= 30
        }) {
            out.append(venue)
        }
        return out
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
        return try await find(MKLocalSearch(request: request))
    }

    private final class LookupState {
        var finished = false
    }

    private static func find(_ search: MKLocalSearch) async throws -> [DeepvisionVenue] {
        let state = LookupState()
        let items: [MKMapItem] = try await withCheckedThrowingContinuation { continuation in
            search.start { response, error in
                guard !state.finished else { return }
                state.finished = true
                if let response {
                    continuation.resume(returning: response.mapItems)
                } else if let error, (error as? MKError)?.code != .placemarkNotFound {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: [])
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                guard !state.finished else { return }
                state.finished = true
                search.cancel()
                continuation.resume(throwing: TimedOut())
            }
        }
        return items.compactMap { item in
            let spot = item.placemark.coordinate
            guard let name = item.name, !name.isEmpty, CLLocationCoordinate2DIsValid(spot) else { return nil }
            let mark = item.placemark
            let street = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
            let address = [street.isEmpty ? nil : street, mark.locality].compactMap { $0 }.joined(separator: ", ")
            let area = [mark.locality, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            // A hotel, a landmark or a place of worship keeps its kind, as in the app.
            let visitable = DeepvisionMapKinds.visitableKind(item.pointOfInterestCategory)
            return DeepvisionVenue(name: name,
                                   category: (visitable?.category ?? category(item.pointOfInterestCategory)).rawValue,
                                   latitude: spot.latitude, longitude: spot.longitude,
                                   address: address.isEmpty ? nil : address, area: area.isEmpty ? nil : area,
                                   kind: visitable?.subtype)
        }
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
