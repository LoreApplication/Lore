import SwiftUI
import LoreCore

/// The venues with a page of their own, for the place page. Asked for once in a while as a whole
/// list; matching is on the phone (LoreCore's `VenuePage`). Without the table on the server, or
/// offline, there are none and every place page is as it always was.
@MainActor
final class VenueStore: ObservableObject {
    static let shared = VenueStore()

    @Published private(set) var venues: [VenueInfo] = []
    /// What each venue goes well with, by its id.
    @Published private(set) var pairs: [String: [PlaceRef]] = [:]

    private var askedAt: Date?
    /// Goes up at sign-out: an answer asked for before that is dropped.
    private var generation = 0

    // The server, swapped in tests and screenshots.
    var fetch: () async throws -> [VenueInfo] = { try await SupabaseAPI.shared.fetchVenues() }
    var fetchPairs: (String) async -> [PopularSpotRow] = { await SupabaseAPI.shared.fetchVenueGoesWith($0) }
    var sign: ([String]) async -> [String: String] = { await SupabaseAPI.shared.resolveVenueFiles($0) }

    static let maxAge: TimeInterval = 600

    func venue(for place: PlaceRef) -> VenueInfo? { VenuePage.venue(for: place, in: venues) }

    /// A failed read keeps what's here, and the next page asks again.
    func refresh() async {
        if let askedAt, Date().timeIntervalSince(askedAt) < Self.maxAge { return }
        let started = generation
        guard let fresh = try? await fetch(), started == generation else { return }
        askedAt = Date()
        if fresh != venues { venues = fresh }
    }

    func loadPairs(of venue: VenueInfo) async {
        let started = generation
        let rows = await fetchPairs(venue.id)
        guard started == generation, !Task.isCancelled else { return }
        pairs[venue.id] = VenuePage.goesWith(rows, venue: venue)
    }

    func clear() {
        generation += 1
        askedAt = nil
        venues = []
        pairs = [:]
    }
}
