import Foundation

// Onboarding imports: past nights suggested from calendar events and photo locations
// (docs/onboarding-imports-plan.md). Everything here runs on the phone and is pure, so it is
// tested with `swift test`. The app reads EventKit and PhotoKit into `ImportEvent` and
// `ImportPhoto`, and asks Apple Maps for `ImportPlace` candidates.

// MARK: - What comes in

/// When and where a photo or a video clip was taken. Never the picture.
public struct ImportPhoto: Equatable, Sendable {
    public let id: String
    public let takenAt: Date
    public let latitude: Double
    public let longitude: Double
    /// Meters. Nil or negative when the phone didn't say.
    public let accuracy: Double?
    /// How high up it was (`PhotoMetadataSignals`). Nil when the phone didn't say.
    public var altitude: PhotoAltitude?
    /// Meters per second: how fast the phone was going when it was taken (`CLLocation.speed`, EXIF
    /// GPSSpeed). Nil or negative when the phone didn't say. One from a cab isn't a stop
    /// (`PhotoMotion.isRiding`).
    public var speed: Double?
    /// A video clip. It counts as one of the night's photos: where and when is all that's read.
    public var isVideo: Bool

    public init(id: String, takenAt: Date, latitude: Double, longitude: Double, accuracy: Double? = nil,
                altitude: PhotoAltitude? = nil, speed: Double? = nil, isVideo: Bool = false) {
        self.id = id
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.speed = speed
        self.isVideo = isVideo
    }

    var spot: ImportSpot { ImportSpot(latitude: latitude, longitude: longitude) }
    var fix: LocationFix { LocationFix(latitude: latitude, longitude: longitude, accuracy: accuracy) }
}

/// A calendar event. Cancelled and declined events are left out before this.
public struct ImportEvent: Equatable, Sendable {
    public let id: String
    public let title: String
    public let startsAt: Date
    public let endsAt: Date
    public let isAllDay: Bool
    /// The event's location field, as typed or as Calendar filled it in (name, then address).
    public let location: String
    public let latitude: Double?
    public let longitude: Double?
    /// The event's notes, which often name the place. Read on the phone only (`CalendarVenueMatch`).
    public var notes: String?
    public var status: CalendarEventStatus

    public init(id: String, title: String, startsAt: Date, endsAt: Date, isAllDay: Bool = false,
                location: String, latitude: Double? = nil, longitude: Double? = nil, notes: String? = nil,
                status: CalendarEventStatus = .going) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.location = location
        self.latitude = latitude
        self.longitude = longitude
        self.notes = notes
        self.status = status
    }

    var spot: ImportSpot? {
        guard let latitude, let longitude else { return nil }
        let spot = ImportSpot(latitude: latitude, longitude: longitude)
        return spot.isReal ? spot : nil
    }
}

/// A point on the map.
public struct ImportSpot: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// On the map, and not 0,0, which is what a missing location looks like.
    var isReal: Bool {
        abs(latitude) <= 90 && abs(longitude) <= 180 && !(latitude == 0 && longitude == 0)
    }

    func isWithin(_ meters: Double, of other: ImportSpot) -> Bool {
        // A degree of latitude is about 111 km. Rules out most pairs without the full sum.
        guard abs(latitude - other.latitude) * 110_000 <= meters else { return false }
        return distanceMeters(latitude, longitude, other.latitude, other.longitude) <= meters
    }
}

/// A real place from Apple Maps that a suggested stop might be.
public struct ImportPlace: Equatable, Sendable {
    public let name: String
    public let category: Category
    public let subtype: String?
    /// "New York, NY" or "Paris, France" (`placeAreaLabel`).
    public let area: String?
    public let latitude: Double
    public let longitude: Double
    /// Apple Maps files it as a restaurant and also finds it when asked for a bar
    /// (`DeepvisionWordSearch`). Only ever for guessing: nothing stores it.
    public let isBarToo: Bool

    public init(name: String, category: Category, subtype: String? = nil, area: String? = nil,
                latitude: Double, longitude: Double, isBarToo: Bool = false) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.isBarToo = isBarToo
    }

    var spot: ImportSpot { ImportSpot(latitude: latitude, longitude: longitude) }
}

// MARK: - The numbers

public struct NightImportConfig: Equatable, Sendable {
    /// Looking back (`NightLookback`): start with this many months, and go back this many more
    /// each time fewer than `enoughNights` have turned up.
    public var lookbackStepMonths = 3
    public var enoughNights = 5
    /// Stop at whichever comes first: this far back, or this many nights in one pass.
    public var maxLookbackMonths = 24
    public var maxNights = 30
    /// Most stops on one suggested night: the ones with the most photos (calendar stops first).
    public var maxStopsPerNight = 6
    /// Nothing before 2 PM is part of a night: a matinee or an afternoon concert is a stop, a
    /// morning errand isn't.
    public var eveningStartHour = 14
    /// What a stop at someone's home is called (`DeepvisionHouseParty`).
    public var housePartyLabel = DeepvisionConfig.defaultHousePartyLabel
    /// An event that starts at or after this hour, after midnight, isn't a night out.
    public var lastEventStartHour = 4
    /// A longer event is a trip or a block of time, not a stop.
    public var maxEventHours = 12.0
    /// Photos this close to a group's middle are the same stop.
    public var sameStopMeters = 120.0
    /// A stop needs this many photos. One is enough: real nights often have one photo a place.
    /// What keeps a photo taken walking past or from a cab out is `PhotoMotion` (photos on the way
    /// between two places, and ones whose own fix says the phone was riding), not a photo count.
    public var minPhotosPerStop = 1
    /// Telling two places side by side apart still takes this many photos on each side: one photo
    /// a few doors down stays with the stop it's beside.
    public var minPhotosPerNeighbor = 2

    // What makes a night out of the photo library alone (`photosMakeANight`): sign-up's found nights,
    // "Rank a few" and Add past nights. Two photos of a sandwich used to be enough. A calendar event
    // still makes a night by itself. The Deepvision harness doesn't apply this: a folder handed to it
    // is a night. Once it's a night, its stops are all of the day's from `eveningStartHour`.

    /// A few places: this many, further apart than `sameStopMeters`...
    public var minPlacesPerNight = 2
    /// ...one of them with a photo from this hour on (or after midnight). Dinner at 7 and a bar at 10
    /// is a night; an afternoon of errands isn't.
    public var fewPlacesHour = 20
    /// Or one place, late: from this hour on (or after midnight), when dinner is mostly over...
    public var onePlaceHour = 21
    /// ...this many photos there, so more than a snap and its retake...
    public var onePlacePhotos = 3
    /// ...with this long from the first to the last, so someone stayed. Three of one dessert don't count.
    public var onePlaceMinutes = 30.0
    /// Or one photo at a bar, restaurant, club or concert venue (Ben, Dec 27 2026): an early dinner, a
    /// show, a night with a single photo. From this hour on, or after midnight...
    public var venueHour = 18
    /// ...with a location no vaguer than this: phones are often this unsure indoors...
    public var venueAccuracyMeters = 65.0
    /// ...and the nearest place Apple Maps knows is one of those, with its pin this close. A block
    /// away there's a restaurant next to almost everything.
    public var venueReachMeters = 40.0
    /// Only Apple Maps can say, so a look asks about this many spots at most, newest first, this many
    /// at once, and starts no more after this long. Apple answers about 50 questions a minute, and
    /// the cards need theirs too.
    public var venueChecks = 24
    public var venueChecksAtOnce = 6
    public var venueSeconds = 2.5
    /// The office, the gym, the coffee place: a spot (`homeMeters` wide) with weekday photos in the
    /// daytime, 7 AM up to this hour, on this many different days, and on this share of all the
    /// weekdays with a daytime photo. It never counts towards a night. The same care as home: a few
    /// lunches somewhere, or a week of them in a busy library, isn't enough.
    /// And only with more such days than evenings (from `fewPlacesHour`), so a bar or restaurant
    /// someone goes to at night is never one, however often they have lunch there too.
    public var daytimeEndHour = 17
    public var daytimeMinDays = 5
    public var daytimeMinShare = 0.2

    /// The morning after. A photo taken the day after a night, before this hour, within
    /// `nextDayMaxGapHours` of the night's last photo, continues that night as a stop marked
    /// "next day" (brunch, the walk home). Any other daytime photo is no part of a night, and no
    /// daytime photo makes a night by itself. From `eveningStartHour` a photo belongs to its own
    /// day's night, so that hour is the real end when it's the earlier of the two.
    public var nextDayEndHour = 15
    public var nextDayMaxGapHours = 14.0
    /// Two places side by side: photos move at least this far, and twice how vague they are, after
    /// at least this long without one.
    public var minNeighborMeters = 40.0
    public var neighborGapMinutes = 3.0
    /// Photos at a spot this long after the last ones there are another visit.
    public var newVisitHours = 3.0
    /// A photo taken on the way stays with a stop it was taken beside, this long before or after.
    public var besideStopMinutes = 15.0
    /// Photos with a vaguer location than this can't be matched to a place.
    public var maxPhotoAccuracyMeters = 200.0
    /// An event and a photo stop this close are the same stop.
    public var sameEventMeters = 150.0
    /// ...when the event started this long before the stop's first photo or after its last, at most:
    /// a matinee isn't the bar next door eight hours later.
    public var sameEventHours = 6.0
    /// How far around a spot a lookup that isn't told how vague the spot is reaches. A photo stop
    /// says how vague it is, and is looked up within `photoStopRadius`.
    public var maxPlaceMeters = 120.0
    /// A calendar event with coordinates is matched only to places this close to them.
    public var maxEventPlaceMeters = 400.0
    /// Other nearby places offered under "Change place".
    public var maxAlternatives = 4
    /// A spot (this wide) with photos on this many nights, and this share of all photo nights,
    /// is taken to be home.
    public var homeMeters = 150.0
    public var homeMinNights = 5
    public var homeMinShare = 0.2
    /// The size of a city and its surroundings. An event that names no city and has no
    /// coordinates is matched only to places this close to where the person was.
    public var cityMeters = 35_000.0
    /// An event with no coordinates was wherever the photo closest to it in time was taken, if
    /// that's within this long of it.
    public var nearbyPhotoHours = 24.0

    public static let standard = NightImportConfig()
    public init() {}
}

/// Meters between two coordinates (great circle).
public func distanceMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    let rad = Double.pi / 180
    let dLat = (lat2 - lat1) * rad
    let dLon = (lon2 - lon1) * rad
    let a = sin(dLat / 2) * sin(dLat / 2)
        + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
    return 2 * 6_371_000 * asin(min(1, a.squareRoot()))
}

// MARK: - What comes out of the scan

/// A stop before it has a place: a group of photos, a calendar event, or both.
public struct SuggestedStop: Equatable, Identifiable, Sendable {
    public let id: String
    public var arrivedAt: Date
    public var photoCount: Int
    /// The photos' local identifiers (`PHAsset.localIdentifier`), in the order they were taken.
    /// They only ever name photos on the phone, for the card's thumbnails.
    public var photoIds: [String] = []
    /// The place named in the event's location, to look up. Nil for photos only.
    public var placeHint: String?
    /// The city in the event's location ("Austin, TX"), to look the place up in.
    public var city: String?
    /// The event's name, shown on the card and offered as the night's name.
    public var eventTitle: String?
    public var latitude: Double?
    public var longitude: Double?
    /// Where to look for a place given only by name: around where the person was.
    public var near: ImportSpot?
    /// The local time the stop is read in.
    public var timeZone: TimeZone
    /// Meters: how vague the photos' location is (`PlaceGuess.center`). Nil when they didn't say.
    public var accuracy: Double? = nil
    /// Photos from the day after the night (`NightImportConfig.nextDayEndHour`): part of the night,
    /// and shown as "next day".
    public var isNextDay = false
    /// When the stop's last photo was taken: the stay was at least this long (`StopStay`). Nil for
    /// an event, and for a stop made by hand in a test.
    public var departedAt: Date? = nil
    /// When the calendar says the plan was over. Nil for photos only. It says which photos were
    /// taken there (`LooseNightPhotos`), never how long the stay was.
    var plannedUntil: Date? = nil
    /// When the calendar has it ending, as written. Nil for photos only.
    var planEndsAt: Date? = nil
}

// MARK: - What happened to each photo

/// What became of one photo or clip of a night: a stop, part of another stop, or left out, and
/// why. Nothing is left out without one of these, so a report can say where every photo went.
public struct PhotoOutcome: Equatable, Codable, Sendable {
    public enum Fate: String, Codable, Sendable {
        /// One of a stop's own photos.
        case stop
        /// Went with a stop it didn't make: taken beside it on the move, or at a stop that turned
        /// out to be the same place as another.
        case merged
        /// Not part of the night.
        case dropped
    }

    public enum Reason: String, Codable, Sendable {
        /// Taken on the move: its own fix says the phone was riding, it was on the way between
        /// two places, or it's a lone location that can't be right.
        case moving
        /// Taken during a ride the phone's motion log shows, or at a visit it rode or walked through.
        case inTransit
        /// Its location is too vague to match to a place.
        case vagueLocation
        /// Taken in the daytime, and not the morning after a night.
        case daytime
        /// Too few photos at its spot to be a stop (`NightImportConfig.minPhotosPerStop`).
        case tooFewPhotos
        /// At the same spot, or the same place, as another stop.
        case samePlace
        /// The file says no place or no time.
        case noLocation
        /// The file couldn't be read as a photo or a video.
        case unreadable
        /// Not a kind of file the harness reads.
        case skippedFileType
        /// The short clip inside a Live Photo: the same moment as its photo, read with it.
        case livePhoto

        /// "moving", "too vague a location": for a report.
        public var label: String {
            switch self {
            case .moving: return "moving"
            case .inTransit: return "in transit"
            case .vagueLocation: return "too vague a location"
            case .daytime: return "daytime"
            case .tooFewPhotos: return "too few photos there"
            case .samePlace: return "same place as another stop"
            case .noLocation: return "no location"
            case .unreadable: return "unreadable"
            case .skippedFileType: return "skipped file type"
            case .livePhoto: return "Live Photo clip"
            }
        }
    }

    public let photoId: String
    public var fate: Fate
    /// Why it was merged or dropped. Nil for a stop's own photo.
    public var reason: Reason?
    /// The stop it's part of (`SuggestedStop.id`). Nil when dropped.
    public var stopId: String?
    /// Taken outside the night's hours (2 PM to 7 AM).
    public var isDaytime: Bool
    /// More to say: "the morning after, kept as a next-day stop", "38 km/h".
    public var note: String?

    public init(photoId: String, fate: Fate, reason: Reason? = nil, stopId: String? = nil, isDaytime: Bool = false,
                note: String? = nil) {
        self.photoId = photoId
        self.fate = fate
        self.reason = reason
        self.stopId = stopId
        self.isDaytime = isDaytime
        self.note = note
    }
}

/// A night's photo stops, and what became of every photo that went in.
struct PhotoStops {
    var stops: [SuggestedStop] = []
    var outcomes: [PhotoOutcome] = []
}

public struct SuggestedNight: Equatable, Identifiable, Sendable {
    /// The stored night date ("yyyy-MM-dd"). One suggestion per date.
    public let date: String
    /// In the order they happened.
    public let stops: [SuggestedStop]
    /// The night's photos that are at none of its stops, for `LooseNightPhotos.adding`.
    public let loosePhotos: [LoosePhoto]
    public var id: String { date }

    public init(date: String, stops: [SuggestedStop], loosePhotos: [LoosePhoto] = []) {
        self.date = date
        self.stops = stops
        self.loosePhotos = loosePhotos
    }
}

/// Somewhere to ask Apple Maps about: was it a bar, a restaurant, a club or a concert venue?
public struct VenueCheck: Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double
}

/// An evening its photos alone don't make a night of. One of `checks` being a night venue would.
public struct MaybeNight: Equatable, Sendable {
    public let night: SuggestedNight
    public let checks: [VenueCheck]
}

/// What a look at the photos and the calendar found, each newest first.
public struct NightFinds: Equatable, Sendable {
    public var nights: [SuggestedNight] = []
    public var maybes: [MaybeNight] = []

    /// The nights, and the maybes a place makes one. `ask`: whether a spot is a night venue, or nil when
    /// Apple Maps couldn't say. `known`: nights already offered. They're asked about first, and stay
    /// when nobody could say: being offline takes no night away.
    public func settled(known: Set<String> = [], config: NightImportConfig = .standard,
                        ask: @escaping @Sendable (VenueCheck) async -> Bool?) async -> [SuggestedNight] {
        let order = maybes.filter { known.contains($0.night.date) } + maybes.filter { !known.contains($0.night.date) }
        var seen: Set<VenueCheck> = []
        let checks = order.flatMap(\.checks).filter { seen.insert($0).inserted }.prefix(config.venueChecks)
        let end = Date().addingTimeInterval(config.venueSeconds)
        var answers: [VenueCheck: Bool] = [:]
        await withTaskGroup(of: (VenueCheck, Bool?).self) { group in
            var left = checks.makeIterator()
            func askNext() {
                guard Date() < end, let check = left.next() else { return }
                group.addTask { (check, await ask(check)) }
            }
            for _ in 0..<config.venueChecksAtOnce { askNext() }
            while let (check, answer) = await group.next() {
                answers[check] = answer
                askNext()
            }
        }
        let made = maybes.filter { maybe in
            if maybe.checks.contains(where: { answers[$0] == true }) { return true }
            return known.contains(maybe.night.date) && maybe.checks.contains { answers[$0] == nil }
        }
        return (nights + made.map(\.night)).sorted { $0.date > $1.date }
    }
}

/// Whether the nearest of the places around a spot is a night venue, close enough to be where it was.
public func isAtNightVenue(_ check: VenueCheck,
                           among places: [(latitude: Double, longitude: Double, isNightVenue: Bool)],
                           config: NightImportConfig = .standard) -> Bool {
    let near = places.map { (distanceMeters(check.latitude, check.longitude, $0.latitude, $0.longitude), $0.isNightVenue) }
        .min { $0.0 < $1.0 }
    return near.map { $0.0 <= config.venueReachMeters && $0.1 } ?? false
}

/// The past nights worth suggesting, newest first, as far back as `maxLookbackMonths`. How many of
/// them to show is up to `NightLookback`. `excludedDates` are nights already logged or skipped.
/// Tonight is never suggested: it isn't over. `timeZone` is the phone's, for events that don't say
/// where they were.
public func suggestNights(photos: [ImportPhoto], events: [ImportEvent], excludedDates: Set<String>,
                          now: Date, timeZone: TimeZone = .current,
                          config: NightImportConfig = .standard) -> [SuggestedNight] {
    findNights(photos: photos, events: events, excludedDates: excludedDates, now: now, timeZone: timeZone,
               config: config).nights
}

/// The same, with the evenings that only a place would make a night (`NightFinds.settled`).
public func findNights(photos: [ImportPhoto], events: [ImportEvent], excludedDates: Set<String>,
                       now: Date, timeZone: TimeZone = .current,
                       config: NightImportConfig = .standard) -> NightFinds {
    let earliest = lookbackStart(months: config.maxLookbackMonths, now: now, timeZone: timeZone)
    let local = LocalCalendars()

    func night(of date: Date, _ calendar: Calendar) -> String? {
        guard date <= now else { return nil }
        let night = visitNightDate(arrivedAt: date, calendar: calendar)
        return night >= earliest && nightIsOver(night, now: now, calendar: calendar) ? night : nil
    }

    // Home is worked out from every photo night, logged and skipped ones included.
    let placed = photos.filter { isPlaced($0, config: config) }
    var photosByNight: [String: [ImportPhoto]] = [:]
    /// Photos from the morning after, under the night they'd continue.
    var morningAfter: [String: [ImportPhoto]] = [:]
    for p in placed {
        let calendar = local.at(p.spot)
        switch nightPart(of: p.takenAt, calendar: calendar, config: config) {
        case .night(let date):
            guard let n = night(of: p.takenAt, calendar), n == date else { continue }
            photosByNight[n, default: []].append(p)
        case .morningAfter(let date):
            if p.takenAt <= now { morningAfter[date, default: []].append(p) }
        case .day:
            continue
        }
    }
    let homes = likelyHomes(photosByNight, config: config)
    let daytimeSpots = regularDaytimeSpots(placed, photosByNight: photosByNight, calendar: local.at, config: config)
    func away(_ taken: [ImportPhoto]) -> [ImportPhoto] {
        taken.filter { p in !homes.contains { $0.isWithin(config.homeMeters, of: p.spot) } }
    }

    var stops: [String: [SuggestedStop]] = [:]
    /// Not a night by the photos alone, kept for one the calendar makes.
    var tooFew: [String: [SuggestedStop]] = [:]
    var checks: [String: [VenueCheck]] = [:]
    var loose: [String: [LoosePhoto]] = [:]
    for (n, taken) in photosByNight where !excludedDates.contains(n) {
        let night = away(taken)
        let found = nightPhotoStops(night: night, morningAfter: away(morningAfter[n] ?? []), config: config)
        // A lunch or a stray photo isn't a night out. An event can still make the night, below.
        if photosMakeANight(found.stops, taken: night, daytimeSpots: daytimeSpots, calendar: local.at, config: config) {
            stops[n] = found.stops
        } else {
            tooFew[n] = found.stops
            checks[n] = venueChecks(found.stops, taken: night, daytimeSpots: daytimeSpots, calendar: local.at, config: config)
        }
        // Taken on the way, or its location can't be right: no stop of its own, but still the night's.
        let moving = Set(found.outcomes.filter { $0.fate == .dropped && $0.reason == .moving }.map(\.photoId))
        loose[n] = night.filter { moving.contains($0.id) }.map { LoosePhoto(id: $0.id, takenAt: $0.takenAt, spot: $0.spot) }
    }

    let whereabouts = Whereabouts(placed, config: config)
    // No location, or too vague a one: read in the time of where the person was around then. Not when
    // that was home.
    for p in photos where !isPlaced(p, config: config) {
        let there = p.spot.isReal ? p.spot : whereabouts.around(p.takenAt)
        let calendar = there.map(local.at) ?? storedDayCalendar(timeZone: timeZone)
        guard case .night(let date) = nightPart(of: p.takenAt, calendar: calendar, config: config),
              let n = night(of: p.takenAt, calendar), n == date, !excludedDates.contains(n) else { continue }
        let beside = whereabouts.around(p.takenAt, within: LooseNightPhotos.unlocatedReach)
        if let beside, homes.contains(where: { $0.isWithin(config.homeMeters, of: beside) }) { continue }
        loose[n, default: []].append(LoosePhoto(id: p.id, takenAt: p.takenAt))
    }
    let usual = usualSpot(photosByNight, events: events, config: config) ?? importCity(in: timeZone)
    let phone = storedDayCalendar(timeZone: timeZone)
    for e in events where e.endsAt <= now && e.status.counts {
        // Where it was: its own coordinates, or where a photo was taken around then. With
        // neither, it's read in the phone's time and looked up where the person usually is.
        let there = e.spot ?? whereabouts.around(e.startsAt)
        let calendar = there.map(local.at) ?? phone
        guard let hint = venueHint(for: e, calendar: calendar, config: config),
              let n = night(of: e.startsAt, calendar), !excludedDates.contains(n) else { continue }
        var stop = SuggestedStop(id: "event-\(e.id)", arrivedAt: e.startsAt, photoCount: 0, placeHint: hint,
                                 city: placeCity(inLocation: e.location), eventTitle: e.title,
                                 latitude: e.spot?.latitude, longitude: e.spot?.longitude,
                                 near: there ?? usual, timeZone: calendar.timeZone)
        stop.plannedUntil = max(e.endsAt, e.startsAt.addingTimeInterval(LooseNightPhotos.leastPlan))
        stop.planEndsAt = e.endsAt
        stops[n] = adding(stop, to: stops[n] ?? tooFew[n] ?? [], config: config)
    }

    func suggested(_ date: String, _ found: [SuggestedStop]) -> SuggestedNight {
        // Most certain first, to cut; then back in the order they happened.
        let kept = found.sorted {
            let a = $0.placeHint != nil, b = $1.placeHint != nil
            if a != b { return a }
            if $0.photoCount != $1.photoCount { return $0.photoCount > $1.photoCount }
            return ($0.arrivedAt, $0.id) < ($1.arrivedAt, $1.id)
        }.prefix(config.maxStopsPerNight)
        return SuggestedNight(date: date, stops: kept.sorted { ($0.arrivedAt, $0.id) < ($1.arrivedAt, $1.id) },
                              loosePhotos: loose[date] ?? [])
    }
    let maybes = checks.compactMap { date, asks in
        // A calendar plan made it a night already.
        stops[date] == nil && !asks.isEmpty ? MaybeNight(night: suggested(date, tooFew[date] ?? []), checks: asks) : nil
    }
    return NightFinds(nights: stops.map(suggested).sorted { $0.date > $1.date },
                      maybes: maybes.sorted { $0.night.date > $1.night.date })
}

// MARK: - How far back to look

/// The first night in a look back of `months` ("yyyy-MM-dd").
func lookbackStart(months: Int, now: Date, timeZone: TimeZone) -> String {
    let start = storedDayCalendar(timeZone: timeZone).date(byAdding: .month, value: -months, to: now) ?? now
    return storedDayString(start, timeZone: timeZone)
}

/// Hands out the suggested nights a few months at a time, newest first. It starts with the past
/// `lookbackStepMonths`, and goes that much further back for as long as fewer than `enoughNights`
/// have turned up. It stops at `maxLookbackMonths` or `maxNights`, whichever comes first.
public struct NightLookback: Equatable, Sendable {
    /// How far back it has looked so far.
    public private(set) var months = 0
    /// Nights not handed out yet, newest first.
    private var older: [SuggestedNight]
    private let now: Date
    private let timeZone: TimeZone
    private let config: NightImportConfig

    /// `nights` is everything from `suggestNights`.
    public init(_ nights: [SuggestedNight], now: Date, timeZone: TimeZone = .current,
                config: NightImportConfig = .standard) {
        older = nights.sorted { $0.date > $1.date }
        self.now = now
        self.timeZone = timeZone
        self.config = config
    }

    /// There are nights it hasn't handed out.
    public var hasOlder: Bool { !older.isEmpty }

    /// The next nights, when `shown` have turned up so far in this pass. Empty when that's enough
    /// or there are no more. Ask again when these run out: a night whose places can't be named
    /// isn't shown, so it hasn't turned up.
    public mutating func next(shown: Int) -> [SuggestedNight] {
        guard shown < min(config.enoughNights, config.maxNights) else { return [] }
        while shown + reachable < config.enoughNights, months < config.maxLookbackMonths {
            months = min(months + max(1, config.lookbackStepMonths), config.maxLookbackMonths)
        }
        let out = Array(older.prefix(min(reachable, config.maxNights - shown)))
        older.removeFirst(out.count)
        return out
    }

    /// How many of `older` are within `months`.
    private var reachable: Int {
        let start = lookbackStart(months: months, now: now, timeZone: timeZone)
        return older.firstIndex { $0.date < start } ?? older.count
    }
}

/// "the past 3 months", "the past year", "the past 2 years"
public func lookbackLabel(months: Int) -> String {
    if months == 1 { return "the past month" }
    if months == 12 { return "the past year" }
    return months > 0 && months % 12 == 0 ? "the past \(months / 12) years" : "the past \(months) months"
}

// MARK: - Where and when it was

/// Calendars for the places in one scan. Each photo and event is read in the local time of where
/// it happened, so 9 PM in Lisbon is an evening whatever time zone the phone is in now.
private final class LocalCalendars {
    private var bySquare: [String: Calendar] = [:]

    /// Kept per tenth of a degree: a library has many photos of few places.
    func at(_ spot: ImportSpot) -> Calendar {
        let key = "\(Int((spot.latitude * 10).rounded()))|\(Int((spot.longitude * 10).rounded()))"
        if let known = bySquare[key] { return known }
        let zone = localTimeZone(latitude: spot.latitude, longitude: spot.longitude)
        let calendar = storedDayCalendar(timeZone: zone)
        bySquare[key] = calendar
        return calendar
    }
}

/// Finds where the person was at a moment, from the photo taken closest to it in time.
private struct Whereabouts {
    private let photos: [ImportPhoto]
    private let reach: TimeInterval

    init(_ photos: [ImportPhoto], config: NightImportConfig) {
        self.photos = photos.sorted { $0.takenAt < $1.takenAt }
        reach = config.nearbyPhotoHours * 3600
    }

    /// `within`: seconds from the photo, at most. Nil: `nearbyPhotoHours`.
    func around(_ date: Date, within: TimeInterval? = nil) -> ImportSpot? {
        var low = 0, high = photos.count
        while low < high {
            let mid = (low + high) / 2
            if photos[mid].takenAt < date { low = mid + 1 } else { high = mid }
        }
        func gap(_ p: ImportPhoto) -> TimeInterval { abs(p.takenAt.timeIntervalSince(date)) }
        let closest = [low - 1, low].filter(photos.indices.contains).map { photos[$0] }
            .min { gap($0) < gap($1) }
        guard let closest, gap(closest) <= within ?? reach else { return nil }
        return closest.spot
    }
}

/// The city with photos on the most nights, or with the most located events when there are no
/// photos to go by.
private func usualSpot(_ photosByNight: [String: [ImportPhoto]], events: [ImportEvent],
                       config: NightImportConfig) -> ImportSpot? {
    var seen = photosByNight.mapValues { $0.map(\.spot) }
    if seen.isEmpty {
        for e in events { if let spot = e.spot { seen[e.id] = [spot] } }
    }
    let cities = groupedSpots(seen, within: config.cityMeters)
    let most = cities.map(\.nights.count).max()
    return cities.first { $0.nights.count == most }?.spot
}

/// Spots within `meters` of each other as one, with the nights they were seen on.
private func groupedSpots(_ spotsByNight: [String: [ImportSpot]],
                          within meters: Double) -> [(spot: ImportSpot, nights: Set<String>)] {
    var groups: [(spot: ImportSpot, nights: Set<String>)] = []
    for (night, spots) in spotsByNight.sorted(by: { $0.key < $1.key }) {
        for spot in spots {
            if let i = groups.firstIndex(where: { $0.spot.isWithin(meters, of: spot) }) {
                groups[i].nights.insert(night)
            } else {
                groups.append((spot, [night]))
            }
        }
    }
    return groups
}

// MARK: - Photos into stops

/// Has a location, and one good enough to match.
func isPlaced(_ p: ImportPhoto, config: NightImportConfig) -> Bool {
    if let accuracy = p.accuracy, accuracy > config.maxPhotoAccuracyMeters { return false }
    return p.spot.isReal
}

/// From 2 PM to 7 AM.
func isNightHour(_ date: Date, calendar: Calendar, config: NightImportConfig) -> Bool {
    let hour = calendar.component(.hour, from: date)
    return hour >= config.eveningStartHour || hour < nightAfterMidnightEndHour
}

/// Where a moment falls: in a night, on the morning after one, or in plain daytime.
enum NightPart: Equatable {
    /// 2 PM to 7 AM: part of the night with this stored date.
    case night(String)
    /// 7 AM up to `nextDayEndHour`: it can continue the night with this stored date (the day before).
    case morningAfter(String)
    /// The rest of the day: no part of any night.
    case day
}

func nightPart(of date: Date, calendar: Calendar, config: NightImportConfig) -> NightPart {
    if isNightHour(date, calendar: calendar, config: config) {
        return .night(visitNightDate(arrivedAt: date, calendar: calendar))
    }
    guard calendar.component(.hour, from: date) < config.nextDayEndHour,
          let dayBefore = calendar.date(byAdding: .day, value: -1, to: date) else { return .day }
    return .morningAfter(storedDayString(dayBefore, timeZone: calendar.timeZone))
}

/// The local calendar where `spot` is, for reading a photo's clock time.
func localCalendar(at spot: ImportSpot) -> Calendar {
    storedDayCalendar(timeZone: localTimeZone(latitude: spot.latitude, longitude: spot.longitude))
}

/// One night's photo stops with the morning after's joined on, in time order.
/// - `night`: the night's own photos (2 PM to 7 AM).
/// - `morningAfter`: photos from the day after, before `nextDayEndHour`. Each continues the night
///   when it was taken within `nextDayMaxGapHours` of the night's last photo: at a spot the night
///   already stopped at it joins that stop (waking up where the night ended isn't another stop),
///   and anywhere else it's a stop of its own, marked `isNextDay`. With no night to continue, or
///   too long after it, it's left out as daytime.
func nightPhotoStops(night: [ImportPhoto], morningAfter: [ImportPhoto] = [],
                     config: NightImportConfig = .standard) -> PhotoStops {
    var out = photoStopsAndOutcomes(night, config: config)
    guard !morningAfter.isEmpty else { return out }
    func daytime(_ p: ImportPhoto, _ note: String) -> PhotoOutcome {
        PhotoOutcome(photoId: p.id, fate: .dropped, reason: .daytime, isDaytime: true, note: note)
    }
    guard !out.stops.isEmpty, let last = night.map(\.takenAt).max() else {
        out.outcomes += morningAfter.map { daytime($0, "no night before it to continue") }
        return out
    }
    let reach = config.nextDayMaxGapHours * 3600
    let continuing = morningAfter.filter { $0.takenAt.timeIntervalSince(last) <= reach }
    out.outcomes += morningAfter.filter { $0.takenAt.timeIntervalSince(last) > reach }
        .map { daytime($0, "too long after the night's last photo") }

    let next = photoStopsAndOutcomes(continuing, config: config)
    var renamed: [String: String] = [:]
    for var stop in next.stops {
        // The same spot as one of the night's stops: its photos go with that stop.
        if let lat = stop.latitude, let lon = stop.longitude,
           let i = out.stops.indices.filter({ i in
               guard let sLat = out.stops[i].latitude, let sLon = out.stops[i].longitude else { return false }
               return distanceMeters(lat, lon, sLat, sLon) <= config.sameStopMeters
           }).min(by: { a, b in
               distanceMeters(lat, lon, out.stops[a].latitude ?? 0, out.stops[a].longitude ?? 0)
                   < distanceMeters(lat, lon, out.stops[b].latitude ?? 0, out.stops[b].longitude ?? 0)
           }) {
            out.stops[i].photoCount += stop.photoCount
            out.stops[i].photoIds += stop.photoIds
            // Still there the morning after: the stay runs on to those photos.
            out.stops[i].departedAt = max(out.stops[i].departedAt ?? out.stops[i].arrivedAt,
                                          stop.departedAt ?? stop.arrivedAt)
            renamed[stop.id] = out.stops[i].id
        } else {
            stop.isNextDay = true
            out.stops.append(stop)
        }
    }
    out.outcomes += next.outcomes.map { outcome in
        var o = outcome
        o.isDaytime = true
        if let stopId = o.stopId, let joined = renamed[stopId] {
            o.stopId = joined
            o.fate = .merged
            o.reason = .samePlace
            o.note = "the morning after, where the night already stopped"
        } else if o.fate == .stop {
            o.note = "the morning after: kept as a next-day stop"
        }
        return o
    }
    out.stops.sort { $0.arrivedAt < $1.arrivedAt }
    return out
}

/// Photos taken around one spot, in the order they were taken.
private struct PhotoGroup {
    private(set) var photos: [ImportPhoto]
    /// The middle of the group, the better fixes counting for more (`PlaceGuess.center`).
    private(set) var latitude = 0.0
    private(set) var longitude = 0.0
    /// Meters: how vague the middle is. Nil when no photo said.
    private(set) var accuracy: Double?
    var count: Int { photos.count }
    var start: Date { photos[0].takenAt }
    var end: Date { photos[photos.count - 1].takenAt }

    /// `photos` in order, at least one.
    init(_ photos: [ImportPhoto]) {
        self.photos = photos
        findMiddle()
    }

    mutating func add(_ more: [ImportPhoto]) {
        photos = (photos + more).sorted(by: takenInOrder)
        findMiddle()
    }

    private mutating func findMiddle() {
        let fixes = photos.map(\.fix)
        if let c = PlaceGuess.center(fixes, arrivalFirst: true) {
            latitude = c.latitude
            longitude = c.longitude
            accuracy = fixes.contains { ($0.accuracy ?? -1) > 0 } ? c.accuracy : nil
        } else if let f = fixes.first {
            latitude = f.latitude
            longitude = f.longitude
        }
    }

    func meters(to p: ImportPhoto) -> Double { distanceMeters(latitude, longitude, p.latitude, p.longitude) }
    func meters(to other: PhotoGroup) -> Double {
        distanceMeters(latitude, longitude, other.latitude, other.longitude)
    }

    /// A photo joins the group when it's within `sameStopMeters` of the middle, or within its own
    /// stated accuracy: a vague fix from inside the room can land across the street.
    func takes(_ p: ImportPhoto, config: NightImportConfig) -> Bool {
        guard p.takenAt.timeIntervalSince(end) < config.newVisitHours * 3600 else { return false }
        return meters(to: p) <= max(config.sameStopMeters, min(p.accuracy ?? 0, config.maxPhotoAccuracyMeters))
    }

    /// Two places side by side rather than one: each with enough photos to be a stop, further
    /// apart than their locations are vague. Never when the photos don't say how vague they are.
    func isNeighbor(of other: PhotoGroup, config: NightImportConfig) -> Bool {
        let enough = max(config.minPhotosPerStop, config.minPhotosPerNeighbor)
        guard count >= enough, other.count >= enough,
              let a = accuracy, let b = other.accuracy else { return false }
        return meters(to: other) > max(config.minNeighborMeters, 2 * (a * a + b * b).squareRoot())
    }

    /// The group cut each time the photos moved next door, or just itself. The next
    /// `neighborGapMinutes` of photos decide, so one bad location can't. Every photo has to be
    /// nearer its own side's middle than the other's.
    func splitAtNeighbors(config: NightImportConfig) -> [PhotoGroup] {
        let enough = config.neighborGapMinutes * 60
        var out: [PhotoGroup] = []
        var current = [photos[0]]
        var i = 1
        while i < photos.count {
            let began = photos[i].takenAt
            if began.timeIntervalSince(photos[i - 1].takenAt) >= enough,
               let end = photos[i...].firstIndex(where: { $0.takenAt.timeIntervalSince(began) >= enough }) {
                let before = PhotoGroup(current), after = PhotoGroup(Array(photos[i...end]))
                if before.end.timeIntervalSince(before.start) >= enough, before.isNeighbor(of: after, config: config),
                   before.photos.allSatisfy({ before.meters(to: $0) < after.meters(to: $0) }),
                   after.photos.allSatisfy({ after.meters(to: $0) < before.meters(to: $0) }) {
                    out.append(before)
                    current = after.photos
                    i = end + 1
                    continue
                }
            }
            current.append(photos[i])
            i += 1
        }
        return out + [PhotoGroup(current)]
    }
}

private func takenInOrder(_ a: ImportPhoto, _ b: ImportPhoto) -> Bool { (a.takenAt, a.id) < (b.takenAt, b.id) }

/// One night's photos as stops, in time order. Photos near the current group join it, and going
/// somewhere else, next door included, starts a new one. Coming back to a spot adds to its first
/// stop, unless hours have passed: then it's another visit. Photos taken on the way
/// (`PhotoMotion`) make no stop. They stay with a stop they were taken beside.
func photoStops(_ photos: [ImportPhoto], config: NightImportConfig = .standard) -> [SuggestedStop] {
    photoStopsAndOutcomes(photos, config: config).stops
}

/// `photoStops`, with what became of every photo: one photo that isn't moving is a stop
/// (`minPhotosPerStop`), and nothing is left out without a reason.
func photoStopsAndOutcomes(_ photos: [ImportPhoto], config: NightImportConfig = .standard) -> PhotoStops {
    let ordered = photos.sorted(by: takenInOrder)
    // On the way between places, or (by the photo's own fix) on a ride.
    var moving = PhotoMotion.unsettled(ordered.map { ($0.takenAt, $0.fix) })
    for (i, p) in ordered.enumerated() where PhotoMotion.isRiding(speed: p.speed) { moving.insert(i) }
    var runs: [PhotoGroup] = []
    for (i, p) in ordered.enumerated() where !moving.contains(i) {
        if let last = runs.last, last.takes(p, config: config) {
            runs[runs.count - 1].add([p])
        } else {
            runs.append(PhotoGroup([p]))
        }
    }

    var spots: [PhotoGroup] = []
    /// The closest spot to `group` that's the same place.
    func spot(for group: PhotoGroup, where fits: (PhotoGroup) -> Bool) -> Int? {
        spots.indices.filter { spots[$0].meters(to: group) <= config.sameStopMeters && fits(spots[$0]) }
            .min { spots[$0].meters(to: group) < spots[$1].meters(to: group) }
    }
    for run in runs.flatMap({ $0.splitAtNeighbors(config: config) }) {
        let reopens = { (s: PhotoGroup) in
            run.start.timeIntervalSince(s.end) < config.newVisitHours * 3600 && !s.isNeighbor(of: run, config: config)
        }
        if let i = spot(for: run, where: reopens) {
            spots[i].add(run.photos)
        } else {
            spots.append(run)
        }
    }
    // A lone photo goes with a stop at the same spot, whenever that was: it isn't another visit.
    // With no stop there it's a stop of its own (`minPhotosPerStop`), lone photos at one spot
    // together.
    var outcomes: [PhotoOutcome] = []
    let lone = max(config.minPhotosPerStop, config.minPhotosPerNeighbor)
    let few = spots.filter { $0.count < lone }
    spots.removeAll { $0.count < lone }
    var alone: [PhotoGroup] = []
    for group in few {
        if let i = spot(for: group, where: { _ in true }) {
            spots[i].add(group.photos)
        } else if let i = alone.indices.filter({ alone[$0].meters(to: group) <= config.sameStopMeters })
                    .min(by: { alone[$0].meters(to: group) < alone[$1].meters(to: group) }) {
            alone[i].add(group.photos)
        } else {
            alone.append(group)
        }
    }
    for group in alone {
        // One photo with nothing else at its spot, whose own fix says the phone was going faster
        // than anyone walks into a bar: taken from a slow ride, not at a place.
        if group.count == 1, PhotoMotion.isDrifting(speed: group.photos[0].speed) {
            let p = group.photos[0]
            outcomes.append(PhotoOutcome(photoId: p.id, fate: .dropped, reason: .moving,
                                         note: String(format: "its own fix says %.0f km/h, and nothing else was taken there",
                                                      (p.speed ?? 0) * 3.6)))
        } else if group.count >= config.minPhotosPerStop {
            spots.append(group)
        } else {
            outcomes += group.photos.map { PhotoOutcome(photoId: $0.id, fate: .dropped, reason: .tooFewPhotos) }
        }
    }

    var beside: [Int: [ImportPhoto]] = [:]
    for i in moving.sorted() {
        let p = ordered[i]
        let near = spot(for: PhotoGroup([p])) { s in
            p.takenAt >= s.start.addingTimeInterval(-config.besideStopMinutes * 60)
                && p.takenAt <= s.end.addingTimeInterval(config.besideStopMinutes * 60)
        }
        let note = PhotoMotion.isRiding(speed: p.speed)
            ? String(format: "its own fix says %.0f km/h", (p.speed ?? 0) * 3.6) : "on the way between places"
        if let near {
            beside[near, default: []].append(p)
            outcomes.append(PhotoOutcome(photoId: p.id, fate: .merged, reason: .moving,
                                         stopId: "photo-\(spots[near].photos[0].id)",
                                         note: note + ", beside this stop"))
        } else {
            outcomes.append(PhotoOutcome(photoId: p.id, fate: .dropped, reason: .moving, note: note))
        }
    }
    let stops = spots.enumerated().map { i, s -> SuggestedStop in
        let all = (s.photos + (beside[i] ?? [])).sorted(by: takenInOrder)
        let id = "photo-\(s.photos[0].id)"
        outcomes += s.photos.map { PhotoOutcome(photoId: $0.id, fate: .stop, stopId: id) }
        return SuggestedStop(id: id, arrivedAt: s.start, photoCount: all.count,
                             photoIds: all.map(\.id), latitude: s.latitude, longitude: s.longitude,
                             timeZone: localTimeZone(latitude: s.latitude, longitude: s.longitude),
                             accuracy: s.accuracy, departedAt: s.end)
    }
    .sorted { $0.arrivedAt < $1.arrivedAt }
    return PhotoStops(stops: stops, outcomes: outcomes)
}

/// Whether a night's photos alone say it was a night out: a few places with one of them in the evening,
/// or one place late, for a while (`NightImportConfig.minPlacesPerNight` and on).
/// - `stops`: the night's, home left out. One is a place when it's further than `sameStopMeters`
///   from the others: two bars side by side are one, as phones can't tell them apart well.
/// - `taken`: the night's own photos. The morning after's, on the same stops, don't count.
/// - `calendar`: the local one at a spot.
func photosMakeANight(_ stops: [SuggestedStop], taken: [ImportPhoto], daytimeSpots: [ImportSpot] = [],
                      calendar: (ImportSpot) -> Calendar, config: NightImportConfig = .standard) -> Bool {
    let takenAt = Dictionary(taken.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { first, _ in first })
    var places: [(spot: ImportSpot, times: [Date])] = []
    for stop in stops {
        guard let latitude = stop.latitude, let longitude = stop.longitude else { continue }
        let spot = ImportSpot(latitude: latitude, longitude: longitude)
        let times = stop.photoIds.compactMap { takenAt[$0] }
        guard !times.isEmpty, !daytimeSpots.contains(where: { $0.isWithin(config.homeMeters, of: spot) }) else { continue }
        if let i = places.firstIndex(where: { $0.spot.isWithin(config.sameStopMeters, of: spot) }) {
            places[i].times += times
        } else {
            places.append((spot, times))
        }
    }
    func late(_ place: (spot: ImportSpot, times: [Date]), from hour: Int) -> [Date] {
        let local = calendar(place.spot)
        return place.times.filter { isLate($0, from: hour, calendar: local) }
    }
    if places.count >= config.minPlacesPerNight, places.contains(where: { !late($0, from: config.fewPlacesHour).isEmpty }) {
        return true
    }
    return places.contains { place in
        let times = late(place, from: config.onePlaceHour)
        guard times.count >= config.onePlacePhotos, let first = times.min(), let last = times.max() else { return false }
        return last.timeIntervalSince(first) >= config.onePlaceMinutes * 60
    }
}

/// The spots where a photo from `venueHour` on would make a night, if it was at a night venue.
func venueChecks(_ stops: [SuggestedStop], taken: [ImportPhoto], daytimeSpots: [ImportSpot],
                 calendar: (ImportSpot) -> Calendar, config: NightImportConfig = .standard) -> [VenueCheck] {
    let takenAt = Dictionary(taken.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { first, _ in first })
    return stops.compactMap { stop in
        guard let latitude = stop.latitude, let longitude = stop.longitude,
              (stop.accuracy ?? 0) <= config.venueAccuracyMeters else { return nil }
        let spot = ImportSpot(latitude: latitude, longitude: longitude)
        guard !daytimeSpots.contains(where: { $0.isWithin(config.homeMeters, of: spot) }) else { return nil }
        let local = calendar(spot)
        guard stop.photoIds.contains(where: { id in
            takenAt[id].map { isLate($0, from: config.venueHour, calendar: local) } ?? false
        }) else { return nil }
        return VenueCheck(latitude: latitude, longitude: longitude)
    }
}

/// From `hour` in the evening until the night ends (`nightAfterMidnightEndHour`).
private func isLate(_ date: Date, from hour: Int, calendar: Calendar) -> Bool {
    let clock = calendar.component(.hour, from: date)
    return clock >= hour || clock < nightAfterMidnightEndHour
}

/// Spots that look like work or another weekday habit (`NightImportConfig.daytimeMinDays`).
func regularDaytimeSpots(_ photos: [ImportPhoto], photosByNight: [String: [ImportPhoto]],
                         calendar: (ImportSpot) -> Calendar, config: NightImportConfig = .standard) -> [ImportSpot] {
    var byDay: [String: [ImportSpot]] = [:]
    for p in photos {
        let local = calendar(p.spot)
        let at = local.dateComponents([.year, .month, .day, .hour, .weekday], from: p.takenAt)
        guard let hour = at.hour, hour >= nightAfterMidnightEndHour, hour < config.daytimeEndHour,
              let weekday = at.weekday, (2...6).contains(weekday) else { continue }
        byDay["\(at.year ?? 0)-\(at.month ?? 0)-\(at.day ?? 0)", default: []].append(p.spot)
    }
    let needed = max(Double(config.daytimeMinDays), config.daytimeMinShare * Double(byDay.count))
    return groupedSpots(byDay, within: config.homeMeters).filter { group in
        guard Double(group.nights.count) >= needed else { return false }
        let evenings = photosByNight.values.filter { night in
            night.contains {
                $0.spot.isWithin(config.homeMeters, of: group.spot)
                    && isLate($0.takenAt, from: config.fewPlacesHour, calendar: calendar($0.spot))
            }
        }.count
        return group.nights.count > evenings
    }.map(\.spot)
}

/// Spots that look like home: photos there on many nights, and on a good share of all of them.
func likelyHomes(_ photosByNight: [String: [ImportPhoto]],
                 config: NightImportConfig = .standard) -> [ImportSpot] {
    let needed = max(Double(config.homeMinNights), config.homeMinShare * Double(photosByNight.count))
    return groupedSpots(photosByNight.mapValues { $0.map(\.spot) }, within: config.homeMeters)
        .filter { Double($0.nights.count) >= needed }
        .map(\.spot)
}

// MARK: - Calendar events into stops

/// The place to look up for an event, or nil when it isn't a night out's plan at a place: wrong hours,
/// no place, a call, a street address (often someone's home), or something private.
func venueHint(for e: ImportEvent, calendar: Calendar, config: NightImportConfig = .standard) -> String? {
    guard !e.isAllDay, e.endsAt >= e.startsAt,
          e.endsAt.timeIntervalSince(e.startsAt) <= config.maxEventHours * 3600 else { return nil }
    let hour = calendar.component(.hour, from: e.startsAt)
    guard hour >= config.eveningStartHour || hour < config.lastEventStartHour else { return nil }
    guard !isPrivateOrTravel(e.title), !isPrivateOrTravel(e.location) else { return nil }
    return placeName(inLocation: e.location)
}

/// A location field in parts, split at commas and line breaks.
private func locationParts(_ location: String) -> [String] {
    location.split(whereSeparator: { $0.isNewline || $0 == "," || $0 == ";" })
        .map { $0.trimmingCharacters(in: .whitespaces) }
}

/// The place named at the start of a location field: "Dante" from "Dante, 79-81 MacDougal St, …"
/// or from Calendar's two lines. Nil for a call, an address with no name, or nothing.
func placeName(inLocation location: String) -> String? {
    let lower = location.lowercased()
    guard !lower.contains("://"), !lower.contains("www."), !lower.contains("meet.google"),
          !lower.contains("zoom.us") else { return nil }
    let name = locationParts(location).first ?? ""
    guard name.contains(where: \.isLetter) else { return nil }
    let words = nameWords(name)
    guard !words.isEmpty, words != ["home"], words != ["my", "place"] else { return nil }
    let online: Set<String> = ["zoom", "webex", "facetime", "skype", "online", "virtual", "remote", "tbd", "tba"]
    let homes: Set<String> = ["apt", "apartment"]
    guard online.isDisjoint(with: words), homes.isDisjoint(with: words),
          !lower.contains("microsoft teams"), !lower.contains("google meet"),
          !lower.contains("phone call"), !lower.contains("conference room"),
          !lower.contains("meeting room") else { return nil }
    return isStreetAddress(words) ? nil : name
}

/// The city in a location field: "New York, NY" from "Dante, 79-81 MacDougal St, New York, NY 10012",
/// "Austin, TX" from "Mohawk, Austin, TX". Street addresses, postcodes and anything that reads like
/// a note ("ask for Sam") are left out. Nil when there's only a name.
func placeCity(inLocation location: String) -> String? {
    let names = locationParts(location).dropFirst().compactMap { part -> String? in
        guard !isStreetAddress(nameWords(part)) else { return nil }
        // "NY 10012" and "75004 Paris" without the postcode.
        let words = part.split(separator: " ").filter { !$0.contains(where: \.isNumber) }
        guard (1...3).contains(words.count), words.allSatisfy({ $0.first?.isUppercase == true }) else { return nil }
        return words.joined(separator: " ")
    }
    return names.isEmpty ? nil : names.joined(separator: ", ")
}

/// "79-81 MacDougal St", but not "230 Fifth" (a rooftop bar) or "11 Howard" (a hotel). Where the
/// street comes first, the number is often last: "Via Roma 12".
func isStreetAddress(_ words: [String]) -> Bool {
    let startsWithNumber = words.first?.first?.isNumber == true
    let endsWithNumber = words.last?.first?.isNumber == true
    let abroad: Set<String> = ["rue", "via", "calle", "carrer", "rua", "avenida", "viale", "platz", "strasse"]
    if startsWithNumber || endsWithNumber,
       words.contains(where: { abroad.contains($0) || $0.hasSuffix("strasse") || $0.hasSuffix("straße") }) {
        return true
    }
    let streets: Set<String> = ["st", "street", "ave", "avenue", "blvd", "boulevard", "rd", "road", "dr", "drive",
                                "pl", "place", "ln", "lane", "ct", "court", "pkwy", "parkway", "broadway",
                                "bowery", "terrace", "sq", "square", "way"]
    return startsWithNumber && !streets.isDisjoint(with: words.dropFirst())
}

/// Appointments and travel that shouldn't come back as a night out. "Terminal" isn't here:
/// Terminal 5 is a music venue.
func isPrivateOrTravel(_ text: String) -> Bool {
    let out: Set<String> = ["dentist", "doctor", "dr", "therapy", "therapist", "appointment", "appt", "medical",
                            "hospital", "clinic", "surgery", "funeral", "shiva", "flight", "airport", "jfk",
                            "lga", "ewr", "amtrak", "airbnb", "checkin", "checkout"]
    let words = nameWords(text)
    // "Check in" and "check-out" on a trip.
    let checks = zip(words, words.dropFirst()).contains { $0 == "check" && ($1 == "in" || $1 == "out") }
    return checks || !out.isDisjoint(with: words)
}

/// Adds an event's stop to its night. One at a photo stop joins it: the event says what the place
/// is called and when the night got there. With two photo stops next door to each other, it's the
/// one closest in time. A photo stop hours away from the event (`sameEventHours`), or from the
/// morning after, is another visit: it keeps its own time and name.
func adding(_ event: SuggestedStop, to stops: [SuggestedStop], config: NightImportConfig) -> [SuggestedStop] {
    var next = stops
    if let lat = event.latitude, let lon = event.longitude,
       let i = next.indices.filter({ i in
           guard next[i].placeHint == nil, !next[i].isNextDay, let sLat = next[i].latitude, let sLon = next[i].longitude else { return false }
           let gap = max(next[i].arrivedAt.timeIntervalSince(event.arrivedAt),
                         event.arrivedAt.timeIntervalSince(next[i].departedAt ?? next[i].arrivedAt))
           return gap <= config.sameEventHours * 3600 && distanceMeters(lat, lon, sLat, sLon) <= config.sameEventMeters
       }).min(by: { abs(next[$0].arrivedAt.timeIntervalSince(event.arrivedAt))
           < abs(next[$1].arrivedAt.timeIntervalSince(event.arrivedAt)) }) {
        next[i].arrivedAt = event.arrivedAt
        next[i].placeHint = event.placeHint
        next[i].city = event.city
        next[i].near = event.near
        next[i].eventTitle = event.eventTitle
        next[i].plannedUntil = event.plannedUntil
        next[i].planEndsAt = event.planEndsAt
    } else {
        next.append(event)
    }
    return next
}

// MARK: - Stops into places

/// A suggested stop with the place it most likely was, and others it could have been.
public struct MatchedStop: Equatable, Identifiable, Sendable {
    public let id: String
    public var place: ImportPlace
    /// Other places close by, best first. Never includes `place`.
    public var alternatives: [ImportPlace]
    public var arrivedAt: Date
    public var photoCount: Int
    /// The stop's photos on the phone (`PHAsset.localIdentifier`), in the order they were taken.
    /// Shown on the card only: never uploaded or saved with the night.
    public var photoIds: [String]
    public var eventTitle: String?
    /// The local time `timeMinutes` is in.
    public let timeZone: TimeZone
    /// Where the stop's photos were taken, when it has any: what a correction is remembered by
    /// (`PlaceHistory.remembering`). Never uploaded or saved with the night.
    public var photoSpot: ImportSpot?
    /// How sure Deepvision is of `place`, and which hints were behind it. Nil for a stop that was
    /// never guessed (a test's). It's about the guess: a place the person picks keeps it.
    public var verdict: DeepvisionVerdict?
    /// Friends Lore found at the stop, to offer as tags (`Deepvision.tagSuggestions`). Suggestions
    /// only, and empty unless the app asked the server.
    public var friendTags: [Deepvision.TagSuggestion] = []
    /// The top places the stop could be, best first, the guess among them (`Deepvision.optionCount`
    /// of them at most). Always filled in for a guessed stop, so a report can measure it; shown as
    /// one-tap choices only while the guess is unsure (`unsureOptions`).
    public var topOptions: [DeepvisionOption<ImportPlace>]
    /// The places among these that only the person knows, by name (`DeepvisionOption.isOnlyYours`).
    public var onlyYours: [String] = []
    /// From the day after the night (`SuggestedStop.isNextDay`): shown as "next day".
    public var isNextDay: Bool
    /// When its last photo was taken, or the plan was over: which loose photos are its own
    /// (`LooseNightPhotos`). Never shown.
    public var endsAt: Date?
    /// When the person left: from its last photo or the plan's end (`NightEnd.moment`), or as they set
    /// it. Only the night's last stop shows it. Nil: not known, or taken off.
    public var leftAt: Date?
    /// The person picked the place themselves, so there's nothing left to be unsure of.
    public private(set) var pickedByHand = false

    /// `timeZone` is the place's own unless the stop was read in another one.
    public init(id: String, place: ImportPlace, alternatives: [ImportPlace], arrivedAt: Date,
                photoCount: Int, eventTitle: String?, timeZone: TimeZone? = nil, photoIds: [String] = [],
                photoSpot: ImportSpot? = nil, verdict: DeepvisionVerdict? = nil,
                topOptions: [DeepvisionOption<ImportPlace>] = [], isNextDay: Bool = false) {
        self.id = id
        self.photoSpot = photoSpot
        self.verdict = verdict
        self.topOptions = topOptions
        self.isNextDay = isNextDay
        self.place = place
        self.alternatives = alternatives
        self.arrivedAt = arrivedAt
        self.photoCount = photoCount
        self.photoIds = photoIds
        self.eventTitle = eventTitle
        self.timeZone = timeZone ?? localTimeZone(latitude: place.latitude, longitude: place.longitude)
    }

    /// Swaps in another place. The old one becomes an alternative, so the change can be undone.
    public mutating func change(to other: ImportPlace) {
        guard let i = alternatives.firstIndex(of: other) else { return }
        alternatives[i] = place
        place = other
        pickedByHand = true
    }

    /// Takes a place the person picked: one of the alternatives (as `change(to:)`), or one they
    /// searched for, which goes in with the old place first among the alternatives. Picking the
    /// place it already is confirms the guess.
    public mutating func choose(_ other: ImportPlace) {
        if alternatives.contains(other) { return change(to: other) }
        pickedByHand = true
        guard other != place else { return }
        // Search can find a place already listed with its pin a few meters off, and "Someone's place"
        // can be picked twice: each is one choice, listed once.
        alternatives.removeAll { PlaceChoices.isSame($0, other) }
        if !PlaceChoices.isSame(place, other) { alternatives.insert(place, at: 0) }
        place = other
    }

    /// Deepvision isn't sure of the place (`DeepvisionVerdict.isUnsure`), and the person hasn't
    /// picked one. False for a stop that was never guessed.
    public var isUnsure: Bool { !pickedByHand && (verdict?.isUnsure ?? false) }

    /// The one-tap choices for a stop Deepvision isn't sure of: its top options, the guess first.
    /// Empty when it's sure, when the person has picked, and when there's nothing to choose between.
    public var unsureOptions: [DeepvisionOption<ImportPlace>] {
        isUnsure && topOptions.count > 1 ? topOptions : []
    }

    /// The stop's time on its own clock, rounded down to a quarter hour: what a card shows.
    public func clockMinutes() -> Int {
        let c = storedDayCalendar(timeZone: timeZone).dateComponents([.hour, .minute], from: arrivedAt)
        return (c.hour ?? 0) * 60 + ((c.minute ?? 0) / 15) * 15
    }

    /// Minutes since midnight for the night's timeline, rounded down to a quarter hour. Down, so
    /// 11:55 PM and 6:55 AM never round into another part of the night.
    ///
    /// A next-day stop takes the night's last quarter hour (6:45 AM). A stored night runs from
    /// 7 AM to 7 AM (`nightTimelineKey`), so a real "12:15 PM the next day" would sort before the
    /// whole night; this keeps it last, in the order it happened. Its real time is `clockMinutes`.
    public func timeMinutes() -> Int {
        isNextDay ? nightAfterMidnightEndHour * 60 - 15 : clockMinutes()
    }
}

/// The night's name from the calendar: the first event's, on one line. Nil when no stop came from an
/// event with a name.
public func suggestedNightName(_ stops: [MatchedStop]) -> String? {
    stops.lazy.compactMap(\.eventTitle).map(singleLineText).first { !$0.isEmpty }
}

/// The place for a stop from what Apple Maps returned, or nil when nothing fits. The place an
/// event's location names wins; photos fall back to what is nearby, weighed by Deepvision
/// (`Deepvision.rank`): how vague their location is, the hour, your own places, and the stop's
/// other hints in `clues` (the text in the photos, calendar plans, the crowd, friends, height).
/// The match carries Deepvision's verdict: how sure, and why.
public func matchStop(_ stop: SuggestedStop, candidates: [ImportPlace], history: PlaceHistory = .empty,
                      clues: StopClues = .none, config: NightImportConfig = .standard) -> MatchedStop? {
    var ranked: [ImportPlace] = []
    if let hint = stop.placeHint {
        ranked = placesNamed(hint, for: stop, in: candidates, config: config)
    }
    let named = ranked.first
    var signals = clues
    signals.witnessed = stop.photoCount > 0
    var verdict = named.map { _ in DeepvisionVerdict.planned(witnessed: signals.witnessed) }
    var options: [DeepvisionOption<ImportPlace>] = []
    var onlyYours: [String] = []
    var photoSpot: ImportSpot?
    if stop.photoCount > 0, let lat = stop.latitude, let lon = stop.longitude {
        photoSpot = ImportSpot(latitude: lat, longitude: lon)
        let hour = storedDayCalendar(timeZone: stop.timeZone).component(.hour, from: stop.arrivedAt)
        let fix = StopFix(latitude: lat, longitude: lon, accuracy: stop.accuracy ?? PlaceGuess.unknownAccuracy)
        let ranking = Deepvision.rank(candidates, at: fix, hour: hour, history: history, signals: signals,
                                      radius: photoStopReach(accuracy: stop.accuracy, config: config),
                                      allowsOther: false)
        if let named {
            verdict = ranking.verdict(picking: named, namedByCalendar: true) ?? verdict
        } else {
            verdict = ranking.verdict
        }
        // An office that only its location backs is never the guess, nor an alternative.
        ranked += ranking.offered.map(\.place).filter { !ranked.contains($0) }
        options = ranking.options(leading: named)
        onlyYours = ranking.onlyYours
    }
    guard let best = ranked.first else { return nil }
    // Only the calendar names it (no photos to weigh, or the named place isn't near them): the
    // options are the places with that name.
    if options.first?.place != best {
        let scored = options.filter { !PlaceChoices.isSame($0.place, best) }
        options = [DeepvisionOption(place: best, distance: stop.latitude.flatMap { lat in
            stop.longitude.map { distanceMeters(lat, $0, best.latitude, best.longitude) }
        })] + PlaceChoices.distinct(Array(ranked.dropFirst()), besides: best)
            .prefix(scored.isEmpty ? Deepvision.optionCount - 1 : 0).map { DeepvisionOption(place: $0) } + scored
        options = Array(options.prefix(Deepvision.optionCount))
    }
    var match = MatchedStop(id: stop.id, place: best,
                            // Each place once: a second listing of one takes no other place's spot.
                            alternatives: Array(PlaceChoices.distinct(Array(ranked.dropFirst()), besides: best)
                                .prefix(config.maxAlternatives)),
                            arrivedAt: stop.arrivedAt, photoCount: stop.photoCount, eventTitle: stop.eventTitle,
                            timeZone: stop.timeZone, photoIds: stop.photoIds, photoSpot: photoSpot, verdict: verdict,
                            topOptions: options, isNextDay: stop.isNextDay)
    match.friendTags = Deepvision.tagSuggestions(signals, place: best.name)
    match.onlyYours = onlyYours
    match.endsAt = [stop.departedAt, stop.plannedUntil].compactMap { $0 }.max()
    match.leftAt = NightEnd.moment(lastSeen: [stop.departedAt, stop.planEndsAt].compactMap { $0 }.max(), arrived: stop.arrivedAt)
    return match
}

/// How far around a photo stop Apple Maps is asked for places (`PlaceGuess.radius`): one and a
/// half times how vague the photos' location is, from 50 m (a sharp fix on a dense block), plus
/// 30 m for the block-sized places, up to 200 m.
public func photoStopRadius(accuracy: Double?, config: NightImportConfig = .standard) -> Double {
    PlaceGuess.radius(accuracy: accuracy, cap: config.maxPhotoAccuracyMeters)
}

/// How far from a photo stop an ordinary place can be and still be its guess (`PlaceGuess.reach`):
/// one and a half times how vague the photos' location is, from 50 m up to 200 m. A landmark or a
/// place of worship may be a little further (`PlaceKind.extraReachMeters`).
public func photoStopReach(accuracy: Double?, config: NightImportConfig = .standard) -> Double {
    PlaceGuess.reach(accuracy: accuracy, cap: config.maxPhotoAccuracyMeters)
}

/// Places within reach of a photo stop, likeliest first (`PlaceGuess.rank`): close for how vague
/// the photos' location is, the kind of place for the `hour`, and your own places.
/// `Other` (shops, banks) is never guessed from a photo, unless it's one of your places or
/// somewhere people visit (a hotel, a landmark, a place of worship: `PlaceKind`).
func placesNear(latitude: Double, longitude: Double, in candidates: [ImportPlace], accuracy: Double? = nil,
                hour: Int? = nil, history: PlaceHistory = .empty, clues: StopClues = .none,
                config: NightImportConfig = .standard) -> [ImportPlace] {
    let fix = StopFix(latitude: latitude, longitude: longitude, accuracy: accuracy ?? PlaceGuess.unknownAccuracy)
    return PlaceGuess.rank(candidates, at: fix, hour: hour, history: history, clues: clues,
                           radius: photoStopReach(accuracy: accuracy, config: config), allowsOther: false)
        .map(\.place)
}

/// Places with the event's name, where the event was. With coordinates, the closest to them, and
/// the very name before one like it: "The Standard" isn't "The Standard Grill" on the way in. Only
/// when it's about as near, though: "Dante NYC" at the event beats another "Dante" blocks away.
/// Without, the ones in the city the event names, or else around where the person was, in Apple's
/// order. The same name in some other city is never taken.
func placesNamed(_ hint: String, for stop: SuggestedStop, in candidates: [ImportPlace],
                 config: NightImportConfig = .standard) -> [ImportPlace] {
    func isExact(_ place: ImportPlace) -> Bool { PlaceChoices.key(place.name) == PlaceChoices.key(hint) }
    let matching = candidates.filter { placeNamesMatch(hint, $0.name) }
    let named = matching.filter(isExact) + matching.filter { !isExact($0) }
    if let latitude = stop.latitude, let longitude = stop.longitude {
        let near = named
            .map { (place: $0, d: distanceMeters(latitude, longitude, $0.latitude, $0.longitude)) }
            .filter { $0.d <= config.maxEventPlaceMeters }
            .sorted { $0.d < $1.d }
        let reach = (near.first?.d ?? 0) + sameNameSlackMeters
        let exact = near.filter { isExact($0.place) && $0.d <= reach }.map(\.place)
        return exact + near.map(\.place).filter { !exact.contains($0) }
    }
    let city = locationParts(stop.city ?? "")
    let inCity = named.filter { place in
        guard let placeCity = locationParts(place.area ?? "").first else { return false }
        return city.contains { nameWords($0) == nameWords(placeCity) }
    }
    if !inCity.isEmpty { return inCity }
    // "New York, NY" for a bar Apple Maps puts in "Brooklyn, NY" is fine. "Austin, TX" isn't.
    let state = city.first(where: isStateCode)
    return named.filter { place in
        guard let near = stop.near, near.isWithin(config.cityMeters, of: place.spot) else { return false }
        guard let state, let placeState = locationParts(place.area ?? "").first(where: isStateCode) else { return true }
        return state == placeState
    }
}

/// The very name an event says is taken over a nearer one like it when it's at most this much
/// further (meters).
private let sameNameSlackMeters = 60.0

/// "NY", "TX", "ON"
private func isStateCode(_ part: String) -> Bool {
    part.count == 2 && part.allSatisfy(\.isUppercase)
}

/// True when two names are the same place: one holds every word of the other ("Dante" and "Dante
/// NYC"), or they share most words. Case, accents, punctuation and filler words are ignored.
func placeNamesMatch(_ a: String, _ b: String) -> Bool {
    let x = tellingWords(a)
    let y = tellingWords(b)
    guard !x.isEmpty, !y.isEmpty else { return false }
    if x.isSubset(of: y) || y.isSubset(of: x) { return true }
    let allA = Set(nameWords(a)), allB = Set(nameWords(b))
    if allA.isSubset(of: allB) || allB.isSubset(of: allA) { return true }
    return Double(x.intersection(y).count) / Double(x.union(y).count) > 0.5
}

/// The words that tell a place apart. "New York" says little in "Joe's of New York", but in "New York
/// Bar" (in Tokyo) it's the name: without it, every bar would match.
private func tellingWords(_ name: String) -> Set<String> {
    let words = Set(nameWords(name)).subtracting(["the", "a", "an", "at", "and", "of"])
    let rest = words.subtracting(["nyc", "ny", "new", "york"])
    let kinds: Set<String> = ["bar", "cafe", "restaurant", "club", "lounge", "grill", "pub", "hotel"]
    return !rest.isEmpty && rest.isSubset(of: kinds) ? words : rest
}

/// "Joe's Café" is ["joes", "cafe"].
func nameWords(_ s: String) -> [String] {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        .map(String.init)
}

/// Stops that turned out to be the same place become one: an event and the photos from it, or
/// two groups of photos from one big room. Keeps the earlier arrival, and every other place either
/// could have been. In time order. Two homes with no location could be anywhere, so they stay two
/// stops, and a home called what a bar is called isn't the bar.
public func mergingSamePlace(_ stops: [MatchedStop], config: NightImportConfig = .standard) -> [MatchedStop] {
    var out: [MatchedStop] = []
    for s in stops.sorted(by: { ($0.arrivedAt, $0.id) < ($1.arrivedAt, $1.id) }) {
        if s.place.spot.isReal, let i = out.firstIndex(where: {
            $0.place.name == s.place.name
                && PrivatePlace.isPrivate(subtype: $0.place.subtype) == PrivatePlace.isPrivate(subtype: s.place.subtype)
                && distanceMeters($0.place.latitude, $0.place.longitude,
                                  s.place.latitude, s.place.longitude) <= config.sameEventMeters
        }) {
            out[i].photoCount += s.photoCount
            out[i].photoIds += s.photoIds
            out[i].eventTitle = out[i].eventTitle ?? s.eventTitle
            // An event has no photos to say where it was: the photos that join it do.
            out[i].photoSpot = out[i].photoSpot ?? s.photoSpot
            out[i].endsAt = [out[i].endsAt, s.endsAt, s.arrivedAt].compactMap { $0 }.max()
            out[i].leftAt = NightEnd.moment(lastSeen: [out[i].leftAt, s.leftAt, s.arrivedAt].compactMap { $0 }.max(),
                                            arrived: out[i].arrivedAt)
            var others = out[i].alternatives + s.alternatives
            // The surer of the two guesses speaks for the place, with its own pin, so the guess is
            // still the one marked among its choices.
            if (s.verdict?.confidence ?? 0) > (out[i].verdict?.confidence ?? 0) {
                out[i].verdict = s.verdict
                out[i].topOptions = s.topOptions
                out[i].place = s.place
                others = s.alternatives + out[i].alternatives
            }
            out[i].alternatives = Array(PlaceChoices.distinct(others, besides: out[i].place).prefix(config.maxAlternatives))
            out[i].onlyYours += s.onlyYours.filter { !out[i].onlyYours.contains($0) }
            let offered = Set(out[i].friendTags.map(\.friend.userId))
            out[i].friendTags += s.friendTags.filter { !offered.contains($0.friend.userId) }
        } else {
            out.append(s)
        }
    }
    return out
}

// MARK: - Place names

/// The line under a place's name: "New York, NY", "Toronto, ON", "Paris, France". In the US, Canada
/// and Australia people say the state; elsewhere the country says more than the region ("Paris,
/// Île-de-France"). A city named like its region or country is said once.
public func placeAreaLabel(city: String?, region: String?, country: String?, countryCode: String?) -> String? {
    let saysRegion = countryCode.map { ["US", "CA", "AU"].contains($0.uppercased()) } ?? true
    var parts: [String] = []
    for part in [city, saysRegion ? region ?? country : country ?? region] {
        guard let part, !part.isEmpty, !parts.contains(part) else { continue }
        parts.append(part)
    }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
}

// MARK: - The card's photo map

/// A stop on the card's map: where its pin goes, its number in the list, and the photo it shows.
public struct ImportMapPin: Equatable, Sendable {
    public let stopId: String
    /// 1, 2, 3: the stop's place in the list.
    public let number: Int
    public let latitude: Double
    public let longitude: Double
    /// The photo on the pin. Nil: the pin shows the place's category instead.
    public let photoId: String?
}

/// The pins for a night's stops, numbered in list order. A stop with no real location isn't on
/// the map, but keeps its number. Empty means there's no map to show.
public func importMapPins(_ stops: [MatchedStop]) -> [ImportMapPin] {
    stops.enumerated().compactMap { i, s in
        guard s.place.spot.isReal else { return nil }
        return ImportMapPin(stopId: s.id, number: i + 1, latitude: s.place.latitude,
                            longitude: s.place.longitude, photoId: s.photoIds.first)
    }
}

/// The photos the pager steps through after a tap on a stop's pin: that stop's, then the rest of
/// the night's in stop order. Each photo once.
public func importPagerPhotoIds(_ stops: [MatchedStop], startingAt stopId: String) -> [String] {
    let first = stops.filter { $0.id == stopId }
    let rest = stops.filter { $0.id != stopId }
    var seen = Set<String>()
    return (first + rest).flatMap(\.photoIds).filter { seen.insert($0).inserted }
}
