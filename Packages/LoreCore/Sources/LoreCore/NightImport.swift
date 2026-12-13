import Foundation

// Onboarding imports: past nights suggested from calendar events and photo locations
// (docs/onboarding-imports-plan.md). Everything here runs on the phone and is pure, so it is
// tested with `swift test`. The app reads EventKit and PhotoKit into `ImportEvent` and
// `ImportPhoto`, and asks Apple Maps for `ImportPlace` candidates.

// MARK: - What comes in

/// When and where a photo was taken. Never the picture.
public struct ImportPhoto: Equatable, Sendable {
    public let id: String
    public let takenAt: Date
    public let latitude: Double
    public let longitude: Double
    /// Meters. Nil or negative when the phone didn't say.
    public let accuracy: Double?

    public init(id: String, takenAt: Date, latitude: Double, longitude: Double, accuracy: Double? = nil) {
        self.id = id
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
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

    public init(id: String, title: String, startsAt: Date, endsAt: Date, isAllDay: Bool = false,
                location: String, latitude: Double? = nil, longitude: Double? = nil) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.location = location
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A real place from Apple Maps that a suggested stop might be.
public struct ImportPlace: Equatable, Sendable {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let area: String?
    public let latitude: Double
    public let longitude: Double

    public init(name: String, category: Category, subtype: String? = nil, area: String? = nil,
                latitude: Double, longitude: Double) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
    }
}

// MARK: - The numbers

public struct NightImportConfig: Equatable, Sendable {
    /// How far back to look.
    public var lookBackDays = 365
    /// Most nights suggested in one pass, newest first.
    public var maxNights = 30
    /// Most stops on one suggested night: the ones with the most photos (calendar stops first).
    public var maxStopsPerNight = 6
    /// Nothing before 5 PM is part of a night.
    public var eveningStartHour = 17
    /// An event that starts at or after this hour, after midnight, isn't a night out.
    public var lastEventStartHour = 4
    /// A longer event is a trip or a block of time, not a stop.
    public var maxEventHours = 12.0
    /// Photos this close to a group's middle are the same stop.
    public var sameStopMeters = 120.0
    /// A stop needs this many photos. One could be taken walking past.
    public var minPhotosPerStop = 2
    /// Photos with a vaguer location than this can't be matched to a place.
    public var maxPhotoAccuracyMeters = 200.0
    /// An event and a photo stop this close are the same stop.
    public var sameEventMeters = 150.0
    /// A photo stop is matched only to places this close.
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
    /// New York City and close by: the distance from Midtown.
    public var regionLatitude = 40.7400
    public var regionLongitude = -73.9600
    public var regionMeters = 35_000.0

    public static let standard = NightImportConfig()
    public init() {}

    func inRegion(_ latitude: Double, _ longitude: Double) -> Bool {
        distanceMeters(latitude, longitude, regionLatitude, regionLongitude) <= regionMeters
    }
}

/// The calendar nights are read in: New York time, because only New York places are suggested.
/// A phone that is somewhere else now still gets the right night and hour.
public func nightImportCalendar() -> Calendar {
    storedDayCalendar(timeZone: TimeZone(identifier: "America/New_York") ?? .current)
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
    /// The place named in the event's location, to look up. Nil for photos only.
    public var placeHint: String?
    /// The event's name, shown on the card as a reminder and never saved.
    public var eventTitle: String?
    public var latitude: Double?
    public var longitude: Double?
}

public struct SuggestedNight: Equatable, Identifiable, Sendable {
    /// The stored night date ("yyyy-MM-dd"). One suggestion per date.
    public let date: String
    /// In the order they happened.
    public let stops: [SuggestedStop]
    public var id: String { date }

    public init(date: String, stops: [SuggestedStop]) {
        self.date = date
        self.stops = stops
    }
}

/// The past nights worth suggesting, newest first. `excludedDates` are nights already logged or
/// skipped. Tonight is never suggested: it isn't over.
public func suggestNights(photos: [ImportPhoto], events: [ImportEvent], excludedDates: Set<String>,
                          now: Date, calendar: Calendar = nightImportCalendar(),
                          config: NightImportConfig = .standard) -> [SuggestedNight] {
    let earliest = now.addingTimeInterval(-Double(config.lookBackDays) * 86_400)

    func night(of date: Date) -> String? {
        guard date >= earliest, date <= now else { return nil }
        let night = visitNightDate(arrivedAt: date, calendar: calendar)
        return nightIsOver(night, now: now, calendar: calendar) ? night : nil
    }

    // Home is worked out from every photo night, logged and skipped ones included.
    var photosByNight: [String: [ImportPhoto]] = [:]
    for p in photos where isNightPhoto(p, calendar: calendar, config: config) {
        if let n = night(of: p.takenAt) { photosByNight[n, default: []].append(p) }
    }
    let homes = likelyHomes(photosByNight, config: config)

    var stops: [String: [SuggestedStop]] = [:]
    for (n, taken) in photosByNight where !excludedDates.contains(n) {
        let away = taken.filter { p in
            !homes.contains { distanceMeters(p.latitude, p.longitude, $0.latitude, $0.longitude) <= config.homeMeters }
        }
        let found = photoStops(away, config: config)
        if !found.isEmpty { stops[n] = found }
    }
    for e in events {
        guard let hint = venueHint(for: e, calendar: calendar, config: config),
              e.endsAt <= now, let n = night(of: e.startsAt), !excludedDates.contains(n) else { continue }
        stops[n] = adding(e, hint: hint, to: stops[n] ?? [], config: config)
    }

    let nights = stops.map { date, found in
        // Most certain first, to cut; then back in the order they happened.
        let kept = found.sorted {
            let a = $0.placeHint != nil, b = $1.placeHint != nil
            if a != b { return a }
            if $0.photoCount != $1.photoCount { return $0.photoCount > $1.photoCount }
            return $0.arrivedAt < $1.arrivedAt
        }.prefix(config.maxStopsPerNight)
        return SuggestedNight(date: date, stops: kept.sorted { $0.arrivedAt < $1.arrivedAt })
    }
    return Array(nights.sorted { $0.date > $1.date }.prefix(config.maxNights))
}

// MARK: - Photos into stops

/// Taken during night hours, in the New York area, with a location good enough to match.
func isNightPhoto(_ p: ImportPhoto, calendar: Calendar, config: NightImportConfig) -> Bool {
    if let accuracy = p.accuracy, accuracy > config.maxPhotoAccuracyMeters { return false }
    let hour = calendar.component(.hour, from: p.takenAt)
    guard hour >= config.eveningStartHour || hour < nightAfterMidnightEndHour else { return false }
    return config.inRegion(p.latitude, p.longitude)
}

/// Photos taken around one spot.
private struct PhotoGroup {
    let firstId: String
    let start: Date
    var count = 0
    var latitude = 0.0
    var longitude = 0.0

    init(_ p: ImportPhoto) {
        firstId = p.id
        start = p.takenAt
        add(count: 1, latitude: p.latitude, longitude: p.longitude)
    }

    /// Keeps the running middle of the group.
    mutating func add(count n: Int, latitude lat: Double, longitude lon: Double) {
        let total = Double(count + n)
        latitude = (latitude * Double(count) + lat * Double(n)) / total
        longitude = (longitude * Double(count) + lon * Double(n)) / total
        count += n
    }
}

/// One night's photos as stops, in time order. Photos near the current group join it, going
/// somewhere else starts a new one, and coming back to a spot adds to its first stop.
func photoStops(_ photos: [ImportPhoto], config: NightImportConfig = .standard) -> [SuggestedStop] {
    let ordered = photos.sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
    var runs: [PhotoGroup] = []
    for p in ordered {
        if let last = runs.last,
           distanceMeters(last.latitude, last.longitude, p.latitude, p.longitude) <= config.sameStopMeters {
            runs[runs.count - 1].add(count: 1, latitude: p.latitude, longitude: p.longitude)
        } else {
            runs.append(PhotoGroup(p))
        }
    }
    var spots: [PhotoGroup] = []
    for run in runs {
        if let i = spots.firstIndex(where: {
            distanceMeters($0.latitude, $0.longitude, run.latitude, run.longitude) <= config.sameStopMeters
        }) {
            spots[i].add(count: run.count, latitude: run.latitude, longitude: run.longitude)
        } else {
            spots.append(run)
        }
    }
    return spots.filter { $0.count >= config.minPhotosPerStop }.map {
        SuggestedStop(id: "photo-\($0.firstId)", arrivedAt: $0.start, photoCount: $0.count,
                      placeHint: nil, eventTitle: nil, latitude: $0.latitude, longitude: $0.longitude)
    }
}

/// Spots that look like home: photos there on many nights, and on a good share of all of them.
func likelyHomes(_ photosByNight: [String: [ImportPhoto]],
                 config: NightImportConfig = .standard) -> [(latitude: Double, longitude: Double)] {
    var spots: [(latitude: Double, longitude: Double, nights: Set<String>)] = []
    for (night, photos) in photosByNight.sorted(by: { $0.key < $1.key }) {
        for p in photos {
            if let i = spots.firstIndex(where: {
                distanceMeters($0.latitude, $0.longitude, p.latitude, p.longitude) <= config.homeMeters
            }) {
                spots[i].nights.insert(night)
            } else {
                spots.append((p.latitude, p.longitude, [night]))
            }
        }
    }
    let needed = max(Double(config.homeMinNights), config.homeMinShare * Double(photosByNight.count))
    return spots.filter { Double($0.nights.count) >= needed }.map { ($0.latitude, $0.longitude) }
}

// MARK: - Calendar events into stops

/// The place to look up for an event, or nil when it isn't an evening at a place: wrong hours,
/// no place, a call, a street address (often someone's home), or something private.
func venueHint(for e: ImportEvent, calendar: Calendar, config: NightImportConfig = .standard) -> String? {
    guard !e.isAllDay, e.endsAt >= e.startsAt,
          e.endsAt.timeIntervalSince(e.startsAt) <= config.maxEventHours * 3600 else { return nil }
    let hour = calendar.component(.hour, from: e.startsAt)
    guard hour >= config.eveningStartHour || hour < config.lastEventStartHour else { return nil }
    if let lat = e.latitude, let lon = e.longitude, !config.inRegion(lat, lon) { return nil }
    guard !isPrivateOrTravel(e.title), !isPrivateOrTravel(e.location) else { return nil }
    return placeName(inLocation: e.location)
}

/// The place named at the start of a location field: "Dante" from "Dante, 79-81 MacDougal St, …"
/// or from Calendar's two lines. Nil for a call, an address with no name, or nothing.
func placeName(inLocation location: String) -> String? {
    let lower = location.lowercased()
    guard !lower.contains("://"), !lower.contains("www."), !lower.contains("meet.google"),
          !lower.contains("zoom.us") else { return nil }
    let first = location.split(whereSeparator: { $0.isNewline || $0 == "," || $0 == ";" }).first
    let name = (first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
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

/// "79-81 MacDougal St", but not "230 Fifth" (a rooftop bar) or "11 Howard" (a hotel).
private func isStreetAddress(_ words: [String]) -> Bool {
    guard let first = words.first, first.first?.isNumber == true else { return false }
    let streets: Set<String> = ["st", "street", "ave", "avenue", "blvd", "boulevard", "rd", "road", "dr", "drive",
                                "pl", "place", "ln", "lane", "ct", "court", "pkwy", "parkway", "broadway",
                                "bowery", "terrace", "sq", "square", "way"]
    return !streets.isDisjoint(with: words.dropFirst())
}

/// Appointments and travel that shouldn't come back as a night out. "Terminal" isn't here:
/// Terminal 5 is a music venue.
private func isPrivateOrTravel(_ text: String) -> Bool {
    let words: Set<String> = ["dentist", "doctor", "dr", "therapy", "therapist", "appointment", "appt", "medical",
                              "hospital", "clinic", "surgery", "funeral", "shiva", "flight", "airport", "jfk",
                              "lga", "ewr", "amtrak"]
    return !words.isDisjoint(with: nameWords(text))
}

/// Adds an event to its night. One at a photo stop joins it: the event says what the place is
/// called and when the night got there.
private func adding(_ e: ImportEvent, hint: String, to stops: [SuggestedStop],
                    config: NightImportConfig) -> [SuggestedStop] {
    var next = stops
    if let lat = e.latitude, let lon = e.longitude,
       let i = next.firstIndex(where: { s in
           guard s.placeHint == nil, let sLat = s.latitude, let sLon = s.longitude else { return false }
           return distanceMeters(lat, lon, sLat, sLon) <= config.sameEventMeters
       }) {
        next[i].arrivedAt = e.startsAt
        next[i].placeHint = hint
        next[i].eventTitle = e.title
        return next
    }
    next.append(SuggestedStop(id: "event-\(e.id)", arrivedAt: e.startsAt, photoCount: 0, placeHint: hint,
                              eventTitle: e.title, latitude: e.latitude, longitude: e.longitude))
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
    public var eventTitle: String?

    public init(id: String, place: ImportPlace, alternatives: [ImportPlace], arrivedAt: Date,
                photoCount: Int, eventTitle: String?) {
        self.id = id
        self.place = place
        self.alternatives = alternatives
        self.arrivedAt = arrivedAt
        self.photoCount = photoCount
        self.eventTitle = eventTitle
    }

    /// Swaps in another place. The old one becomes an alternative, so the change can be undone.
    public mutating func change(to other: ImportPlace) {
        guard let i = alternatives.firstIndex(of: other) else { return }
        alternatives[i] = place
        place = other
    }

    /// Minutes since midnight for the night's timeline, rounded down to a quarter hour. Down, so
    /// 11:55 PM and 6:55 AM never round into another part of the night.
    public func timeMinutes(calendar: Calendar = nightImportCalendar()) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: arrivedAt)
        return (c.hour ?? 0) * 60 + ((c.minute ?? 0) / 15) * 15
    }
}

/// The place for a stop from what Apple Maps returned, or nil when nothing fits. The place an
/// event names wins; photos fall back to what is nearby.
public func matchStop(_ stop: SuggestedStop, candidates: [ImportPlace],
                      config: NightImportConfig = .standard) -> MatchedStop? {
    var ranked: [ImportPlace] = []
    if let hint = stop.placeHint {
        ranked = placesNamed(hint, latitude: stop.latitude, longitude: stop.longitude, in: candidates, config: config)
    }
    if stop.photoCount > 0, let lat = stop.latitude, let lon = stop.longitude {
        let nearby = placesNear(latitude: lat, longitude: lon, in: candidates, config: config)
        ranked += nearby.filter { !ranked.contains($0) }
    }
    guard let best = ranked.first else { return nil }
    return MatchedStop(id: stop.id, place: best,
                       alternatives: Array(ranked.dropFirst().prefix(config.maxAlternatives)),
                       arrivedAt: stop.arrivedAt, photoCount: stop.photoCount, eventTitle: stop.eventTitle)
}

/// Places within reach of a photo stop, likeliest first: close, and somewhere people go at night.
/// `Other` (shops, banks, hotels) is never guessed from a photo.
func placesNear(latitude: Double, longitude: Double, in candidates: [ImportPlace],
                config: NightImportConfig = .standard) -> [ImportPlace] {
    func penalty(_ c: Category) -> Double {
        switch c {
        case .dinner, .drinks, .club: return 0
        case .activity: return 20
        case .coffee: return 50
        case .other: return .infinity
        }
    }
    return candidates.compactMap { place -> (place: ImportPlace, cost: Double)? in
        let d = distanceMeters(latitude, longitude, place.latitude, place.longitude)
        guard d <= config.maxPlaceMeters, place.category != .other else { return nil }
        return (place, d + penalty(place.category))
    }
    .sorted { ($0.cost, $0.place.name) < ($1.cost, $1.place.name) }
    .map(\.place)
}

/// New York places with the event's name, closest to the event first when it has coordinates
/// (otherwise in Apple's order).
func placesNamed(_ hint: String, latitude: Double?, longitude: Double?, in candidates: [ImportPlace],
                 config: NightImportConfig = .standard) -> [ImportPlace] {
    let named = candidates.filter {
        config.inRegion($0.latitude, $0.longitude) && placeNamesMatch(hint, $0.name)
    }
    guard let latitude, let longitude else { return named }
    return named
        .map { (place: $0, d: distanceMeters(latitude, longitude, $0.latitude, $0.longitude)) }
        .filter { $0.d <= config.maxEventPlaceMeters }
        .sorted { $0.d < $1.d }
        .map(\.place)
}

/// True when two names are the same place: one holds every word of the other ("Dante" and "Dante
/// NYC"), or they share most words. Case, accents, punctuation and filler words are ignored.
func placeNamesMatch(_ a: String, _ b: String) -> Bool {
    let filler: Set<String> = ["the", "a", "an", "at", "and", "of", "nyc", "ny", "new", "york"]
    let x = Set(nameWords(a)).subtracting(filler)
    let y = Set(nameWords(b)).subtracting(filler)
    guard !x.isEmpty, !y.isEmpty else { return false }
    if x.isSubset(of: y) || y.isSubset(of: x) { return true }
    return Double(x.intersection(y).count) / Double(x.union(y).count) > 0.5
}

/// "Joe's Café" is ["joes", "cafe"].
private func nameWords(_ s: String) -> [String] {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        .map(String.init)
}

/// Stops that turned out to be the same place become one: an event and the photos from it, or
/// two groups of photos from one big room. Keeps the earlier arrival. In time order.
public func mergingSamePlace(_ stops: [MatchedStop], config: NightImportConfig = .standard) -> [MatchedStop] {
    var out: [MatchedStop] = []
    for s in stops.sorted(by: { $0.arrivedAt < $1.arrivedAt }) {
        if let i = out.firstIndex(where: {
            $0.place.name == s.place.name
                && distanceMeters($0.place.latitude, $0.place.longitude,
                                  s.place.latitude, s.place.longitude) <= config.sameEventMeters
        }) {
            out[i].photoCount += s.photoCount
            out[i].eventTitle = out[i].eventTitle ?? s.eventTitle
        } else {
            out.append(s)
        }
    }
    return out
}
