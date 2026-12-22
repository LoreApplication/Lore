import Foundation

// MARK: - What the person said a stop was (Deepvision's correction feedback)
//
// When Deepvision isn't sure, the person settles it: a tap on the second or third choice, a
// different place from "Change" or Search, or a tap on the guess to keep it. That answer is the
// best label there is for "photos taken at this spot, at this height, at this hour were at this
// place". Until now it only stayed on the phone (`PlaceCorrectionStore`), where it fixes that one
// person's next guess. This is the same answer for Lore's crowd data
// (`public.deepvision_feedback`, supabase/migrations/20261220120000_deepvision_feedback.sql).
//
// What goes, and what doesn't:
//
//   * Only for a night the person keeps. Answers wait on the phone (`DeepvisionFeedbackQueue`) and
//     go after their night is saved. A night that's skipped, or never ranked, sends nothing, and
//     the server checks again that the night is there.
//   * Only a stop that's still that place on the saved night. Change it again in the log flow, or
//     remove it, and its answer is dropped.
//   * The place picked, where the stop's photos or visit were (rounded to about 11 m, as the crowd
//     question already rounds it), how high up (whole meters), how vague the fix was (to 5 m) and
//     the time (to a quarter hour).
//   * Never a photo, a face, the words in a photo, a calendar entry, or the ids of any of them.
//     Never someone's place (a friend's home). Never the other places nearby.
//
// It is a new kind of data on Lore's server (where a kept stop's photos were, next to the place
// they were at), so the app sends it only behind `LaunchFlags.deepvisionFeedback`, which is on
// (Ben, Dec 20).
// Sending is fire-and-forget: any failure, or the function not being on the server yet, loses the
// answer and nothing else.

/// One verified answer: the place a stop turned out to be, and where and when its photos were.
public struct DeepvisionFeedback: Equatable, Sendable {
    /// How the person gave the answer.
    public enum Choice: String, Equatable, Codable, Sendable {
        /// Kept Lore's guess: tapped it among the choices, or said "Yes" to "Were you here?".
        case confirmed
        /// Tapped the second or the third of the top choices.
        case option2
        case option3
        /// Picked another of the places nearby ("Change", "Not here?").
        case changed
        /// Found the place with Search.
        case searched

        /// The person picked the place themselves rather than keeping the guess
        /// (`FriendStopVote.pickedByHand`).
        public var pickedByHand: Bool { self != .confirmed }
    }

    /// The night's date, "yyyy-MM-dd".
    public let nightDate: String
    public let venue: String
    /// "Drinks", "Dinner": a `Category`'s name.
    public let category: String?
    /// The place's own pin.
    public let venueLatitude: Double
    public let venueLongitude: Double
    /// Where the stop's photos or visit were, rounded to about 11 m (`PlaceHistory.rounded`).
    public let latitude: Double
    public let longitude: Double
    /// How high up, in whole meters above sea level. Nil when the photos didn't say reliably.
    public let altitudeMeters: Int?
    /// How vague the fix was, rounded up to 5 m. Nil when it didn't say.
    public let accuracyMeters: Int?
    /// Minutes since local midnight, to the quarter hour below.
    public let minutes: Int
    public let choice: Choice
    /// Where the answer was among the top choices, from 1. Nil when it wasn't one of them.
    public let rank: Int?
    /// The place Lore guessed, when the person picked another.
    public let guess: String?

    /// The most letters of a name sent.
    static let maxName = 120

    /// Nil for someone's place, for a stop with no real spot, and for a place with no name or pin:
    /// nothing to learn from, or nothing that should leave the phone.
    /// - `picked`: the place the stop now is.
    /// - `pin`: where the stop's photos or visit were.
    /// - `altitude`: meters above sea level (`pinAltitude`). `accuracy`: the fix's, in meters.
    /// - `arrival`, `calendar`: when the stop began, on its own clock.
    /// - `guess`: the place Lore had picked. `options`: the top choices that were offered, by
    ///   name, the guess first. `fromSearch`: the place wasn't among the ones nearby.
    /// - `tellsGuess`: false when the guess is a place only the person knows: its name stays here.
    /// - `nightDate`: the date of the night the stop is on, when the flow knows it (a stop from the
    ///   morning after is still last night's). Left out, it's worked out from `arrival`.
    public init?<P: GuessablePlace>(picked: P, pin: ImportSpot?, altitude: Double? = nil, accuracy: Double? = nil,
                                    arrival: Date, calendar: Calendar, guess: String, options: [String] = [],
                                    fromSearch: Bool = false, tellsGuess: Bool = true, nightDate: String? = nil) {
        let name = String(picked.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName))
        guard !name.isEmpty, !PrivatePlace.isPrivate(subtype: picked.subtype), let pin, pin.isReal,
              ImportSpot(latitude: picked.latitude, longitude: picked.longitude).isReal else { return nil }
        let (choice, rank) = Self.choice(picked: name, guess: guess, options: options, fromSearch: fromSearch)
        self.nightDate = nightDate ?? visitNightDate(arrivedAt: arrival, calendar: calendar)
        venue = name
        category = picked.category.rawValue
        venueLatitude = picked.latitude
        venueLongitude = picked.longitude
        latitude = PlaceHistory.rounded(pin.latitude)
        longitude = PlaceHistory.rounded(pin.longitude)
        altitudeMeters = altitude.flatMap { $0.isFinite && abs($0) < 10_000 ? Int($0.rounded()) : nil }
        accuracyMeters = accuracy.flatMap { $0.isFinite && $0 > 0 && $0 < 10_000 ? Int(($0 / 5).rounded(.up)) * 5 : nil }
        minutes = Self.quarterHour(arrival, calendar: calendar)
        self.choice = choice
        self.rank = rank
        let guessed = String(guess.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName))
        self.guess = choice == .confirmed || guessed.isEmpty || !tellsGuess ? nil : guessed
    }

    /// How an answer was given, from the place picked, the guess it replaced and the choices that
    /// were on offer (the guess first). The very name picked counts before one like it: "The
    /// Standard", tapped under the guess "The Standard Grill", is the second choice, not a yes.
    public static func choice(picked: String, guess: String, options: [String],
                              fromSearch: Bool = false) -> (choice: Choice, rank: Int?) {
        func isExact(_ name: String) -> Bool { PlaceChoices.key(name) == PlaceChoices.key(picked) }
        let exact = options.firstIndex(where: isExact)
        let rank = (exact ?? options.firstIndex { PlaceGuess.sameName($0, picked) }).map { $0 + 1 }
        if isExact(guess) || (exact == nil && PlaceGuess.sameName(picked, guess)) { return (.confirmed, rank ?? 1) }
        switch rank {
        case 2: return (.option2, 2)
        case 3: return (.option3, 3)
        default: return (fromSearch ? .searched : .changed, rank)
        }
    }

    /// How high up a stop's photos were: the middle of the ones that say so reliably
    /// (`LocatedAltitude`), in meters above sea level. Nil when none does.
    public static func pinAltitude(photoIds: [String], among altitudes: [LocatedAltitude]) -> Double? {
        let ids = Set(photoIds)
        let heights = altitudes.filter { ids.contains($0.photoId) }.map(\.altitude.meters).sorted()
        guard !heights.isEmpty else { return nil }
        return heights[(heights.count - 1) / 2]
    }

    /// Minutes since local midnight, to the quarter hour below.
    static func quarterHour(_ date: Date, calendar: Calendar) -> Int {
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        return (clock.hour ?? 0) * 60 + ((clock.minute ?? 0) / 15) * 15
    }

    /// Two answers about the same stop: the same night, spot and time.
    func isSameStop(as other: DeepvisionFeedback) -> Bool {
        nightDate == other.nightDate && minutes == other.minutes && latitude == other.latitude
            && longitude == other.longitude
    }

    /// One entry of the RPC's `p_stops`.
    var json: [String: Any] {
        var out: [String: Any] = [
            "venue": venue, "venue_lat": venueLatitude, "venue_lng": venueLongitude, "lat": latitude, "lng": longitude,
            "minutes": minutes, "choice": choice.rawValue,
        ]
        if let category { out["category"] = category }
        if let altitudeMeters { out["altitude_m"] = altitudeMeters }
        if let accuracyMeters { out["accuracy_m"] = accuracyMeters }
        if let rank { out["rank"] = rank }
        if let guess { out["guess"] = guess }
        return out
    }
}

/// What a photo flow keeps about one stop's guess while the person looks at it, so that whatever
/// they answer can become a `DeepvisionFeedback`: where the stop's photos or visit were, and what
/// Lore guessed and offered. It stays on the phone; only an answer made from it is ever sent.
public struct DeepvisionFeedbackContext: Equatable, Sendable {
    /// The date of the night the stop is on, "yyyy-MM-dd".
    public let nightDate: String
    /// Where the stop's photos or visit were. Nil for a stop with no spot of its own (a plan).
    public let pin: ImportSpot?
    /// Meters above sea level (`DeepvisionFeedback.pinAltitude`), and how vague the fix was.
    public let altitude: Double?
    public let accuracy: Double?
    /// When the stop began, and the clock it's on.
    public let arrival: Date
    public let timeZone: TimeZone
    /// The place Lore guessed, and the top choices it offered by name, the guess first.
    public let guess: String
    public let options: [String]
    /// The places here that only the person knows, by name (`DeepvisionOption.isOnlyYours`). One may
    /// be a home they named: neither picking it nor picking something else over it is told.
    public let onlyYours: [String]

    public init(nightDate: String, pin: ImportSpot?, altitude: Double? = nil, accuracy: Double? = nil,
                arrival: Date, timeZone: TimeZone, guess: String, options: [String] = [], onlyYours: [String] = []) {
        self.onlyYours = onlyYours
        self.nightDate = nightDate
        self.pin = pin
        self.altitude = altitude
        self.accuracy = accuracy
        self.arrival = arrival
        self.timeZone = timeZone
        self.guess = guess
        self.options = options
    }

    /// The answer "it was `picked`". `fromSearch`: the person typed it in; it wasn't one of the
    /// places Lore had found nearby. `others`: the stop's place before this one and its other
    /// choices. Nil when there's nothing to send (`DeepvisionFeedback.init`), and for a typed name
    /// that no lookup could place (`PlaceChoices.borrowsItsPin`), typed now or on an earlier night
    /// (`onlyYours`): it may be someone's home.
    public func answer<P: GuessablePlace>(picked: P, fromSearch: Bool = false, others: [P] = []) -> DeepvisionFeedback? {
        func isOnlyYours(_ name: String) -> Bool { onlyYours.contains { PlaceChoices.key($0) == PlaceChoices.key(name) } }
        guard !isOnlyYours(picked.name),
              !PlaceChoices.borrowsItsPin(picked, from: others, offered: [guess] + options) else { return nil }
        return DeepvisionFeedback(picked: picked, pin: pin, altitude: altitude, accuracy: accuracy, arrival: arrival,
                           calendar: storedDayCalendar(timeZone: timeZone), guess: guess, options: options,
                           fromSearch: fromSearch, tellsGuess: !isOnlyYours(guess), nightDate: nightDate)
    }

    /// What an answer about a stop on an "Add past nights" card is made from. Nil when Lore took the
    /// stop for someone's place: its photos were taken where no business is, most likely a home, so
    /// where that was never goes to Lore's crowd data, whatever the person changes the stop to.
    /// Someone's place is never named among the choices either.
    public init?(about stop: MatchedStop, nightDate: String, altitudes: [LocatedAltitude] = [], accuracy: Double? = nil) {
        guard !PrivatePlace.isPrivate(subtype: stop.place.subtype) else { return nil }
        self.init(nightDate: nightDate, pin: stop.photoSpot,
                  altitude: DeepvisionFeedback.pinAltitude(photoIds: stop.photoIds, among: altitudes), accuracy: accuracy,
                  arrival: stop.arrivedAt, timeZone: stop.timeZone, guess: stop.place.name,
                  options: stop.topOptions.map(\.place).filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }.map(\.name),
                  onlyYours: stop.onlyYours)
    }

    /// `answer` is about this stop (`DeepvisionFeedback.isSameStop`).
    func isAbout(_ answer: DeepvisionFeedback) -> Bool {
        guard let pin else { return false }
        return answer.nightDate == nightDate && answer.latitude == PlaceHistory.rounded(pin.latitude)
            && answer.longitude == PlaceHistory.rounded(pin.longitude)
            && answer.minutes == DeepvisionFeedback.quarterHour(arrival, calendar: storedDayCalendar(timeZone: timeZone))
    }
}

/// The arguments of `deepvision_feedback`: one kept night's answers.
public struct DeepvisionFeedbackBatch: Equatable, Sendable {
    /// The most answers in one call. A night has a handful of stops.
    public static let maxStops = 12
    public let nightDate: String
    public let stops: [DeepvisionFeedback]

    /// The first `maxStops` of `stops`. Nil with none.
    public init?(nightDate: String, stops: [DeepvisionFeedback]) {
        guard !stops.isEmpty else { return nil }
        self.nightDate = nightDate
        self.stops = Array(stops.prefix(Self.maxStops))
    }

    /// The RPC's JSON body.
    public var body: [String: Any] { ["p_night_date": nightDate, "p_stops": stops.map(\.json)] }
}

/// The answers given on the phone, waiting for their night to be kept. Nothing leaves it: `release`
/// hands back what may be sent, once, when the night is saved.
public struct DeepvisionFeedbackQueue: Equatable, Sendable {
    /// The most answers held. Nights that are never kept would otherwise pile up.
    public static let maxHeld = 60
    public private(set) var held: [DeepvisionFeedback] = []

    public init() {}

    /// Holds an answer until its night is kept. A newer answer about the same stop replaces the
    /// older one: the last thing the person said is what counts.
    public mutating func hold(_ feedback: DeepvisionFeedback) {
        held.removeAll { $0.isSameStop(as: feedback) }
        held.append(feedback)
        if held.count > Self.maxHeld { held.removeFirst(held.count - Self.maxHeld) }
    }

    /// The stop became someone's place, or was taken off the night: what was answered about it
    /// before is forgotten. Without this, a night with another stop at that place would send it.
    public mutating func forget(_ stop: DeepvisionFeedbackContext) {
        held.removeAll { stop.isAbout($0) }
    }

    /// The night was skipped, or its draft thrown away: its answers are forgotten.
    public mutating func discard(nightDate: String) {
        held.removeAll { $0.nightDate == nightDate }
    }

    /// Every answer is forgotten: the account logged out of this phone.
    public mutating func removeAll() { held = [] }

    /// The night was saved with stops at `venues` (its public places: `PrivatePlace.publicNames`): its
    /// answers, to send. Only the ones whose place is still on the saved night go; the rest were
    /// changed again or removed, and are dropped. So are all of a place's answers when more stops
    /// were said to be there than the night has: one of them is something else now, a house party
    /// maybe, and nothing says which.
    /// Either way the night's answers leave the queue, so nothing is sent twice.
    public mutating func release(nightDate: String, venues: [String]) -> DeepvisionFeedbackBatch? {
        let night = held.filter { $0.nightDate == nightDate }
        held.removeAll { $0.nightDate == nightDate }
        let kept = night.filter { answer in
            // By the very name first: "The Standard" and "The Standard Grill" can both be on a night.
            func isExact(_ name: String) -> Bool { PlaceChoices.key(name) == PlaceChoices.key(answer.venue) }
            let there = venues.filter(isExact).count
            if there > 0 { return there >= night.filter { isExact($0.venue) }.count }
            let said = night.filter { PlaceGuess.sameName($0.venue, answer.venue) }.count
            return venues.filter { PlaceGuess.sameName($0, answer.venue) }.count >= said
        }
        return DeepvisionFeedbackBatch(nightDate: nightDate, stops: kept)
    }
}
