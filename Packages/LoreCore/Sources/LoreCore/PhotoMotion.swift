import Foundation

// MARK: - Photos taken on the way
//
// Photos from a cab, a bridge or the walk between two bars aren't a place you went, and now and
// then a phone puts one photo blocks from where it was taken. `PhotoMotion.unsettled` finds both,
// from nothing but when and where each photo was taken, so neither photo flow makes a stop of them
// or lets them pull a stop's middle toward the street.

public enum PhotoMotion {
    /// Photos this close together in time and place are one moment: five of the same toast.
    static let momentSeconds: TimeInterval = 30
    static let momentMeters = 100.0
    /// On foot: this fast (meters per second) between photos at most `walkGap` apart. A slow walk
    /// is 1. After a longer gap, the same distance could be a drink and then a short walk.
    static let walkSpeed = 0.7
    static let walkGap: TimeInterval = 3 * 60
    /// In a car or on a train: this fast between photos at most `rideGap` apart.
    static let rideSpeed = 4.0
    static let rideGap: TimeInterval = 10 * 60
    /// A lone photo this far from where you were just before and just after is a bad location, when
    /// before and after are one place and at most `strayGap` apart.
    static let strayMeters = 120.0
    static let strayGap: TimeInterval = 30 * 60
    /// A lone photo on the way from one place to the next: the whole hop took at most `hopGap`, and
    /// covering it took a steady walk or faster the whole time (`hopSpeed`, meters per second), so
    /// there was no time to have stopped where the photo was taken. One photo can be a stop now
    /// (`NightImportConfig.minPhotosPerStop`), so this is what keeps the one from the cab out.
    static let hopGap: TimeInterval = 30 * 60
    static let hopSpeed = 1.0
    /// A photo whose own fix says the phone was going this fast (meters per second, about 11 km/h:
    /// faster than anyone walks) was taken on a ride.
    public static let rideFixSpeed = 3.0

    /// The phone was riding when this photo was taken, by the speed its own fix recorded
    /// (`CLLocation.speed`, EXIF GPSSpeed). Nil or negative: the fix didn't say.
    public static func isRiding(speed: Double?) -> Bool {
        guard let speed, speed.isFinite else { return false }
        return speed >= rideFixSpeed
    }

    /// A photo with nothing else at its spot whose own fix says this fast (meters per second, about
    /// 7 km/h: a jog, or a cab in traffic) wasn't taken standing somewhere. Slower than
    /// `rideFixSpeed`, so it only counts for a photo that would be a stop all by itself: among
    /// others at the same spot, a fix can drift this much.
    public static let loneRideFixSpeed = 2.0

    /// A lone photo's own fix says the phone was moving too fast to be at a place
    /// (`loneRideFixSpeed`). Nil or negative: the fix didn't say.
    public static func isDrifting(speed: Double?) -> Bool {
        guard let speed, speed.isFinite else { return false }
        return speed >= loneRideFixSpeed
    }

    /// A few photos taken at once.
    private struct Moment {
        var indices: [Int]
        var first: Int { indices[0] }
        var last: Int { indices[indices.count - 1] }
    }

    /// The photos (by index in `photos`, which are oldest first) taken on the move, and lone ones
    /// with a location that can't be right. The first and last photos are never on the move:
    /// there's nothing on the other side to tell.
    static func unsettled(_ photos: [(takenAt: Date, fix: LocationFix)]) -> Set<Int> {
        var moments: [Moment] = []
        for (i, p) in photos.enumerated() {
            if let now = moments.last, p.takenAt.timeIntervalSince(photos[now.last].takenAt) <= momentSeconds,
               meters(photos[now.first].fix, p.fix) <= momentMeters {
                moments[moments.count - 1].indices.append(i)
            } else {
                moments.append(Moment(indices: [i]))
            }
        }
        guard moments.count >= 3 else { return [] }

        var out: Set<Int> = []
        for m in 1..<(moments.count - 1) {
            let before = photos[moments[m - 1].last], after = photos[moments[m + 1].first]
            let first = photos[moments[m].first], last = photos[moments[m].last]
            let there = meters(before.fix, first.fix), back = meters(last.fix, after.fix)
            let across = meters(before.fix, after.fix)
            let seconds = max(1, after.takenAt.timeIntervalSince(before.takenAt))
            // Passing through: moving on both sides and still going the same way, further than
            // vague locations explain.
            let passing = isMoving(there, in: first.takenAt.timeIntervalSince(before.takenAt))
                && isMoving(back, in: after.takenAt.timeIntervalSince(last.takenAt))
                && across > max(there, back) && apart(before.fix, after.fix) / seconds >= walkSpeed
            let stray = moments[m].indices.count == 1 && across <= strayMeters && seconds <= strayGap
                && apart(before.fix, first.fix) > strayMeters && apart(last.fix, after.fix) > strayMeters
            // One photo between two other places, with no time to have stayed: the whole hop was
            // spent moving, and this was taken on the way.
            let hop = there + back
            let onTheWay = moments[m].indices.count == 1 && seconds <= hopGap
                && apart(before.fix, first.fix) > strayMeters && apart(last.fix, after.fix) > strayMeters
                && across > max(there, back) && hop / seconds >= hopSpeed
            if passing || stray || onTheWay { out.formUnion(moments[m].indices) }
        }
        return out
    }

    /// Too far apart for the time between them to have stayed anywhere in between.
    private static func isMoving(_ meters: Double, in time: TimeInterval) -> Bool {
        let seconds = max(1, time)
        let speed = meters / seconds
        return (seconds <= walkGap && speed >= walkSpeed) || (seconds <= rideGap && speed >= rideSpeed)
    }

    private static func meters(_ a: LocationFix, _ b: LocationFix) -> Double {
        distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude)
    }

    /// The least two photos can be apart (meters), given how vague each location is.
    private static func apart(_ a: LocationFix, _ b: LocationFix) -> Double {
        max(0, meters(a, b) - PlaceGuess.meters(a.accuracy) - PlaceGuess.meters(b.accuracy))
    }
}
