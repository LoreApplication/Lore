import Foundation

// "Add past nights" makes its stops from photos that say where they were taken. The night's other
// photos (no location, a location too vague to place, or one taken on the way) made no stop, so they
// were left out of the night altogether, and a night from the calendar came up with none of its
// photos. They're the night's too: they go to the stop they were taken at, by their time.

/// A photo from a night's hours that isn't at any of its stops.
public struct LoosePhoto: Equatable, Sendable {
    public let id: String
    public let takenAt: Date
    /// Where it was taken, when it says so well enough. Nil: only its time is known.
    public let spot: ImportSpot?

    public init(id: String, takenAt: Date, spot: ImportSpot? = nil) {
        self.id = id
        self.takenAt = takenAt
        self.spot = spot
    }
}

public enum LooseNightPhotos {
    /// How long before or after a stop a photo with no location still goes with it: the morning
    /// draft's reach (`NightDraftRules.unlocatedPhotoReach`).
    static let unlocatedReach = NightDraftRules.unlocatedPhotoReach
    /// One that says it was taken somewhere else goes with a stop only this close to it.
    static let locatedReach = NightDraftRules.photoSlack
    /// A plan is taken to last this long at the least: an hour in the calendar is often just the default.
    static let leastPlan: TimeInterval = 2 * 60 * 60
    /// The smallest a camera's photo is, in pixels.
    static let leastCameraPixels = 4_500_000

    /// A photo with no location that's too small to be from the phone's camera: a picture saved from
    /// a chat or the web, not one of the night's.
    public static func looksSaved(pixelWidth: Int, pixelHeight: Int) -> Bool {
        pixelWidth > 0 && pixelHeight > 0 && pixelWidth * pixelHeight < leastCameraPixels
    }

    /// `stops` with each of the `loose` photos on the one it was taken at, by time: during the stop,
    /// else the nearest within reach. Its photos stay in the order they were taken (`takenAt`, by id).
    ///
    /// Nothing from someone's home goes to another stop: a photo taken there, or one that could be
    /// from there because the home is as close in time, is the home's or it's left out.
    public static func adding(_ loose: [LoosePhoto], to stops: [MatchedStop], takenAt: [String: Date],
                              config: NightImportConfig = .standard) -> [MatchedStop] {
        var out = stops
        var placed = Set(stops.flatMap(\.photoIds))
        var gained = Set<Int>()
        for photo in loose.sorted(by: { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }) where !placed.contains(photo.id) {
            // Measured from the stops as they were found, so a run of photos can't stretch one.
            guard let i = stop(for: photo, in: stops, config: config) else { continue }
            out[i].photoIds.append(photo.id)
            out[i].photoCount += 1
            placed.insert(photo.id)
            gained.insert(i)
        }
        let times = takenAt.merging(loose.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { first, _ in first })
        for i in gained {
            out[i].photoIds.sort { a, b in
                (times[a] ?? .distantPast, a) < (times[b] ?? .distantPast, b)
            }
        }
        return out
    }

    private static func stop(for photo: LoosePhoto, in stops: [MatchedStop], config: NightImportConfig) -> Int? {
        func isHome(_ i: Int) -> Bool { PrivatePlace.isPrivate(subtype: stops[i].place.subtype) }
        func gap(_ i: Int) -> TimeInterval {
            let start = stops[i].arrivedAt
            let end = max(start, stops[i].endsAt ?? start)
            return max(0, start.timeIntervalSince(photo.takenAt), photo.takenAt.timeIntervalSince(end))
        }
        let reach = photo.spot == nil ? unlocatedReach : locatedReach
        // The morning after isn't the night.
        let near = stops.indices.filter { !stops[$0].isNextDay && gap($0) <= reach }
        // Taken at someone's home: that stop's, or nobody's.
        if let spot = photo.spot {
            let homes = stops.indices.filter { i in
                guard isHome(i) else { return false }
                let home = stops[i].photoSpot ?? ImportSpot(latitude: stops[i].place.latitude,
                                                            longitude: stops[i].place.longitude)
                return home.isReal && home.isWithin(config.homeMeters, of: spot)
            }
            if !homes.isEmpty { return homes.first { near.contains($0) } }
        }
        let best = near.min { a, b in
            if gap(a) != gap(b) { return gap(a) < gap(b) }
            if isHome(a) != isHome(b) { return isHome(a) }
            // Two stops at once: the one just reached.
            return stops[a].arrivedAt > stops[b].arrivedAt
        }
        guard let best else { return nil }
        if !isHome(best), gap(best) > 0, near.contains(where: isHome) { return nil }
        return best
    }
}
