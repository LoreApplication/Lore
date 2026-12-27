import Foundation

// MARK: - Places from the day's photos (Log a night)
//
// "+" opens Log a night on a date. Under "Add a stop" it offers the places that day's photos were
// taken, one tap each, and starts over when the date changes. The app reads PhotoKit and Apple
// Maps; what counts as that day, which photos are one place, which places are worth looking up,
// what's already on the night and every word on the screen are here, so they're tested with
// fixtures.
//
// It's lighter than the morning draft (`NightDraftRules`), which has to be right because it fills
// the night in by itself. These are only offered: one photo is enough, nothing is asked of Lore's
// server, and no photo is looked at, only when and where it was taken.

/// Photos of one day taken at one spot.
public struct PhotoPlaceCluster: Identifiable, Equatable, Sendable {
    /// The first photo's id: the same photos make the same cluster.
    public var id: String { photoIds.first ?? "" }
    /// Oldest first.
    public let photoIds: [String]
    /// The time the stop gets: its first photo of the evening, or its first photo.
    public let at: Date
    public let first: Date
    public let last: Date
    public let latitude: Double
    public let longitude: Double
    /// Meters. Nil when no photo said.
    public let accuracy: Double?

    /// As a stop to find a place for (`NightDraftRules.pickVenue`, `lookupRadius`).
    public var stop: DraftStop {
        DraftStop(source: .photos, arrival: at, departure: max(at, last), latitude: latitude, longitude: longitude,
                  photoIds: photoIds, accuracy: accuracy)
    }
}

/// A place offered from the day's photos.
public struct PhotoPlaceSuggestion: Identifiable, Equatable {
    public let id: String
    public let place: DraftPlaceCandidate
    /// Close enough, and nothing else as likely. Otherwise it's a best guess ("Smalls?").
    public let isSure: Bool
    /// The other places it could be, best first.
    public let alternatives: [DraftPlaceCandidate]
    public internal(set) var photoIds: [String]
    public internal(set) var at: Date
    public internal(set) var first: Date
    public internal(set) var last: Date
    /// Where the photos were taken (the place's own pin can be a storefront or two away).
    public let latitude: Double
    public let longitude: Double

    /// The place found for a cluster.
    public init(cluster: PhotoPlaceCluster, match: DraftVenueMatch) {
        id = cluster.id
        place = match.place
        isSure = match.isStrong
        alternatives = match.alternatives
        photoIds = cluster.photoIds
        at = cluster.at
        first = cluster.first
        last = cluster.last
        latitude = cluster.latitude
        longitude = cluster.longitude
    }
}

/// A stop already on the night, as the suggestions see it.
public struct PhotoSuggestStop: Equatable {
    public let name: String
    /// Minutes after midnight (a timeline time).
    public let minutes: Int
    public let latitude: Double?
    public let longitude: Double?

    public init(name: String, minutes: Int, latitude: Double?, longitude: Double?) {
        self.name = name
        self.minutes = minutes
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum PhotoSuggestRules {
    /// Photos this close together are one place. Tighter than the morning draft's 100 m: two bars on
    /// one block should both be offered, and one place read as two comes back together by name
    /// (`adding`).
    public static let clusterMeters = 60.0
    /// A vague fix reaches as far as its own accuracy, up to this.
    public static let vagueReachMeters = 100.0
    /// The most places looked up, and offered.
    public static let maxPlaces = 6
    /// A stop this close to the photos, at their time, is the place they were taken...
    static let sameStopMeters = 100.0
    /// ...give or take this many minutes. Short, so the bar next door half an hour later stays.
    static let sameStopMinutes = 15
    /// Two places with one name are one place up to this far apart (a chain's next branch isn't).
    static let sameNameMeters = 250.0

    // MARK: The day

    /// The day of the date on the pill: from 7 AM that day to 7 AM the next (`nightAfterMidnightEndHour`),
    /// in `calendar`'s time zone. A night runs past midnight, so 1:30 AM belongs to the evening
    /// before it, as it does everywhere in Lore (the morning draft, `visitNightDate`, a stop's place
    /// on the timeline), and no photo is ever offered on two dates. It starts at 7 AM and not at the
    /// draft's 2 PM because this is what you ask for, not what Lore fills in: lunch or a day party
    /// counts. Nil for a date that isn't one.
    public static func window(date: String, calendar: Calendar) -> DateInterval? {
        guard let day = storedDayDate(date, timeZone: calendar.timeZone),
              let start = calendar.date(bySettingHour: nightAfterMidnightEndHour, minute: 0, second: 0, of: day),
              let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)),
              let end = calendar.date(bySettingHour: nightAfterMidnightEndHour, minute: 0, second: 0, of: next),
              end > start
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// The day's photos: in `window` (its end is the next day's), no screenshots and no clips.
    public static func photosOfDay(_ photos: [DraftPhoto], window: DateInterval) -> [DraftPhoto] {
        photos.filter { !$0.isScreenshot && !$0.isVideo && $0.takenAt >= window.start && $0.takenAt < window.end }
            .sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
    }

    /// `window` as it's read from the library: the daytime, then the evening (`isEvening`). One read
    /// of the library is capped, oldest first, so a single read of a day with hundreds of photos
    /// before dark never reached the night out.
    public static func reads(_ window: DateInterval, calendar: Calendar) -> [DateInterval] {
        guard let evening = calendar.date(bySettingHour: NightDraftRules.nightStartHour, minute: 0, second: 0,
                                          of: window.start),
              evening > window.start, evening < window.end else { return [window] }
        return [DateInterval(start: window.start, end: evening), DateInterval(start: evening, end: window.end)]
    }

    // MARK: Which photos are one place

    /// The day's located photos grouped by spot, in time order. A place you went back to is one
    /// group, whenever its photos were taken. Left out: photos with no usable location, ones taken
    /// on the way somewhere (`PhotoMotion`), and ones at a place you sleep (`homes`,
    /// `NightDraftRules.sleepPlaces`): a home is never offered as a stop.
    public static func clusters(_ photos: [DraftPhoto], window: DateInterval, homes: [DraftVisit] = [],
                                calendar: Calendar) -> [PhotoPlaceCluster] {
        let located = photosOfDay(photos, window: window).filter { p in
            guard p.hasLocation, let lat = p.latitude, let lon = p.longitude,
                  ImportSpot(latitude: lat, longitude: lon).isReal, !PhotoMotion.isRiding(speed: p.speed)
            else { return false }
            return !homes.contains {
                draftDistanceMeters($0.latitude, $0.longitude, lat, lon) <= NightDraftRules.homeMeters
            }
        }
        let moving = PhotoMotion.unsettled(located.compactMap { p in p.fix.map { (p.takenAt, $0) } })
        var groups: [[DraftPhoto]] = []
        var centers: [(latitude: Double, longitude: Double)] = []
        for (i, photo) in located.enumerated() where !moving.contains(i) {
            guard let fix = photo.fix else { continue }
            let reach = max(clusterMeters, min(photo.accuracy ?? 0, vagueReachMeters))
            var best: (index: Int, meters: Double)?
            for (g, c) in centers.enumerated() {
                let d = draftDistanceMeters(c.latitude, c.longitude, fix.latitude, fix.longitude)
                if d <= reach, d < best?.meters ?? .infinity { best = (g, d) }
            }
            if let g = best?.index {
                groups[g].append(photo)
                let c = PlaceGuess.center(groups[g].compactMap(\.fix))
                centers[g] = (c?.latitude ?? centers[g].latitude, c?.longitude ?? centers[g].longitude)
            } else {
                groups.append([photo])
                centers.append((fix.latitude, fix.longitude))
            }
        }
        return zip(groups, centers).map { group, center in
            let first = group[0].takenAt
            let known = group.contains { ($0.accuracy ?? -1) > 0 }
            return PhotoPlaceCluster(photoIds: group.map(\.id),
                                     at: group.first { isEvening($0.takenAt, window: window, calendar: calendar) }?.takenAt ?? first,
                                     first: first, last: group[group.count - 1].takenAt,
                                     latitude: center.latitude, longitude: center.longitude,
                                     accuracy: known ? PlaceGuess.center(group.compactMap(\.fix))?.accuracy : nil)
        }
        .sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// 6 PM or later that day, up to the window's end.
    static func isEvening(_ date: Date, window: DateInterval, calendar: Calendar) -> Bool {
        guard let evening = calendar.date(bySettingHour: NightDraftRules.nightStartHour, minute: 0, second: 0,
                                          of: window.start) else { return false }
        return date >= evening
    }

    /// The clusters worth looking up: at most `limit`, in time order. This is a night out, so on a
    /// day with more places than that the evening's come first, then the ones with more photos.
    public static func shortlist(_ clusters: [PhotoPlaceCluster], window: DateInterval, calendar: Calendar,
                                 limit: Int = maxPlaces) -> [PhotoPlaceCluster] {
        let ranked = clusters.sorted { a, b in
            let ea = isEvening(a.at, window: window, calendar: calendar)
            let eb = isEvening(b.at, window: window, calendar: calendar)
            if ea != eb { return ea }
            if a.photoIds.count != b.photoIds.count { return a.photoIds.count > b.photoIds.count }
            return (a.at, a.id) < (b.at, b.id)
        }
        return ranked.prefix(max(0, limit)).sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    // MARK: What's offered

    /// `list` with `new` on it, in time order. Two clusters that turned out to be one place are one
    /// suggestion, with both their photos and the earlier time; the evening's, when only one of them
    /// was there in the evening, as within one cluster (lunch at one end of a food hall and drinks at
    /// the other is a stop at night).
    public static func adding(_ new: PhotoPlaceSuggestion, to list: [PhotoPlaceSuggestion],
                              window: DateInterval? = nil, calendar: Calendar = .current) -> [PhotoPlaceSuggestion] {
        var out = list
        if let i = out.firstIndex(where: {
            isSameName($0.place.name, $0.place.latitude, $0.place.longitude,
                       new.place.name, new.place.latitude, new.place.longitude)
        }) {
            let old = out[i]
            out[i].photoIds = new.first < old.first ? new.photoIds + old.photoIds : old.photoIds + new.photoIds
            let evening = [old.at, new.at].filter { at in
                window.map { isEvening(at, window: $0, calendar: calendar) } ?? false
            }
            out[i].at = evening.min() ?? min(old.at, new.at)
            out[i].first = min(old.first, new.first)
            out[i].last = max(old.last, new.last)
        } else {
            out.append(new)
        }
        return out.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The suggestions not on the night yet: `stops` has neither the place, nor a stop where and
    /// when the photos were taken (a best guess you changed, or one the morning draft filled in
    /// under another name).
    public static func remaining(_ list: [PhotoPlaceSuggestion], stops: [PhotoSuggestStop],
                                 calendar: Calendar) -> [PhotoPlaceSuggestion] {
        list.filter { s in
            !stops.contains { stop in
                isSameName(stop.name, stop.latitude, stop.longitude,
                           s.place.name, s.place.latitude, s.place.longitude)
                    || isAt(stop, s.latitude, s.longitude, from: s.first, to: s.last, calendar: calendar)
            }
        }
    }

    /// The clusters no stop on the night already covers, so none of them is looked up again.
    public static func uncovered(_ clusters: [PhotoPlaceCluster], stops: [PhotoSuggestStop],
                                 calendar: Calendar) -> [PhotoPlaceCluster] {
        clusters.filter { c in
            !stops.contains { isAt($0, c.latitude, c.longitude, from: c.first, to: c.last, calendar: calendar) }
        }
    }

    /// The stop is where these photos were taken, when they were.
    private static func isAt(_ stop: PhotoSuggestStop, _ latitude: Double, _ longitude: Double,
                             from first: Date, to last: Date, calendar: Calendar) -> Bool {
        guard let lat = stop.latitude, let lon = stop.longitude,
              draftDistanceMeters(lat, lon, latitude, longitude) <= sameStopMeters else { return false }
        let key = nightTimelineKey(stop.minutes)
        return key >= timelineKey(first, calendar: calendar) - sameStopMinutes
            && key <= timelineKey(last, calendar: calendar) + sameStopMinutes
    }

    private static func timelineKey(_ date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return nightTimelineKey((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    /// Two stops at one place, by name.
    static func isSamePlace(_ a: PhotoSuggestStop, _ b: PhotoSuggestStop) -> Bool {
        isSameName(a.name, a.latitude, a.longitude, b.name, b.latitude, b.longitude)
    }

    /// One name, and not known to be far apart.
    private static func isSameName(_ a: String, _ aLat: Double?, _ aLon: Double?,
                                   _ b: String, _ bLat: Double?, _ bLon: Double?) -> Bool {
        let key = NightDraftRules.placeKey(a)
        guard !key.isEmpty, key == NightDraftRules.placeKey(b) else { return false }
        guard let aLat, let aLon, let bLat, let bLon else { return true }
        return draftDistanceMeters(aLat, aLon, bLat, bLon) <= sameNameMeters
    }
}

/// Why a day has no suggestions.
public enum PhotoSuggestEmpty: Equatable, Sendable {
    /// No photos that day (that Lore can see).
    case noPhotos
    /// Photos, none of which says where it was taken.
    case noLocations
    /// Photos with a location, and no place found for any of them (offline, or nowhere near one).
    case noPlaces

    /// What the day's photos (`photosOfDay`) and the places found say, once none was found.
    public static func reason(photosOfDay: [DraftPhoto]) -> PhotoSuggestEmpty {
        if photosOfDay.isEmpty { return .noPhotos }
        return photosOfDay.contains(where: \.hasLocation) ? .noPlaces : .noLocations
    }
}

// MARK: - Words

public enum PhotoSuggestText {
    /// "sat, dec 19", as on the date pill.
    public static func day(_ date: String) -> String {
        RankFunCopy.savedDateLine(date: date, stopCount: 0).lowercased()
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// The same for a sentence: "Sat, Dec 19".
    static func spokenDay(_ date: String) -> String {
        RankFunCopy.savedDateLine(date: date, stopCount: 0).replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Over the date on the pill: what the date is.
    public static let pillKicker = "night of"

    /// Over the suggestions: "from your photos · sat, dec 19". With stops on the night already, these
    /// are the rest: "also from your photos · sat, dec 19".
    public static func title(date: String, hasStops: Bool) -> String {
        "\(hasStops ? "also from" : "from") your photos · \(day(date))"
    }

    /// Under a suggestion's name: "9:10 pm · 3 photos".
    public static func meta(_ s: PhotoPlaceSuggestion, calendar: Calendar) -> String {
        "\(NightRibbonText.clockLabelLower(NightDraftRules.timelineMinutes(s.at, calendar: calendar))) · "
            + NightDraftText.photoCount(s.photoIds.count)
    }

    /// VoiceOver: "Add Smalls, 1:20 AM, 2 photos". A best guess says so.
    public static func spoken(_ s: PhotoPlaceSuggestion, calendar: Calendar) -> String {
        "Add \(s.isSure ? "" : "best guess ")\(s.place.name), \(NightDraftText.time(s.at, calendar: calendar)), "
            + NightDraftText.photoCount(s.photoIds.count)
    }

    public static func reading(date: String) -> String { "Reading photos from \(spokenDay(date))" }

    /// Nothing to offer. `limited`: Lore only sees the photos picked for it, so it says that rather
    /// than that there are none.
    public static func empty(_ why: PhotoSuggestEmpty, date: String, limited: Bool) -> String {
        let day = spokenDay(date)
        switch why {
        case .noPhotos:
            return limited ? "None of the photos you've shared with Lore are from \(day)." : "No photos from \(day)."
        case .noLocations: return "The photos from \(day) don't say where they were taken."
        case .noPlaces: return "Lore couldn't match the photos from \(day) to a place."
        }
    }

    public static let askTitle = "See places from your photos"
    public static func askBody(date: String) -> String {
        "Lore reads when and where photos from \(spokenDay(date)) were taken. They stay on your phone until you add one."
    }
    /// Opens iOS's prompt, so not "Allow", which is the prompt's own word (App Review 5.1.1(iv)).
    public static let askButton = "Continue"

    public static let offTitle = "Photos are off for Lore"
    public static func offBody(date: String) -> String {
        "Turn them on in Settings to see the places from \(spokenDay(date)) here."
    }
    public static let settingsButton = "Open Settings"

    /// Over your own past places, which only show when there's nothing from the photos.
    public static let pastTitle = "places you've been"

    /// The empty screen's headline, for the night on the pill.
    public static func headline(date: String, now: Date, calendar: Calendar) -> String {
        let tonight = currentNightDate(now: now, calendar: calendar)
        if date == tonight { return "Where did tonight take you?" }
        let last = storedDayDate(tonight, timeZone: calendar.timeZone)
            .flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }
            .map { storedDayString($0, timeZone: calendar.timeZone) }
        return date == last ? "Where did last night take you?" : "Where did the night take you?"
    }
}
