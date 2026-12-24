import Foundation

/// Last night's draft is built again when photos are allowed part way through it. The stops come
/// back with new ids and times, so what was already answered on them is carried over by where and
/// when each stop was.
public enum DraftRebuild {
    /// Where the phone was, and when, for one stop of a draft.
    public struct Spot: Equatable {
        public let id: String
        public let latitude: Double
        public let longitude: Double
        public let arrival: Date
        public let departure: Date
        /// False when only the time is known: a draft put back after Lore was closed keeps no record of
        /// where the phone was. Found again by when it began.
        public let hasPlace: Bool

        public init(id: String, latitude: Double, longitude: Double, arrival: Date, departure: Date,
                    hasPlace: Bool = true) {
            self.hasPlace = hasPlace
            self.id = id
            self.latitude = latitude
            self.longitude = longitude
            self.arrival = arrival
            self.departure = max(arrival, departure)
        }

        /// The time between two stops: 0 when they overlap.
        func gap(to other: Spot) -> TimeInterval {
            max(0, max(arrival, other.arrival).timeIntervalSince(min(departure, other.departure)))
        }
    }

    /// How far apart, and how long apart, two readings of one stop can be. Photos move a stop's
    /// spot and its times a little.
    public static let sameStopMeters = 150.0
    public static let sameStopGap: TimeInterval = 30 * 60

    /// Which new stop each old one is (old id to new id). Each stop is used once, the closest
    /// pair first; an old stop the new draft doesn't have isn't in the answer.
    public static func matches(old: [Spot], new: [Spot]) -> [String: String] {
        var pairs: [(old: Int, new: Int, gap: TimeInterval, meters: Double)] = []
        for (i, a) in old.enumerated() {
            for (j, b) in new.enumerated() {
                let gap = a.gap(to: b)
                guard gap <= sameStopGap else { continue }
                if !a.hasPlace {
                    // On the same phone's visits and photos, the same stop begins when it did.
                    let apart = abs(a.arrival.timeIntervalSince(b.arrival))
                    if gap == 0, apart <= sameStopGap { pairs.append((i, j, gap, apart)) }
                    continue
                }
                let meters = distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude)
                if meters <= sameStopMeters { pairs.append((i, j, gap, meters)) }
            }
        }
        pairs.sort { ($0.gap, $0.meters, $0.old, $0.new) < ($1.gap, $1.meters, $1.old, $1.new) }
        var out: [String: String] = [:]
        var usedOld = Set<Int>()
        var usedNew = Set<Int>()
        for pair in pairs where !usedOld.contains(pair.old) && !usedNew.contains(pair.new) {
            usedOld.insert(pair.old)
            usedNew.insert(pair.new)
            out[old[pair.old].id] = new[pair.new].id
        }
        return out
    }
}
