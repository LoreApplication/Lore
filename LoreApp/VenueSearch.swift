import Foundation
import MapKit
import Combine

struct PlaceResult {
    let name: String
    let category: Category
    let tag: String?
    let area: String?
    let price: Int?
    /// kept so we can resolve a typed suggestion straight to a full place without re-searching
    let completion: MKLocalSearchCompletion?
    /// Where the place is, once MapKit has resolved it. A typed name that never resolves keeps nil.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Same coordinate, under the names the want-to-do list uses.
    var lat: Double? = nil
    var lng: Double? = nil
    /// MapKit has no stable place id on iOS 17 (`MKMapItem.identifier` is iOS 18),
    /// so this stays nil for now.
    var placeId: String? = nil
}

/// Maps Apple's point-of-interest categories onto our six app categories.
private func mapCategory(_ poi: MKPointOfInterestCategory?) -> (Category, String?) {
    guard let poi = poi else { return (.other, nil) }
    switch poi {
    case .restaurant, .bakery, .foodMarket:
        return (.dinner, "Restaurant")
    case .cafe:
        return (.coffee, "Cafe")
    case .nightlife, .brewery, .winery:
        return (.drinks, "Bar")
    case .movieTheater, .museum, .theater, .stadium, .park, .nationalPark,
         .amusementPark, .aquarium, .zoo, .beach, .campground, .marina,
         .fitnessCenter:
        return (.activity, poi.rawValue.replacingOccurrences(of: "MKPOICategory", with: ""))
    default:
        return (.other, nil)
    }
}

private func areaString(from placemark: CLPlacemark) -> String? {
    let parts = [placemark.locality, placemark.administrativeArea].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
}

private func mapItemToResult(_ item: MKMapItem, completion: MKLocalSearchCompletion? = nil) -> PlaceResult {
    let (cat, tag) = mapCategory(item.pointOfInterestCategory)
    let coord = item.placemark.coordinate
    let hasCoord = CLLocationCoordinate2DIsValid(coord)
    let lat = hasCoord ? coord.latitude : nil
    let lng = hasCoord ? coord.longitude : nil
    return PlaceResult(
        name: item.name ?? completion?.title ?? "",
        category: cat,
        tag: tag,
        area: areaString(from: item.placemark),
        price: nil,
        completion: completion,
        latitude: lat,
        longitude: lng,
        lat: lat,
        lng: lng
    )
}

/// Drives the live autocomplete dropdown as the person types.
@MainActor
final class VenueSearcher: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [PlaceResult] = []
    @Published var isSearching = false
    @Published var hasError = false

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = .pointOfInterest
        completer.delegate = self
    }

    func update(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            completer.queryFragment = ""
            results = []
            isSearching = false
            return
        }
        isSearching = true
        hasError = false
        completer.queryFragment = q
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results
        Task { @MainActor in
            self.results = items.prefix(6).map { c in
                PlaceResult(name: c.title, category: .other, tag: c.subtitle.isEmpty ? nil : c.subtitle,
                            area: nil, price: nil, completion: c)
            }
            self.isSearching = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        ErrorReporter.shared.report(error, source: "place_search.complete")
        Task { @MainActor in
            self.results = []
            self.isSearching = false
            self.hasError = true
        }
    }

    /// Resolve a tapped autocomplete suggestion into a full, tagged place.
    func resolve(_ result: PlaceResult) async -> PlaceResult {
        guard let completion = result.completion else { return result }
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        guard let response = try? await search.start(), let item = response.mapItems.first else {
            return result
        }
        return mapItemToResult(item, completion: completion)
    }
}

/// One-off lookup for a name the person typed by hand (no suggestion picked).
func classifyVenue(_ name: String) async -> PlaceResult {
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = name
    request.resultTypes = .pointOfInterest
    let search = MKLocalSearch(request: request)
    guard let response = try? await search.start(), let item = response.mapItems.first else {
        return PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }
    let resolved = mapItemToResult(item)
    // keep the name the person actually typed rather than the matched venue's official name
    return PlaceResult(name: name, category: resolved.category, tag: resolved.tag, area: resolved.area, price: resolved.price, completion: nil,
                       latitude: resolved.latitude, longitude: resolved.longitude,
                       lat: resolved.lat, lng: resolved.lng, placeId: resolved.placeId)
}
