import Foundation

// MARK: - When a stop was, how long, and where it came in the night (Deepvision's stay hints)
//
// Two more hints for the one scorer (`Deepvision.rank`), from nothing but the stop's own times and
// its place in the night. Both are about kinds of place, never particular ones.
//
//   Sequence and dwell (`DeepvisionSignal.sequence`, `DeepvisionSequence.prior`)
//     A long stay early in the evening is dinner. A long one around midnight is a bar, and after
//     midnight a club. A night rarely has two dinners. Somewhere the phone stayed through the small
//     hours, or woke up, is a hotel. The hour alone is already weighed (`PlaceGuess.timeFit`), so
//     this only adds what the length and the order say.
//
//   Open hours and how busy (`DeepvisionSignal.hours`, `Deepvision.hoursPrior`)
//     A coffee shop isn't open at 1 AM and a club isn't at 6 PM. With nothing else to go on, a kind
//     of place is taken to keep its usual hours (`DeepvisionPlaceEnricher.typicalHours`), and a
//     stop mostly outside them counts against it, a little. Never against a place a sign, a plan
//     or your own correction names for the stop: it was plainly open. `PlaceEnrichmentProvider` is where
//     real listed hours come from: for a stop the first guess leaves unsure, and only then, the
//     listed hours of its top three places are asked of Lore's server, which asks Google Places
//     (DeepvisionPlaceLookup.swift). Every other place keeps the phone's own guess, which needs no
//     key and makes no network call.
//
// Both are small next to a sign, a plan or a good location.

/// One stop's stay, as the scorer sees it.
public struct StopStay: Equatable, Sendable {
    /// How the stay's length is known.
    public enum Measure: String, Equatable, Codable, Sendable {
        /// The phone's own visit: both ends are real.
        case visit
        /// First photo to last: the stay was at least this long.
        case photos
        /// One moment (a single photo, or a plan): the length isn't known.
        case moment
    }

    /// A place picked for one of the night's earlier stops.
    public struct Earlier: Equatable, Sendable {
        public let category: Category
        public let kind: PlaceKind

        public init(category: Category, kind: PlaceKind = .usual) {
            self.category = category
            self.kind = kind
        }

        /// What `place` is, once it's been picked for a stop.
        public init<P: GuessablePlace>(_ place: P) {
            self.init(category: place.category, kind: place.kind)
        }
    }

    public var arrival: Date
    public var departure: Date
    /// The stop's own clock.
    public var timeZone: TimeZone
    public var measure: Measure
    /// Where the stop comes in the night, from 0, and how many stops the night has.
    public var index: Int
    public var count: Int
    /// From the morning after the night (`SuggestedStop.isNextDay`).
    public var isNextDay: Bool
    /// What the night's earlier stops turned out to be, in order.
    public var earlier: [Earlier]

    public init(arrival: Date, departure: Date? = nil, timeZone: TimeZone, measure: Measure? = nil, index: Int = 0,
                count: Int = 1, isNextDay: Bool = false, earlier: [Earlier] = []) {
        self.arrival = arrival
        self.departure = max(arrival, departure ?? arrival)
        self.timeZone = timeZone
        self.measure = measure ?? (self.departure > arrival ? .photos : .moment)
        self.index = index
        self.count = max(count, index + 1)
        self.isNextDay = isNextDay
        self.earlier = earlier
    }

    /// Seconds from arriving to leaving. 0 for a moment.
    public var dwell: TimeInterval { measure == .moment ? 0 : departure.timeIntervalSince(arrival) }
    /// The local hour it started, 0 to 23.
    public var hour: Int { storedDayCalendar(timeZone: timeZone).component(.hour, from: arrival) }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == count - 1 }

    /// The phone was there through the small hours: at least `overnightDwell` long, from before
    /// `DeepvisionSequence.smallHour` in the morning until `pastSmallHour` after it or later.
    public var isOvernight: Bool {
        guard dwell >= DeepvisionSequence.overnightDwell else { return false }
        let calendar = storedDayCalendar(timeZone: timeZone)
        // The first 4 AM at or after arriving.
        guard let small = calendar.nextDate(after: arrival.addingTimeInterval(-1),
                                            matching: DateComponents(hour: DeepvisionSequence.smallHour, minute: 0),
                                            matchingPolicy: .nextTime) else { return false }
        // Still there two hours on: a club that closes at 5 isn't where anyone slept.
        return departure >= small.addingTimeInterval(DeepvisionSequence.pastSmallHour)
    }
}

public enum DeepvisionSequence {
    // MARK: The numbers

    /// The most the stay adds to or takes from a place's score.
    public static let cap = 1.0
    /// A stay through this hour of the morning (local), `overnightDwell` long, is where the person
    /// slept.
    static let smallHour = 4
    static let overnightDwell: TimeInterval = 4 * 60 * 60
    static let pastSmallHour: TimeInterval = 2 * 60 * 60
    /// In the evening, a stay from `dinnerFrom` to `dinnerFull` minutes is more and more a dinner.
    static let dinnerFrom = 45.0
    static let dinnerFull = 90.0
    /// Around midnight, a stay from `barFrom` to `barFull` minutes is more and more a bar.
    static let barFrom = 30.0
    static let barFull = 75.0
    /// After midnight, a stay from `clubFrom` to `clubFull` minutes is more and more a club.
    static let clubFrom = 30.0
    static let clubFull = 90.0
    /// A visit shorter than this (minutes) wasn't a sit-down meal.
    static let quickMinutes = 20.0

    /// 0 at `from`, 1 at `full`, straight between.
    private static func ramp(_ value: Double, from: Double, full: Double) -> Double {
        guard full > from else { return value >= full ? 1 : 0 }
        return min(1, max(0, (value - from) / (full - from)))
    }

    // MARK: The prior

    /// What a stop's stay adds to a place of this kind (`Deepvision.rank`), at most `cap` either
    /// way. `category` and `kind` are the candidate's.
    public static func prior(_ stay: StopStay, category: Category, kind: PlaceKind) -> Double {
        // An office is weighed by what it is (`PlaceKind.prior`), not by the hour.
        guard !kind.isNotAPlaceToGo else { return 0 }
        let isCounter = kind == .quickBite
        let sitDown = category == .dinner && !isCounter && kind == .usual
        var prior = 0.0

        // The morning after: breakfast, the hotel, a walk. Not last night's bar.
        if stay.isNextDay {
            switch kind {
            case .hotel: prior += 0.6
            case .landmark, .worship: prior += 0.2
            default:
                switch category {
                case .coffee: prior += 0.4
                case .dinner: prior += 0.2
                case .activity: prior += 0.1
                case .drinks: prior -= 0.4
                case .club: prior -= 0.6
                case .other: break
                }
            }
            return clamp(prior)
        }

        // Where the phone spent the small hours is where the person slept.
        if stay.isOvernight {
            return clamp(kind == .hotel ? 1.0 : -0.4)
        }

        let minutes = stay.dwell / 60
        let known = stay.measure != .moment && minutes > 0
        // Only a visit knows a stay was short: photos can stop long before the person leaves.
        let short = stay.measure == .visit && minutes > 0 && minutes < quickMinutes
        switch stay.hour {
        case 17...21:   // the evening: a long stay is dinner
            if known, minutes >= dinnerFrom {
                if sitDown { prior += 0.25 + 0.25 * ramp(minutes, from: dinnerFrom, full: dinnerFull) }
                if isCounter { prior -= 0.3 }
                if category == .club { prior -= 0.2 }
                if category == .coffee { prior -= 0.2 }
            }
            if short {
                if sitDown { prior -= 0.3 }
                if isCounter { prior += 0.2 }
                if category == .drinks { prior += 0.1 }
            }
        case 22...23:   // late: a long stay is a bar
            if known, minutes >= barFrom {
                let long = ramp(minutes, from: barFrom, full: barFull)
                if category == .drinks { prior += 0.2 + 0.2 * long }
                if category == .club { prior += 0.15 }
                if sitDown { prior -= 0.2 }
                if category == .coffee { prior -= 0.2 }
            }
        case 0...4:     // after midnight: a long stay is a club, a short one a bite on the way home
            if known, minutes >= clubFrom {
                let long = ramp(minutes, from: clubFrom, full: clubFull)
                if category == .club { prior += 0.25 + 0.25 * long }
                if category == .drinks { prior += 0.2 }
                if sitDown { prior -= 0.3 }
            }
            if short {
                if isCounter { prior += 0.3 }
                if sitDown { prior += 0.2 }
                if category == .club { prior -= 0.3 }
            }
        default:
            break
        }

        // The order of the night.
        if stay.count >= 2 {
            // It starts with dinner and ends at a bar or a club.
            if stay.isFirst, (17...20).contains(stay.hour), sitDown { prior += 0.15 }
            if stay.isLast, (0...4).contains(stay.hour) {
                if category == .club { prior += 0.15 }
                if category == .drinks { prior += 0.1 }
            }
        }
        // Two sit-down dinners in one night is rare.
        if sitDown, stay.earlier.contains(where: { $0.category == .dinner && $0.kind == .usual }) { prior -= 0.4 }
        return clamp(prior)
    }

    private static func clamp(_ value: Double) -> Double { min(cap, max(-cap, value)) }
}

// MARK: - Open hours

/// When a place is open.
public struct PlaceHours: Equatable, Sendable {
    public enum Source: String, Equatable, Codable, Sendable {
        /// What a place of its kind usually keeps: a guess.
        case typical
        /// The place's own listed hours, from a provider.
        case listed
    }

    /// One stretch of being open.
    public struct Span: Equatable, Sendable {
        /// 1 (Sunday) to 7, as `Calendar`. Nil: every day.
        public let weekday: Int?
        /// Minutes since local midnight, 0 to 1439.
        public let opens: Int
        /// Minutes since that same midnight. Over 1440: it closes after midnight (1 AM is 1500).
        public let closes: Int

        public init(weekday: Int? = nil, opens: Int, closes: Int) {
            self.weekday = weekday
            self.opens = opens
            self.closes = max(opens, closes)
        }
    }

    public var spans: [Span]
    public var source: Source

    public init(_ spans: [Span], source: Source = .listed) {
        self.spans = spans
        self.source = source
    }

    /// Open every day from `opens` to `closes` o'clock (24-hour; 25 is 1 AM the next morning).
    public static func daily(from opens: Int, to closes: Int, source: Source = .typical) -> PlaceHours {
        PlaceHours([Span(opens: opens * 60, closes: closes * 60)], source: source)
    }

    /// Open at `date`, on the place's own clock.
    public func isOpen(at date: Date, calendar: Calendar) -> Bool {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let weekday = c.weekday ?? 1
        let dayBefore = weekday == 1 ? 7 : weekday - 1
        return spans.contains { span in
            // Today's span, or yesterday's still running past midnight.
            ((span.weekday == nil || span.weekday == weekday) && minute >= span.opens && minute < span.closes)
                || ((span.weekday == nil || span.weekday == dayBefore) && minute + 1440 < span.closes)
        }
    }

    /// The share of the stay from `arrival` to `departure` the place was open for, 0 to 1, looked
    /// at every quarter hour (a moment is the one look).
    public func openShare(from arrival: Date, to departure: Date, calendar: Calendar) -> Double {
        let end = max(arrival, departure)
        let step: TimeInterval = 15 * 60
        // A stay is a few hours; two days is more than any.
        let looks = min(Int(end.timeIntervalSince(arrival) / step), 2 * 24 * 4)
        var open = 0
        for i in 0...looks where isOpen(at: arrival.addingTimeInterval(Double(i) * step), calendar: calendar) { open += 1 }
        return Double(open) / Double(looks + 1)
    }
}

// MARK: - Enrichment

/// A place to ask a provider about.
public struct PlaceEnrichmentRequest: Equatable, Sendable {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let latitude: Double
    public let longitude: Double

    public init(name: String, category: Category, subtype: String? = nil, latitude: Double, longitude: Double) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.latitude = latitude
        self.longitude = longitude
    }

    public init<P: GuessablePlace>(_ place: P) {
        self.init(name: place.name, category: place.category, subtype: place.subtype, latitude: place.latitude,
                  longitude: place.longitude)
    }

    var kind: PlaceKind { PlaceKind.read(name: name, category: category, subtype: subtype) }
}

/// What a provider knows about one place.
public struct PlaceEnrichment: Equatable, Sendable {
    public let name: String
    public let latitude: Double
    public let longitude: Double
    /// When it's open. Nil: not known.
    public var hours: PlaceHours?
    /// How busy it usually is at each local hour (0 to 23), 0 to 1. Empty: not known.
    public var popularity: [Int: Double]

    public init(name: String, latitude: Double, longitude: Double, hours: PlaceHours? = nil,
                popularity: [Int: Double] = [:]) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.hours = hours
        self.popularity = popularity
    }

    /// About the place called `name` at `latitude`, `longitude`: the same name, close by.
    func isAbout(name other: String, latitude lat: Double, longitude lon: Double) -> Bool {
        PlaceGuess.sameName(name, other)
            && distanceMeters(latitude, longitude, lat, lon) <= DeepvisionPlaceEnricher.samePlaceMeters
    }
}

/// Somewhere to learn more about the places a stop could be: when each is open, and how busy it
/// gets. The answer goes to the scorer in `DeepvisionSignals.enrichments`.
///
/// Two providers: `DeepvisionPlaceEnricher`, on the phone (no key, no network), and
/// `SupabasePlaceEnrichmentProvider` (DeepvisionPlaceLookup.swift), which is the same for every
/// place and can also take a `closerLook` at a stop the first guess left unsure: the listed hours
/// of its top places, from Lore's server, which asks Google Places. A provider is handed to the
/// two photo flows (`NightImportModel.enricher`, `NightDraftSources.enrich` and `closerLook`) and
/// the harness. A closer look sends the candidates' names and pins off the phone, so turning one
/// on is a privacy decision as well as wiring (`LaunchFlags.deepvisionPlaces`).
public protocol PlaceEnrichmentProvider: Sendable {
    /// What's known about `places` for a stay over `stay`. A place nothing is known about is left
    /// out. Never throws: no answer is the same as nothing known.
    func enrichments(for places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment]
    /// What a closer look says about a stop the first guess left unsure (`PlaceEnrichmentAsk`,
    /// which is empty for a stop that isn't worth asking about): facts to put ahead of what
    /// `enrichments` said, for a second guess. Nothing: there's no closer look to take, or it came
    /// to nothing, and the first guess stands. Never throws.
    func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment]
}

extension PlaceEnrichmentProvider {
    /// No closer look: what a provider that never leaves the phone says.
    public func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] { [] }
}

/// The provider used when no other is given: the hours a place of its kind usually keeps, worked
/// out on the phone. No API key, no network call, nothing stored.
public struct DeepvisionPlaceEnricher: PlaceEnrichmentProvider {
    public init() {}

    /// An enrichment is about a candidate of the same name within this many meters.
    static let samePlaceMeters = 75.0

    public func enrichments(for places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
        Self.onDevice(places)
    }

    /// The same, without waiting: what the scorer falls back to for a place nobody enriched.
    public static func onDevice(_ places: [PlaceEnrichmentRequest]) -> [PlaceEnrichment] {
        places.compactMap { place in
            typicalHours(category: place.category, kind: place.kind).map {
                PlaceEnrichment(name: place.name, latitude: place.latitude, longitude: place.longitude, hours: $0)
            }
        }
    }

    /// The hours a place of this kind usually keeps, generously: a guess at when it's surely
    /// closed, not at when it opens. Nil: no telling (a hotel never closes; a deli, a landmark or
    /// someone's office keeps any hours).
    public static func typicalHours(category: Category, kind: PlaceKind) -> PlaceHours? {
        switch kind {
        case .hotel, .landmark, .quickBite, .business: return nil
        case .worship: return .daily(from: 7, to: 21)
        case .fitness: return .daily(from: 5, to: 23)
        case .musicVenue, .eventSpace: return .daily(from: 11, to: 28)
        case .office: return .daily(from: 8, to: 19)
        case .usual:
            switch category {
            case .dinner: return .daily(from: 7, to: 25)
            case .coffee: return .daily(from: 6, to: 21)
            case .drinks: return .daily(from: 11, to: 28)
            case .club: return .daily(from: 21, to: 29)
            case .activity: return .daily(from: 9, to: 25)
            case .other: return nil
            }
        }
    }
}

extension Deepvision {
    /// What being closed for the whole stay costs a place: its usual hours are a guess, its listed
    /// hours are a fact.
    public static let typicallyClosed = -0.8
    public static let listedClosed = -2.5
    /// A place known (listed) to be open the whole stay.
    public static let listedOpen = 0.3
    /// The most a place's popularity at the stop's hour adds.
    public static let popularityBoost = 0.5

    /// What a place's hours and popularity add to its score (`rank`) for a stop over `stay`:
    /// the share of the stay it was closed for counts against it, and being busy at that hour
    /// counts for it. `enrichment` nil, or with nothing in it: 0.
    public static func hoursPrior(_ enrichment: PlaceEnrichment?, stay: StopStay) -> Double {
        guard let enrichment else { return 0 }
        var prior = 0.0
        if let hours = enrichment.hours, !hours.spans.isEmpty {
            let calendar = storedDayCalendar(timeZone: stay.timeZone)
            let closed = 1 - hours.openShare(from: stay.arrival, to: stay.departure, calendar: calendar)
            switch hours.source {
            case .typical: prior += typicallyClosed * closed
            case .listed: prior += closed > 0 ? listedClosed * closed : listedOpen
            }
        }
        if let busy = enrichment.popularity[stay.hour], busy.isFinite {
            prior += popularityBoost * min(1, max(0, busy))
        }
        return prior
    }
}
