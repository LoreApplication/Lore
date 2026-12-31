import Foundation

// Joining a friend's night when each person logged their own stops. The creator may have fewer
// stops than the person they tagged, or more, or the same. The shared route is the union, in
// night time order: a place both logged once, and each extra stop kept.

/// One stop as the join sees it.
public struct SharedNightJoinStop: Equatable, Sendable {
    public var name: String
    public var timeMinutes: Int?
    public var category: String?
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    public var subtype: String?

    public init(name: String, timeMinutes: Int? = nil, category: String? = nil, area: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil, subtype: String? = nil) {
        self.name = name
        self.timeMinutes = timeMinutes
        self.category = category
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.subtype = subtype
    }

    /// The place as nights compare it: case and extra spaces ignored.
    public var placeKey: String { whoKey(name) }
}

/// One of the invitee's nights, as the join picks among them.
public struct SharedNightJoinNight: Equatable, Sendable {
    public var id: String
    public var date: String
    public var stops: [SharedNightJoinStop]

    public init(id: String, date: String, stops: [SharedNightJoinStop] = []) {
        self.id = id
        self.date = date
        self.stops = stops
    }
}

public enum SharedNightJoin {
    /// Where "I was there" / "Add your side" goes.
    public enum Route: Equatable, Sendable {
        /// Edit night on the copy already ranked from the friend's night.
        case editCopy(String)
        /// A night of yours that date already: the friend's stops go on it, extras stay.
        case addToExisting(nightId: String)
        /// A short copy from the old join, and your own night that date with extra stops.
        /// Merge the union onto yours, in time order, and open that.
        case repairOwnNight(nightId: String)
        /// Rank a copy of the friend's night, with any extra stops of yours merged in.
        case rankCopy
    }

    /// Creator and invitee stops as one route. The same place is kept once (the creator's row,
    /// so the shared night's times stay). Extra stops from either side stay. Sorted by night time.
    public static func merged(creator: [SharedNightJoinStop], invitee: [SharedNightJoinStop]) -> [SharedNightJoinStop] {
        var seen = Set<String>()
        var out: [SharedNightJoinStop] = []
        for stop in creator + invitee {
            let key = stop.placeKey
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(stop)
        }
        return out.enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes ?? 20 * 60)
            let kb = nightTimelineKey(b.element.timeMinutes ?? 20 * 60)
            return ka == kb ? a.offset < b.offset : ka < kb
        }.map(\.element)
    }

    /// The invitee's night on `nightDate`, if they already logged one. Dates compared on yyyy-MM-dd.
    /// Two nights that date: the one that shares a place with the friend's night; else the one
    /// whose time range overlaps the friend's most; else the latest-started. `excluding` skips
    /// the short ranked copy so the original night can be found.
    public static func ownNightId(on nightDate: String?, nights: [SharedNightJoinNight],
                                  friendStops: [SharedNightJoinStop] = [],
                                  excluding: String? = nil) -> String? {
        guard let day = nightDate.map({ String($0.prefix(10)) }), !day.isEmpty else { return nil }
        let skip = excluding?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let candidates = nights.filter {
            String($0.date.prefix(10)) == day && (skip.isEmpty || $0.id.lowercased() != skip)
        }
        guard !candidates.isEmpty else { return nil }
        let friendKeys = Set(friendStops.map(\.placeKey).filter { !$0.isEmpty })
        let shared = candidates.filter { night in
            night.stops.contains { friendKeys.contains($0.placeKey) }
        }
        let pool = shared.isEmpty ? candidates : shared
        return pool.max { a, b in
            let oa = overlapMinutes(a.stops, friendStops)
            let ob = overlapMinutes(b.stops, friendStops)
            if oa != ob { return oa < ob }
            let sa = startKey(a.stops)
            let sb = startKey(b.stops)
            if sa != sb { return sa < sb }
            return a.id.lowercased() > b.id.lowercased()
        }?.id
    }

    /// Kept for callers that only have id and date. Prefer `nights` with stops.
    public static func ownNightId(on nightDate: String?, evenings: [(id: String, date: String)]) -> String? {
        ownNightId(on: nightDate, nights: evenings.map { SharedNightJoinNight(id: $0.id, date: $0.date) })
    }

    /// True when the ranked copy is missing a place that your own night that date still has.
    public static func copyIsShort(copyStops: [SharedNightJoinStop], ownStops: [SharedNightJoinStop]) -> Bool {
        let copyKeys = Set(copyStops.map(\.placeKey).filter { !$0.isEmpty })
        return ownStops.contains { !$0.placeKey.isEmpty && !copyKeys.contains($0.placeKey) }
    }

    /// A ranked copy wins, unless it is the short copy from the old join and your own night
    /// that date still has extra stops: then repair onto yours. Else a night of yours that
    /// date: add onto it. Else rank a copy.
    public static func route(knownCopy: String?, ownNightId: String?,
                             copyStops: [SharedNightJoinStop] = [],
                             ownStops: [SharedNightJoinStop] = []) -> Route {
        let copy = knownCopy?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let own = ownNightId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !copy.isEmpty, !own.isEmpty, copy.lowercased() != own.lowercased(),
           copyIsShort(copyStops: copyStops, ownStops: ownStops) {
            return .repairOwnNight(nightId: own)
        }
        if !copy.isEmpty {
            return .editCopy(copy)
        }
        if !own.isEmpty {
            return .addToExisting(nightId: own)
        }
        return .rankCopy
    }

    /// Minutes the two nights' time ranges share. A single stop is a point; a point inside
    /// the other range counts as 1 so a shared start still beats no overlap.
    static func overlapMinutes(_ a: [SharedNightJoinStop], _ b: [SharedNightJoinStop]) -> Int {
        guard let ra = timeRange(a), let rb = timeRange(b) else { return 0 }
        let start = max(ra.start, rb.start)
        let end = min(ra.end, rb.end)
        if end > start { return end - start }
        if end == start { return 1 }
        return 0
    }

    static func startKey(_ stops: [SharedNightJoinStop]) -> Int {
        stops.compactMap { $0.timeMinutes.map(nightTimelineKey) }.min() ?? nightTimelineKey(20 * 60)
    }

    private static func timeRange(_ stops: [SharedNightJoinStop]) -> (start: Int, end: Int)? {
        let keys = stops.compactMap { $0.timeMinutes.map(nightTimelineKey) }
        guard let start = keys.min(), let end = keys.max() else { return nil }
        return (start, end)
    }
}
