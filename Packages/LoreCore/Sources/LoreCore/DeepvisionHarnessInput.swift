import Foundation

// MARK: - The Deepvision test harness: its command line and what a photo file says
//
// The two parts of reading a harness run's input that need no device: the arguments
// (`DeepvisionHarnessOptions`) and a photo file's own record of when and where it was taken
// (`PhotoFileMetadata`, from the EXIF and GPS tables ImageIO hands back). The harness itself is
// Sources/DeepvisionHarness; see docs/deepvision-harness.md.

/// What `DeepvisionHarness` was asked to do.
public struct DeepvisionHarnessOptions: Equatable, Sendable {
    public enum OptionError: Error, Equatable, CustomStringConvertible {
        case noFolder
        case unknown(String)
        case missingValue(String)
        case badTimeZone(String)
        case extra(String)

        public var description: String {
            switch self {
            case .noFolder: return "say which folder of photos to read"
            case .unknown(let option): return "unknown option \(option)"
            case .missingValue(let option): return "\(option) needs a value"
            case .badTimeZone(let name): return "\"\(name)\" isn't a time zone (try America/New_York)"
            case .extra(let argument): return "one photo folder at a time: don't know what to do with \"\(argument)\""
            }
        }
    }

    /// The folder of photos. Empty only with `help`.
    public var folder: String
    /// Fixture files given by path. Nil: look for the usual name in the photo folder.
    public var calendar: String?
    public var venues: String?
    public var crowd: String?
    public var visits: String?
    public var motion: String?
    public var truth: String?
    /// Where to write the report as JSON. Nil: only print it.
    public var jsonOut: String?
    /// Reads fixture times and photos that don't say their own offset. Nil: the zone where the
    /// photos were taken.
    public var timeZone: TimeZone?
    /// Ask Apple Maps for the places nearby when there's no venues fixture.
    public var useMaps = true
    /// Read the words in the photos.
    public var useText = true
    /// Group the faces in the photos.
    public var useFaces = true
    /// Look at what the photos and clips show (the scene hint).
    public var useScene = true
    /// Write a made-up sample night into `folder` and stop.
    public var makeSample = false
    public var help = false

    public init(folder: String = "") {
        self.folder = folder
    }

    public static let usage = """
    Deepvision test harness: runs a folder of night photos and video clips through Lore's
    place engine.

    USAGE
      swift run --package-path Packages/LoreCore DeepvisionHarness <photo-folder> [options]

    OPTIONS
      --calendar <file>   Calendar events (default: <photo-folder>/calendar.json)
      --venues <file>     Places nearby, in place of Apple Maps (default: venues.json)
      --crowd <file>      Lore's crowd and friend answers (default: crowd.json)
      --visits <file>     The phone's visits (default: visits.json)
      --motion <file>     How the phone was moving (default: motion.json)
      --truth <file>      Where each stop really was (default: ground-truth.json or truth.json)
      --json <file>       Also write the report as JSON
      --timezone <name>   For times without an offset, e.g. America/New_York
      --no-maps           Don't ask Apple Maps for places (use only the venues fixture)
      --no-ocr            Don't read the words in the photos
      --no-faces          Don't group the faces in the photos
      --no-scene          Don't look at what the photos show (the scene hint)
      --make-sample       Write a made-up sample night (drawn pictures and fixtures) into
                          <photo-folder>, and stop
      -h, --help          Show this

    Every fixture is optional. A missing one means that hint is absent.
    """

    /// The options in `arguments` (without the program's name).
    public static func parse(_ arguments: [String]) throws -> DeepvisionHarnessOptions {
        var options = DeepvisionHarnessOptions()
        var folder: String?
        var rest = arguments[...]
        func value(for option: String) throws -> String {
            guard let next = rest.first, !next.hasPrefix("--") else { throw OptionError.missingValue(option) }
            rest = rest.dropFirst()
            return next
        }
        while let argument = rest.first {
            rest = rest.dropFirst()
            // "--json=out.json" is "--json out.json".
            if argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") {
                rest = [String(argument[argument.index(after: equals)...])] + rest
                rest = [String(argument[..<equals])] + rest
                continue
            }
            switch argument {
            case "-h", "--help": options.help = true
            case "--calendar": options.calendar = try value(for: argument)
            case "--venues": options.venues = try value(for: argument)
            case "--crowd": options.crowd = try value(for: argument)
            case "--visits": options.visits = try value(for: argument)
            case "--motion": options.motion = try value(for: argument)
            case "--truth", "--ground-truth": options.truth = try value(for: argument)
            case "--json": options.jsonOut = try value(for: argument)
            case "--timezone", "--time-zone":
                let name = try value(for: argument)
                guard let zone = TimeZone(identifier: name) else { throw OptionError.badTimeZone(name) }
                options.timeZone = zone
            case "--no-maps": options.useMaps = false
            case "--no-ocr", "--no-text": options.useText = false
            case "--no-faces": options.useFaces = false
            case "--no-scene", "--no-scenes": options.useScene = false
            case "--make-sample": options.makeSample = true
            default:
                if argument.hasPrefix("-") { throw OptionError.unknown(argument) }
                if folder != nil { throw OptionError.extra(argument) }
                folder = argument
            }
        }
        if let folder {
            options.folder = folder
        } else if !options.help {
            throw OptionError.noFolder
        }
        return options
    }

    /// The file for a fixture: the path given, or the first of `names` that `exists` in the photo
    /// folder. Nil: that hint is absent.
    public func fixture(_ given: String?, names: [String], exists: (String) -> Bool) -> String? {
        if let given { return given }
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return names.map { "\(base)/\($0)" }.first(where: exists)
    }
}

// MARK: - A photo file's own record

/// When and where a photo file says it was taken.
public struct PhotoFileMetadata: Equatable, Sendable {
    public let takenAt: Date?
    public let latitude: Double?
    public let longitude: Double?
    /// Meters (EXIF's GPSHPositioningError). Nil when the camera didn't say.
    public let accuracy: Double?
    public let altitude: PhotoAltitude?
    /// Meters per second: how fast the phone was going (EXIF GPSSpeed). Nil when the file didn't say.
    public var speed: Double?
    /// A video clip (`VideoFileMetadata`).
    public var isVideo: Bool

    public init(takenAt: Date?, latitude: Double?, longitude: Double?, accuracy: Double? = nil,
                altitude: PhotoAltitude? = nil, speed: Double? = nil, isVideo: Bool = false) {
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.speed = speed
        self.isVideo = isVideo
    }

    /// As the photo library would hand it over. Nil without a time or a place: such a photo can't
    /// say where the night went.
    public func importPhoto(id: String) -> ImportPhoto? {
        guard let takenAt, let latitude, let longitude else { return nil }
        return ImportPhoto(id: id, takenAt: takenAt, latitude: latitude, longitude: longitude, accuracy: accuracy,
                           altitude: altitude, speed: speed, isVideo: isVideo)
    }

    /// A photo file has no vertical accuracy of its own (the photo library does, on the phone).
    /// It's taken to be as good as the horizontal one and never better than this, so only a fix a
    /// few meters wide says which floor.
    public static let bestVerticalAccuracy = 3.0

    /// From ImageIO's tables for a photo: `gps` is `kCGImagePropertyGPSDictionary`, `exif` is
    /// `kCGImagePropertyExifDictionary` and `tiff` is `kCGImagePropertyTIFFDictionary`, each with
    /// its plain keys ("Latitude", "DateTimeOriginal", …).
    /// The time is the camera's clock with its own offset; without one, the clock is read in the
    /// zone the photo was taken in, or `timeZone` when given; with no clock at all, the GPS time.
    public static func parse(gps: [String: Any]?, exif: [String: Any]?, tiff: [String: Any]? = nil,
                             timeZone: TimeZone? = nil) -> PhotoFileMetadata {
        var latitude = number(gps?["Latitude"])
        var longitude = number(gps?["Longitude"])
        if let lat = latitude, (gps?["LatitudeRef"] as? String)?.uppercased() == "S" { latitude = -abs(lat) }
        if let lon = longitude, (gps?["LongitudeRef"] as? String)?.uppercased() == "W" { longitude = -abs(lon) }
        // 0, 0 is a camera that never got a fix, and out of range is a broken file.
        if let lat = latitude, let lon = longitude,
           abs(lat) > 90 || abs(lon) > 180 || (lat == 0 && lon == 0) || !lat.isFinite || !lon.isFinite {
            latitude = nil
            longitude = nil
        }
        if latitude == nil || longitude == nil {
            latitude = nil
            longitude = nil
        }

        let accuracy = number(gps?["HPositioningError"]).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        var altitude: PhotoAltitude?
        if latitude != nil, let meters = number(gps?["Altitude"]), meters.isFinite, let accuracy {
            let below = number(gps?["AltitudeRef"]) == 1
            altitude = PhotoAltitude(meters: below ? -abs(meters) : meters,
                                     accuracy: max(bestVerticalAccuracy, accuracy))
        }

        return PhotoFileMetadata(takenAt: takenAt(gps: gps, exif: exif, tiff: tiff, latitude: latitude,
                                                  longitude: longitude, timeZone: timeZone),
                                 latitude: latitude, longitude: longitude, accuracy: accuracy, altitude: altitude,
                                 speed: latitude == nil ? nil : speed(gps: gps))
    }

    /// EXIF's GPSSpeed in meters per second: its unit is `SpeedRef` (K km/h, M mph, N knots; km/h
    /// when it doesn't say). Nil when the file has none, or a negative one.
    static func speed(gps: [String: Any]?) -> Double? {
        guard let value = number(gps?["Speed"]), value.isFinite, value >= 0 else { return nil }
        switch (gps?["SpeedRef"] as? String)?.uppercased() {
        case "M": return value * 0.44704
        case "N": return value * 0.514444
        default: return value / 3.6
        }
    }

    private static func takenAt(gps: [String: Any]?, exif: [String: Any]?, tiff: [String: Any]?, latitude: Double?,
                                longitude: Double?, timeZone: TimeZone?) -> Date? {
        let clock = (exif?["DateTimeOriginal"] as? String) ?? (exif?["DateTimeDigitized"] as? String)
            ?? (tiff?["DateTime"] as? String)
        let offset = (exif?["OffsetTimeOriginal"] as? String) ?? (exif?["OffsetTimeDigitized"] as? String)
            ?? (exif?["OffsetTime"] as? String)
        if let clock {
            if let offset, let zone = zone(offset: offset), let date = date(clock, in: zone) { return date }
            let local = timeZone ?? latitude.flatMap { lat in
                longitude.map { localTimeZone(latitude: lat, longitude: $0) }
            }
            if let local, let date = date(clock, in: local) { return date }
        }
        // GPS time is UTC: "2026:12:06" and "02:30:00".
        if let day = gps?["DateStamp"] as? String, let time = gps?["TimeStamp"] as? String,
           let utc = TimeZone(identifier: "UTC"),
           let date = date("\(day) \(time.split(separator: ".").first.map(String.init) ?? time)", in: utc) {
            return date
        }
        if let clock, let utc = TimeZone(identifier: "UTC") { return date(clock, in: utc) }
        return nil
    }

    /// "2026:12:05 21:30:00" on a clock in `zone`.
    private static func date(_ clock: String, in zone: TimeZone) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = storedDayCalendar(timeZone: zone)
        f.timeZone = zone
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: clock.trimmingCharacters(in: .whitespaces))
    }

    /// "-05:00", "+0530" or "Z".
    private static func zone(offset: String) -> TimeZone? {
        let text = offset.trimmingCharacters(in: .whitespaces)
        if text.uppercased() == "Z" { return TimeZone(secondsFromGMT: 0) }
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().filter(\.isNumber)
        guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)),
              hours <= 14, minutes < 60 else { return nil }
        return TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60))
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }
}

// MARK: - A video file's own record

/// When and where a video clip says it was taken, from its QuickTime metadata: the location as
/// ISO 6709 ("+40.7331-074.0040+004.332/", `com.apple.quicktime.location.ISO6709`), how good that
/// was (`…location.accuracy.horizontal`) and the camera's own creation date with its offset
/// ("2026-12-05T23:53:14-0500", `com.apple.quicktime.creationdate`). AVFoundation reads the file
/// (DeepvisionVideo, in DeepvisionVision); turning the strings into values is here, so it's tested.
public enum VideoFileMetadata {
    /// A place in ISO 6709: latitude, longitude and, when it's there, altitude in meters.
    /// Degrees ("+40.7331-074.0040"), degrees and minutes ("+4043.99-07400.24") or degrees, minutes
    /// and seconds. Nil when it isn't one, or it's off the map or 0, 0.
    public static func location(iso6709 text: String) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        // Signed numbers, back to back: "+40.7331", "-074.0040", "+004.332". Anything after "/"
        // or "CRS" isn't part of the place.
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = body.range(of: "CRS") ?? body.range(of: "/") { body = String(body[..<end.lowerBound]) }
        var parts: [String] = []
        for ch in body {
            if ch == "+" || ch == "-" {
                parts.append(String(ch))
            } else if ch.isNumber || ch == "." {
                guard !parts.isEmpty else { return nil }
                parts[parts.count - 1].append(ch)
            } else {
                return nil
            }
        }
        guard parts.count == 2 || parts.count == 3,
              let latitude = degrees(parts[0], wholeDigits: 2), let longitude = degrees(parts[1], wholeDigits: 3),
              abs(latitude) <= 90, abs(longitude) <= 180, !(latitude == 0 && longitude == 0) else { return nil }
        let altitude = parts.count == 3 ? Double(parts[2]) : nil
        return (latitude, longitude, altitude.flatMap { $0.isFinite ? $0 : nil })
    }

    /// "+40.7331" (degrees), "+4043.99" (degrees and minutes) or "+404359.2" (and seconds), by how
    /// many digits come before the point: `wholeDigits` for degrees alone.
    private static func degrees(_ text: String, wholeDigits: Int) -> Double? {
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst()
        let whole = digits.prefix { $0 != "." }
        guard !whole.isEmpty, let value = Double(digits), value.isFinite else { return nil }
        let unsigned: Double
        switch whole.count - wholeDigits {
        case ...0:
            unsigned = value
        case 2:
            let d = (value / 100).rounded(.down)
            unsigned = d + (value - d * 100) / 60
        case 4:
            let d = (value / 10_000).rounded(.down)
            let m = ((value - d * 10_000) / 100).rounded(.down)
            unsigned = d + m / 60 + (value - d * 10_000 - m * 100) / 3600
        default:
            return nil
        }
        return sign == "-" ? -unsigned : unsigned
    }

    /// A QuickTime creation date: "2026-12-05T23:53:14-0500", "…-05:00", "…Z", with or without
    /// fractions of a second. Without an offset it's read in `timeZone`.
    public static func date(_ text: String, timeZone: TimeZone? = nil) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = storedDayCalendar(timeZone: timeZone ?? .gmt)
        f.timeZone = timeZone ?? .gmt
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssXXXXX",
                       "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"] {
            f.dateFormat = format
            if let date = f.date(from: trimmed) { return date }
        }
        guard timeZone != nil else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = format
            if let date = f.date(from: trimmed) { return date }
        }
        return nil
    }

    /// A clip's record from what its metadata says.
    /// - `location`: the ISO 6709 string. Without one the clip has no place.
    /// - `creationDate`: the camera's own date string. `fallbackDate` is the container's (always
    ///   UTC, and for an exported clip sometimes the export's), used only without the first.
    /// - `horizontalAccuracy`: meters, as a number or a string.
    /// The height is trusted like a photo file's: as good as the horizontal fix, never better than
    /// `PhotoFileMetadata.bestVerticalAccuracy`.
    public static func parse(location: String?, creationDate: String?, fallbackDate: Date? = nil,
                             horizontalAccuracy: Any? = nil, timeZone: TimeZone? = nil) -> PhotoFileMetadata {
        let spot = location.flatMap { self.location(iso6709: $0) }
        let accuracy = PhotoFileMetadata.number(horizontalAccuracy).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        var altitude: PhotoAltitude?
        if let meters = spot?.altitude, let accuracy {
            altitude = PhotoAltitude(meters: meters, accuracy: max(PhotoFileMetadata.bestVerticalAccuracy, accuracy))
        }
        let zone = timeZone ?? spot.map { localTimeZone(latitude: $0.latitude, longitude: $0.longitude) }
        let takenAt = creationDate.flatMap { date($0, timeZone: zone) } ?? fallbackDate
        return PhotoFileMetadata(takenAt: takenAt, latitude: spot?.latitude, longitude: spot?.longitude,
                                 accuracy: accuracy, altitude: altitude, isVideo: true)
    }
}

// MARK: - Which files are a night's media

/// What kind of file is in a photo folder, by its extension. Videos count as the night's media
/// just like photos: where and when they were taken.
public enum HarnessMediaKind: String, Equatable, Sendable {
    case photo, video, other

    public static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]
    public static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    /// The harness's own files in a photo folder: fixtures and notes. Not media, and not reported
    /// as skipped.
    public static let fixtureExtensions: Set<String> = ["json", "md", "txt"]

    public static func of(fileName: String) -> HarnessMediaKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if photoExtensions.contains(ext) { return .photo }
        if videoExtensions.contains(ext) { return .video }
        return .other
    }

    /// One of the harness's own files (calendar.json, README.md): nothing to report.
    public static func isFixture(fileName: String) -> Bool {
        fixtureExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }
}
