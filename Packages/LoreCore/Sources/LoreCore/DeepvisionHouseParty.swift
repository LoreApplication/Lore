import Foundation

// Deepvision's answer for a stop that wasn't at a business: a house party, a friend's roof, an
// apartment before the bars. Apple Maps has no listing for it, so the scorer has nothing right to
// pick. Such a stop is offered as someone's place (`PrivatePlace`) under one label.
//
// It never costs a Google Places call, and nothing about it is sent (`DeepvisionEnrichmentGate`):
// a home has no listed hours, and the listings around one say where it is.

/// Deepvision's product choices, in one place.
public enum DeepvisionConfig {
    /// What a house party or any other stop at someone's home is called until it's renamed. This
    /// is the only place the words are written: `PrivatePlace.defaultName` and
    /// `NightImportConfig.housePartyLabel` both read it. To switch the label, edit this line.
    public static let defaultHousePartyLabel = "House party"
}

/// Tells a stop at someone's home from one at a business.
public enum DeepvisionHouseParty {
    /// How sure the guess is for evening photos with no location, and for a spot with no business
    /// near it. Both stay under `Deepvision.confidentFrom`: always asked about, never assumed.
    public static let unlocatedConfidence = 0.65
    public static let locatedConfidence = 0.60
    /// The best business is further than this (meters), with only the map behind it: the photos
    /// may well be from a home near it.
    public static let farMeters = 40.0

    /// The hints that say the person really was at a business, however far its pin is.
    static let naming: Set<DeepvisionSignal> = [.ocr, .calendar, .crowd, .colocation, .yourPlaces]

    /// Someone's place, for a stop at `latitude`, `longitude`. With no location it's at 0,0, which
    /// everything that draws or saves a place reads as "not on the map".
    public static func place(latitude: Double? = nil, longitude: Double? = nil,
                             label: String = DeepvisionConfig.defaultHousePartyLabel) -> ImportPlace {
        ImportPlace(name: PrivatePlace.name(typed: label), category: .other, subtype: PrivatePlace.subtype,
                    latitude: latitude ?? 0, longitude: longitude ?? 0)
    }

    /// The stop as someone's place, when nothing else can name it: photos with no location, or
    /// photos at a spot where the lookup found no business. Nil when that isn't a fair guess: no
    /// photos, a calendar event names the place, the photo may be from a ride, or it's the
    /// morning after (a walk home isn't a party).
    public static func match(for stop: SuggestedStop, transit: DeepvisionTransit.Reading = .venue,
                             config: NightImportConfig = .standard) -> MatchedStop? {
        guard stop.photoCount > 0, stop.placeHint == nil, transit == .venue, !stop.isNextDay else { return nil }
        let spot = stop.latitude.flatMap { lat in stop.longitude.map { ImportSpot(latitude: lat, longitude: $0) } }
        let place = place(latitude: spot?.latitude, longitude: spot?.longitude, label: config.housePartyLabel)
        let confidence = spot == nil ? unlocatedConfidence : locatedConfidence
        return MatchedStop(id: stop.id, place: place, alternatives: [], arrivedAt: stop.arrivedAt,
                           photoCount: stop.photoCount, eventTitle: stop.eventTitle, timeZone: stop.timeZone,
                           photoIds: stop.photoIds, photoSpot: spot,
                           verdict: DeepvisionVerdict(confidence: confidence, decision: .ask, fired: []),
                           topOptions: [DeepvisionOption(place: place, distance: spot == nil ? nil : 0,
                                                         confidence: confidence)])
    }

    /// `stops`, or none when every one of them is someone's place: photos at one home all evening
    /// are as likely a night in, and it could be your own. Between other stops it was part of the
    /// night.
    public static func nightWorthShowing(_ stops: [MatchedStop]) -> [MatchedStop] {
        stops.allSatisfy { PrivatePlace.isPrivate(subtype: $0.place.subtype) } ? [] : stops
    }

    /// Whether a stop with these top `options` (best first) looks like someone's home: the pick is
    /// someone's place already, or the best business is far off (`farMeters`) and nothing but the
    /// map backs it. Google Places is never asked about one (`DeepvisionEnrichmentGate`).
    public static func looksLikeHome<P: GuessablePlace>(verdict: DeepvisionVerdict?, options: [DeepvisionOption<P>]) -> Bool {
        guard let best = options.first else { return false }
        if PrivatePlace.isPrivate(subtype: best.place.subtype) { return true }
        guard best.score != nil, naming.isDisjoint(with: verdict?.fired ?? []) else { return false }
        return (best.distance ?? 0) > farMeters
    }

    /// Whether someone's place belongs among a stop's choices: it looks like a home, or the best
    /// business is a poor fit (a score below 0).
    static func isWorthOffering<P: GuessablePlace>(verdict: DeepvisionVerdict?, options: [DeepvisionOption<P>]) -> Bool {
        looksLikeHome(verdict: verdict, options: options) || (options.first?.score ?? 0) < 0
    }
}

extension DeepvisionNight {
    /// Evening photos that say when they were taken but not where, put into the night's `stops`:
    /// - one within `attachMinutes` of a stop goes with the nearest stop in time;
    /// - the rest group by time (a gap over `clusterGapMinutes` starts another) into stops with no
    ///   location, which `resolve` calls someone's place;
    /// - one from the daytime is left out.
    /// A photo that joins a stop isn't proof the phone was there, so it never makes a calendar
    /// plan certain. Every photo is noted in `outcomes`, and the stops come back in time order.
    public static func addingUnlocatedEveningPhotos(_ unlocated: [(id: String, takenAt: Date)], to stops: [Stop],
                                                    outcomes: inout [PhotoOutcome], timeZone: TimeZone,
                                                    config: NightImportConfig = .standard, attachMinutes: Double = 45,
                                                    clusterGapMinutes: Double = 90) -> [Stop] {
        let calendar = storedDayCalendar(timeZone: timeZone)
        var result = stops
        var groups: [[(id: String, takenAt: Date)]] = []
        /// How many photos from before a stop began have gone to the front of it.
        var ahead: [Int: Int] = [:]
        /// How long before or after the stop `date` was. 0: during it.
        func gap(_ stop: Stop, _ date: Date) -> TimeInterval {
            max(0, stop.arrival.timeIntervalSince(date), date.timeIntervalSince(stop.departure))
        }
        for photo in unlocated.sorted(by: { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }) {
            guard isNightHour(photo.takenAt, calendar: calendar, config: config) else {
                outcomes.append(PhotoOutcome(photoId: photo.id, fate: .dropped, reason: .daytime, isDaytime: true,
                                             note: "a daytime photo with no location"))
                continue
            }
            // Measured from the stops as they were found, so a run of photos can't walk a stop on.
            if let nearest = stops.indices.min(by: { gap(stops[$0], photo.takenAt) < gap(stops[$1], photo.takenAt) }),
               gap(stops[nearest], photo.takenAt) <= attachMinutes * 60 {
                // Photos stay in the order they were taken, as far as it's known: one from before the
                // stop's own goes ahead of them.
                if photo.takenAt < stops[nearest].arrival {
                    result[nearest].photoIds.insert(photo.id, at: ahead[nearest, default: 0])
                    ahead[nearest, default: 0] += 1
                } else {
                    result[nearest].photoIds.append(photo.id)
                }
                result[nearest].arrival = min(result[nearest].arrival, photo.takenAt)
                result[nearest].departure = max(result[nearest].departure, photo.takenAt)
                outcomes.append(PhotoOutcome(photoId: photo.id, fate: .stop, stopId: result[nearest].id,
                                             note: "no location: matched to this stop by its time"))
            } else if let last = groups.last?.last, photo.takenAt.timeIntervalSince(last.takenAt) <= clusterGapMinutes * 60 {
                groups[groups.count - 1].append(photo)
            } else {
                groups.append([photo])
            }
        }
        for (i, group) in groups.enumerated() {
            guard let first = group.first, let last = group.last else { continue }
            let ids = group.map(\.id)
            let suggested = SuggestedStop(id: "unlocated-\(i + 1)", arrivedAt: first.takenAt, photoCount: ids.count,
                                          photoIds: ids, timeZone: timeZone, departedAt: last.takenAt)
            result.append(Stop(id: suggested.id, arrival: first.takenAt, departure: last.takenAt, latitude: nil,
                               longitude: nil, accuracy: nil, photoIds: ids, eventTitle: nil, placeHint: nil, city: nil,
                               timeZone: timeZone, visit: nil, suggested: suggested))
            outcomes += ids.map {
                PhotoOutcome(photoId: $0, fate: .stop, stopId: suggested.id, note: "no location: grouped by time")
            }
        }
        return result.sorted { ($0.arrival, $0.id) < ($1.arrival, $1.id) }
    }
}
