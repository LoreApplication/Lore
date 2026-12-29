import Foundation

// Someone tagged on a friend's night adds their photos to it. The app offers the ones on their phone
// from that night when it can already read the library; nothing about them leaves the phone until they
// tap Add.

public enum NightAddPhotos {
    /// The most one person may put on a friend's night (`add_shared_night_photo`).
    public static let limit = 30
    /// A photo that says it was taken further than this from every stop isn't from this night.
    static let reachMeters = 3_000.0

    /// The night's hours, as the morning draft reads them: 6 PM to 7 AM, or from 2 PM when a stop was in
    /// the afternoon. A night logged after midnight is the evening before. Nil for a date that isn't one.
    public static func window(date: String, loggedAt: Date?, stopMinutes: [Int?], calendar: Calendar) -> DateInterval? {
        let night = nightOfDate(String(date.prefix(10)), loggedAt: loggedAt, calendar: calendar)
        let afternoon = stopMinutes.contains {
            $0.map { (NightDraftRules.draftWindowStartHour * 60..<NightDraftRules.nightStartHour * 60).contains($0) } ?? false
        }
        return afternoon ? NightDraftRules.photoWindow(nightDate: night, calendar: calendar)
                         : NightDraftRules.window(nightDate: night, calendar: calendar)
    }

    /// The photos that are from the night, oldest first. `photos` are what the library read keeps (no
    /// screenshots, no saved pictures). Left out: clips, ones taken where you sleep, and ones taken
    /// somewhere else. `stops` has nil for a stop with no spot, and then nothing is too far.
    public static func fromNight(_ photos: [ImportPhoto], window: DateInterval, stops: [ImportSpot?],
                                 homes: [DraftVisit]) -> [String] {
        let spots = stops.compactMap { $0 }
        let knowsWhere = !stops.isEmpty && spots.count == stops.count
        return photos.filter { photo in
            guard !photo.isVideo, photo.takenAt >= window.start, photo.takenAt < window.end else { return false }
            guard photo.spot.isReal else { return true }
            if homes.contains(where: {
                photo.spot.isWithin(NightDraftRules.homeMeters, of: ImportSpot(latitude: $0.latitude, longitude: $0.longitude))
            }) { return false }
            return !knowsWhere || spots.contains { photo.spot.isWithin(reachMeters, of: $0) }
        }
        .sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
        .map(\.id)
    }

    /// Why some couldn't be added.
    public enum Problem: Equatable, Sendable {
        case offline, failed
        /// You're not on the night any more, or can't see it.
        case refused
        /// You have `limit` on it already.
        case full

        /// Worth another try.
        public var canRetry: Bool { self == .offline || self == .failed }
    }

    // MARK: Words

    public static let addYours = "Add yours"
    public static let addRow = "Add your photos"
    public static let getting = "Getting your photos…"
    public static let note = "They stay on your phone until you add them. Then anyone who can see this night can."
    public static let retry = "Try again"
    public static let drop = "Leave them out"

    /// "You have 6 photos from this night". `room`: how many still fit.
    public static func found(_ count: Int, room: Int) -> String {
        "You have \(photos(count)) from this night" + (count > room ? ". You can add \(room)." : "")
    }

    public static func add(_ picked: Int, of count: Int) -> String {
        picked < count ? "Add \(picked)" : count == 1 ? "Add it" : "Add them"
    }

    public static func adding(_ count: Int) -> String { "Adding \(photos(count))…" }
    public static func added(_ count: Int) -> String { "\(photos(count)) added" }

    public static func notAdded(_ count: Int, _ problem: Problem) -> String {
        let line = "\(photos(count)) couldn't be added."
        switch problem {
        case .offline: return "No connection. \(line)"
        case .failed: return line
        case .refused: return "\(line) You're not on this night any more, or can't see it."
        case .full: return "\(line) You can add up to \(limit) to a friend's night."
        }
    }

    // Taking a friend's photo off your own night. `name` is nil when the page has none for them.
    public static let removeTheirs = "Remove from this night"
    public static let removeTheirsTitle = "Remove from this night?"

    public static func removeTheirsMessage(_ name: String?) -> String {
        name.map { "\($0)'s photo comes off your night. \($0) isn't told." }
            ?? "This photo comes off your night. Whoever added it isn't told."
    }

    public static let theirsNotRemoved = "Couldn't remove that photo, so it's still on your night. Try again."

    private static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
}
