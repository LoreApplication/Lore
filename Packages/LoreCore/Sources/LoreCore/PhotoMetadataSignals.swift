import Foundation

// MARK: - More from a photo's location
//
// Two things a photo already says, needing no new permission:
//
// 1. How good its location was. A sharp fix (the photo at the door) decides where the stop was, and
//    a photo that doesn't say how good it is sits out when a sharp one is there (`trusted`).
//    `PlaceGuess.center` then weighs what's left by accuracy, and a sharp fix from the stop's first
//    photos, taken outside on the way in, counts three times over (`arrivalFixes`).
// 2. How high up it was. Two bars in one building share a spot on the map, but not a height. When
//    the phone is sure of it, photos well above the street lean towards the rooftop bar, and photos
//    below it towards the cellar (`level`, `boost`). Only ever a lean: it never rules a place out.
//    Deepvision weighs it with the stop's other hints (`DeepvisionSignals.level`).
//
// Height is above sea level, so it means nothing alone. It's read against the lowest photo close by
// that night: usually one from the street, on the way in. With nothing to compare to, no hint.

/// A photo's height above sea level.
public struct PhotoAltitude: Equatable, Sendable {
    /// Meters (`CLLocation.altitude`).
    public let meters: Double
    /// Meters (`CLLocation.verticalAccuracy`). Zero or negative: the height isn't valid.
    public let accuracy: Double

    public init(meters: Double, accuracy: Double) {
        self.meters = meters
        self.accuracy = accuracy
    }

    /// Good enough to tell floors apart.
    var isReliable: Bool {
        meters.isFinite && accuracy > 0 && accuracy <= PhotoMetadataSignals.maxVerticalAccuracy
    }
}

/// How high up a stop was, next to the street.
public enum StopLevel: Equatable, Sendable {
    case above, street, below
}

/// A photo with a height, for comparing.
public struct LocatedAltitude: Equatable, Sendable {
    public let photoId: String
    public let takenAt: Date
    public let latitude: Double
    public let longitude: Double
    public let altitude: PhotoAltitude

    /// Nil without a location, or with a height that isn't reliable.
    public init?(photoId: String, takenAt: Date, latitude: Double?, longitude: Double?, altitude: PhotoAltitude?) {
        guard let latitude, let longitude, let altitude, altitude.isReliable else { return nil }
        self.photoId = photoId
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    public init?(_ photo: ImportPhoto) {
        self.init(photoId: photo.id, takenAt: photo.takenAt, latitude: photo.latitude, longitude: photo.longitude,
                  altitude: photo.altitude)
    }

    public init?(_ photo: DraftPhoto) {
        self.init(photoId: photo.id, takenAt: photo.takenAt, latitude: photo.latitude, longitude: photo.longitude,
                  altitude: photo.altitude)
    }
}

public enum PhotoMetadataSignals {
    // MARK: How good the location was

    /// The fixes that decide where a stop was. A photo that doesn't say how good its location is
    /// (nil, zero or negative) is left out when another says it's better than a guess would be
    /// (`PlaceGuess.unknownAccuracy`). When none does, they all count, as before.
    static func trusted(_ fixes: [LocationFix]) -> [LocationFix] {
        let stated = fixes.filter { isStated($0.accuracy) }
        guard stated.contains(where: { ($0.accuracy ?? .infinity) <= PlaceGuess.unknownAccuracy }) else { return fixes }
        return stated
    }

    private static func isStated(_ accuracy: Double?) -> Bool {
        guard let accuracy else { return false }
        return accuracy.isFinite && accuracy > 0
    }

    /// A fix this good (meters) was taken under open sky: outside, at the door.
    public static let outdoorAccuracy = 15.0
    /// The first photos of a stop are the ones from the way in.
    static let arrivalCount = 3
    /// How much more an arrival fix counts in the stop's middle.
    static let arrivalWeight = 3.0

    /// The arrival fixes among `fixes` (in the order they were taken): the sharp ones
    /// (`outdoorAccuracy`) among the first `arrivalCount`. None when the stop starts indoors.
    static func arrivalFixes(_ fixes: [LocationFix]) -> [LocationFix] {
        fixes.prefix(arrivalCount).filter { isStated($0.accuracy) && ($0.accuracy ?? .infinity) <= outdoorAccuracy }
    }

    // MARK: How high up it was

    /// A height vaguer than this (meters) can't tell floors apart, and isn't used.
    public static let maxVerticalAccuracy = 8.0
    /// Photos this close (meters) stand on about the same street. Any further and a hill reads as a
    /// building.
    public static let streetMeters = 100.0
    /// This far above the street (meters, about four floors) is a rooftop.
    public static let rooftopMeters = 12.0
    /// This far below it is a basement.
    public static let basementMeters = 4.0
    /// Photos further apart in time than this weren't the same night.
    public static let sameNight: TimeInterval = 12 * 60 * 60
    /// Score for a place that fits the height, and the same off for one that can't.
    public static let levelBoost = 0.8

    /// How high up the stop with these photos was, or nil when the photos can't say: no reliable
    /// heights, nothing close by to compare to, or a difference within the error.
    public static func level(photoIds: [String], latitude: Double, longitude: Double,
                             among photos: [LocatedAltitude]) -> StopLevel? {
        let ids = Set(photoIds)
        let own = photos.filter { ids.contains($0.photoId) }
        guard let first = own.map(\.takenAt).min() else { return nil }
        let others = photos.filter {
            !ids.contains($0.photoId) && abs($0.takenAt.timeIntervalSince(first)) <= sameNight
                && distanceMeters(latitude, longitude, $0.latitude, $0.longitude) <= streetMeters
        }
        let height = median(own.map(\.altitude.meters)), vague = median(own.map(\.altitude.accuracy))

        // The street: the lowest photo around, the stop's own included (the one from the way in).
        guard let street = (own + others).min(by: { $0.altitude.meters < $1.altitude.meters }) else { return nil }
        let rise = height - street.altitude.meters
        let error = (vague * vague + street.altitude.accuracy * street.altitude.accuracy).squareRoot()
        if rise >= max(rooftopMeters, 2 * error) { return .above }

        // Anything else needs a photo from somewhere else to compare to.
        guard !others.isEmpty else { return nil }
        let around = median(others.map(\.altitude.meters)), aroundVague = median(others.map(\.altitude.accuracy))
        let drop = around - height
        if drop >= max(basementMeters, 1.5 * (vague * vague + aroundVague * aroundVague).squareRoot()) { return .below }
        return rise <= basementMeters ? .street : nil
    }

    private static func median(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[(values.count - 1) / 2]
    }

    /// What a place's name says about its height. Nil for most places.
    static func level(ofPlaceNamed name: String) -> StopLevel? {
        let words = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let high: Set<String> = ["rooftop", "roof", "skybar", "sky", "skyline", "penthouse"]
        let low: Set<String> = ["cellar", "basement", "underground", "downstairs", "subterranean"]
        if !high.isDisjoint(with: words) { return .above }
        if !low.isDisjoint(with: words) { return .below }
        return nil
    }

    /// What a stop's height adds to a place's score: a little for a name that fits, the same off for
    /// one that can't, and 0 for a name that doesn't say (nearly all of them).
    static func boost(name: String, at level: StopLevel) -> Double {
        guard let place = self.level(ofPlaceNamed: name) else { return 0 }
        if place == level { return levelBoost }
        // Photos at street level don't rule out a cellar: the best ones are from outside.
        if level == .street && place == .below { return 0 }
        return -levelBoost
    }
}
