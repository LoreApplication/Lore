import Foundation

// MARK: - The night writes itself (auto-draft)
//
// The morning after a night out, Lore drafts the night on the phone from the places it stopped
// (CLVisit) and the evening's photos (time and place taken). The app reads Core Location,
// PhotoKit and MapKit; everything that decides what the draft says lives here, with no device
// APIs, so it can be tested with fixtures:
//
// 1. `NightVisitLog` keeps the phone's recent visits (upsert and prune).
// 2. `NightDraftRules.window` is the night: 6 PM to 7 AM (`nightAfterMidnightEndHour`). Its photos
//    and visits are read from 2 PM (`NightDraftRules.photoWindow`), so the afternoon before a night
//    out is on the draft; an afternoon with no evening after it isn't a night.
// 3. `NightDraftRules.candidateStops` turns the night's visits and photos into stops: it leaves
//    out where you slept, merges a stay that Core Location split in two, gives each photo to the
//    stop it was taken at, and clusters located photos with no visit into stops of their own.
// 4. `NightDraftRules.pickVenue` chooses the place for a stop from a nearby-places lookup.
// 5. `NightDraftRules.assess` marks each stop sure or "Were you here?", and decides whether the
//    draft is good enough to offer (`offers`).
// 6. `NightDraftText` writes the card's lines ("Le Bain 11 PM → Pacha 1:10 AM · 14 photos").
//
// Nothing here is sent anywhere: the draft becomes a night only when the person posts it.

/// A place the phone stopped at (one CLVisit), as the visit log keeps it.
public struct DraftVisit: Codable, Equatable {
    public var arrival: Date
    /// Nil while the phone is still there (Core Location's arrival event).
    public var departure: Date?
    public var latitude: Double
    public var longitude: Double
    /// Meters (`CLVisit.horizontalAccuracy`). Nil when Core Location didn't say (it gives a
    /// negative number), and for visits logged before this was kept.
    public fileprivate(set) var accuracy: Double?
    /// The phone's time zone when the visit was logged ("America/New_York"), so a night keeps its own
    /// clock after you travel. Nil for visits logged before this was kept.
    public fileprivate(set) var timeZoneId: String?

    public init(arrival: Date, departure: Date?, latitude: Double, longitude: Double, accuracy: Double? = nil,
                timeZoneId: String? = nil) {
        self.timeZoneId = timeZoneId
        self.arrival = arrival
        self.departure = departure
        self.latitude = latitude
        self.longitude = longitude
        // Only a real number: the log is saved as JSON, which has no infinity.
        self.accuracy = accuracy.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }
}

/// A photo or a video clip from the photo library: when and (if the camera knew) where it was taken.
public struct DraftPhoto: Equatable, Sendable {
    /// The library's id for it (PHAsset `localIdentifier`).
    public let id: String
    public let takenAt: Date
    public let latitude: Double?
    public let longitude: Double?
    /// Meters (`CLLocation.horizontalAccuracy`). Nil or negative when the camera didn't say.
    public let accuracy: Double?
    /// A screenshot: where the phone was, but not a photo of the night. Never in a draft.
    public let isScreenshot: Bool
    /// How high up it was (`PhotoMetadataSignals`). Nil when the camera didn't say.
    public var altitude: PhotoAltitude?
    /// A video clip. It says when and where the night went, and how high up, exactly as a photo
    /// does, and its sharpest frames are read like one. It is never carried into the log flow:
    /// only photos are uploaded with a night (`DraftStop.clipIds`).
    public var isVideo: Bool
    /// Meters per second: how fast the phone was going (`CLLocation.speed`). Nil or negative when
    /// the camera didn't say.
    public var speed: Double?

    public init(id: String, takenAt: Date, latitude: Double? = nil, longitude: Double? = nil,
                accuracy: Double? = nil, isScreenshot: Bool = false, altitude: PhotoAltitude? = nil,
                isVideo: Bool = false, speed: Double? = nil) {
        self.isScreenshot = isScreenshot
        self.altitude = altitude
        self.isVideo = isVideo
        self.speed = speed
        self.id = id
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }

    /// Located, and well enough to place: a fix vaguer than `PlaceGuess.maxAccuracy` goes by its
    /// time only, like a photo with no location.
    var hasLocation: Bool {
        latitude != nil && longitude != nil && (accuracy ?? 0) <= PlaceGuess.maxAccuracy
    }

    var fix: LocationFix? {
        guard let latitude, let longitude else { return nil }
        return LocationFix(latitude: latitude, longitude: longitude, accuracy: accuracy)
    }
}

/// One stop in a draft, before a place is chosen for it.
public struct DraftStop: Equatable {
    public enum Source: Equatable {
        /// One or more visits (merged), plus any photos taken there.
        case visit
        /// A cluster of photos taken at one place, with no visit (location off, or Core Location
        /// missed it).
        case photos
        /// A calendar event with a place, where the phone has no visit or photos. Always asked
        /// about ("Were you here?"): an event is a plan, not proof.
        case calendar
    }

    public var source: Source
    public var arrival: Date
    public var departure: Date
    public var latitude: Double
    public var longitude: Double
    /// The photos taken at this stop, oldest first.
    public var photoIds: [String]
    /// The place a calendar event at this stop's time and place names ("Dante"), or nil.
    public var eventName: String?
    /// That event's own title ("WV Holiday Bar Crawl"), or nil. It names the night only if this
    /// stop is kept: a "Were you here?" answered No doesn't title the night after the plan.
    public var eventTitle: String?
    /// Meters: how vague the stop's location is, from its photos (`PlaceGuess.center`) or its
    /// visit (`DraftVisit.accuracy`). Nil when they didn't say, and for an event.
    public var accuracy: Double? = nil
    /// The video clips taken at this stop, oldest first. They count as the stop's media (where,
    /// when, how high, and what their frames show), but they aren't photos: nothing here is ever
    /// uploaded with the night.
    public var clipIds: [String]
    /// A stay past 5 AM that was probably a late stop but could be a home
    /// (`NightDraftRules.overnight`): always asked about, and never named by its street.
    public var maybeHome = false

    public init(source: Source, arrival: Date, departure: Date, latitude: Double, longitude: Double,
                photoIds: [String] = [], eventName: String? = nil, eventTitle: String? = nil,
                accuracy: Double? = nil, clipIds: [String] = []) {
        self.accuracy = accuracy
        self.clipIds = clipIds
        self.source = source
        self.arrival = arrival
        self.departure = departure
        self.latitude = latitude
        self.longitude = longitude
        self.photoIds = photoIds
        self.eventName = eventName
        self.eventTitle = eventTitle
    }

    /// How long the phone was there (for a photo cluster, first to last photo).
    public var dwell: TimeInterval { departure.timeIntervalSince(arrival) }

    /// Everything taken at the stop, photos then clips: what Deepvision reads. Only `photoIds`
    /// goes on to the log flow.
    public var mediaIds: [String] { photoIds + clipIds }
}

/// A place a nearby-places lookup found around a stop.
public struct DraftPlaceCandidate: Equatable {
    public let name: String
    public let category: Category
    public let latitude: Double
    public let longitude: Double
    public let area: String?
    /// The kind Apple Maps gave it, when it's one the six categories don't cover ("Hotel",
    /// "Landmark": `PlaceKind`).
    public let subtype: String?
    /// Filed as a restaurant, and found when asked for a bar too (`ImportPlace.isBarToo`).
    public let isBarToo: Bool

    public init(name: String, category: Category, latitude: Double, longitude: Double, area: String? = nil,
                subtype: String? = nil, isBarToo: Bool = false) {
        self.name = name
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.area = area
        self.subtype = subtype
        self.isBarToo = isBarToo
    }
}

/// The place chosen for a stop, how far it is from where the phone was, and the other places
/// nearby for the stop's "Change" control.
public struct DraftVenueMatch: Equatable {
    public let place: DraftPlaceCandidate
    public let distance: Double
    /// Close enough to trust without asking (`NightDraftRules.strongMatchMeters`).
    public let isStrong: Bool
    /// The next best places, best first (at most `NightDraftRules.maxAlternatives`).
    public let alternatives: [DraftPlaceCandidate]
    /// How sure Deepvision is of `place`, and which hints were behind it. Nil for a match that was
    /// never guessed (a test's).
    public let verdict: DeepvisionVerdict?
    /// Friends Lore found at the stop, to offer as tags. Empty unless the app asked the server.
    public var friendTags: [Deepvision.TagSuggestion] = []
    /// The top places the stop could be, best first, `place` among them (`Deepvision.optionCount`
    /// of them at most). Shown as one-tap choices only while the pick is unsure (`unsureOptions`).
    public var topOptions: [DeepvisionOption<DraftPlaceCandidate>] = []
    /// The places among these that only the person knows, by name (`DeepvisionOption.isOnlyYours`).
    public var onlyYours: [String] = []
    /// Close enough to trust, but the next place is about as likely (`NightDraftRules.isTie`): the
    /// match isn't strong, so the person picks.
    public var isTied = false

    public init(place: DraftPlaceCandidate, distance: Double, isStrong: Bool, alternatives: [DraftPlaceCandidate],
                verdict: DeepvisionVerdict? = nil) {
        self.place = place
        self.distance = distance
        self.isStrong = isStrong
        self.alternatives = alternatives
        self.verdict = verdict
    }

    /// Deepvision isn't sure of the place (`DeepvisionVerdict.isUnsure`), and nothing else (how
    /// close it is, a place you picked here before) makes the match strong.
    public var isUnsure: Bool { !isStrong && (verdict?.isUnsure ?? false) }

    /// The one-tap choices for a stop Deepvision isn't sure of: its top options, the pick first.
    /// Empty when it's sure, and when there's nothing to choose between.
    public var unsureOptions: [DeepvisionOption<DraftPlaceCandidate>] {
        isUnsure && topOptions.count > 1 ? topOptions : []
    }
}

/// A stop with its place and whether the draft is sure of it.
public struct AssessedDraftStop: Equatable {
    public let stop: DraftStop
    public let match: DraftVenueMatch?
    /// Shown as a solid stop. Otherwise it's dashed, with "Were you here?" Yes / No.
    public let isSure: Bool
    /// A stop of a night spent only at homes: drafted as someone's place (`PrivatePlace`), with no
    /// name from the street and no map spot, and asked about.
    public let isSomeonesPlace: Bool

    public init(stop: DraftStop, match: DraftVenueMatch?, isSure: Bool, isSomeonesPlace: Bool = false) {
        self.isSomeonesPlace = isSomeonesPlace
        self.stop = stop
        self.match = match
        self.isSure = isSure
    }
}

/// The draft's verdict on a night: its stops, and whether to offer it at all.
public struct NightDraftAssessment: Equatable {
    public let stops: [AssessedDraftStop]
    /// True when at least one stop is worth drafting (`NightDraftRules.assess`). Otherwise the
    /// morning falls back to the plain "Log last night" prompt.
    public let offers: Bool

    public init(stops: [AssessedDraftStop], offers: Bool) {
        self.stops = stops
        self.offers = offers
    }
}

// MARK: - Distance

/// Meters between two coordinates (haversine on a round Earth: plenty for "same bar or not").
public func draftDistanceMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    let r = 6_371_000.0
    let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
    let dp = (lat2 - lat1) * .pi / 180
    let dl = (lon2 - lon1) * .pi / 180
    let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
    return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
}

// MARK: - The visit log

/// The phone's recent visits, kept on the phone for the morning draft. Core Location reports a
/// visit twice (on arrival, with no departure, then again on leaving), so a report for a visit
/// already in the log updates it instead of adding a second one.
public enum NightVisitLog {
    /// How long a visit is kept. Two weeks, so the places you sleep at (see
    /// `NightDraftRules.sleepPlaces`) are known even after a night or two away.
    public static let keepFor: TimeInterval = 14 * 24 * 60 * 60
    /// The most visits kept.
    public static let maxCount = 300
    /// Two reports are the same visit when they arrived within this long of each other...
    public static let sameArrivalWithin: TimeInterval = 2 * 60
    /// ...this close together.
    public static let sameVisitMeters = 100.0

    /// `log` with `visit` added, or the matching visit updated, and visits older than `keepFor`
    /// (or past `maxCount`, oldest first) dropped. Oldest first.
    public static func upsert(_ visit: DraftVisit, into log: [DraftVisit], now: Date) -> [DraftVisit] {
        var result = log
        if let i = result.firstIndex(where: { same($0, visit) }) {
            // The departure report wins; an arrival report never takes a known departure away.
            if let departure = visit.departure { result[i].departure = departure }
            // Where the phone was on arrival, not where it is when the departure is reported.
            if result[i].timeZoneId == nil { result[i].timeZoneId = visit.timeZoneId }
            // The better location of the two.
            if let accuracy = visit.accuracy, accuracy < result[i].accuracy ?? .infinity {
                result[i].latitude = visit.latitude
                result[i].longitude = visit.longitude
                result[i].accuracy = accuracy
            }
        } else {
            result.append(visit)
        }
        result = result.filter { now.timeIntervalSince($0.departure ?? $0.arrival) < keepFor }
        result.sort { $0.arrival < $1.arrival }
        if result.count > maxCount { result.removeFirst(result.count - maxCount) }
        return result
    }

    static func same(_ a: DraftVisit, _ b: DraftVisit) -> Bool {
        abs(a.arrival.timeIntervalSince(b.arrival)) <= sameArrivalWithin
            && draftDistanceMeters(a.latitude, a.longitude, b.latitude, b.longitude) <= sameVisitMeters
    }
}

// MARK: - Rules

public enum NightDraftRules {
    /// The night starts at 6 PM (the "Out last night?" reminder's start).
    public static let nightStartHour = lastNightReminderNightStartHour
    /// Visits and photos are collected from 2 PM — matching "Add past nights" (Ben's call, Dec 23).
    /// The app reads the photo library for `photoWindow`, which starts here, not for `window`.
    /// Only nights with activity at or after `nightStartHour` (6 PM) produce a morning draft.
    public static let draftWindowStartHour = 14
    /// The draft is offered until 7 PM the day after (12 hours after the night ends).
    public static let offerFor: TimeInterval = 12 * 60 * 60
    /// A visit shorter than this is noise (a red light, a pickup).
    public static let minVisitDwell: TimeInterval = 5 * 60
    /// A visit at least this long is a sure stop when its place matches (the debrief's old
    /// 25-minute rule). Shorter ones are "Were you here?".
    public static let sureDwell: TimeInterval = 25 * 60
    /// A visit within this distance of a place you sleep at is home, not a stop.
    public static let homeMeters = 150.0
    /// The hour that marks where you slept: a visit that covers 5 AM.
    public static let sleepHour = 5
    /// Back-to-back visits this close together, with no more than `mergeGap` between them, are
    /// one stop (Core Location sometimes splits a long stay).
    public static let mergeMeters = 100.0
    public static let mergeGap: TimeInterval = 30 * 60
    /// A located photo belongs to a stop within this distance...
    public static let photoMeters = 200.0
    /// ...taken while you were there, give or take this long.
    public static let photoSlack: TimeInterval = 15 * 60
    /// A photo with no location goes to the stop nearest in time, if within this long.
    public static let unlocatedPhotoReach: TimeInterval = 45 * 60
    /// Located photos with no visit cluster into a stop when they're this close together...
    public static let photoClusterMeters = 100.0
    /// ...and no more than this long apart...
    public static let photoClusterGap: TimeInterval = 45 * 60
    /// ...and there are at least this many of them.
    public static let minPhotosForPhotoStop = 3
    /// A place this close to the stop is a strong match.
    public static let strongMatchMeters = 75.0
    /// Places further than this from the stop aren't considered.
    public static let maxMatchMeters = 250.0
    /// How many other places the "Change" control offers.
    public static let maxAlternatives = 5
    /// The most photos a stop takes into the log flow (the stop photo cap).
    public static let maxPhotosPerStop = 6

    /// How many of a stop's `n` photos carry over into the log flow: at most
    /// `maxPhotosPerStop`. The card counts these, so it never promises photos New night out
    /// can't take (it said "14 photos" for 6 + 8, and 12 came through).
    public static func carriedPhotoCount(_ n: Int) -> Int { min(max(0, n), maxPhotosPerStop) }

    /// How many of a stop's `n` photos stay behind in the library (over the cap).
    public static func photosLeftInLibrary(_ n: Int) -> Int { max(0, n - maxPhotosPerStop) }

    // MARK: The night

    /// `calendar` in the time zone night `nightDate` happened in: that of the first visit logged in
    /// its window. The phone may be in another zone by morning, where 11 PM would read 8 PM and fall
    /// outside the night. `calendar` as it is when no visit says.
    public static func nightCalendar(nightDate: String, visits: [DraftVisit], calendar: Calendar) -> Calendar {
        for visit in visits.sorted(by: { $0.arrival < $1.arrival }) {
            guard let zone = visit.timeZoneId.flatMap(TimeZone.init(identifier:)) else { continue }
            var local = calendar
            local.timeZone = zone
            guard let night = window(nightDate: nightDate, calendar: local) else { continue }
            if visit.arrival < night.end, visit.departure ?? .distantFuture > night.start { return local }
        }
        return calendar
    }

    /// Night `nightDate` (yyyy-MM-dd, the evening): 6 PM that day to 7 AM the next, in
    /// `calendar`'s time zone. Nil for a date that isn't one.
    public static func window(nightDate: String, calendar: Calendar) -> DateInterval? {
        guard let day = storedDayDate(nightDate, timeZone: calendar.timeZone),
              let start = calendar.date(bySettingHour: nightStartHour, minute: 0, second: 0, of: day),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)),
              let end = calendar.date(bySettingHour: nightAfterMidnightEndHour, minute: 0, second: 0, of: nextDay),
              end > start
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// When night `nightDate`'s photos (and how the phone was moving) are read: from 2 PM that day
    /// (`draftWindowStartHour`) to the end of `window`. Nil for a date that isn't one.
    public static func photoWindow(nightDate: String, calendar: Calendar) -> DateInterval? {
        guard let night = window(nightDate: nightDate, calendar: calendar),
              let start = calendar.date(bySettingHour: draftWindowStartHour, minute: 0, second: 0, of: night.start),
              start <= night.start
        else { return nil }
        return DateInterval(start: start, end: night.end)
    }

    /// The night a morning draft at `now` is about: last night, once it's over (7 AM) and until
    /// 7 PM. Nil the rest of the time (the night isn't over yet, or it's too late in the day).
    public static func draftNight(now: Date, calendar: Calendar) -> String? {
        let current = currentNightDate(now: now, calendar: calendar)
        guard let currentDay = storedDayDate(current, timeZone: calendar.timeZone),
              let previous = calendar.date(byAdding: .day, value: -1, to: currentDay) else { return nil }
        let night = storedDayString(previous, timeZone: calendar.timeZone)
        guard let window = window(nightDate: night, calendar: calendar),
              now >= window.end, now < window.end.addingTimeInterval(offerFor) else { return nil }
        return night
    }

    /// The night the morning debrief may offer a draft for at `now`, or nil: last night
    /// (`draftNight`), when it isn't logged and the debrief hasn't already asked about it.
    /// The app then checks the phone has something to draft it from (`hasDraftMaterial`).
    public static func promptNight(now: Date, calendar: Calendar, loggedNightDates: Set<String>,
                                   debriefShownNight: String?) -> String? {
        guard let night = draftNight(now: now, calendar: calendar),
              !loggedNightDates.contains(night), debriefShownNight != night else { return nil }
        return night
    }

    /// The night "+" opens as a draft at `now`, or nil for New night out as usual: last night
    /// (`promptNight`; asked about before or not, since "+" is you asking), when New night out
    /// would open on it anyway (`defaultLogNightDate`, so not from 5 PM, when "+" is for tonight).
    /// The app then checks the phone has something to draft it from, as for "Log last night".
    public static func plusDraftNight(now: Date, calendar: Calendar, loggedNightDates: Set<String>) -> String? {
        guard let night = promptNight(now: now, calendar: calendar, loggedNightDates: loggedNightDates,
                                      debriefShownNight: nil),
              night == defaultLogNightDate(now: now, calendar: calendar, loggedNightDates: loggedNightDates)
        else { return nil }
        return night
    }

    // MARK: Home

    /// Shorter than this isn't a night's sleep.
    public static let sleepDwell: TimeInterval = 6 * 60 * 60
    /// A late stop starts at 9 PM or after, when nothing says yet where you live.
    static let lateStopStartHour = 21
    /// Leaving a late stop, the next place is reached within this long...
    static let afterLateStop: TimeInterval = 3 * 60 * 60
    /// ...and staying there this long is going to bed.
    static let morningBedDwell: TimeInterval = 3 * 60 * 60

    /// The visits that covered 5 AM (`sleepHour`), sorted into where you slept and where you were just
    /// out very late (a New Year's party until 5:30).
    struct Overnight {
        /// Where you slept. Homes: never a stop.
        var slept: [DraftVisit] = []
        /// Late stops that could still be a home. Asked about, never sure, and never named by street.
        var maybeHome: [DraftVisit] = []
    }

    /// 5 AM alone says little, so home is told by what else is known. It's where you slept when you
    /// were still there at 7 AM, or it's a place you sleep (still there at 7 on another night, or two
    /// nights of `sleepDwell`). Left between 5 and 7 it was a late stop when you live elsewhere. With
    /// no home known yet it's one only if you came after 9 PM and went straight on, and either it was
    /// too short to sleep or you went back where you'd come from. Anything else counts as home.
    static func overnight(in log: [DraftVisit], now: Date, calendar: Calendar) -> Overnight {
        struct Stay { let index: Int; let night: Date; let end: Date; let stayed: Bool; let long: Bool }
        func near(_ a: DraftVisit, _ b: DraftVisit) -> Bool {
            draftDistanceMeters(a.latitude, a.longitude, b.latitude, b.longitude) <= homeMeters
        }
        func following(_ visit: DraftVisit) -> DraftVisit? {
            log.filter { $0.arrival > visit.arrival }.min { $0.arrival < $1.arrival }
        }
        func leaving(_ visit: DraftVisit) -> Date {
            visit.departure ?? min(following(visit)?.arrival ?? now, now)
        }
        var stays: [Stay] = []
        for (i, visit) in log.enumerated() {
            let end = leaving(visit)
            guard end > visit.arrival,
                  var mark = calendar.date(bySettingHour: sleepHour, minute: 0, second: 0, of: visit.arrival)
            else { continue }
            if mark < visit.arrival {
                guard let next = calendar.date(byAdding: .day, value: 1, to: mark) else { continue }
                mark = next
            }
            guard mark <= end else { continue }
            let morning = calendar.date(bySettingHour: nightAfterMidnightEndHour, minute: 0, second: 0, of: mark) ?? mark
            stays.append(Stay(index: i, night: mark, end: end, stayed: end >= morning,
                              long: end.timeIntervalSince(visit.arrival) >= sleepDwell))
        }

        let stayed = stays.filter(\.stayed)
        // Two nights slept at one place: that's where you live.
        let regular = stays.filter { s in
            (s.stayed || s.long) && stays.contains { other in
                (other.stayed || other.long) && other.night != s.night && near(log[other.index], log[s.index])
            }
        }
        var out = Overnight()
        for s in stays {
            let visit = log[s.index]
            if s.stayed || (stayed + regular).contains(where: { near(log[$0.index], visit) }) {
                out.slept.append(visit)
                continue
            }
            let onward = following(visit).flatMap { v in
                !near(v, visit) && v.arrival.timeIntervalSince(s.end) <= afterLateStop ? v : nil
            }
            if regular.isEmpty {
                let before = log.filter { $0.arrival < visit.arrival }.max { $0.arrival < $1.arrival }
                let wentBack = onward.map { o in before.map { near($0, o) } ?? false } ?? false
                let hour = calendar.component(.hour, from: visit.arrival)
                let cameLate = hour >= lateStopStartHour || hour < sleepHour
                guard onward != nil, cameLate, !s.long || wentBack else {
                    out.slept.append(visit)
                    continue
                }
            }
            if regular.isEmpty || s.long { out.maybeHome.append(visit) }
            // The bed you got to after it is home too: it never covered 5 AM itself, so an early
            // evening there would have been a stop.
            if let onward, leaving(onward).timeIntervalSince(onward.arrival) >= morningBedDwell {
                out.slept.append(onward)
            }
        }
        return out
    }

    /// Where you slept, from the visit log (`overnight`), oldest first. A visit with no departure yet
    /// runs until `now`, or until the next one began: the phone missed its departure (it died at the
    /// bar), and the bar isn't home.
    public static func sleepPlaces(in log: [DraftVisit], now: Date, calendar: Calendar) -> [DraftVisit] {
        let slept = overnight(in: log, now: now, calendar: calendar).slept
        return log.filter { slept.contains($0) }
    }

    // MARK: Stops

    /// Whether the visit log has somewhere the phone was that night that the debrief would ask about:
    /// a long enough stay (`sureDwell`) that isn't a place you sleep at. A visit home isn't a night out.
    public static func visitedSomewhere(_ log: [DraftVisit], nightDate: String, now: Date, calendar: Calendar) -> Bool {
        nightVisits(log, nightDate: nightDate, now: now, calendar: calendar).contains { $0.dwell >= sureDwell }
    }

    /// The night's visits as stops: those that began at or after 2 PM (`draftWindowStartHour`) and
    /// extend past 6 PM (`nightStartHour`), at least `minVisitDwell` long, and not where you sleep;
    /// back-to-back visits at one place merged. Oldest first.
    public static func nightVisits(_ log: [DraftVisit], nightDate: String, now: Date,
                                   calendar: Calendar) -> [DraftStop] {
        guard let window = window(nightDate: nightDate, calendar: calendar),
              let draftStart = photoWindow(nightDate: nightDate, calendar: calendar)?.start
        else { return [] }
        let sorted = overnight(in: log, now: now, calendar: calendar)
        let homes = sorted.slept
        let kept = log.filter { v in
            // Still there at the end of the night, or no departure yet: where you slept.
            guard let departure = v.departure, departure <= window.end else { return false }
            guard v.arrival >= draftStart,
                  v.arrival < window.end, departure > window.start,
                  departure.timeIntervalSince(v.arrival) >= minVisitDwell else { return false }
            return !homes.contains { h in
                draftDistanceMeters(h.latitude, h.longitude, v.latitude, v.longitude) <= homeMeters
            }
        }
        .sorted { $0.arrival < $1.arrival }
        return merge(kept.map { v in
            var stop = DraftStop(source: .visit, arrival: v.arrival, departure: v.departure ?? v.arrival,
                                 latitude: v.latitude, longitude: v.longitude, accuracy: v.accuracy)
            stop.maybeHome = sorted.maybeHome.contains(v)
            return stop
        })
    }

    /// Back-to-back stops at one place (within `mergeMeters`, no more than `mergeGap` apart) as
    /// one: the earliest arrival, the latest departure, and the longer stay's location.
    /// `stops` oldest first.
    public static func merge(_ stops: [DraftStop]) -> [DraftStop] {
        var result: [DraftStop] = []
        for stop in stops {
            if var last = result.last,
               stop.arrival.timeIntervalSince(last.departure) <= mergeGap,
               draftDistanceMeters(last.latitude, last.longitude, stop.latitude, stop.longitude) <= mergeMeters {
                if stop.dwell > last.dwell {
                    last.latitude = stop.latitude
                    last.longitude = stop.longitude
                    last.accuracy = stop.accuracy
                }
                last.arrival = min(last.arrival, stop.arrival)
                last.departure = max(last.departure, stop.departure)
                last.maybeHome = last.maybeHome || stop.maybeHome
                last.photoIds += stop.photoIds
                last.clipIds += stop.clipIds
                result[result.count - 1] = last
            } else {
                result.append(stop)
            }
        }
        return result
    }

    /// The night's stops from its visits (`nightVisits`) and the photos taken during it:
    /// - A located photo goes to the nearest stop within `photoMeters` that it was taken at
    ///   (between arrival and departure, give or take `photoSlack`).
    /// - Located photos with no stop cluster by place and time into photo stops of their own
    ///   (at least `minPhotosForPhotoStop`).
    /// - A photo with no location goes to the stop it was taken during, or the nearest in time
    ///   within `unlocatedPhotoReach`.
    /// Photos from before 2 PM or after the night, screenshots, and ones that fit no stop are left
    /// out. So are ones taken on the way somewhere (`PhotoMotion`), unless they were taken at a
    /// visit, and ones from before 6 PM where you sleep: an afternoon at home isn't a stop.
    /// Stops oldest first.
    public static func candidateStops(visits log: [DraftVisit], photos: [DraftPhoto], nightDate: String,
                                      now: Date, calendar: Calendar) -> [DraftStop] {
        guard let window = window(nightDate: nightDate, calendar: calendar),
              let draftStart = photoWindow(nightDate: nightDate, calendar: calendar)?.start
        else { return [] }
        var stops = nightVisits(log, nightDate: nightDate, now: now, calendar: calendar)
        let nightPhotos = photos
            .filter { !$0.isScreenshot && $0.takenAt >= draftStart && $0.takenAt < window.end }
            .sorted { $0.takenAt < $1.takenAt }

        let located = nightPhotos.filter(\.hasLocation)
        let moving = PhotoMotion.unsettled(located.compactMap { p in p.fix.map { (p.takenAt, $0) } })
        let homes = sleepPlaces(in: log, now: now, calendar: calendar)
        func isAtHome(_ photo: DraftPhoto) -> Bool {
            guard let lat = photo.latitude, let lon = photo.longitude else { return false }
            return homes.contains { draftDistanceMeters($0.latitude, $0.longitude, lat, lon) <= homeMeters }
        }
        func isAfternoonAtHome(_ photo: DraftPhoto) -> Bool { photo.takenAt < window.start && isAtHome(photo) }
        var leftover: [DraftPhoto] = []
        // A clip is one of the stop's media, kept apart from its photos: it's never uploaded.
        func add(_ photo: DraftPhoto, to i: Int) {
            if photo.isVideo { stops[i].clipIds.append(photo.id) } else { stops[i].photoIds.append(photo.id) }
        }
        for (n, photo) in located.enumerated() {
            if let i = nearestStop(for: photo, in: stops) {
                add(photo, to: i)
            } else if !moving.contains(n), !isAfternoonAtHome(photo) {
                leftover.append(photo)
            } else if moving.contains(n), !isAtHome(photo),
                      let i = stops.firstIndex(where: { photo.takenAt >= $0.arrival && photo.takenAt <= $0.departure }) {
                // Taken during the stay, with a location that can't be right: the phone was there.
                add(photo, to: i)
            }
        }
        stops += photoClusters(leftover)
        stops.sort { $0.arrival < $1.arrival }
        // Afternoon-only activity (nothing at or past 6 PM): no morning draft.
        guard stops.contains(where: { $0.departure >= window.start }) else { return [] }

        for photo in nightPhotos where !photo.hasLocation {
            if let i = stopInTime(for: photo.takenAt, in: stops) { add(photo, to: i) }
        }
        // Photos went in located first, then unlocated: put each stop's back in time order.
        let order = Dictionary(nightPhotos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for i in stops.indices {
            stops[i].photoIds.sort { (order[$0] ?? 0) < (order[$1] ?? 0) }
            stops[i].clipIds.sort { (order[$0] ?? 0) < (order[$1] ?? 0) }
        }
        return stops
    }

    /// The most stops a draft looks up places for. Apple Maps slows an app that asks for many more.
    public static let maxLookups = 12
    /// How many stops the afternoon may fill a draft up to.
    public static let maxWithAfternoon = 8

    /// The stops a draft has, oldest first: every one of the night's, however long the crawl, then the
    /// latest of the afternoon's up to `limit`, so a long day out never pushes the night off its own
    /// draft.
    public static func lookupStops(_ stops: [DraftStop], nightDate: String, calendar: Calendar,
                                   limit: Int = maxWithAfternoon) -> [DraftStop] {
        guard stops.count > limit, let night = window(nightDate: nightDate, calendar: calendar) else { return stops }
        let evening = stops.filter { $0.departure >= night.start }
        let afternoon = stops.filter { $0.departure < night.start }.suffix(max(0, limit - evening.count))
        return (afternoon + evening).sorted { $0.arrival < $1.arrival }
    }

    /// Which of a draft's stops to look places up for, by index: all of them up to `limit`, else the
    /// ones you spent longest at. The rest are asked about with no place, for the person to name.
    public static func lookups(_ stops: [DraftStop], limit: Int = maxLookups) -> Set<Int> {
        guard stops.count > limit else { return Set(stops.indices) }
        let ranked = stops.indices.sorted { a, b in
            if stops[a].dwell != stops[b].dwell { return stops[a].dwell > stops[b].dwell }
            if stops[a].mediaIds.count != stops[b].mediaIds.count { return stops[a].mediaIds.count > stops[b].mediaIds.count }
            return a < b
        }
        return Set(ranked.prefix(max(0, limit)))
    }

    /// The stop a located photo was taken at: within `photoMeters`, during the stay (with
    /// `photoSlack`), nearest first.
    static func nearestStop(for photo: DraftPhoto, in stops: [DraftStop]) -> Int? {
        guard let lat = photo.latitude, let lon = photo.longitude else { return nil }
        var best: (index: Int, distance: Double)? = nil
        for (i, stop) in stops.enumerated() {
            guard photo.takenAt >= stop.arrival.addingTimeInterval(-photoSlack),
                  photo.takenAt <= stop.departure.addingTimeInterval(photoSlack) else { continue }
            let d = draftDistanceMeters(lat, lon, stop.latitude, stop.longitude)
            guard d <= photoMeters else { continue }
            if best == nil || d < best!.distance { best = (i, d) }
        }
        return best?.index
    }

    /// The stop a moment falls in (with `photoSlack`), or else the nearest in time within
    /// `unlocatedPhotoReach`.
    static func stopInTime(for time: Date, in stops: [DraftStop]) -> Int? {
        if let i = stops.firstIndex(where: {
            time >= $0.arrival.addingTimeInterval(-photoSlack) && time <= $0.departure.addingTimeInterval(photoSlack)
        }) { return i }
        var best: (index: Int, gap: TimeInterval)? = nil
        for (i, stop) in stops.enumerated() {
            let gap = time < stop.arrival ? stop.arrival.timeIntervalSince(time) : time.timeIntervalSince(stop.departure)
            guard gap <= unlocatedPhotoReach else { continue }
            if best == nil || gap < best!.gap { best = (i, gap) }
        }
        return best?.index
    }

    /// Located photos (oldest first) grouped by place and time: a photo joins the current group
    /// when it's within `photoClusterMeters` of the group's center and `photoClusterGap` of its
    /// last photo. Groups of at least `minPhotosForPhotoStop` become photo stops.
    public static func photoClusters(_ photos: [DraftPhoto]) -> [DraftStop] {
        var groups: [[DraftPhoto]] = []
        for photo in photos.sorted(by: { $0.takenAt < $1.takenAt }) {
            guard let lat = photo.latitude, let lon = photo.longitude else { continue }
            if let last = groups.last, let tail = last.last,
               photo.takenAt.timeIntervalSince(tail.takenAt) <= photoClusterGap {
                let c = center(last)
                // A vague fix from inside the room can land across the street: within its own
                // accuracy of the group, it's still the group.
                let reach = max(photoClusterMeters, min(photo.accuracy ?? 0, PlaceGuess.maxAccuracy))
                if draftDistanceMeters(c.lat, c.lon, lat, lon) <= reach {
                    groups[groups.count - 1].append(photo)
                    continue
                }
            }
            groups.append([photo])
        }
        return groups.filter { $0.count >= minPhotosForPhotoStop }.map { group in
            let c = center(group)
            return DraftStop(source: .photos, arrival: group.first!.takenAt, departure: group.last!.takenAt,
                             latitude: c.lat, longitude: c.lon, photoIds: group.filter { !$0.isVideo }.map(\.id),
                             accuracy: c.accuracy, clipIds: group.filter(\.isVideo).map(\.id))
        }
    }

    /// The photos' middle, the better fixes counting for more (`PlaceGuess.center`). Its accuracy
    /// is nil when no photo said.
    private static func center(_ photos: [DraftPhoto]) -> (lat: Double, lon: Double, accuracy: Double?) {
        let fixes = photos.compactMap(\.fix)
        guard let c = PlaceGuess.center(fixes, arrivalFirst: true) else {
            guard let first = fixes.first else { return (0, 0, nil) }
            return (first.latitude, first.longitude, nil)
        }
        return (c.latitude, c.longitude, fixes.contains { ($0.accuracy ?? -1) > 0 } ? c.accuracy : nil)
    }

    /// True when the phone has something worth drafting the night from: a visit stop long
    /// enough to be sure of (`sureDwell`), or a photo stop. Checked before the debrief opens;
    /// the places are looked up after (`assess` decides whether the draft is offered).
    public static func hasDraftMaterial(_ stops: [DraftStop]) -> Bool {
        stops.contains { $0.source == .photos || $0.source == .calendar || $0.dwell >= sureDwell }
    }

    // MARK: Calendar

    /// How close an event's place must be to a stop to be the same place.
    public static let eventMatchMeters = 250.0
    /// How far outside a stop's time an event may start or end and still be that stop.
    public static let eventSlack: TimeInterval = 45 * 60

    /// The night's calendar events that can be stops: timed (not all-day), with a place, and
    /// starting inside the night (`window`), oldest first. As in "Add past nights" (`venueHint`), a
    /// call, a trip, an appointment and someone's home ("Home", an apartment) aren't: a home on the
    /// calendar would come back as a stop with that home's map spot.
    public static func nightEvents(_ events: [ImportEvent], nightDate: String, calendar: Calendar) -> [ImportEvent] {
        guard let window = window(nightDate: nightDate, calendar: calendar) else { return [] }
        return events
            .filter { !$0.isAllDay && $0.status.counts && $0.startsAt >= window.start && $0.startsAt < window.end
                && eventPlaceName($0) != nil && placeName(inLocation: $0.location) != nil
                && !isPrivateOrTravel($0.title) && !isPrivateOrTravel($0.location) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    /// The place an event names: its location's first part ("Dante, 79 MacDougal St" → "Dante").
    /// Nil when the location is empty or only a street address (it starts with a number).
    public static func eventPlaceName(_ event: ImportEvent) -> String? {
        let first = event.location.split(separator: ",", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard !first.isEmpty, first.count <= 80, !(first.first?.isNumber ?? true) else { return nil }
        return first
    }

    /// The stops with the night's calendar events added. An event at a stop's time (and, when
    /// it has one, place) names that stop. An event with a place nowhere among the stops becomes
    /// a stop of its own (`.calendar`, always asked about). Stops come back in time order.
    public static func addingEvents(_ events: [ImportEvent], to stops: [DraftStop]) -> [DraftStop] {
        var out = stops
        for event in events {
            guard let name = eventPlaceName(event) else { continue }
            let hasSpot = event.latitude != nil && event.longitude != nil
            let match = out.indices.first { i in
                let stop = out[i]
                let overlaps = event.startsAt <= stop.departure.addingTimeInterval(eventSlack)
                    && event.endsAt >= stop.arrival.addingTimeInterval(-eventSlack)
                guard overlaps else { return false }
                guard let lat = event.latitude, let lng = event.longitude else { return true }
                return draftDistanceMeters(lat, lng, stop.latitude, stop.longitude) <= eventMatchMeters
            }
            if let i = match {
                if out[i].eventName == nil {
                    out[i].eventName = name
                    out[i].eventTitle = eventTitle([event])
                }
            } else if hasSpot, let lat = event.latitude, let lng = event.longitude {
                out.append(DraftStop(source: .calendar, arrival: event.startsAt,
                                     departure: max(event.endsAt, event.startsAt), latitude: lat, longitude: lng,
                                     eventName: name, eventTitle: eventTitle([event])))
            }
        }
        return out.sorted { $0.arrival < $1.arrival }
    }

    /// `stops` with the night's photos that have no location, and that no stop has, on the stops that
    /// come from the calendar alone, by their time (`stopInTime`). `candidateStops` places a photo
    /// before the calendar is read, so a night known only from a plan had none of its photos.
    /// They don't make the plan certain: it's still asked about.
    public static func addingUnlocatedPhotos(_ photos: [DraftPhoto], toPlansIn stops: [DraftStop], nightDate: String,
                                             calendar: Calendar) -> [DraftStop] {
        guard stops.contains(where: { $0.source == .calendar }),
              let hours = photoWindow(nightDate: nightDate, calendar: calendar) else { return stops }
        var out = stops
        let taken = Set(stops.flatMap(\.mediaIds))
        let unlocated = photos
            .filter { !$0.isScreenshot && !$0.hasLocation && $0.takenAt >= hours.start && $0.takenAt < hours.end }
            .sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
        for photo in unlocated where !taken.contains(photo.id) {
            guard let i = stopInTime(for: photo.takenAt, in: stops), stops[i].source == .calendar else { continue }
            if photo.isVideo { out[i].clipIds.append(photo.id) } else { out[i].photoIds.append(photo.id) }
        }
        return out
    }

    /// The first of these events' own titles ("Sam's birthday drinks"), trimmed, or nil. Each
    /// stop an event names carries its title (`DraftStop.eventTitle`); the night takes the first
    /// kept stop's (`NightDraftText.title(names:eventTitles:)`). The person can change it.
    public static func eventTitle(_ events: [ImportEvent]) -> String? {
        for e in events {
            let t = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return String(t.prefix(80)) }
        }
        return nil
    }

    // MARK: Places

    /// The place for `stop` from `candidates` (a nearby-places lookup around it) and your own
    /// places (`history`), within `maxMatchMeters`: the best by `PlaceGuess.rank`, which weighs
    /// distance against how vague the stop's location is, the kind of place for the hour the stop
    /// started (in `calendar`; nil: a night out in general), and places you've logged or picked
    /// here before, and `clues` like the text in the stop's photos. The place a calendar event
    /// names wins over all of them. Strong when it's within `strongMatchMeters` of a stop that isn't
    /// vaguer than `PlaceGuess.maxAccuracy`, or when you picked it from near here before. Nil when
    /// nothing is close enough.
    public static func pickVenue(for stop: DraftStop, candidates: [DraftPlaceCandidate],
                                 calendar: Calendar? = nil, history: PlaceHistory = .empty,
                                 clues: StopClues = .none) -> DraftVenueMatch? {
        let accuracy = PlaceGuess.meters(stop.accuracy)
        let fix = StopFix(latitude: stop.latitude, longitude: stop.longitude,
                          accuracy: min(accuracy, PlaceGuess.maxAccuracy))
        let hour = calendar.map { $0.component(.hour, from: stop.arrival) }
        var signals = clues
        // The phone was there: a visit, or photos. A calendar stop is only a plan.
        signals.witnessed = stop.source != .calendar
        let ranking = Deepvision.rank(candidates, at: fix, hour: hour, history: history, signals: signals,
                                      radius: maxMatchMeters, allowsOther: true)
        // An office that only its location backs is never the guess, nor an alternative.
        var scored = ranking.offered
        // The place the calendar named wins over anything nearer.
        var namedByCalendar = false
        // The very name first: "The Standard" isn't "The Standard Grill" beside it.
        if let eventKey = stop.eventName.map(placeKey), !eventKey.isEmpty,
           let i = scored.firstIndex(where: { placeKey($0.place.name) == eventKey })
               ?? scored.firstIndex(where: { samePlace(placeKey($0.place.name), eventKey) }) {
            scored.insert(scored.remove(at: i), at: 0)
            namedByCalendar = true
        }
        guard let best = scored.first else { return nil }
        let verdict = ranking.verdict(picking: best.place, namedByCalendar: namedByCalendar)
        var seen: Set<String> = [PlaceChoices.key(best.place.name)]
        var alternatives: [DraftPlaceCandidate] = []
        for s in scored.dropFirst() where alternatives.count < maxAlternatives {
            guard seen.insert(PlaceChoices.key(s.place.name)).inserted else { continue }
            alternatives.append(s.place)
        }
        let picked = history.corrections.contains {
            draftDistanceMeters($0.latitude, $0.longitude, stop.latitude, stop.longitude) <= PlaceGuess.correctionMeters
                && PlaceGuess.same(best.place, $0.place)
        }
        let isClose = best.distance <= strongMatchMeters && accuracy <= PlaceGuess.maxAccuracy
        // Deepvision's say: two hints naming the place (or a plan the phone kept) make it strong
        // from further away, and hints that name another place make it one to ask about.
        let agreed = verdict?.upgrades ?? false
        let disputed = verdict?.isDisputed ?? false
        let options = ranking.options(leading: best.place)
        // Two places about as likely as each other: close by doesn't settle it. A place you picked
        // here before does.
        let trusted = (isClose || picked || agreed) && !disputed
        let tied = trusted && !picked && isTie(verdict: verdict, options: options)
        var match = DraftVenueMatch(place: best.place, distance: best.distance, isStrong: trusted && !tied,
                                    alternatives: alternatives, verdict: verdict)
        match.isTied = tied
        match.friendTags = Deepvision.tagSuggestions(signals, place: best.place.name)
        match.topOptions = options
        match.onlyYours = ranking.onlyYours
        return match
    }

    /// Deepvision's hints for a draft stop, from what the phone read: the words in its photos,
    /// the evening's calendar, the night's photos that say how high up they were, what Lore's
    /// server said, and how the phone was moving (`motion`, which reads a visit as a stop or as
    /// passing through). Anything left out is a hint that isn't there. `calendar` is the night's.
    /// `scene` is what its photos and clips look like, `position` where it comes among the draft's
    /// stops and `earlier` what the ones before it turned out to be, `enrichments` what a
    /// `PlaceEnrichmentProvider` said about the places nearby, and `transit` whether it may have
    /// been a ride (`transitReading`).
    public static func signals(for stop: DraftStop, photoText: [[String]] = [], events: [ImportEvent] = [],
                               altitudes: [LocatedAltitude] = [], crowd: DeepvisionCrowd? = nil,
                               motion: [MotionSample] = [], companions: Int = 0, scene: StopScene? = nil,
                               position: (index: Int, count: Int) = (0, 1), earlier: [StopStay.Earlier] = [],
                               enrichments: [PlaceEnrichment] = [],
                               transit: DeepvisionTransit.Reading = .venue,
                               calendar: Calendar) -> DeepvisionSignals {
        let visit = stop.source == .visit && !motion.isEmpty
            ? VisitMotionFilter.read(arrival: stop.arrival, departure: stop.departure, samples: motion) : nil
        // A visit's two ends are real; a photo stop was at least as long as its photos span; a
        // plan is a moment.
        let measure: StopStay.Measure = stop.dwell <= 0 || stop.source == .calendar ? .moment
            : (stop.source == .visit ? .visit : .photos)
        let stay = StopStay(arrival: stop.arrival, departure: stop.departure, timeZone: calendar.timeZone,
                            measure: measure, index: position.index, count: position.count, earlier: earlier)
        return Deepvision.signals(arrival: stop.arrival, departure: stop.departure, latitude: stop.latitude,
                                  longitude: stop.longitude, timeZone: calendar.timeZone, photoIds: stop.mediaIds,
                                  photoText: photoText, events: events, crowd: crowd, altitudes: altitudes,
                                  visit: visit, companions: companions, scene: scene, stay: stay,
                                  enrichments: enrichments, transit: transit)
    }

    /// Whether a draft stop may be a moment on a ride (`DeepvisionTransit.read`): only ever a photo
    /// stop, from what its photos look like (`scene`) and how fast their own fixes say the phone
    /// was going (`speed`, the fastest). A visit is the phone's own word that it stopped, and a
    /// plan is a plan.
    public static func transitReading(for stop: DraftStop, among stops: [DraftStop], scene: StopScene?,
                                      speed: Double? = nil) -> DeepvisionTransit.Reading {
        guard stop.source == .photos else { return .venue }
        func elsewhere(_ other: DraftStop) -> Bool {
            draftDistanceMeters(stop.latitude, stop.longitude, other.latitude, other.longitude) > mergeMeters
        }
        let between = stops.contains { $0.arrival < stop.arrival && elsewhere($0) }
            && stops.contains { $0.arrival > stop.arrival && elsewhere($0) }
        return DeepvisionTransit.read(TransitEvidence(photoCount: stop.mediaIds.count, span: stop.dwell,
                                                      vehicle: scene?.vehicle, speed: speed,
                                                      planned: stop.eventName != nil, betweenPlaces: between,
                                                      venueScene: scene.map { s in
                                                          [SceneCategory.dining, .bar, .club, .hotel].map { s[$0] }.max() ?? 0
                                                      } ?? 0))
    }

    /// The question to ask Lore's server about a draft's stops (`deepvision_signals`), each under
    /// its place in `stops` ("0", "1", …). `only`: the ones to ask about (`lookups`); nil for all.
    public static func crowdQuery(for stops: [DraftStop], only: Set<Int>? = nil, calendar: Calendar) -> DeepvisionCrowdQuery {
        DeepvisionCrowdQuery(stops.enumerated().compactMap { i, stop -> DeepvisionCrowdQuery.Stop? in
            guard only?.contains(i) != false else { return nil }
            return DeepvisionCrowdQuery.Stop(key: String(i), latitude: stop.latitude, longitude: stop.longitude,
                                      arrival: stop.arrival, departure: stop.departure, calendar: calendar)
        })
    }

    /// How far around a stop to ask Apple Maps for places (`PlaceGuess.radius`): one and a half
    /// times how vague its location is (its photos' fixes, or its visit's), from 50 m, plus 30 m
    /// for the block-sized places, up to `maxMatchMeters`.
    public static func lookupRadius(for stop: DraftStop) -> Double {
        PlaceGuess.radius(accuracy: stop.accuracy, cap: maxMatchMeters)
    }

    // MARK: Confidence

    /// Whether the draft is sure of a stop. A visit: at least `sureDwell` long and a strong place
    /// match. A photo stop: a strong match (it already has `minPhotosForPhotoStop` photos).
    /// Anything else is "Were you here?".
    ///
    /// Deepvision can make a shorter visit sure (`DraftVenueMatch.verdict`): a calendar plan the
    /// phone kept (locked), or a visit the phone stayed still for (`motionSureDwell`).
    public static func isSure(_ stop: DraftStop, match: DraftVenueMatch?) -> Bool {
        guard let match, match.isStrong, !stop.maybeHome else { return false }
        return staysLongEnough(stop, match: match)
    }

    /// Deepvision is unsure, and the second of the top places is within
    /// `DeepvisionEnrichmentGate.closeMargin` of the first's share of belief.
    static func isTie<P: GuessablePlace>(verdict: DeepvisionVerdict?, options: [DeepvisionOption<P>]) -> Bool {
        guard verdict?.isUnsure == true, options.count > 1,
              let first = options[0].confidence, let second = options[1].confidence else { return false }
        return first - second < DeepvisionEnrichmentGate.closeMargin
    }

    /// The stay half of `isSure`: there long enough, or with enough photos, to count as a stop.
    private static func staysLongEnough(_ stop: DraftStop, match: DraftVenueMatch?) -> Bool {
        switch stop.source {
        case .visit:
            if stop.dwell >= sureDwell || match?.verdict?.decision == .locked { return true }
            return stop.dwell >= motionSureDwell && (match?.verdict?.fired.contains(.motion) ?? false)
        case .photos: return stop.mediaIds.count >= minPhotosForPhotoStop
        case .calendar: return false
        }
    }

    /// A visit this long is sure when Core Motion says the phone stayed still for it
    /// (`VisitMotionFilter`): standing at a bar isn't waiting at a light.
    public static let motionSureDwell: TimeInterval = 15 * 60

    /// A place name for matching: lowercased, letters and digits only, without a leading "the".
    static func placeKey(_ name: String) -> String {
        var key = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
            .trimmingCharacters(in: .whitespaces)
        if key.hasPrefix("the ") { key.removeFirst(4) }
        return key.replacingOccurrences(of: " ", with: "")
    }

    /// One name holds the other ("bar pisellino" and "pisellino"), at least 4 letters.
    static func samePlace(_ a: String, _ b: String) -> Bool {
        guard min(a.count, b.count) >= 4 else { return a == b && !a.isEmpty }
        return a.contains(b) || b.contains(a)
    }

    /// Each stop with its place and confidence, and whether the draft is offered. `matches` and
    /// `transit` line up with `stops` (nil where the lookup found nothing). Offered with:
    /// - a sure stop;
    /// - a calendar stop, asked about: the plan is worth a "Were you here?";
    /// - a stop that would be sure but for a tie (`DraftVenueMatch.isTied`): the person picks;
    /// - a night with no place or plan at any stop, and a stop there long enough that wasn't a
    ///   ride: a night at someone's place. All its stops are `isSomeonesPlace`.
    public static func assess(_ stops: [DraftStop], matches: [DraftVenueMatch?],
                              transit: [DeepvisionTransit.Reading] = []) -> NightDraftAssessment {
        func match(_ i: Int) -> DraftVenueMatch? { i < matches.count ? matches[i] : nil }
        let onlyHomes = stops.indices.allSatisfy {
            match($0) == nil && stops[$0].eventName == nil && stops[$0].source != .calendar
        } && stops.indices.contains {
            !stops[$0].maybeHome && staysLongEnough(stops[$0], match: nil) && ($0 >= transit.count || transit[$0] == .venue)
        }
        let assessed = stops.enumerated().map { i, stop -> AssessedDraftStop in
            AssessedDraftStop(stop: stop, match: match(i), isSure: isSure(stop, match: match(i)),
                              isSomeonesPlace: onlyHomes)
        }
        let offers = onlyHomes || assessed.contains {
            $0.isSure || $0.stop.source == .calendar
                || ($0.match?.isTied == true && !$0.stop.maybeHome && staysLongEnough($0.stop, match: $0.match))
        }
        return NightDraftAssessment(stops: assessed, offers: offers)
    }

    // MARK: Into the log flow

    /// Minutes since midnight of `date` in `calendar`, rounded to the nearest 5 (a timeline time:
    /// "11:00 PM", not "10:58 PM"). Wraps at midnight. The last minutes of a night round down: 7:00 AM
    /// is the next day's (`nightTimelineKey`), so 6:58 AM rounded up jumped to the top of the route.
    public static func timelineMinutes(_ date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let rounded = Int((Double(minutes) / 5).rounded()) * 5
        let nightEnd = nightAfterMidnightEndHour * 60
        if minutes < nightEnd, rounded >= nightEnd { return nightEnd - 5 }
        return rounded % (24 * 60)
    }

    /// Up to `max` of a stop's photos (oldest first), spread evenly across the stay: the first,
    /// the last and evenly between.
    public static func pickPhotos(_ ids: [String], max limit: Int = NightDraftRules.maxPhotosPerStop) -> [String] {
        guard ids.count > limit else { return ids }
        guard limit > 1 else { return limit == 1 ? [ids[0]] : [] }
        let step = Double(ids.count - 1) / Double(limit - 1)
        return (0..<limit).map { ids[Int((Double($0) * step).rounded())] }
    }
}

// MARK: - Words

/// The draft's lines, in Lore's voice. Times are on the 12-hour clock ("11 PM", "1:10 AM").
public enum NightDraftText {
    /// "11 PM", "1:10 AM", "12:05 AM": rounded to 5 minutes, like the time the stop gets on
    /// the timeline (`NightDraftRules.timelineMinutes`), so the card and the log flow agree.
    public static func time(_ date: Date, calendar: Calendar) -> String {
        let total = NightDraftRules.timelineMinutes(date, calendar: calendar)
        let hour = total / 60, minute = total % 60
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        let suffix = hour < 12 ? "AM" : "PM"
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"
        return minute == 0 ? "\(h12) \(suffix)" : "\(h12):\(mm) \(suffix)"
    }

    /// "14 photos", "1 photo", "" for none.
    public static func photoCount(_ n: Int) -> String {
        n <= 0 ? "" : (n == 1 ? "1 photo" : "\(n) photos")
    }

    /// Under a stop on New night out when some of its photos stayed behind (over the stop
    /// cap): "+2 more in your library". "" for none.
    public static func moreInLibrary(_ n: Int) -> String {
        n <= 0 ? "" : "+\(n) more in your library"
    }

    /// "Le Bain 11 PM → Pacha 1:10 AM · 12 photos". Up to three stops; more show as "+2 more".
    public static func summary(stops: [(name: String, arrival: Date)], photoCount n: Int,
                               calendar: Calendar) -> String {
        let shown = stops.prefix(3).map { "\($0.name) \(time($0.arrival, calendar: calendar))" }
        var line = shown.joined(separator: " → ")
        if stops.count > 3 { line += " +\(stops.count - 3) more" }
        let photos = photoCount(n)
        if !photos.isEmpty { line += line.isEmpty ? photos : " · \(photos)" }
        return line
    }

    /// The night's name from its kept stops, in order: the first one a calendar event named
    /// carries that event's title ("WV Holiday Bar Crawl"); otherwise the stops' names.
    public static func title(names: [String], eventTitles: [String?]) -> String {
        eventTitles.lazy.compactMap { $0 }.first ?? title(names)
    }

    /// The night's suggested name: "Le Bain", "Le Bain, then Pacha", "Le Bain, Pacha, then
    /// Gray's Papaya", "Le Bain, then Pacha and 2 more".
    public static func title(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]), then \(names[1])"
        case 3: return "\(names[0]), \(names[1]), then \(names[2])"
        default: return "\(names[0]), then \(names[1]) and \(names.count - 2) more"
        }
    }

    /// Where the draft came from, under its title: "from your phone's visits and photos".
    public static func source(fromVisits: Bool, fromPhotos: Bool, fromCalendar: Bool = false) -> String {
        var parts: [String] = []
        if fromVisits { parts.append("visits") }
        if fromPhotos { parts.append("photos") }
        if fromCalendar { parts.append("calendar") }
        switch parts.count {
        case 0: return "from your phone's visits"
        case 1 where parts[0] == "visits": return "from your phone's visits"
        case 1: return "from your \(parts[0])"
        case 2 where fromVisits: return "from your phone's \(parts[0]) and \(parts[1])"
        case 2: return "from your \(parts[0]) and \(parts[1])"
        default: return "from your phone's visits, photos and calendar"
        }
    }

    /// A line of these as drawn: the same words with no-break spaces, so at large text a wrap
    /// never splits "11 PM" or "14 photos", or starts a row with a dot or an arrow.
    /// VoiceOver still gets the plain line.
    public static func unbroken(_ line: String) -> String {
        line.replacingOccurrences(of: "([0-9]) (AM|PM|min|h|photos?)\\b", with: "$1\u{00A0}$2",
                                  options: .regularExpression)
            .replacingOccurrences(of: " ·", with: "\u{00A0}·")
            .replacingOccurrences(of: " →", with: "\u{00A0}→")
    }

    /// How long a stop lasted: "18 min", "1 h", "1 h 55 min". Under a minute is "".
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 1 else { return "" }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
