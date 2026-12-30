import CoreLocation
import Foundation
import LoreCore
import MapKit

// MARK: - Asking Apple Maps what's around a stop
//
// The one lookup behind a stop's candidates, for the app ("Add past nights" and the morning draft,
// LoreApp/VenueSearch.swift) and the test harness (HarnessMaps.swift), so a harness run weighs what
// the phone would. It gets a coordinate and fixed words ("bar", "music venue"); never a photo, a
// time or anything read from one.
//
// Bars and every kind of place (`DeepvisionMapKinds`) are asked for side by side: Apple caps each
// answer, and in a dense block one lookup of every kind can come back all restaurants. Then the two
// questions only words can ask (`DeepvisionWordSearch`): which restaurants are bars too, late at
// night, and what's here that Apple gave no kind, where there's next to nothing else.

@MainActor
public enum DeepvisionMapLookup {
    public struct TimedOut: Error, CustomStringConvertible {
        public init() {}
        public var description: String { "Apple Maps took too long" }
    }

    /// One place found.
    public struct Found {
        public let item: MKMapItem
        /// The category and subtype it has for a guess, when the caller's own mapping of Apple's
        /// kinds doesn't cover it (`DeepvisionMapKinds.visitableKind`), or Apple gave it none.
        public let kind: (category: LoreCore.Category, subtype: String)?
        /// Filed as a restaurant, and found when asked for a bar.
        public var isBarToo = false

        fileprivate var name: String { item.name ?? "" }
        fileprivate var spot: CLLocationCoordinate2D { item.placemark.coordinate }
        fileprivate func isSame(_ other: MKMapItem) -> Bool {
            let at = other.placemark.coordinate
            return DeepvisionWordSearch.isSame(name, spot.latitude, spot.longitude,
                                               as: other.name ?? "", at.latitude, at.longitude)
        }
    }

    /// How long a question in words may take, in seconds. The guess can do without the answer, so it
    /// waits less for one than for the places themselves.
    static let wordsTimeout: TimeInterval = 4

    /// The places within `radius` meters of a spot that a stop there could be, each once.
    /// - `kinds`: every kind of place to ask for.
    /// - `hour`: the local hour the stop started, 0 to 23. Nil: not known, and bars aren't asked for
    ///   in words.
    /// - `partial`: a lookup by kind that fails counts as finding nothing, instead of throwing.
    /// Throws when the places couldn't be looked up (offline, too many lookups, or past `timeout`).
    /// A question in words that comes to nothing is left out.
    public static func near(latitude: Double, longitude: Double, radius: Double, hour: Int?,
                            kinds: [MKPointOfInterestCategory] = DeepvisionMapKinds.photoStop,
                            timeout: TimeInterval, partial: Bool = false) async throws -> [Found] {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        async let barItems = places(of: DeepvisionMapKinds.bars, around: center, radius: radius, timeout: timeout,
                                    partial: partial)
        async let allItems = places(of: kinds, around: center, radius: radius, timeout: timeout, partial: partial)
        async let stadiumItems = stadiums(near: center, timeout: wordsTimeout)
        async let barAnswers = DeepvisionWordSearch.asksForBars(hour: hour)
            ? answers(to: DeepvisionWordSearch.barWords, around: center, radius: radius) : []

        var out: [Found] = []
        for item in try await barItems + allItems + stadiumItems where !out.contains(where: { $0.isSame(item) }) {
            out.append(Found(item: item, kind: DeepvisionMapKinds.visitableKind(item.pointOfInterestCategory)))
        }
        for item in await barAnswers where item.pointOfInterestCategory == .restaurant {
            for i in out.indices where out[i].isSame(item) { out[i].isBarToo = true }
        }
        let nightVenues = DeepvisionMapKinds.bars + DeepvisionMapKinds.events
        let nearby = out.map { found in
            let kind = found.item.pointOfInterestCategory
            return DeepvisionWordSearch.Nearby(name: found.name, isNightVenue: kind.map(nightVenues.contains) ?? false,
                                               isGym: kind.map(DeepvisionMapKinds.fitness.contains) ?? false)
        }
        for ask in DeepvisionWordSearch.venueAsks(nearby: nearby) {
            for item in await answers(to: ask.words, around: center, radius: radius)
                where item.pointOfInterestCategory == nil && !out.contains(where: { $0.isSame(item) }) {
                out.append(Found(item: item, kind: (.activity, ask.subtype)))
            }
        }
        return out
    }

    /// Whether a spot is a bar, restaurant, club or concert venue (`isAtNightVenue`), in one question.
    /// Nil when Apple Maps couldn't say.
    public static func isNightVenue(_ check: VenueCheck, timeout: TimeInterval) async -> Bool? {
        let center = CLLocationCoordinate2D(latitude: check.latitude, longitude: check.longitude)
        // A little past the reach, so somewhere nearer that isn't one still counts against it.
        let found = try? await places(of: DeepvisionMapKinds.photoStop, around: center,
                                      radius: NightImportConfig.standard.venueReachMeters * 1.5, timeout: timeout, partial: false)
        return found.map { items in
            isAtNightVenue(check, among: items.map { item in
                (latitude: item.placemark.coordinate.latitude, longitude: item.placemark.coordinate.longitude,
                 isNightVenue: item.pointOfInterestCategory.map(DeepvisionMapKinds.nightVenues.contains) ?? false)
            })
        }
    }

    private struct Block: Hashable { let row: Int, column: Int }
    private static var stadiumsKnown: [Block: [MKMapItem]] = [:]

    /// The stadiums whose grounds the spot may be on. A seat can be 100 m from the stadium's pin,
    /// further than a stop's own lookup reaches. There are few of them, so they're asked for once per
    /// square of about a kilometer, not once per stop.
    private static func stadiums(near center: CLLocationCoordinate2D, timeout: TimeInterval) async -> [MKMapItem] {
        let step = 0.01
        let block = Block(row: Int((center.latitude / step).rounded(.down)),
                          column: Int((center.longitude / step).rounded(.down)))
        var found = stadiumsKnown[block]
        if found == nil {
            let middle = CLLocationCoordinate2D(latitude: (Double(block.row) + 0.5) * step,
                                                longitude: (Double(block.column) + 0.5) * step)
            // Corner to middle is under 800 m, and then a stadium's own reach.
            found = try? await places(of: [.stadium], around: middle, radius: 800 + StadiumGrounds.lookupMeters,
                                      timeout: timeout, partial: false)
            if let found { stadiumsKnown[block] = found }
        }
        return (found ?? []).filter {
            let at = $0.placemark.coordinate
            return distanceMeters(center.latitude, center.longitude, at.latitude, at.longitude) <= StadiumGrounds.lookupMeters
        }
    }

    /// The places of these kinds within `radius` meters of a spot.
    private static func places(of kinds: [MKPointOfInterestCategory], around center: CLLocationCoordinate2D,
                               radius: Double, timeout: TimeInterval, partial: Bool) async throws -> [MKMapItem] {
        let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
        do {
            return try await items(MKLocalSearch(request: request), timeout: timeout)
        } catch where partial {
            return []
        }
    }

    /// What Apple finds for `words` within `radius` meters of a spot. A search in words answers from
    /// as far away as it has to, so anything further is left out. Nothing when it can't answer.
    private static func answers(to words: String, around center: CLLocationCoordinate2D,
                                radius: Double) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = words
        request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        let found = (try? await items(MKLocalSearch(request: request), timeout: wordsTimeout)) ?? []
        return found.filter {
            let at = $0.placemark.coordinate
            return distanceMeters(center.latitude, center.longitude, at.latitude, at.longitude) <= radius
        }
    }

    private final class LookupState {
        var finished = false
    }

    /// Every match with a name and a spot, or none when Apple found nothing. Throws when it couldn't
    /// look, or took longer than `timeout` seconds: MapKit can go without ever answering.
    public static func items(_ search: MKLocalSearch, timeout: TimeInterval) async throws -> [MKMapItem] {
        let state = LookupState()
        let found: [MKMapItem] = try await withCheckedThrowingContinuation { continuation in
            // MapKit answers on the main thread, the same one the timeout uses.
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
        return found.filter { !($0.name ?? "").isEmpty && CLLocationCoordinate2DIsValid($0.placemark.coordinate) }
    }
}
