import Foundation
import LoreCore

/// Explore, venues, Activity and Deepvision.
protocol ExploreAPI: AnyObject {
    func fetchExploreNights(since: String) async throws -> ExploreNightsPage
    func fetchMyActivity(before: Date?, limit: Int) async throws -> ActivityPage?
    func fetchExploreModules(center: ExploreCoordinate) async -> ExploreServerModules
    func fetchVenues() async throws -> [VenueInfo]
    func fetchVenueGoesWith(_ venueId: String) async -> [PopularSpotRow]
    func resolveVenueFiles(_ paths: [String]) async -> [String: String]
    func fetchCrowdRoutes(center: ExploreCoordinate) async -> [ExploreRoute]
    func fetchDeepvisionSignals(_ query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd]
    func sendDeepvisionFeedback(_ batch: DeepvisionFeedbackBatch) async
    func fetchPlaceEnrichment(_ query: PlaceEnrichmentQuery) async throws -> Data
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension ExploreAPI {
    func fetchMyActivity() async throws -> ActivityPage? {
        try await fetchMyActivity(before: nil, limit: ActivityInbox.pageSize)
    }
    func fetchMyActivity(before: Date?) async throws -> ActivityPage? {
        try await fetchMyActivity(before: before, limit: ActivityInbox.pageSize)
    }
}

extension SupabaseAPI: ExploreAPI {}

// MARK: - Explore v1 (behind `LaunchFlags.exploreTab`)

/// Your people's public posted nights for the Explore map, with who posted each.
struct ExploreNightsPage {
    let nights: [SBNight]
    /// `public_profiles` rows of the nights' owners, by lowercased id.
    let owners: [String: SBProfile]
}

extension SupabaseAPI {
    /// The most nights the map asks for at once (your people's newest).
    static let exploreNightsLimit = 200

    /// Public nights posted by people you follow, dated on or after `since` ("yyyy-MM-dd"),
    /// newest first, with their stops' places. Only `visibility = public`: RLS already hides
    /// private nights and private accounts you don't follow, and this asks for public ones on
    /// top. Blocked accounts are left out. Never anything live: only posted nights.
    func fetchExploreNights(since: String) async throws -> ExploreNightsPage {
        guard isLoggedIn else { return ExploreNightsPage(nights: [], owners: [:]) }
        let authors = try await fetchFollowedIds().filter { !isBlocked($0) }
        guard !authors.isEmpty else { return ExploreNightsPage(nights: [], owners: [:]) }
        let perf = PerfSignpost.begin("explore.nights")
        defer { PerfSignpost.end(perf) }
        var nights: [SBNight] = []
        // In parts, as the feed: several hundred people's ids made an address too long to send.
        let parts = chunked(authors, size: SupabaseAPI.maxAuthorsPerRequest)
        for part in parts {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": "in.(\(part.joined(separator: ",")))",
                "visibility": "eq.public",
                "date": "gte.\(since)",
                "order": "date.desc,created_at.desc",
                "limit": "\(SupabaseAPI.exploreNightsLimit)",
                // `stops(*)` says which stops are someone's place (`place_kind`); the tags, who was there.
                "select": "id,user_id,title,person,date,score,created_at,rank_index,stops(*),night_tags(tagged_user_id)",
            ])
            nights += try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
        }
        if parts.count > 1 {
            nights.sort { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
            nights = Array(nights.prefix(SupabaseAPI.exploreNightsLimit))
        }
        // Without the names it isn't an answer: it would go over the nights the phone has kept.
        let owners = try await publicProfilesOrThrow(ids: nights.map { $0.userId.lowercased() })
        return ExploreNightsPage(nights: nights, owners: owners)
    }

    /// One page of the Activity inbox from `my_activity` (supabase/migrations/
    /// 20261214120000_my_activity.sql), newest first, older than `before` when given. Nil until
    /// that migration is applied (`Err.isMissingFunction`): Activity then shows its empty state.
    func fetchMyActivity(before: Date? = nil, limit: Int = ActivityInbox.pageSize) async throws -> ActivityPage? {
        guard isLoggedIn else { return ActivityPage(events: []) }
        var body: [String: Any] = ["p_limit": min(max(limit, 1), 100)]
        if let before {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            body["p_before"] = f.string(from: before)
        }
        do {
            let data = try await call("/rest/v1/rpc/my_activity", method: "POST", body: body)
            return try ActivityPage.decode(data).leavingOut { isBlocked($0.actorId) }
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Explore's v2 layers (#240, docs/explore-v2-data.md): `popular_spots`, `heat_cells` and
    /// `hot_routes` around `center`, over the last month. Each returns no rows until its threshold
    /// is met, and any failure (offline, the function missing) is treated the same: an empty layer.
    func fetchExploreModules(center: ExploreCoordinate) async -> ExploreServerModules {
        guard isLoggedIn else { return .none }
        let c = ExploreServerRequest.coordinate(center)
        let w = ExploreServerRequest.window
        async let spots = rpcRows("popular_spots", ["p_lat": c.lat, "p_lng": c.lng, "p_limit": 12, "p_window": w],
                                  as: PopularSpotRow.self)
        async let heat = rpcRows("heat_cells", ["p_lat": c.lat, "p_lng": c.lng, "p_window": w,
                                                "p_radius_km": 10, "p_limit": 300], as: HeatCellRow.self)
        async let routes = rpcRows("hot_routes", ["p_lat": c.lat, "p_lng": c.lng, "p_window": w,
                                                  "p_radius_km": 10, "p_limit": 10], as: HotRouteRow.self)
        async let loved = fetchCityPulse(near: center)
        var modules = ExploreServerData.modules(spots: await spots, heat: await heat, routes: await routes)
        modules.loved = await loved
        return modules
    }

    /// "Loved this week" (`city_pulse`, supabase/migrations/20261228121000_venue_pages.sql). Asked with
    /// the middle of a neighborhood, rounded, never with where you are. Nil until there's enough behind
    /// it, and on any failure (offline, the function not on the server yet).
    private func fetchCityPulse(near center: ExploreCoordinate) async -> CityPulse? {
        guard let hood = CityPulse.neighborhood(near: center) else { return nil }
        let c = ExploreServerRequest.coordinate(hood.center)
        return CityPulse.make(await rpcRows("city_pulse", ["p_lat": c.lat, "p_lng": c.lng], as: PopularSpotRow.self), in: hood)
    }

    // MARK: Venue pages (supabase/migrations/20261228121000_venue_pages.sql)

    /// Every active venue. The phone finds the one a place is, so opening a place tells nobody which.
    /// None while the table isn't on the server.
    func fetchVenues() async throws -> [VenueInfo] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/venues", params: ["select": VenueInfo.columns, "order": "id", "limit": "500"])
            return ExploreServerData.rows(VenueInfo.self, from: data)
        } catch Err.missingTable {
            return []
        }
    }

    /// Where people go right before or after a venue. None until enough different people did.
    func fetchVenueGoesWith(_ venueId: String) async -> [PopularSpotRow] {
        guard isLoggedIn else { return [] }
        return await rpcRows("venue_goes_with", ["p_venue_id": venueId], as: PopularSpotRow.self)
    }

    /// Links that open a venue's own files, by their stored path.
    func resolveVenueFiles(_ paths: [String]) async -> [String: String] {
        await resolveSignedURLs(paths, bucket: VenueInfo.bucket)
    }

    /// The crowd's routes alone, for the feed's trending night: the same question, rounded the same way.
    func fetchCrowdRoutes(center: ExploreCoordinate) async -> [ExploreRoute] {
        guard isLoggedIn else { return [] }
        let c = ExploreServerRequest.coordinate(center)
        let rows = await rpcRows("hot_routes", ["p_lat": c.lat, "p_lng": c.lng, "p_window": ExploreServerRequest.window,
                                                "p_radius_km": 10, "p_limit": 10], as: HotRouteRow.self)
        return ExploreServerData.modules(spots: [], heat: [], routes: rows).crowdMapRoutes()
    }

    /// Deepvision's crowd and friends hints for a night's stops, by each stop's key: one call to
    /// `deepvision_signals` (supabase/migrations/20261219140000_deepvision_signals.sql) for the
    /// whole night. Asked while `LaunchFlags.deepvisionCrowd` is on (it is); off, nothing, without
    /// asking: the question carries where each stop was. Any failure (offline, slow, the function
    /// not on the server yet) is the same as no hints, so a guess never waits on it for long or
    /// fails for it.
    func fetchDeepvisionSignals(_ query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd] {
        guard LaunchFlags.deepvisionCrowd, isLoggedIn, !query.stops.isEmpty else { return [:] }
        guard let data = try? await call("/rest/v1/rpc/deepvision_signals", method: "POST", body: query.body,
                                         timeout: 2) else { return [:] }
        return DeepvisionCrowd.decodingBatch(data)
    }

    /// Tells Lore's crowd data what the stops of a kept night turned out to be, when the person
    /// settled it: one call to `deepvision_feedback`
    /// (supabase/migrations/20261220120000_deepvision_feedback.sql), after the night is saved.
    /// Sent only while `LaunchFlags.deepvisionFeedback` is on (it is): it is a new kind of data
    /// on the server. Fire and forget: the answer isn't read, and any failure (offline, slow, the
    /// function not on the server yet) loses the feedback and nothing else.
    func sendDeepvisionFeedback(_ batch: DeepvisionFeedbackBatch) async {
        guard LaunchFlags.deepvisionFeedback, isLoggedIn, !batch.stops.isEmpty else { return }
        _ = try? await call("/rest/v1/rpc/deepvision_feedback", method: "POST", body: batch.body, timeout: 5)
    }

    /// Deepvision's closer look at one stop: the listed opening hours of its top places (three at
    /// most), from the deepvision-place-enrich Edge Function
    /// (supabase/functions/deepvision-place-enrich), which answers from a shared cache and asks
    /// Google Places only for what isn't in it, inside a monthly and a per-account daily budget.
    /// Returns the reply's bytes for `PlaceEnrichmentAnswer.decoding`. Throws when it isn't asked
    /// (`LaunchFlags.deepvisionPlaces` off, logged out: the question carries the places' names and
    /// pins) and on any failure (offline, slow, the function not deployed yet).
    ///
    /// Never call this directly: `DeepvisionPlaces.shared` (`SupabasePlaceEnrichmentProvider`) is
    /// the only caller. It decides whether a stop is worth asking about at all, asks once per stop,
    /// and stops asking once the server says the budget is spent. Waits `timeout` at most.
    func fetchPlaceEnrichment(_ query: PlaceEnrichmentQuery) async throws -> Data {
        guard LaunchFlags.deepvisionPlaces, isLoggedIn, !query.candidates.isEmpty else {
            throw Err.api("Place lookup isn't on.")
        }
        return try await call("/functions/v1/deepvision-place-enrich", method: "POST", body: query.body,
                              timeout: SupabasePlaceEnrichmentProvider.timeout)
    }

    /// One read-only RPC's rows, or none on any failure.
    private func rpcRows<T: Decodable>(_ name: String, _ body: [String: Any], as type: T.Type) async -> [T] {
        guard let data = try? await call("/rest/v1/rpc/\(name)", method: "POST", body: body) else { return [] }
        return ExploreServerData.rows(T.self, from: data)
    }
}
