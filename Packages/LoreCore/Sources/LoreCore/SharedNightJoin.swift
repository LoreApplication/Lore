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

public enum SharedNightJoin {
    /// Where "I was there" / "Add your side" goes.
    public enum Route: Equatable, Sendable {
        /// Edit night on the copy already ranked from the friend's night.
        case editCopy(String)
        /// A night of yours that date already: the friend's stops go on it, extras stay.
        case addToExisting(nightId: String)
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
    public static func ownNightId(on nightDate: String?, evenings: [(id: String, date: String)]) -> String? {
        guard let day = nightDate.map({ String($0.prefix(10)) }), !day.isEmpty else { return nil }
        return evenings.first { String($0.date.prefix(10)) == day }?.id
    }

    /// A ranked copy wins. Else a night of yours that date: add onto it. Else rank a copy.
    public static func route(knownCopy: String?, ownNightId: String?) -> Route {
        if let copy = knownCopy?.trimmingCharacters(in: .whitespacesAndNewlines), !copy.isEmpty {
            return .editCopy(copy)
        }
        if let own = ownNightId?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty {
            return .addToExisting(nightId: own)
        }
        return .rankCopy
    }
}
