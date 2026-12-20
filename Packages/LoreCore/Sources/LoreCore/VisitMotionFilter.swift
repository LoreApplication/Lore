import Foundation

// MARK: - A stop, or just passing
//
// Core Location's visits (CLVisit) sometimes include a platform, a red light or a block walked
// slowly. The phone also remembers how it was moving for the past 7 days (Core Motion): still, on
// foot, or riding. Put together, a visit spent mostly still is a stop, and one spent riding or
// walking isn't (`VisitMotionFilter.read`).
//
// It leans towards keeping. Motion is wrong often enough (a dance floor reads as walking, a boat as
// a car) that it only drops a short visit, never a long one, and with no motion to go by, a visit is
// judged by how long it lasted, as before. How long is always the visit's own arrival and departure.
//
// The app reads Core Motion on the phone (`MotionActivityReader`, LoreApp/DeepvisionDevice.swift).
// Nothing here is sent or kept. A visit's reading is one of Deepvision's hints
// (`DeepvisionSignals.visit`): a stop the phone stayed still for is surer sooner.

/// How the phone was moving, from `startsAt` until the next sample (one CMMotionActivity).
public struct MotionSample: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case stationary, walking, running, cycling, automotive, unknown
    }
    public enum Confidence: Int, Comparable, Sendable {
        case low, medium, high
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public let startsAt: Date
    public let kind: Kind
    public let confidence: Confidence

    public init(startsAt: Date, kind: Kind, confidence: Confidence = .high) {
        self.startsAt = startsAt
        self.kind = kind
        self.confidence = confidence
    }

    /// From Core Motion's own flags for one activity (CMMotionActivity) and its confidence (0 low,
    /// 1 medium, 2 high, as CMMotionActivityConfidence). More than one flag can be set: a car at a
    /// red light is both riding and still. The ride wins, then being on foot, then still, so a
    /// pause in traffic stays part of the ride.
    public init(startsAt: Date, stationary: Bool, walking: Bool, running: Bool, cycling: Bool, automotive: Bool,
                confidence: Int) {
        let kind: Kind
        if automotive {
            kind = .automotive
        } else if cycling {
            kind = .cycling
        } else if running {
            kind = .running
        } else if walking {
            kind = .walking
        } else if stationary {
            kind = .stationary
        } else {
            kind = .unknown
        }
        self.init(startsAt: startsAt, kind: kind, confidence: Confidence(rawValue: confidence) ?? .low)
    }

    /// Says something: not unknown, and not a guess.
    var counts: Bool { kind != .unknown && confidence > .low }
    var isRide: Bool { counts && (kind == .automotive || kind == .cycling) }
}

/// What a visit turned out to be.
public struct VisitReading: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// Mostly still, or there long enough that it doesn't matter.
        case stopped
        /// Motion didn't say, so it's judged by how long it lasted.
        case durationOnly
        /// Under `VisitMotionFilter.minDwell`.
        case tooShort
        case walkedPast
        case rodePast
    }
    public enum Confidence: Equatable, Sendable { case low, medium, high }

    public let verdict: Verdict
    /// Whole minutes between the visit's arrival and departure.
    public let dwellMinutes: Int
    public let confidence: Confidence

    public var isStop: Bool { verdict == .stopped || verdict == .durationOnly }
}

public enum VisitMotionFilter {
    /// A visit shorter than this is noise, whatever the motion (as in the morning draft).
    public static let minDwell = NightDraftRules.minVisitDwell
    /// Motion has to cover this share of a visit to have a say.
    static let minCoverage = 0.5
    /// A visit is a ride or a walk when this share of it was.
    static let passingShare = 0.5
    /// Still for this long in one go means it was a stop, whatever the rest was: longer for a ride
    /// (traffic, a held train) than on foot.
    static let stillInRide: TimeInterval = 10 * 60
    static let stillOnFoot: TimeInterval = 5 * 60
    /// A visit this long is never a ride or a walk past: the phone stayed put.
    static let maxRide: TimeInterval = 60 * 60
    static let maxWalk = NightDraftRules.sureDwell
    /// Riding for less than this doesn't count as a ride: a blip.
    static let minRide: TimeInterval = 2 * 60

    /// What the visit from `arrival` to `departure` was, given how the phone moved around then.
    /// `samples` in any order; each lasts until the next.
    public static func read(arrival: Date, departure: Date, samples: [MotionSample]) -> VisitReading {
        let dwell = max(0, departure.timeIntervalSince(arrival))
        func reading(_ verdict: VisitReading.Verdict, _ confidence: VisitReading.Confidence) -> VisitReading {
            VisitReading(verdict: verdict, dwellMinutes: Int((dwell / 60).rounded()), confidence: confidence)
        }
        guard dwell >= minDwell else { return reading(.tooShort, .high) }

        var still = 0.0, longestStill = 0.0, onFoot = 0.0, riding = 0.0
        for run in runs(samples, from: arrival, to: departure) {
            let length = run.interval.duration
            switch run.kind {
            case .stationary:
                still += length
                longestStill = max(longestStill, length)
            case .walking, .running: onFoot += length
            case .automotive, .cycling: riding += length
            case .unknown: break
            }
        }
        let known = still + onFoot + riding
        guard known >= minCoverage * dwell else { return reading(.durationOnly, .low) }
        if riding >= passingShare * known, dwell < maxRide, longestStill < stillInRide {
            return reading(.rodePast, riding >= 0.8 * known ? .high : .medium)
        }
        // On foot for half of it, or moving one way and another with hardly a pause.
        if onFoot + riding >= passingShare * known, dwell < maxWalk, longestStill < stillOnFoot {
            return reading(.walkedPast, onFoot + riding >= 0.8 * known ? .high : .medium)
        }
        return reading(.stopped, still >= 0.6 * known ? .high : .medium)
    }

    /// The samples as stretches inside `from`...`to`, back-to-back ones of one kind joined. One that
    /// doesn't count (`MotionSample.counts`) is `.unknown`.
    private static func runs(_ samples: [MotionSample], from: Date,
                             to: Date) -> [(kind: MotionSample.Kind, interval: DateInterval)] {
        let ordered = samples.sorted { $0.startsAt < $1.startsAt }
        var out: [(kind: MotionSample.Kind, interval: DateInterval)] = []
        for (i, s) in ordered.enumerated() {
            let start = max(s.startsAt, from)
            let end = min(i + 1 < ordered.count ? ordered[i + 1].startsAt : to, to)
            guard end > start else { continue }
            let kind = s.counts ? s.kind : .unknown
            if let last = out.last, last.kind == kind, last.interval.end == start {
                out[out.count - 1].interval = DateInterval(start: last.interval.start, end: end)
            } else {
                out.append((kind, DateInterval(start: start, end: end)))
            }
        }
        return out
    }

    // MARK: Before the night's stops are worked out

    /// The visit log without visits the phone rode or walked through. One still going (no departure)
    /// stays, and so does a short one: the draft has its own rule for those.
    public static func leavingOutPassing(_ visits: [DraftVisit], samples: [MotionSample]) -> [DraftVisit] {
        guard !samples.isEmpty else { return visits }
        return visits.filter { v in
            guard let departure = v.departure else { return true }
            let verdict = read(arrival: v.arrival, departure: departure, samples: samples).verdict
            return verdict != .rodePast && verdict != .walkedPast
        }
    }

    /// When the phone was riding (a car, a train, a bike), each at least `minRide` long.
    static func rides(_ samples: [MotionSample]) -> [DateInterval] {
        guard let first = samples.map(\.startsAt).min(), let last = samples.map(\.startsAt).max(), last > first
        else { return [] }
        var out: [DateInterval] = []
        for run in runs(samples, from: first, to: last) where run.kind == .automotive || run.kind == .cycling {
            if let previous = out.last, previous.end == run.interval.start {
                out[out.count - 1] = DateInterval(start: previous.start, end: run.interval.end)
            } else {
                out.append(run.interval)
            }
        }
        return out.filter { $0.duration >= minRide }
    }

    /// For "Add past nights": the photos not taken on a ride, so one from the cab isn't a stop.
    public static func leavingOutRides(_ photos: [ImportPhoto], samples: [MotionSample]) -> [ImportPhoto] {
        let rides = rides(samples)
        guard !rides.isEmpty else { return photos }
        return photos.filter { p in !rides.contains { $0.contains(p.takenAt) } }
    }

    /// For the morning draft: a photo taken on a ride loses its place and keeps its time, so it goes
    /// with the stop nearest in time instead of making one of its own.
    public static func unplacingRides(_ photos: [DraftPhoto], samples: [MotionSample]) -> [DraftPhoto] {
        let rides = rides(samples)
        guard !rides.isEmpty else { return photos }
        return photos.map { p in
            rides.contains { $0.contains(p.takenAt) }
                ? DraftPhoto(id: p.id, takenAt: p.takenAt, isScreenshot: p.isScreenshot, isVideo: p.isVideo) : p
        }
    }
}
