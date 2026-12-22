import Foundation

// MARK: - The Deepvision test harness: what goes in and what comes out
//
// The harness (Sources/DeepvisionHarness, docs/deepvision-harness.md) runs a folder of real night
// photos through `DeepvisionNight`. The parts of it with no device in them live here so they can be
// tested: the optional JSON fixtures that stand in for the calendar, the phone's visits and Lore's
// server (`DeepvisionFixtures`), the ground truth and its grading (`DeepvisionTruth`), and the
// report it prints and writes (`DeepvisionReport`).
//
// Every fixture is optional. A missing one means that hint is absent, exactly as when the app has
// no calendar access or the server has nothing to say.

public enum DeepvisionFixtures {
    public enum FixtureError: Error, Equatable, CustomStringConvertible {
        case badDate(String)
        case badJSON(file: String, reason: String)

        public var description: String {
            switch self {
            case .badDate(let text):
                return "can't read the time \"\(text)\" (use 2026-12-05T21:30:00-05:00, or 2026-12-05 21:30 for local time)"
            case .badJSON(let file, let reason):
                return "\(file) isn't in the expected shape: \(reason)"
            }
        }
    }

    /// The file each fixture is looked for under, in the photo folder.
    public static let calendarFile = "calendar.json"
    public static let venuesFile = "venues.json"
    public static let crowdFile = "crowd.json"
    public static let visitsFile = "visits.json"
    public static let motionFile = "motion.json"
    public static let truthFiles = ["ground-truth.json", "truth.json"]

    // MARK: Times

    /// A time in a fixture: with its offset ("2026-12-05T21:30:00-05:00", "…Z"), or local to
    /// `timeZone` ("2026-12-05T21:30:00", "2026-12-05 21:30").
    public static func date(_ text: String, timeZone: TimeZone) throws -> Date {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = options
            if let date = iso.date(from: trimmed) { return date }
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.calendar = storedDayCalendar(timeZone: timeZone)
        local.timeZone = timeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            local.dateFormat = format
            if let date = local.date(from: trimmed) { return date }
        }
        throw FixtureError.badDate(text)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data, file: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw FixtureError.badJSON(file: file, reason: describe(error))
        } catch {
            throw FixtureError.badJSON(file: file, reason: "not JSON")
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
            return keys.isEmpty ? "the top level" : keys.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context): return "\"\(key.stringValue)\" is missing at \(path(context))"
        case .typeMismatch(_, let context), .valueNotFound(_, let context): return "wrong kind of value at \(path(context))"
        case .dataCorrupted(let context): return context.codingPath.isEmpty ? "not JSON" : "bad value at \(path(context))"
        @unknown default: return "unreadable"
        }
    }

    // MARK: calendar.json

    private struct Event: Decodable {
        let title: String?
        let start: String
        let end: String?
        let location: String?
        let notes: String?
        let latitude: Double?
        let longitude: Double?
        let allDay: Bool?
        let cancelled: Bool?
        let declined: Bool?
    }

    /// `[{"title": "Dinner at Dante", "start": "…", "end": "…", "location": "Dante, 79-81 MacDougal St",
    ///    "notes": "…", "latitude": 40.7288, "longitude": -74.0016}]`. Only `start` is required; an
    /// event with no `end` lasts two hours.
    public static func events(_ data: Data, timeZone: TimeZone) throws -> [ImportEvent] {
        try decode([Event].self, data, file: calendarFile).enumerated().map { i, e in
            let starts = try date(e.start, timeZone: timeZone)
            let ends = try e.end.map { try date($0, timeZone: timeZone) } ?? starts.addingTimeInterval(2 * 60 * 60)
            return ImportEvent(id: "fixture-\(i)", title: e.title ?? "", startsAt: starts, endsAt: ends,
                               isAllDay: e.allDay ?? false, location: e.location ?? "", latitude: e.latitude,
                               longitude: e.longitude, notes: e.notes,
                               status: CalendarEventStatus(isCancelled: e.cancelled ?? false, isDeclined: e.declined ?? false))
        }
    }

    // MARK: venues.json

    /// `[{"name": "Dante", "category": "Drinks", "latitude": 40.7288, "longitude": -74.0016,
    ///    "address": "79-81 MacDougal St, New York"}]`: the places nearby, standing in for Apple Maps.
    public static func venues(_ data: Data) throws -> [DeepvisionVenue] {
        try decode([DeepvisionVenue].self, data, file: venuesFile)
    }

    /// The candidates for a stop from a venues fixture, as the app's two lookups would return
    /// them: the places within `radius` of the stop, and the ones its event names.
    public static func candidates(for stop: DeepvisionNight.Stop, in venues: [DeepvisionVenue],
                                  radius: Double) -> [DeepvisionVenue] {
        venues.filter { v in
            if let hint = stop.placeHint, placeNamesMatch(hint, v.name) { return true }
            guard let lat = stop.latitude, let lon = stop.longitude else { return false }
            return distanceMeters(lat, lon, v.latitude, v.longitude) <= radius
        }
    }

    // MARK: crowd.json

    /// What Lore's server would say around one spot.
    public struct CrowdArea: Equatable, Sendable {
        public let latitude: Double
        public let longitude: Double
        /// Meters around the spot this answer is for.
        public let radius: Double
        public let crowd: DeepvisionCrowd
    }

    private struct Area: Decodable {
        let latitude: Double
        let longitude: Double
        let radius: Double?
        let crowd: DeepvisionCrowd

        enum CodingKeys: String, CodingKey { case latitude, longitude, radius }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            latitude = try c.decode(Double.self, forKey: .latitude)
            longitude = try c.decode(Double.self, forKey: .longitude)
            radius = try c.decodeIfPresent(Double.self, forKey: .radius)
            crowd = try DeepvisionCrowd(from: decoder)
        }
    }

    /// A stop is answered by a fixture area this close, unless the area says its own radius.
    public static let crowdAreaMeters = 150.0

    /// `[{"latitude": 40.7288, "longitude": -74.0016,
    ///    "crowd": [{"name": "Dante", "category": "Drinks", "latitude": 40.729, "longitude": -74.002, "strength": 3, "friends": 1}],
    ///    "friends": [{"user_id": "u1", "username": "mia", "display_name": "Mia", "at_venue": true}],
    ///    "venue": {"name": "Dante", "people": 2, "confident": true, "weight": 4}}]`
    /// Each entry is one stop's answer from `deepvision_signals`, plus the spot it's for.
    public static func crowd(_ data: Data) throws -> [CrowdArea] {
        try decode([Area].self, data, file: crowdFile).map {
            CrowdArea(latitude: $0.latitude, longitude: $0.longitude, radius: $0.radius ?? crowdAreaMeters, crowd: $0.crowd)
        }
    }

    /// The fixture's answer for a stop: the nearest area it falls in. Nil: the server said nothing.
    public static func crowd(for stop: DeepvisionNight.Stop, in areas: [CrowdArea]) -> DeepvisionCrowd? {
        guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
        return areas
            .map { (area: $0, meters: distanceMeters(lat, lon, $0.latitude, $0.longitude)) }
            .filter { $0.meters <= $0.area.radius }
            .min { $0.meters < $1.meters }?.area.crowd
    }

    // MARK: visits.json and motion.json

    private struct Visit: Decodable {
        let arrival: String
        let departure: String?
        let latitude: Double
        let longitude: Double
        let accuracy: Double?
    }

    /// `[{"arrival": "…", "departure": "…", "latitude": 40.7288, "longitude": -74.0016, "accuracy": 20}]`:
    /// the phone's visits (CLVisit).
    public static func visits(_ data: Data, timeZone: TimeZone) throws -> [DraftVisit] {
        try decode([Visit].self, data, file: visitsFile).map { v in
            DraftVisit(arrival: try date(v.arrival, timeZone: timeZone),
                       departure: try v.departure.map { try date($0, timeZone: timeZone) },
                       latitude: v.latitude, longitude: v.longitude, accuracy: v.accuracy)
        }
    }

    private struct Motion: Decodable {
        let at: String
        let kind: String
        let confidence: String?
    }

    /// `[{"at": "…", "kind": "stationary", "confidence": "high"}]`: how the phone was moving from
    /// each time until the next (Core Motion). Kinds: stationary, walking, running, cycling,
    /// automotive, unknown.
    public static func motion(_ data: Data, timeZone: TimeZone) throws -> [MotionSample] {
        try decode([Motion].self, data, file: motionFile).map { m in
            let kind: MotionSample.Kind
            switch m.kind.lowercased() {
            case "stationary", "still": kind = .stationary
            case "walking", "walk": kind = .walking
            case "running", "run": kind = .running
            case "cycling", "bike": kind = .cycling
            case "automotive", "driving", "car", "train": kind = .automotive
            default: kind = .unknown
            }
            let confidence: MotionSample.Confidence
            switch (m.confidence ?? "high").lowercased() {
            case "low": confidence = .low
            case "medium": confidence = .medium
            default: confidence = .high
            }
            return MotionSample(startsAt: try date(m.at, timeZone: timeZone), kind: kind, confidence: confidence)
        }
    }
}

// MARK: - Ground truth

/// Where a stop really was, to grade a run against.
public struct DeepvisionTruth: Equatable, Sendable {
    public let venue: String
    /// About when, to line it up with a stop. Nil: the truths are in the order of the stops.
    public let time: Date?

    public init(venue: String, time: Date? = nil) {
        self.venue = venue
        self.time = time
    }

    private struct Entry: Decodable {
        let venue: String
        let time: String?
    }
    private struct Wrapped: Decodable { let stops: [Either] }
    private enum Either: Decodable {
        case name(String), entry(Entry)

        init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self = .name(name)
            } else {
                self = .entry(try Entry(from: decoder))
            }
        }
    }

    /// `["Dante", "Attaboy"]` (in the order of the night), or
    /// `[{"venue": "Dante", "time": "2026-12-05T21:30:00-05:00"}]`, or either under `{"stops": […]}`.
    public static func parse(_ data: Data, timeZone: TimeZone) throws -> [DeepvisionTruth] {
        let entries: [Either]
        if let list = try? JSONDecoder().decode([Either].self, from: data) {
            entries = list
        } else if let wrapped = try? JSONDecoder().decode(Wrapped.self, from: data) {
            entries = wrapped.stops
        } else {
            throw DeepvisionFixtures.FixtureError.badJSON(
                file: DeepvisionFixtures.truthFiles[0],
                reason: "expected a list of venue names, or of {\"venue\": …, \"time\": …}")
        }
        return try entries.map {
            switch $0 {
            case .name(let name): return DeepvisionTruth(venue: name)
            case .entry(let e):
                return DeepvisionTruth(venue: e.venue, time: try e.time.map { try DeepvisionFixtures.date($0, timeZone: timeZone) })
            }
        }
    }

    /// A truth with a time belongs to a stop it falls in, give or take this long, or else the
    /// nearest one within `reach`.
    static let slack: TimeInterval = 30 * 60
    static let reach: TimeInterval = 90 * 60

    /// For each truth, the stop it's about (an index into `stops`), or nil when no stop was found
    /// for it. With a time on every truth they line up by time, each stop used once; otherwise by
    /// order.
    static func assign(_ truths: [DeepvisionTruth], to stops: [(arrival: Date, departure: Date)]) -> [Int?] {
        guard !truths.isEmpty, truths.allSatisfy({ $0.time != nil }) else {
            return truths.indices.map { $0 < stops.count ? $0 : nil }
        }
        var taken = Set<Int>()
        return truths.map { truth in
            guard let time = truth.time else { return nil }
            func gap(_ i: Int) -> TimeInterval {
                if time < stops[i].arrival { return stops[i].arrival.timeIntervalSince(time) }
                return time > stops[i].departure ? time.timeIntervalSince(stops[i].departure) : 0
            }
            let free = stops.indices.filter { !taken.contains($0) }
            guard let best = free.min(by: { gap($0) < gap($1) }), gap(best) <= reach else { return nil }
            taken.insert(best)
            return best
        }
    }
}

// MARK: - The report

/// What a harness run found: the stops in order, why, how long it took, and how it did against
/// the ground truth.
public struct DeepvisionReport: Codable, Equatable {
    public struct StopLine: Codable, Equatable {
        public let number: Int
        /// Nil when nothing nearby fit.
        public let venue: String?
        public let address: String?
        public let category: String?
        public let startsAt: Date
        public let endsAt: Date
        /// "9:30 PM – 10:45 PM", in the stop's own time zone.
        public let timeRange: String
        /// 0 to 1.
        public let confidence: Double
        /// locked, confident, likely or ask.
        public let decision: String
        /// The hints behind the pick, as `DeepvisionSignal` names ("gps", "ocr", "calendar", …).
        public let signals: [String]
        /// The hints that name a different place.
        public let conflicts: [String]
        public let photoCount: Int
        /// Words were read in the stop's photos, whether or not they named the place.
        public let textFound: Bool
        /// People in at least two of the stop's photos.
        public let companions: Int
        public let alternatives: [String]
        /// "@mia (likely)".
        public let friendTags: [String]
        /// The top places the stop could be, best first, the pick among them. Always listed, sure or
        /// not, so a run can be graded on them.
        public let topOptions: [OptionLine]
        /// The pick isn't locked or confident (or there is none): the top options are what the app
        /// offers as one-tap choices.
        public let unsure: Bool
        /// A daytime stop from the morning after the night: part of the night, marked "next day".
        public let nextDay: Bool
        /// The stop's photos and clips, by file name, in the order they were taken.
        public let media: [String]
        /// The ground truth for this stop, when there is one.
        public var truth: String?
        public var correct: Bool?
        /// Where the truth is among `topOptions` (1 is the pick). Nil when it isn't there.
        public var truthRank: Int?
        /// What the stop's photos and clips look like: "Dining 82%, Bar 40%". Nil when they weren't
        /// looked at, or show nothing in particular.
        public var scene: String?
        /// The kind of scene they clearly are ("dining", "bar", "club", "hotel", "landmark"), if any.
        public var sceneKind: String?
        /// How long the stay is known to have been, in minutes. Nil for a moment (one photo).
        public var dwellMinutes: Int?
        /// How that's known: "visit" (the phone's own), "photos" (at least this long) or "moment".
        public var dwellFrom: String?
        /// The stop may have been a moment on a ride: kept, and asked about.
        public var transitDoubt: Bool?
        /// Meters: how vague the stop's location is (the median of its photos' fixes). Nil when
        /// they didn't say.
        public var accuracyMeters: Int?
        /// Meters: how far around the stop places were looked for (`photoStopRadius`).
        public var lookupRadiusMeters: Int?
        /// How many places the lookup returned.
        public var candidateCount: Int?
        /// The lines read in the stop's photos and clips, each once, in the order read (the first
        /// `maxTextLines`). On the Mac only: the app never keeps, logs or sends a photo's words.
        public var textRead: [String]?
        /// The words among them that could tell a place apart (`PlaceText.tellingWords`): no
        /// "bar", "menu", "exit" or "nyc".
        public var textWords: [String]?
        /// The kinds of place the words speak of (`PlaceTextKind`): "pizza", "ramen". Nil for none.
        public var textKinds: [String]? = nil
        /// The places nearby those words name, surest first. Empty or nil: none.
        public var textMatches: [TextMatchLine]?
        /// The photos were read a second time, closer, because the first guess was unsure.
        public var closerRead: Bool?
    }

    /// A place the words in a stop's photos name.
    public struct TextMatchLine: Codable, Equatable {
        public let name: String
        /// 0 to 1: how sure the match is (`PlaceText.Match.strength`).
        public let strength: Double
        /// "wholeName", "handle", "partOfName", "leadWord" or "mentioned".
        public let kind: String
        /// The line that says it, as read. Nil when the name ran over several.
        public let line: String?
        /// The place is the stop's pick.
        public let isPick: Bool
    }

    /// The most lines of a stop's photos a report lists.
    public static let maxTextLines = 40

    /// One of a stop's top options.
    public struct OptionLine: Codable, Equatable {
        public let rank: Int
        public let name: String
        /// "Dinner", "Drinks": Lore's category.
        public let category: String?
        /// "Hotel", "Landmark", "Place of worship", when the place is one.
        public let kind: String?
        public let address: String?
        /// Meters from the stop, rounded.
        public let distanceMeters: Int?
        /// The scorer's score (a log likelihood: higher is likelier).
        public let score: Double?
        /// 0 to 1: its share of belief.
        public let confidence: Double?
    }

    /// One photo or clip of the folder, and what became of it.
    public struct MediaLine: Codable, Equatable {
        public let file: String
        /// "photo", "video" or "other".
        public let kind: String
        public let takenAt: Date?
        /// "Sun Dec 6, 12:15 PM", where it was taken.
        public let localTime: String?
        /// Taken outside the night's hours (2 PM to 7 AM).
        public let daytime: Bool
        /// "stop" (one of a stop's own), "merged" (went with a stop it didn't make) or "dropped".
        public let outcome: String
        /// Why it was merged or dropped: "moving", "in transit", "too vague a location", "daytime",
        /// "no location", "unreadable", "skipped file type", "same place as another stop",
        /// "Live Photo clip".
        public let reason: String?
        /// The number of the stop it's part of.
        public let stop: Int?
        public let note: String?
        /// What the picture looks like: "Bar 66%, Dining 26%". Nil when it wasn't looked at.
        public var scene: String?
        /// For a clip or a Live Photo: how many of its frames were looked at.
        public var frames: Int?
        /// The Live Photo's own clip, by file name, when its frames were read with the photo.
        public var livePhotoClip: String?
    }

    /// What the harness knows about one file, for `MediaLine`.
    public struct Media: Equatable {
        public let file: String
        public let isVideo: Bool
        /// False for a file that's neither a photo nor a video.
        public let isMedia: Bool
        public let takenAt: Date?
        public let timeZone: TimeZone?
        public let outcome: PhotoOutcome
        /// What the picture (or the clip's frames) looks like. Nil when it wasn't looked at.
        public var scene: PhotoScene?
        /// How many frames of a clip or a Live Photo were looked at.
        public var frames: Int
        /// The Live Photo's own clip, by file name.
        public var livePhotoClip: String?

        public init(file: String, isVideo: Bool = false, isMedia: Bool = true, takenAt: Date? = nil,
                    timeZone: TimeZone? = nil, outcome: PhotoOutcome, scene: PhotoScene? = nil, frames: Int = 0,
                    livePhotoClip: String? = nil) {
            self.file = file
            self.isVideo = isVideo
            self.isMedia = isMedia
            self.takenAt = takenAt
            self.timeZone = timeZone
            self.outcome = outcome
            self.scene = scene
            self.frames = frames
            self.livePhotoClip = livePhotoClip
        }
    }

    /// Whether the scene hint ran, and on how much.
    public struct SceneStatus: Codable, Equatable {
        /// "on", "off" (turned off with --no-scene) or "unavailable" (Vision couldn't classify here).
        public var state: String
        /// Photos looked at.
        public var photos: Int
        /// Clips and Live Photos whose frames were looked at, and how many frames in all.
        public var clips: Int
        public var frames: Int
        /// Stops with a scene to go on, and stops where it backed the pick.
        public var stopsWithScene: Int
        public var stopsBacked: Int
        /// Why it's unavailable, when it is.
        public var note: String?

        public init(state: String = "off", photos: Int = 0, clips: Int = 0, frames: Int = 0, stopsWithScene: Int = 0,
                    stopsBacked: Int = 0, note: String? = nil) {
            self.state = state
            self.photos = photos
            self.clips = clips
            self.frames = frames
            self.stopsWithScene = stopsWithScene
            self.stopsBacked = stopsBacked
            self.note = note
        }

        /// "Scene: on. 9 photos and 6 frames from 2 clips looked at; 3 of 4 stops had a scene, and
        /// it backed the pick at 2."
        public var line: String {
            switch state {
            case "on":
                var looked = photos == 1 ? "1 photo" : "\(photos) photos"
                if frames > 0 {
                    looked += " and " + (frames == 1 ? "1 frame" : "\(frames) frames") + " from "
                        + (clips == 1 ? "1 clip" : "\(clips) clips")
                }
                return "Scene: on. \(looked) looked at; \(stopsWithScene) "
                    + (stopsWithScene == 1 ? "stop" : "stops") + " had a scene to go on, and it backed the pick at "
                    + "\(stopsBacked)."
            case "unavailable": return "Scene: unavailable" + (note.map { " (\($0))" } ?? "") + ". The scene hint is absent."
            default: return "Scene: off. The scene hint is absent."
            }
        }
    }

    public struct Accuracy: Codable, Equatable {
        public let correct: Int
        public let total: Int
        /// `correct / total`: the share of true stops whose first guess was right.
        public let top1: Double
        /// True stops whose place was among the stop's top options.
        public let correctInTop3: Int
        public let top3: Double
        /// True stops no stop was found for.
        public let notFound: [String]
    }

    public struct Latency: Codable, Equatable {
        /// Reading when and where each photo was taken.
        public var metadataSeconds: Double
        /// Sharpness, reading words and grouping faces (Vision).
        public var visionSeconds: Double
        /// Looking up the places nearby.
        public var lookupSeconds: Double
        /// Deepvision itself: stops, hints and the scorer.
        public var fusionSeconds: Double
        public var totalSeconds: Double

        public init(metadataSeconds: Double = 0, visionSeconds: Double = 0, lookupSeconds: Double = 0,
                    fusionSeconds: Double = 0, totalSeconds: Double = 0) {
            self.metadataSeconds = metadataSeconds
            self.visionSeconds = visionSeconds
            self.lookupSeconds = lookupSeconds
            self.fusionSeconds = fusionSeconds
            self.totalSeconds = totalSeconds
        }
    }

    /// Photos and clips with a time and a place: what went into the night.
    public var photoCount: Int
    /// How many of those were video clips.
    public var videoCount: Int
    public var stops: [StopLine]
    /// Every file in the folder and what became of it: nothing is left out without a reason.
    public var media: [MediaLine]
    /// Nil without ground truth.
    public var accuracy: Accuracy?
    public var latency: Latency
    /// What was missing or couldn't run ("No calendar fixture", "Face grouping unavailable").
    public var notes: [String]
    /// Whether the scene hint ran. Nil in a report made before there was one.
    public var scene: SceneStatus?

    // MARK: Building

    /// The report for a night's resolved stops. `textFound` are the ids of stops whose photos had
    /// words in them.
    public init(_ resolved: [DeepvisionNight.Resolved], photoCount: Int, truth: [DeepvisionTruth]? = nil,
                latency: Latency = Latency(), notes: [String] = [], media: [Media] = [],
                scene: SceneStatus? = nil) {
        self.photoCount = photoCount
        self.latency = latency
        self.notes = notes
        self.scene = scene
        func rounded(_ value: Double?, to places: Double) -> Double? { value.map { ($0 * places).rounded() / places } }
        stops = resolved.enumerated().map { i, r in
            StopLine(number: i + 1, venue: r.venue?.name, address: r.venue?.address ?? r.venue?.area,
                     category: r.venue?.category, startsAt: r.stop.arrival, endsAt: r.stop.departure,
                     timeRange: Self.timeRange(r.stop.arrival, r.stop.departure, timeZone: r.stop.timeZone),
                     confidence: (r.verdict.confidence * 1000).rounded() / 1000, decision: r.verdict.decision.rawValue,
                     signals: r.verdict.fired.map(\.rawValue), conflicts: r.verdict.conflicts.map(\.rawValue),
                     photoCount: r.stop.photoIds.count, textFound: r.signals.photoText.contains { !$0.isEmpty },
                     companions: r.signals.companions, alternatives: r.alternatives.map(\.name),
                     friendTags: r.friendTags.map { "@\($0.friend.username)" + ($0.isLikely ? " (likely)" : "") },
                     topOptions: r.topOptions.enumerated().map { rank, o in
                         OptionLine(rank: rank + 1, name: o.venue.name, category: o.venue.category,
                                    kind: PrivatePlace.isPrivate(subtype: o.venue.kind) ? PrivatePlace.subtype
                                        : PlaceKind.read(name: o.venue.name,
                                                         category: Category(rawValue: o.venue.category ?? "") ?? .other,
                                                         subtype: o.venue.kind).label,
                                    address: o.venue.address ?? o.venue.area,
                                    distanceMeters: o.distance.map { Int($0.rounded()) },
                                    score: rounded(o.score, to: 100), confidence: rounded(o.confidence, to: 1000))
                     },
                     unsure: r.isUnsure, nextDay: r.stop.isNextDay, media: r.stop.photoIds,
                     scene: r.signals.scene?.summary, sceneKind: r.signals.scene?.dominant?.rawValue,
                     dwellMinutes: r.signals.stay.flatMap { $0.measure == .moment ? nil : Int(($0.dwell / 60).rounded()) },
                     dwellFrom: r.signals.stay?.measure.rawValue,
                     transitDoubt: r.verdict.transitDoubt ? true : nil,
                     accuracyMeters: r.stop.accuracy.flatMap { $0 > 0 && $0.isFinite ? Int($0.rounded()) : nil },
                     lookupRadiusMeters: r.lookupRadius.map { Int($0.rounded()) },
                     candidateCount: r.candidateCount,
                     textRead: Self.textRead(r.signals.photoText),
                     textWords: Self.textRead(r.signals.photoText).map { _ in PlaceText.tellingWords(in: r.signals.photoText) },
                     textMatches: r.textMatches.isEmpty ? nil : r.textMatches.map {
                         TextMatchLine(name: $0.name, strength: $0.strength, kind: $0.kind.rawValue, line: $0.line,
                                       isPick: $0.name == r.venue?.name)
                     },
                     closerRead: r.readCloser ? true : nil)
        }
        if self.scene != nil {
            self.scene?.stopsWithScene = resolved.filter { $0.signals.scene != nil }.count
            self.scene?.stopsBacked = resolved.filter { $0.verdict.fired.contains(.scene) }.count
        }
        let numbers = Dictionary(resolved.enumerated().map { ($1.stop.id, $0 + 1) }, uniquingKeysWith: { first, _ in first })
        for i in stops.indices {
            let kinds = PlaceTextKind.read(resolved[i].signals.photoText).keys.map(\.rawValue).sorted()
            if !kinds.isEmpty { stops[i].textKinds = kinds }
        }
        self.media = media.map { m in
            MediaLine(file: m.file, kind: !m.isMedia ? "other" : (m.isVideo ? "video" : "photo"), takenAt: m.takenAt,
                      localTime: m.takenAt.map { Self.dayAndTime($0, timeZone: m.timeZone ?? .current) },
                      daytime: m.outcome.isDaytime, outcome: m.outcome.fate.rawValue, reason: m.outcome.reason?.label,
                      stop: m.outcome.stopId.flatMap { numbers[$0] }, note: m.outcome.note,
                      scene: m.scene.flatMap { StopScene(scores: $0.scores).summary },
                      frames: m.frames > 0 ? m.frames : nil, livePhotoClip: m.livePhotoClip)
        }
        videoCount = media.filter { $0.isVideo && $0.takenAt != nil && $0.outcome.reason != .noLocation
            && $0.outcome.reason != .unreadable && $0.outcome.reason != .livePhoto }.count
        if let truth, !truth.isEmpty { grade(truth) }
    }

    /// The lines of a stop's photos, each once, without the blank ones. Nil when there are none.
    static func textRead(_ photoText: [[String]]) -> [String]? {
        var seen = Set<String>()
        let lines = photoText.flatMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        return lines.isEmpty ? nil : Array(lines.prefix(maxTextLines))
    }

    private mutating func grade(_ truth: [DeepvisionTruth]) {
        let found = DeepvisionTruth.assign(truth, to: stops.map { ($0.startsAt, $0.endsAt) })
        var correct = 0, inTop = 0
        var notFound: [String] = []
        for (t, index) in zip(truth, found) {
            guard let index else {
                notFound.append(t.venue)
                continue
            }
            let right = stops[index].venue.map { PlaceGuess.sameName($0, t.venue) } ?? false
            stops[index].truth = t.venue
            stops[index].correct = right
            stops[index].truthRank = right ? 1
                : stops[index].topOptions.first { PlaceGuess.sameName($0.name, t.venue) }?.rank
            if right { correct += 1 }
            if stops[index].truthRank != nil { inTop += 1 }
        }
        accuracy = Accuracy(correct: correct, total: truth.count, top1: Double(correct) / Double(truth.count),
                            correctInTop3: inTop, top3: Double(inTop) / Double(truth.count), notFound: notFound)
    }

    // MARK: Printing

    /// The hints a report names for every stop, fired or not.
    public static let shownSignals: [DeepvisionSignal] = [.gps, .ocr, .calendar, .crowd, .colocation, .motion, .altitude,
                                                          .scene, .sequence, .hours]

    /// "9:30 PM – 10:45 PM", or "9:30 PM" for a stop with one moment.
    static func timeRange(_ from: Date, _ to: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = storedDayCalendar(timeZone: timeZone)
        f.timeZone = timeZone
        f.dateFormat = "h:mm a"
        let start = f.string(from: from), end = f.string(from: to)
        return start == end ? start : "\(start) – \(end)"
    }

    /// "Sun Dec 6, 12:15 PM".
    static func dayAndTime(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = storedDayCalendar(timeZone: timeZone)
        f.timeZone = timeZone
        f.dateFormat = "EEE MMM d, h:mm a"
        return f.string(from: date)
    }

    /// "1. Dante · Drinks · 79-81 MacDougal St, New York · 12 m · 62%"
    static func optionText(_ o: OptionLine) -> String {
        var parts = [o.name]
        if let kind = o.kind ?? o.category { parts.append(kind) }
        if let address = o.address, !address.isEmpty { parts.append(address) }
        if let meters = o.distanceMeters { parts.append("\(meters) m") }
        if let confidence = o.confidence { parts.append(percent(confidence)) }
        return "\(o.rank). " + parts.joined(separator: " · ")
    }

    /// The most lines and words of a stop's photos the printed report shows. The JSON has more.
    static let shownTextLines = 12

    /// "whole name", for `PlaceText.MatchKind`.
    static func matchLabel(_ kind: String) -> String {
        switch PlaceText.MatchKind(rawValue: kind) {
        case .wholeName: return "whole name"
        case .handle: return "handle or web address"
        case .partOfName: return "part of the name"
        case .leadWord: return "first word of the name"
        case .mentioned: return "mentioned in a line"
        case nil: return kind
        }
    }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
    static func seconds(_ s: Double) -> String { String(format: "%.2f s", s) }

    /// The report as plain text, for a terminal.
    public func text() -> String {
        var lines: [String] = []
        let stopsLabel = stops.count == 1 ? "1 stop" : "\(stops.count) stops"
        var photosLabel = photoCount == 1 ? "1 photo" : "\(photoCount) photos"
        if videoCount > 0 {
            let stills = photoCount - videoCount
            photosLabel = (stills == 1 ? "1 photo" : "\(stills) photos") + " and "
                + (videoCount == 1 ? "1 video" : "\(videoCount) videos")
        }
        lines.append("Deepvision: \(stopsLabel) from \(photosLabel) in \(Self.seconds(latency.totalSeconds))")
        lines.append("")
        if stops.isEmpty { lines += ["No stops found.", ""] }
        for s in stops {
            lines.append("\(s.number). \(s.venue ?? "Unknown place")"
                         + ((s.topOptions.first { $0.rank == 1 && $0.name == s.venue }?.kind ?? s.category).map { " (\($0))" } ?? "")
                         + (s.nextDay ? " · NEXT DAY (daytime)" : ""))
            if let address = s.address, !address.isEmpty { lines.append("   \(address)") }
            let photos = s.photoCount == 1 ? "1 photo" : "\(s.photoCount) photos"
            lines.append("   \(s.timeRange) · confidence \(Self.percent(s.confidence)) (\(s.decision)) · \(photos)")
            let marks = Self.shownSignals.map { signal -> String in
                var mark = s.signals.contains(signal.rawValue) ? "yes" : "no"
                if s.conflicts.contains(signal.rawValue) { mark = "disagrees" }
                if signal == .ocr, mark == "no", s.textFound { mark = "text found, no match" }
                if signal == .scene, mark == "no", s.scene != nil { mark = "seen, no match" }
                return "\(signal.label): \(mark)"
            }
            lines.append("   Signals: " + marks.joined(separator: " · "))
            var looks: [String] = []
            if let scene = s.scene { looks.append("Scene: \(scene)") }
            if let minutes = s.dwellMinutes, let from = s.dwellFrom {
                looks.append("Stay: " + (from == "photos" ? "at least " : "") + "\(minutes) min (\(from))")
            }
            if !looks.isEmpty { lines.append("   " + looks.joined(separator: " · ")) }
            if s.transitDoubt == true {
                lines.append("   May have been taken on a ride: kept, and asked about.")
            }
            var placed: [String] = []
            if let meters = s.accuracyMeters { placed.append("accurate to \(meters) m") }
            if let radius = s.lookupRadiusMeters, let count = s.candidateCount {
                placed.append("looked \(radius) m around: \(count) " + (count == 1 ? "place" : "places"))
            }
            if !placed.isEmpty { lines.append("   Location: " + placed.joined(separator: " · ")) }
            if let read = s.textRead {
                let shown = read.prefix(Self.shownTextLines).map { "\"\($0)\"" }.joined(separator: ", ")
                let more = read.count - min(read.count, Self.shownTextLines)
                lines.append("   Words read" + (s.closerRead == true ? " (with a closer read)" : "") + ": " + shown
                             + (more > 0 ? ", and \(more) more" : ""))
                let telling = s.textWords ?? []
                lines.append("   Telling words: " + (telling.isEmpty ? "none (only what any sign says)"
                                                     : telling.prefix(Self.shownTextLines).joined(separator: ", ")))
                if let kinds = s.textKinds { lines.append("   Words about the kind of place: " + kinds.joined(separator: ", ")) }
            } else if s.closerRead == true {
                lines.append("   Words read: none, even with a closer read")
            }
            for match in s.textMatches ?? [] {
                lines.append("   Sign match: \(match.name) (\(Self.matchLabel(match.kind)), \(Self.percent(match.strength))"
                             + (match.line.map { ", \"\($0)\"" } ?? "") + ")" + (match.isPick ? "" : ": not the pick"))
            }
            if !s.topOptions.isEmpty {
                let count = s.topOptions.count
                if count == 1 {
                    lines.append(s.unsure ? "   Not sure, and it's the only place nearby:" : "   The only place nearby:")
                } else {
                    lines.append(s.unsure ? "   Not sure. Top \(count) options (offered as one-tap choices):"
                                 : "   Top \(count) options:")
                }
                lines += s.topOptions.map { "     " + Self.optionText($0) }
            }
            let listed = Set(s.topOptions.map(\.name))
            let others = s.alternatives.filter { !listed.contains($0) }
            if !others.isEmpty { lines.append("   Could also be: " + others.joined(separator: ", ")) }
            if s.companions > 0 {
                lines.append("   Faces: \(s.companions) " + (s.companions == 1 ? "person" : "people") + " in two or more photos")
            }
            if !s.friendTags.isEmpty { lines.append("   Friends to offer as tags: " + s.friendTags.joined(separator: ", ")) }
            if let truth = s.truth {
                var grade = s.correct == true ? "RIGHT" : "WRONG"
                if s.correct != true, let rank = s.truthRank { grade += " (option \(rank) of the top \(s.topOptions.count))" }
                lines.append("   Ground truth: \(truth): " + grade)
            }
            lines.append("")
        }
        if let accuracy {
            lines.append("Accuracy: top-1 \(Self.percent(accuracy.top1)) (\(accuracy.correct) of \(accuracy.total) right)"
                         + ", top-3 \(Self.percent(accuracy.top3)) (\(accuracy.correctInTop3) of \(accuracy.total))")
            if !accuracy.notFound.isEmpty {
                lines.append("No stop found for: " + accuracy.notFound.joined(separator: ", "))
            }
        } else {
            lines.append("Accuracy: no ground truth given")
        }
        lines.append("Latency: total \(Self.seconds(latency.totalSeconds))"
                     + " (photo metadata \(Self.seconds(latency.metadataSeconds))"
                     + ", Vision \(Self.seconds(latency.visionSeconds))"
                     + ", place lookup \(Self.seconds(latency.lookupSeconds))"
                     + ", Deepvision \(Self.seconds(latency.fusionSeconds)))")
        if !media.isEmpty {
            lines.append("")
            lines.append("Photos and clips (every file, and what became of it):")
            for m in media {
                var about = [m.kind]
                if let time = m.localTime { about.append(time) }
                if m.daytime { about.append("daytime") }
                var fate: String
                switch m.outcome {
                case "stop": fate = m.stop.map { "stop \($0)" } ?? "a stop"
                case "merged": fate = "merged into " + (m.stop.map { "stop \($0)" } ?? "another stop")
                default: fate = "dropped"
                }
                if let reason = m.reason { fate += " (\(reason))" }
                if let note = m.note { fate += ": \(note)" }
                var looked: [String] = []
                if let frames = m.frames {
                    looked.append((frames == 1 ? "1 frame" : "\(frames) frames")
                                  + (m.livePhotoClip.map { " of its Live Photo clip \($0)" } ?? "") + " read")
                }
                if let scene = m.scene { looked.append("scene: \(scene)") }
                if !looked.isEmpty { fate += " [" + looked.joined(separator: "; ") + "]" }
                lines.append("- \(m.file) (\(about.joined(separator: ", "))): \(fate)")
            }
        }
        if scene != nil || !notes.isEmpty {
            lines.append("")
            lines.append("Notes:")
            if let scene { lines.append("- \(scene.line)") }
            lines += notes.map { "- \($0)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The report as JSON: keys sorted, times as ISO 8601.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}
