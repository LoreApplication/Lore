import Foundation

// MARK: - A whole night through Deepvision
//
// The steps "Add past nights" takes for one night, in one place, with nothing from a device: photos
// (when and where) become stops, the calendar and the phone's visits join them, and each stop gets
// its place from the same scorer the app uses (`matchStop`, which is `Deepvision.rank`).
//
// The Deepvision test harness (Sources/DeepvisionHarness) runs a folder of real photos through
// this, and the LoreCore tests run fixtures through it. Reading the photos' words and faces, and
// looking up the places nearby, are the caller's: here they come in as plain values.

/// A place a stop could be: from Apple Maps, or from a fixture standing in for it.
public struct DeepvisionVenue: Equatable, Codable, Sendable {
    public var name: String
    /// "Drinks", "Dinner": a `Category`'s name. Anything else, or none, is Other.
    public var category: String?
    public var latitude: Double
    public var longitude: Double
    /// "79-81 MacDougal St, New York". Shown in a report; never used to guess.
    public var address: String?
    /// "New York, NY".
    public var area: String?
    /// The kind Apple Maps gave it, when it's one the six categories don't cover: "Hotel",
    /// "Landmark", "Place of worship" (`PlaceKind`). As `ImportPlace.subtype` in the app.
    public var kind: String?
    /// Filed as a restaurant, and found when asked for a bar too (`ImportPlace.isBarToo`). Nil: no.
    public var isBarToo: Bool?

    public init(name: String, category: String? = nil, latitude: Double, longitude: Double, address: String? = nil,
                area: String? = nil, kind: String? = nil, isBarToo: Bool? = nil) {
        self.name = name
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.address = address
        self.area = area
        self.kind = kind
        self.isBarToo = isBarToo
    }

    var place: ImportPlace {
        ImportPlace(name: name, category: Category(rawValue: category ?? "") ?? .other, subtype: kind, area: area,
                    latitude: latitude, longitude: longitude, isBarToo: isBarToo ?? false)
    }

    init(_ place: ImportPlace, address: String? = nil) {
        self.init(name: place.name, category: place.category.rawValue, latitude: place.latitude,
                  longitude: place.longitude, address: address, area: place.area, kind: place.subtype,
                  isBarToo: place.isBarToo ? true : nil)
    }

    /// "Hotel", "Dinner": the kind when it says more than the category, else the category.
    public var kindLabel: String? {
        PlaceKind.read(name: name, category: Category(rawValue: category ?? "") ?? .other, subtype: kind).label ?? category
    }
}

public enum DeepvisionNight {
    /// One stop of the night, before it has a place.
    public struct Stop: Equatable, Sendable {
        public let id: String
        public var arrival: Date
        public var departure: Date
        public let latitude: Double?
        public let longitude: Double?
        /// Meters: how vague the photos' location is. Nil when they didn't say, and for an event.
        public let accuracy: Double?
        /// In the order they were taken.
        public var photoIds: [String]
        public let eventTitle: String?
        /// The place a calendar event's location names, to look up by name.
        public let placeHint: String?
        public let city: String?
        public let timeZone: TimeZone
        /// What the phone's visit at this stop turned out to be, when there was one.
        public var visit: VisitReading?
        /// From the day after the night (`NightImportConfig.nextDayEndHour`): a daytime stop that
        /// continues the night.
        public var isNextDay: Bool { suggested.isNextDay }
        let suggested: SuggestedStop

        /// Where to look for a place an event names: the event's own spot, or the night's photos.
        public var near: (latitude: Double, longitude: Double)? {
            suggested.near.map { ($0.latitude, $0.longitude) }
        }
    }

    /// A visit and a stop this close, overlapping in time, are the same stop.
    static let visitMeters = 150.0
    static let visitSlack: TimeInterval = 15 * 60

    // MARK: Stops

    /// The night's stops, and what became of every photo and clip that went in.
    public struct Plan: Equatable, Sendable {
        public let stops: [Stop]
        /// One for each photo given, in the order they were taken.
        public let outcomes: [PhotoOutcome]
    }

    /// The night's stops, in the order they happened (`plan`).
    public static func stops(photos: [ImportPhoto], events: [ImportEvent] = [], visits: [DraftVisit] = [],
                             motion: [MotionSample] = [], timeZone: TimeZone = .current,
                             config: NightImportConfig = .standard) -> [Stop] {
        plan(photos: photos, events: events, visits: visits, motion: motion, timeZone: timeZone, config: config).stops
    }

    /// The night's stops, in the order they happened, and what became of every photo:
    /// - a photo with too vague a location is left out;
    /// - photos taken on a ride are left out (`VisitMotionFilter.leavingOutRides`), and so are ones
    ///   taken on the way (`PhotoMotion`), so transit never makes a stop;
    /// - a night is 2 PM to 7 AM. A photo from the morning after continues it as a next-day stop
    ///   (`nightPhotoStops`); any other daytime photo is left out, and daytime photos alone make no
    ///   night;
    /// - the rest group into stops by place and time (`photoStops`), next-door places apart. One
    ///   photo is enough for a stop;
    /// - an evening event with a place joins the photo stop it was at, or becomes a stop of its own;
    /// - a visit at a stop gives it its real arrival and departure, and a stop whose visit the phone
    ///   rode or walked through is dropped.
    /// The photos can come in any order. `timeZone` reads events that don't say where they were.
    public static func plan(photos: [ImportPhoto], events: [ImportEvent] = [], visits: [DraftVisit] = [],
                            motion: [MotionSample] = [], timeZone: TimeZone = .current,
                            config: NightImportConfig = .standard) -> Plan {
        var outcomes: [PhotoOutcome] = []
        func part(_ p: ImportPhoto) -> NightPart {
            nightPart(of: p.takenAt, calendar: localCalendar(at: p.spot), config: config)
        }
        func isDaytime(_ p: ImportPhoto) -> Bool {
            if case .night = part(p) { return false }
            return true
        }
        let located = photos.filter { isPlaced($0, config: config) }
        outcomes += photos.filter { !isPlaced($0, config: config) }.map {
            PhotoOutcome(photoId: $0.id, fate: .dropped, reason: $0.spot.isReal ? .vagueLocation : .noLocation,
                         isDaytime: isDaytime($0),
                         note: $0.accuracy.map { String(format: "accurate to %.0f m", $0) })
        }
        let placed = VisitMotionFilter.leavingOutRides(located, samples: motion)
        let kept = Set(placed.map(\.id))
        outcomes += located.filter { !kept.contains($0.id) }.map {
            PhotoOutcome(photoId: $0.id, fate: .dropped, reason: .inTransit, isDaytime: isDaytime($0),
                         note: "taken during a ride in the phone's motion log")
        }
        let takenAt = Dictionary(photos.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { first, _ in first })

        // Each night's photos, with the morning after's.
        var nights: [String: [ImportPhoto]] = [:], mornings: [String: [ImportPhoto]] = [:]
        for p in placed {
            switch part(p) {
            case .night(let date): nights[date, default: []].append(p)
            case .morningAfter(let date): mornings[date, default: []].append(p)
            case .day:
                outcomes.append(PhotoOutcome(photoId: p.id, fate: .dropped, reason: .daytime, isDaytime: true,
                                             note: "not the morning after a night"))
            }
        }
        var found: [SuggestedStop] = []
        for date in nights.keys.sorted() {
            let made = nightPhotoStops(night: nights[date] ?? [], morningAfter: mornings[date] ?? [], config: config)
            found += made.stops
            outcomes += made.outcomes
        }
        for (date, taken) in mornings where nights[date] == nil {
            outcomes += taken.map {
                PhotoOutcome(photoId: $0.id, fate: .dropped, reason: .daytime, isDaytime: true,
                             note: "no night before it to continue")
            }
        }
        found.sort { ($0.arrivedAt, $0.id) < ($1.arrivedAt, $1.id) }

        let around = found.first.flatMap { s in
            s.latitude.flatMap { lat in s.longitude.map { ImportSpot(latitude: lat, longitude: $0) } }
        }
        var eventEnds: [String: Date] = [:]
        for e in events.sorted(by: { $0.startsAt < $1.startsAt }) where e.status.counts {
            let zone = e.spot.map { localTimeZone(latitude: $0.latitude, longitude: $0.longitude) } ?? timeZone
            guard let hint = venueHint(for: e, calendar: storedDayCalendar(timeZone: zone), config: config) else { continue }
            let stop = SuggestedStop(id: "event-\(e.id)", arrivedAt: e.startsAt, photoCount: 0, placeHint: hint,
                                     city: placeCity(inLocation: e.location), eventTitle: e.title,
                                     latitude: e.spot?.latitude, longitude: e.spot?.longitude,
                                     near: e.spot ?? around, timeZone: zone)
            found = adding(stop, to: found, config: config)
            // Its own stop, or the photo stop it joined (which took its name and start).
            if let its = found.first(where: { $0.placeHint == hint && $0.arrivedAt == e.startsAt }) {
                eventEnds[its.id] = e.endsAt
            }
        }

        var out: [Stop] = []
        for s in found {
            let times = s.photoIds.compactMap { takenAt[$0] }
            var stop = Stop(id: s.id, arrival: s.arrivedAt,
                            departure: max(times.max() ?? s.arrivedAt, eventEnds[s.id] ?? s.arrivedAt, s.arrivedAt),
                            latitude: s.latitude, longitude: s.longitude, accuracy: s.accuracy, photoIds: s.photoIds,
                            eventTitle: s.eventTitle, placeHint: s.placeHint, city: s.city, timeZone: s.timeZone,
                            visit: nil, suggested: s)
            if let visit = visit(at: stop, in: visits), let left = visit.departure {
                let reading = VisitMotionFilter.read(arrival: visit.arrival, departure: left, samples: motion)
                // The phone rode or walked through: not a stop, whatever was photographed.
                if reading.verdict == .rodePast || reading.verdict == .walkedPast {
                    for i in outcomes.indices where outcomes[i].stopId == s.id {
                        outcomes[i].fate = .dropped
                        outcomes[i].reason = .inTransit
                        outcomes[i].stopId = nil
                        outcomes[i].note = reading.verdict == .rodePast
                            ? "the phone rode through this spot" : "the phone walked through this spot"
                    }
                    continue
                }
                stop.visit = reading
                stop.arrival = min(stop.arrival, visit.arrival)
                stop.departure = max(stop.departure, left)
            }
            out.append(stop)
        }
        let order = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        outcomes.sort {
            let a = takenAt[$0.photoId] ?? .distantPast, b = takenAt[$1.photoId] ?? .distantPast
            return a != b ? a < b : (order[$0.photoId] ?? 0) < (order[$1.photoId] ?? 0)
        }
        return Plan(stops: out.sorted { ($0.arrival, $0.id) < ($1.arrival, $1.id) }, outcomes: outcomes)
    }

    /// The visit the phone made at `stop`: close by and overlapping it, the longest overlap first.
    private static func visit(at stop: Stop, in visits: [DraftVisit]) -> DraftVisit? {
        guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
        func overlap(_ v: DraftVisit) -> TimeInterval {
            guard let left = v.departure else { return -1 }
            return min(left, stop.departure.addingTimeInterval(visitSlack))
                .timeIntervalSince(max(v.arrival, stop.arrival.addingTimeInterval(-visitSlack)))
        }
        return visits
            .filter { distanceMeters(lat, lon, $0.latitude, $0.longitude) <= visitMeters && overlap($0) >= 0 }
            .max { overlap($0) < overlap($1) }
    }

    // MARK: On the way

    /// The night's stops without the ones that were a moment on a ride, going by what their photos
    /// look like (`DeepvisionTransit`), and for each stop that's left whether it may have been one.
    /// A stop that's dropped has its photos marked in `outcomes` (in transit).
    /// - `scenes`: what each photo or clip looks like, by its id.
    /// - `photos`: the night's photos, for how fast each one's own fix says the phone was going.
    public static func leavingOutTransit(_ stops: [Stop], scenes: [String: PhotoScene], photos: [ImportPhoto] = [],
                                         outcomes: inout [PhotoOutcome],
                                         config: NightImportConfig = .standard)
        -> (stops: [Stop], readings: [String: DeepvisionTransit.Reading]) {
        let speeds = Dictionary(photos.compactMap { p in p.speed.map { (p.id, $0) } }, uniquingKeysWith: { first, _ in first })
        let stayed = Set(stops.filter { $0.visit?.isStop == true }.map(\.id))
        let readings = DeepvisionTransit.readings(stops.map(\.suggested), scenes: scenes, speeds: speeds, stayed: stayed,
                                                  config: config)
        var kept: [Stop] = []
        for stop in stops {
            guard readings[stop.id] == .transit else {
                kept.append(stop)
                continue
            }
            for i in outcomes.indices where outcomes[i].stopId == stop.id {
                outcomes[i].fate = .dropped
                outcomes[i].reason = .inTransit
                outcomes[i].stopId = nil
                outcomes[i].note = "a lone photo that looks like the inside of a vehicle"
            }
        }
        return (kept, readings.filter { $0.value != .transit })
    }

    // MARK: Places

    /// A stop with the place Deepvision picked for it.
    public struct Resolved: Equatable, Sendable {
        public var stop: Stop
        /// Someone's place (`DeepvisionHouseParty`) for photos with no location, or with no business
        /// near them. Nil when nothing fits.
        public let venue: DeepvisionVenue?
        /// Other places it could have been, best first.
        public let alternatives: [DeepvisionVenue]
        public var verdict: DeepvisionVerdict
        /// The hints the scorer was given.
        public let signals: DeepvisionSignals
        public var friendTags: [Deepvision.TagSuggestion]
        /// The top places it could be, best first, the pick among them. Always listed, so a run can
        /// be graded on them; offered as one-tap choices when `isUnsure`.
        public var topOptions: [Option] = []
        /// How many places the lookup around the stop returned, and how far out it asked (meters,
        /// `lookupRadius`). Nil for a stop made by hand in a test.
        public var candidateCount: Int? = nil
        public var lookupRadius: Double? = nil
        /// The places the words in the stop's photos name, surest first (`PlaceText.matches`).
        public var textMatches: [PlaceText.Match] = []
        /// The stop's photos were read a second time, closer (`DeepvisionCloserRead`).
        public var readCloser = false

        /// Deepvision isn't sure of the pick (`DeepvisionVerdict.isUnsure`), or found no place.
        public var isUnsure: Bool { venue == nil || verdict.isUnsure }
    }

    /// One of a stop's top options (`DeepvisionOption`), as a venue.
    public struct Option: Equatable, Sendable {
        public let venue: DeepvisionVenue
        /// Meters from the stop.
        public let distance: Double?
        public let score: Double?
        /// 0 to 1.
        public let confidence: Double?
        /// Only the person knows it (`DeepvisionOption.isOnlyYours`): never sent anywhere.
        public var isOnlyYours = false
    }

    /// The place for `stop` among `candidates` (what a lookup around it, and by its event's name,
    /// returned), through `matchStop`: the app's own path into `Deepvision.rank`.
    /// - `events`: the night's calendar, for plans at the stop's time and place.
    /// - `altitudes`: the night's photos that say how high up they were.
    /// - `photoText`, `crowd`, `companions`, `scene`: what was read for this stop. Left out, that
    ///   hint is absent.
    /// - `position`, `earlier`: where the stop comes in the night (from 0, of how many) and what the
    ///   stops before it turned out to be (`earlier(_:)`), for the order of the night.
    /// - `enrichments`: what a `PlaceEnrichmentProvider` said about the candidates.
    /// - `transit`: the stop's reading from `leavingOutTransit`.
    public static func resolve(_ stop: Stop, candidates: [DeepvisionVenue], events: [ImportEvent] = [],
                               altitudes: [LocatedAltitude] = [], photoText: [[String]] = [],
                               crowd: DeepvisionCrowd? = nil, companions: Int = 0, history: PlaceHistory = .empty,
                               scene: StopScene? = nil, position: (index: Int, count: Int) = (0, 1),
                               earlier: [StopStay.Earlier] = [], enrichments: [PlaceEnrichment] = [],
                               transit: DeepvisionTransit.Reading = .venue,
                               config: NightImportConfig = .standard) -> Resolved {
        let stay = Deepvision.stay(arrival: stop.arrival, departure: stop.departure, timeZone: stop.timeZone,
                                   photoCount: stop.photoIds.count, visit: stop.visit, index: position.index,
                                   count: position.count, isNextDay: stop.isNextDay, earlier: earlier)
        var signals = DeepvisionSignals(photoText: photoText, crowd: crowd, visit: stop.visit, companions: companions,
                                        scene: scene, stay: stay, enrichments: enrichments, transit: transit)
        if let lat = stop.latitude, let lon = stop.longitude {
            signals = Deepvision.signals(arrival: stop.arrival, departure: stop.departure, latitude: lat, longitude: lon,
                                         timeZone: stop.timeZone, photoIds: stop.photoIds, photoText: photoText,
                                         events: events, crowd: crowd, altitudes: altitudes, visit: stop.visit,
                                         companions: companions, scene: scene, stay: stay, enrichments: enrichments,
                                         transit: transit)
        }
        func venue(_ place: ImportPlace) -> DeepvisionVenue {
            candidates.first { $0.place == place } ?? DeepvisionVenue(place)
        }
        let radius = stop.latitude == nil ? nil : lookupRadius(for: stop, config: config)
        let named = PlaceText.matches(names: candidates.map(\.name), in: photoText)
        // Nothing nearby fits, or the photos don't say where they were: someone's place, when that's
        // a fair guess (`DeepvisionHouseParty`).
        guard let match = matchStop(stop.suggested, candidates: candidates.map(\.place), history: history,
                                    clues: signals, config: config)
                ?? DeepvisionHouseParty.match(for: stop.suggested, transit: transit, config: config) else {
            return Resolved(stop: stop, venue: nil, alternatives: [],
                            verdict: DeepvisionVerdict(confidence: 0, decision: .ask, fired: []), signals: signals,
                            friendTags: Deepvision.tagSuggestions(signals, place: nil),
                            candidateCount: candidates.count, lookupRadius: radius, textMatches: named)
        }
        var options = match.topOptions
        // The best business is a stretch: someone's place is offered too, after the top places, as
        // the app's own button is. It never takes a place's spot among them.
        if let lat = stop.latitude, let lon = stop.longitude, !stop.photoIds.isEmpty,
           !options.contains(where: { PrivatePlace.isPrivate(subtype: $0.place.subtype) }),
           DeepvisionHouseParty.isWorthOffering(verdict: match.verdict, options: options) {
            options.append(DeepvisionOption(
                place: DeepvisionHouseParty.place(latitude: lat, longitude: lon, label: config.housePartyLabel), distance: 0))
        }
        return Resolved(stop: stop, venue: venue(match.place), alternatives: match.alternatives.map(venue),
                        verdict: match.verdict ?? DeepvisionVerdict(confidence: 0, decision: .ask, fired: []),
                        signals: signals, friendTags: Deepvision.tagSuggestions(signals, place: match.place.name),
                        topOptions: options.map {
                            Option(venue: venue($0.place), distance: $0.distance, score: $0.score, confidence: $0.confidence,
                                   isOnlyYours: $0.isOnlyYours)
                        },
                        candidateCount: candidates.count, lookupRadius: radius, textMatches: named)
    }

    /// Whether `resolved`, a first guess at a stop, is worth a closer read of its photos
    /// (`DeepvisionCloserRead.isWorthIt`): unsure, with photos, and no sign read yet. The caller
    /// reads them closer (`DeepvisionTextReader.Depth.closer`), adds what's new
    /// (`DeepvisionCloserRead.adding`) and resolves the stop again.
    public static func isWorthACloserRead(_ resolved: Resolved) -> Bool {
        // Words only choose between places nearby: a stop that's only someone's place has none.
        resolved.venue.map { !PrivatePlace.isPrivate(subtype: $0.kind) } == true
            && DeepvisionCloserRead.isWorthIt(verdict: resolved.verdict, photoCount: resolved.stop.photoIds.count)
    }

    /// What the stops resolved so far turned out to be, for the next one's `earlier`. Someone's
    /// place says nothing about what comes next.
    public static func earlier(_ resolved: [Resolved]) -> [StopStay.Earlier] {
        resolved.compactMap { r in
            r.venue.flatMap { v in
                guard !PrivatePlace.isPrivate(subtype: v.kind) else { return nil }
                let category = Category(rawValue: v.category ?? "") ?? .other
                return StopStay.Earlier(category: category,
                                        kind: PlaceKind.read(name: v.name, category: category, subtype: v.kind))
            }
        }
    }

    /// The places to ask a `PlaceEnrichmentProvider` about, and the stay to ask for.
    public static func enrichmentRequest(for stop: Stop, candidates: [DeepvisionVenue])
        -> (places: [PlaceEnrichmentRequest], stay: DateInterval) {
        (candidates.map { PlaceEnrichmentRequest($0.place) },
         DateInterval(start: stop.arrival, end: max(stop.arrival, stop.departure)))
    }

    /// The closer look to ask a `PlaceEnrichmentProvider` for after a first guess at a stop
    /// (`PlaceEnrichmentAsk`): its top places, when the guess is unsure enough to be worth asking
    /// about (`DeepvisionEnrichmentGate`), and otherwise nothing.
    public static func closerLookAsk(
        for resolved: Resolved,
        confidenceThreshold: Double = DeepvisionEnrichmentGate.enrichmentConfidenceThreshold
    ) -> PlaceEnrichmentAsk {
        let stop = resolved.stop
        return PlaceEnrichmentAsk(
            stopKey: PlaceEnrichmentAsk.stopKey(latitude: stop.latitude, longitude: stop.longitude, arrival: stop.arrival),
            verdict: resolved.verdict,
            options: resolved.topOptions.map {
                DeepvisionOption(place: $0.venue.place, distance: $0.distance, score: $0.score, confidence: $0.confidence,
                                 isOnlyYours: $0.isOnlyYours)
            },
            stay: DateInterval(start: stop.arrival, end: max(stop.arrival, stop.departure)),
            confidenceThreshold: confidenceThreshold)
    }

    /// How far around a stop to look for places (meters), as the app asks Apple Maps.
    public static func lookupRadius(for stop: Stop, config: NightImportConfig = .standard) -> Double {
        photoStopRadius(accuracy: stop.accuracy, config: config)
    }

    /// Stops that turned out to be the same place become one (`mergingSamePlace`): the earlier
    /// arrival, the later departure, every photo, and the surer verdict. In time order.
    public static func merging(_ stops: [Resolved], config: NightImportConfig = .standard) -> [Resolved] {
        var unused: [PhotoOutcome] = []
        return merging(stops, outcomes: &unused, config: config)
    }

    /// `merging`, noting in `outcomes` each photo whose stop became part of another.
    public static func merging(_ stops: [Resolved], outcomes: inout [PhotoOutcome],
                               config: NightImportConfig = .standard) -> [Resolved] {
        var out: [Resolved] = []
        for s in stops.sorted(by: { ($0.stop.arrival, $0.stop.id) < ($1.stop.arrival, $1.stop.id) }) {
            // Two homes with no location could be anywhere: never the same one.
            guard let venue = s.venue, venue.place.spot.isReal, let i = out.firstIndex(where: {
                guard let other = $0.venue else { return false }
                // A home called what a bar is called isn't the bar.
                return other.name == venue.name
                    && PrivatePlace.isPrivate(subtype: other.kind) == PrivatePlace.isPrivate(subtype: venue.kind)
                    && distanceMeters(other.latitude, other.longitude, venue.latitude, venue.longitude) <= config.sameEventMeters
            }) else {
                out.append(s)
                continue
            }
            out[i].stop.departure = max(out[i].stop.departure, s.stop.departure)
            out[i].stop.photoIds += s.stop.photoIds
            out[i].stop.visit = out[i].stop.visit ?? s.stop.visit
            if s.verdict.confidence > out[i].verdict.confidence {
                out[i].verdict = s.verdict
                out[i].topOptions = s.topOptions
            }
            out[i].textMatches += s.textMatches.filter { m in !out[i].textMatches.contains { $0.name == m.name } }
            out[i].readCloser = out[i].readCloser || s.readCloser
            for o in outcomes.indices where outcomes[o].stopId == s.stop.id {
                outcomes[o].stopId = out[i].stop.id
                if outcomes[o].fate == .stop {
                    outcomes[o].fate = .merged
                    outcomes[o].reason = .samePlace
                    outcomes[o].note = "its stop turned out to be the same place as an earlier one"
                }
            }
            let offered = Set(out[i].friendTags.map(\.friend.userId))
            out[i].friendTags += s.friendTags.filter { !offered.contains($0.friend.userId) }
        }
        return out
    }

    /// The local time zone at a spot, for reading a photo's clock time.
    public static func timeZone(latitude: Double, longitude: Double) -> TimeZone {
        localTimeZone(latitude: latitude, longitude: longitude)
    }
}

// MARK: - Which photos to read

/// How sharp a photo is, and which of a stop's photos are worth reading for words. Reading text is
/// the slow part of a guess, so only the sharpest one or two of a stop's photos are read, at the
/// same time: a blurry photo of a sign reads as nothing and costs just as long.
public enum PhotoSharpness {
    /// The most photos read for words per stop.
    public static let maxTextPhotos = 2
    /// The most photos measured to find them: the stop's first, its last and two between. Signs are
    /// mostly photographed on the way in or out, and menus in the middle.
    public static let maxMeasured = 4

    /// How sharp a grayscale picture is: the variance of its Laplacian (each pixel against its four
    /// neighbours). Edges, like letters, make it high; blur makes it low. `gray` is row by row,
    /// `width` × `height`. 0 for a picture too small to say.
    public static func score(gray: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count >= width * height else { return 0 }
        var sum = 0.0, squares = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let i = row + x
                let v = Double(Int(gray[i - width]) + Int(gray[i + width]) + Int(gray[i - 1]) + Int(gray[i + 1])
                               - 4 * Int(gray[i]))
                sum += v
                squares += v * v
            }
        }
        let n = Double((width - 2) * (height - 2))
        let mean = sum / n
        return max(0, squares / n - mean * mean)
    }

    /// The photos of a stop to measure: up to `maxMeasured`, spread across the stay.
    public static func toMeasure(_ photoIds: [String]) -> [String] {
        NightDraftRules.pickPhotos(photoIds, max: maxMeasured)
    }

    /// The `count` sharpest of `scored`, in the order given. A photo that couldn't be measured
    /// (nil) comes after any that could, and among those the first and last come first.
    public static func sharpest(_ scored: [(id: String, sharpness: Double?)], count: Int = maxTextPhotos) -> [String] {
        guard scored.count > count else { return scored.map(\.id) }
        // Without a measurement: the ends before the middle.
        func fallback(_ i: Int) -> Int { i == 0 ? 0 : (i == scored.count - 1 ? 1 : 2 + i) }
        let best = scored.indices.sorted { a, b in
            switch (scored[a].sharpness, scored[b].sharpness) {
            case let (x?, y?): return x != y ? x > y : a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return fallback(a) < fallback(b)
            }
        }
        return best.prefix(max(0, count)).sorted().map { scored[$0].id }
    }
}
