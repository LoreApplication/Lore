import Foundation

// Deepvision's closer look: the listed opening hours of the places a stop could be, asked of
// Lore's server only when the guess is genuinely unsure.
//
// Every stop is first scored with what the phone works out itself: the hours a place of its kind
// usually keeps (`DeepvisionPlaceEnricher`). That is free, private and good enough for most stops.
// For the few it can't call (two bars side by side with nothing to tell them apart), the listed
// hours can settle it: one of them was closed. Those come from the deepvision-place-enrich Edge
// Function (supabase/functions/deepvision-place-enrich), which keeps a shared, short-lived cache
// and asks Google Places for what isn't in it. Google Maps Platform's terms only let a place's
// ID be kept; what else Google lists may be cached for a short while and no longer. So the
// server keeps a place's ID and its hour windows for a day at most, and nothing else of
// Google's, and this file keeps an answer in memory for the session and never on disk
// (`SupabasePlaceEnrichmentProvider.asked`).
//
// That costs money past Google's free count, and it sends the candidates' names and pins off
// the phone, so everything here is about asking as little as possible:
//
//   * `DeepvisionEnrichmentGate` decides whether a stop is worth asking about at all. A stop
//     Deepvision is sure of, or that may be at someone's home, is never asked about: zero calls.
//   * `PlaceEnrichmentAsk` is one stop's question: its top three places at most.
//   * `SupabasePlaceEnrichmentProvider` asks at most once per stop in a session, waits about
//     2.5 seconds at most, and stops asking for the rest of the session once the server says the
//     budget is spent ("capped"), that it isn't set up ("missing_key"), or it keeps failing.
//
// Whatever goes wrong, the answer is "nothing more is known", and the scorer goes on with the
// phone's own guess at usual hours for every place the answer doesn't cover (`Deepvision.rank`).
// The server has its own three guards (sign-in, the cache, an atomic monthly and per-account
// daily budget), so a phone that ignored all of this still couldn't run up a bill.
//
// What leaves the phone: the names and pins of up to three places near the stop (public places,
// from Apple Maps or Lore's own data; never someone's place), sent signed in. Not where the phone
// or the photos were, not when, not the photos. Behind `LaunchFlags.deepvisionPlaces`.

// MARK: - Whether to ask

/// Decides whether a stop is worth a closer look, and about which places.
public enum DeepvisionEnrichmentGate {
    /// Initial ranking confidence at or above this skips Google Places enrichment completely:
    /// Deepvision is already confident enough from Apple Maps, Vision, and on-device signals.
    /// Lower this to save Google Places calls; raise it (up to `Deepvision.confidentFrom`, 0.75)
    /// to enrich more borderline stops. 0.35 goes with the shortlist's shares of belief
    /// (`Deepvision.shortlistCount`): under it, at least three places share the belief, a real
    /// tangle on a dense block. Two places neck and neck are each surer than this, and the
    /// person's one tap settles them for free.
    public static let enrichmentConfidenceThreshold = 0.35
    /// The top two places' shares of belief within this of each other is a close call.
    public static let closeMargin = 0.2
    /// One stop's question is about its top places: never more than this many.
    public static let maxCandidates = 3

    /// Why a stop is worth asking about.
    public enum Reason: String, Equatable, Sendable {
        /// The top two places are about as likely as each other.
        case closeCall
        /// The pick has no verdict or no share of belief to go on.
        case noConfidence
        /// The phone has no idea when one of the top places is open (a deli, a landmark, a shop).
        case noHours
    }

    /// Why the stop with this `verdict` and these top `options` (best first) is worth asking
    /// about, or nil when it isn't: the usual answer.
    /// - Never when Deepvision is sure (locked or confident).
    /// - Never when the stop may be a moment on a ride: hours don't say whether a cab stopped.
    /// - Never when the stop looks like someone's home (`DeepvisionHouseParty.looksLikeHome`): hours don't
    ///   help, and the listings around a home say where it is.
    /// - Never when the pick is a place only the person knows (`DeepvisionOption.isOnlyYours`): it may
    ///   be a home they gave a name, and the listings around it say where it is just as well.
    /// - Never when only the calendar names the place: there's no score for hours to change.
    /// - Otherwise only for a close call between the top two, a pick with no confidence, or a top
    ///   place whose hours the phone can't guess.
    public static func reason<P: GuessablePlace>(
        verdict: DeepvisionVerdict?,
        options: [DeepvisionOption<P>],
        confidenceThreshold: Double = enrichmentConfidenceThreshold
    ) -> Reason? {
        guard !askable(options).isEmpty, !DeepvisionHouseParty.looksLikeHome(verdict: verdict, options: options) else { return nil }
        // Only the calendar names it: the scorer never ran, so nothing it learns would be weighed.
        guard let best = options.first, best.score != nil, !best.isOnlyYours else { return nil }
        guard let verdict else { return .noConfidence }
        guard verdict.isUnsure, !verdict.transitDoubt else { return nil }
        guard verdict.confidence < confidenceThreshold else { return nil }
        guard let confidence = best.confidence else { return .noConfidence }
        guard confidence < confidenceThreshold else { return nil }
        if options.count > 1, confidence - (options[1].confidence ?? 0) < closeMargin { return .closeCall }
        if askable(options).contains(where: hoursUnknown) { return .noHours }
        return nil
    }

    /// The places to ask about: the stop's top `maxCandidates`, best first, or none when it isn't
    /// worth asking (`reason`).
    public static func places<P: GuessablePlace>(
        verdict: DeepvisionVerdict?,
        options: [DeepvisionOption<P>],
        confidenceThreshold: Double = enrichmentConfidenceThreshold
    ) -> [PlaceEnrichmentRequest] {
        reason(verdict: verdict, options: options, confidenceThreshold: confidenceThreshold) == nil ? [] : askable(options)
    }

    /// The top options that may be asked about: named, on the map, and never someone's place or one
    /// only the person knows.
    static func askable<P: GuessablePlace>(_ options: [DeepvisionOption<P>]) -> [PlaceEnrichmentRequest] {
        options.prefix(maxCandidates).filter { !$0.isOnlyYours }.map { PlaceEnrichmentRequest($0.place) }.filter { place in
            !PrivatePlace.isPrivate(subtype: place.subtype)
                && !place.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && place.latitude.isFinite && place.longitude.isFinite
                && abs(place.latitude) <= 90 && abs(place.longitude) <= 180
        }
    }

    /// The phone can't guess this place's hours, and they could matter. A hotel never closes, so
    /// there is nothing to learn about one.
    static func hoursUnknown(_ place: PlaceEnrichmentRequest) -> Bool {
        let kind = place.kind
        return kind != .hotel && DeepvisionPlaceEnricher.typicalHours(category: place.category, kind: kind) == nil
    }
}

/// One stop's question for a closer look: which places, and for when.
public struct PlaceEnrichmentAsk: Equatable, Sendable {
    /// Which stop this is, the same each time it's asked about (`stopKey(latitude:longitude:arrival:)`),
    /// so a stop is never asked about twice in a session.
    public let stopKey: String
    /// The places to ask about, best first: `DeepvisionEnrichmentGate.maxCandidates` at most.
    /// Empty: the stop isn't worth asking about, and nothing is sent.
    public let places: [PlaceEnrichmentRequest]
    public let stay: DateInterval

    public var isWorthAsking: Bool { !places.isEmpty }

    /// About exactly these places (the first `maxCandidates`).
    public init(stopKey: String, places: [PlaceEnrichmentRequest], stay: DateInterval) {
        self.stopKey = stopKey
        self.places = Array(places.prefix(DeepvisionEnrichmentGate.maxCandidates))
        self.stay = stay
    }

    /// About the stop's top places, if `DeepvisionEnrichmentGate` says it's worth asking: what the
    /// two photo flows build from a first guess (`MatchedStop`, `DraftVenueMatch`).
    public init<P: GuessablePlace>(stopKey: String, verdict: DeepvisionVerdict?, options: [DeepvisionOption<P>],
                                   stay: DateInterval,
                                   confidenceThreshold: Double = DeepvisionEnrichmentGate.enrichmentConfidenceThreshold) {
        self.init(stopKey: stopKey,
                  places: DeepvisionEnrichmentGate.places(verdict: verdict, options: options,
                                                          confidenceThreshold: confidenceThreshold),
                  stay: stay)
    }

    /// A stop's key: about where (a ~100 m square) and when (the hour) it was. Stays on the phone.
    public static func stopKey(latitude: Double?, longitude: Double?, arrival: Date) -> String {
        let hour = Int((arrival.timeIntervalSince1970 / 3600).rounded(.down))
        guard let latitude, let longitude else { return "nowhere@\(hour)" }
        return "\(PlaceEnrichmentQuery.gridded(latitude)),\(PlaceEnrichmentQuery.gridded(longitude))@\(hour)"
    }
}

// MARK: - The question and the answer, as they cross the network

/// What is sent to deepvision-place-enrich for one stop: up to three places' names and pins.
public struct PlaceEnrichmentQuery: Equatable, Sendable {
    public struct Candidate: Equatable, Sendable {
        public let name: String
        public let latitude: Double
        public let longitude: Double
    }

    /// The server takes names up to this long.
    static let maxNameLength = 120

    public let candidates: [Candidate]

    /// The first `DeepvisionEnrichmentGate.maxCandidates` of `places`: names on one line, pins to
    /// 5 decimals (about a meter: these are public places' own pins).
    public init(_ places: [PlaceEnrichmentRequest]) {
        candidates = places.prefix(DeepvisionEnrichmentGate.maxCandidates).compactMap { place in
            let name = String(singleLineText(place.name).prefix(Self.maxNameLength))
            guard !name.isEmpty, place.latitude.isFinite, place.longitude.isFinite else { return nil }
            return Candidate(name: name, latitude: (place.latitude * 100_000).rounded() / 100_000,
                             longitude: (place.longitude * 100_000).rounded() / 100_000)
        }
    }

    /// The request body: `{ "candidates": [{ "name", "lat", "lng" }] }`.
    public var body: [String: Any] {
        ["candidates": candidates.map { ["name": $0.name, "lat": $0.latitude, "lng": $0.longitude] as [String: Any] }]
    }

    /// The same places asked about again give the same key, whatever their order: each name
    /// lowercased with its pin on the server's ~100 m grid.
    public var key: String {
        candidates.map { "\($0.name.lowercased())|\(Self.gridded($0.latitude))|\(Self.gridded($0.longitude))" }
            .sorted().joined(separator: ";")
    }

    /// To 3 decimals (about 100 m), as text: the server's cache grid.
    static func gridded(_ degrees: Double) -> String {
        let rounded = (degrees * 1000).rounded() / 1000
        return String(format: "%.3f", rounded == 0 ? 0 : rounded)
    }
}

/// What deepvision-place-enrich answered for one stop.
public struct PlaceEnrichmentAnswer: Equatable, Sendable {
    /// The places it listed hours for. A place it knows nothing more about is left out, and keeps
    /// the phone's own guess.
    public var enrichments: [PlaceEnrichment]
    /// A budget is spent (the month's, or this account's day): stop asking this session.
    public var capped: Bool
    /// At least one place couldn't be looked up.
    public var fallback: Bool
    /// Why, when either is true: "monthly_cap_reached", "user_daily_cap_reached", "missing_key",
    /// "quota_unavailable" or "provider_error".
    public var reason: String?

    public init(enrichments: [PlaceEnrichment] = [], capped: Bool = false, fallback: Bool = false,
                reason: String? = nil) {
        self.enrichments = enrichments
        self.capped = capped
        self.fallback = fallback
        self.reason = reason
    }

    private struct Wire: Decodable {
        struct Span: Decodable {
            let weekday: Int?
            let opens: Int
            let closes: Int
        }
        struct Hours: Decodable {
            let spans: [Span]?
        }
        struct Item: Decodable {
            let index: Int?
            let found: Bool?
            let open_hours: Hours?
        }
        let results: [Item]?
        let capped: Bool?
        let fallback: Bool?
        let reason: String?
    }

    /// The function's reply for `query`, or nil when it isn't one (an error page, half a reply).
    /// Each result is matched to the place asked about by its `index`, and comes back under that
    /// place's own name and pin, so the scorer finds it (`PlaceEnrichment.isAbout`). Only listed
    /// hours that make sense are kept; a place with none is left out.
    public static func decoding(_ data: Data, for query: PlaceEnrichmentQuery) -> PlaceEnrichmentAnswer? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              wire.results != nil || wire.capped != nil else { return nil }
        var enrichments: [PlaceEnrichment] = []
        var used = Set<Int>()
        for item in wire.results ?? [] {
            guard item.found != false, let index = item.index, query.candidates.indices.contains(index),
                  !used.contains(index) else { continue }
            let spans = (item.open_hours?.spans ?? []).prefix(64).compactMap { span -> PlaceHours.Span? in
                guard span.weekday.map({ (1...7).contains($0) }) ?? true, (0..<1440).contains(span.opens),
                      span.closes > span.opens, span.closes <= 2880 else { return nil }
                return PlaceHours.Span(weekday: span.weekday, opens: span.opens, closes: span.closes)
            }
            guard !spans.isEmpty else { continue }
            used.insert(index)
            let place = query.candidates[index]
            enrichments.append(PlaceEnrichment(name: place.name, latitude: place.latitude, longitude: place.longitude,
                                               hours: PlaceHours(Array(spans), source: .listed)))
        }
        return PlaceEnrichmentAnswer(enrichments: enrichments, capped: wire.capped ?? false,
                                     fallback: wire.fallback ?? false, reason: wire.reason)
    }
}

// MARK: - The provider

/// The provider that can take a closer look: the phone's own guess at usual hours for every
/// place (`DeepvisionPlaceEnricher`, no network), and the listed hours of an unsure stop's top
/// places from Lore's server (`closerLook`), asked sparingly.
///
/// One of these is a session: the app keeps one for as long as it runs, and it remembers what it
/// asked, so SwiftUI drawing a screen again, a second pass over the same night, or both photo
/// flows looking at the same stop never ask twice.
/// - A stop Deepvision is sure of: no call (`DeepvisionEnrichmentGate`; its ask has no places).
/// - An unsure stop: one call at most, about three places at most, however often it's asked. A
///   call that failed or timed out is not tried again.
/// - `timeout` seconds at most, then the answer is "nothing more known".
/// - After "capped", "missing_key" or "quota_unavailable", or `maxFailures` failures in a row: no
///   more calls until `reset()` (logging out) or the app starts again.
///
/// `transport` makes the call (`SupabaseAPI.fetchPlaceEnrichment` in the app; a stand-in in tests)
/// and returns the reply's bytes, or throws.
public actor SupabasePlaceEnrichmentProvider: PlaceEnrichmentProvider {
    public typealias Transport = @Sendable (PlaceEnrichmentQuery) async throws -> Data

    /// How long a call may take: a guess never waits longer for it.
    public static let timeout: TimeInterval = 2.5
    /// This many calls in a row with no usable answer (offline, the function not deployed) and
    /// the session stops asking.
    public static let maxFailures = 2
    /// The server isn't set up to answer: no point asking again this session.
    static let notSetUp: Set<String> = ["missing_key", "quota_unavailable"]

    /// Why this session stopped asking.
    public enum Stopped: Equatable, Sendable {
        /// The month's budget, or this account's day, is spent.
        case capped(String?)
        /// The server has no key, or no budget table.
        case notSetUp(String)
        /// Too many calls in a row came to nothing.
        case failing
    }

    private let transport: Transport
    private let timeout: TimeInterval
    /// What each stop and each set of places was told, or is being told: asked once, ever.
    private var asked: [String: Task<[PlaceEnrichment], Never>] = [:]
    private var failures = 0
    /// Set once the session has stopped asking, and why.
    public private(set) var stopped: Stopped?
    /// How many calls this session has made.
    public private(set) var callCount = 0

    public init(timeout: TimeInterval = SupabasePlaceEnrichmentProvider.timeout, transport: @escaping Transport) {
        self.timeout = timeout
        self.transport = transport
    }

    /// The first look, for every candidate: the hours a place of its kind usually keeps, worked
    /// out on the phone. Never a network call.
    public nonisolated func enrichments(for places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
        DeepvisionPlaceEnricher.onDevice(places)
    }

    /// The listed hours of the places in `ask`, or nothing: the stop isn't worth asking about,
    /// the session has stopped asking, or the call failed. Nothing means "go on with the phone's
    /// own guess". The same stop, or the same places, asked about again get the first answer back
    /// without a call.
    public func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] {
        let query = PlaceEnrichmentQuery(ask.places)
        guard !query.candidates.isEmpty else { return [] }
        if let known = asked[ask.stopKey] ?? asked[query.key] { return await known.value }
        guard stopped == nil else { return [] }
        callCount += 1
        let call = Task { await self.fetch(query) }
        asked[ask.stopKey] = call
        asked[query.key] = call
        return await call.value
    }

    /// Forgets the session: what was asked, and why it stopped. For logging out: the next account
    /// has its own day's budget.
    public func reset() {
        asked = [:]
        failures = 0
        stopped = nil
        callCount = 0
    }

    private func fetch(_ query: PlaceEnrichmentQuery) async -> [PlaceEnrichment] {
        let transport = self.transport
        let data = await Self.first(within: timeout) { try await transport(query) }
        guard let data, let answer = PlaceEnrichmentAnswer.decoding(data, for: query) else {
            failures += 1
            if failures >= Self.maxFailures, stopped == nil { stopped = .failing }
            return []
        }
        failures = 0
        if answer.capped {
            stopped = .capped(answer.reason)
        } else if let reason = answer.reason, Self.notSetUp.contains(reason) {
            stopped = .notSetUp(reason)
        }
        return answer.enrichments
    }

    /// What `work` returns if it does within `seconds`, else nil (and `work` is cancelled). Never
    /// waits longer than that, even for work that ignores being cancelled.
    static func first(within seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> Data) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let once = Once(continuation)
            let job = Task { try? await work() }
            let clock = Task {
                // Cancelled: the work finished first.
                guard (try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))) != nil else { return }
                job.cancel()
                once.finish(nil)
            }
            Task {
                once.finish(await job.value)
                clock.cancel()
            }
        }
    }

    /// Resumes a continuation exactly once: the first answer wins.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data?, Never>?

        init(_ continuation: CheckedContinuation<Data?, Never>) { self.continuation = continuation }

        func finish(_ data: Data?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: data)
        }
    }
}
