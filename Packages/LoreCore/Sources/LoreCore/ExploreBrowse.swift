import Foundation

/// What Explore's map frames: where you are, or every night from your people.
public enum ExploreScope: String, CaseIterable, Identifiable {
    case nearMe
    case friends

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .nearMe: return "Near me"
        case .friends: return "Friends' nights"
        }
    }

    /// Explore opens on where you are when location is allowed, else on your people's nights.
    public static func start(locationAllowed: Bool) -> ExploreScope {
        locationAllowed ? .nearMe : .friends
    }
}

/// Swiping between nights on Explore's card.
public enum ExploreBrowse {
    /// The nights to swipe through, in the sheet's list order (your people's, crowd favorites,
    /// Picks, your own), each once. Near me puts the night that starts closest to you first; a
    /// night with no placed stop keeps its place after the placed ones.
    public static func order(_ groups: [[ExploreRoute]], near: ExploreCoordinate? = nil) -> [ExploreRoute] {
        var seen = Set<String>()
        let all = groups.joined().filter { seen.insert($0.id).inserted }
        guard let near, near.isValid else { return all }
        let indexed = Array(all.enumerated())
        return indexed.sorted { a, b in
            let da = a.element.stops.first.map { $0.coordinate.distance(to: near) }
            let db = b.element.stops.first.map { $0.coordinate.distance(to: near) }
            switch (da, db) {
            case let (x?, y?): return x != y ? x < y : a.offset < b.offset
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// How far a new fix must be from the one Near me framed to frame the map again, in meters.
    /// The first fix is often iOS's cached one, from wherever the phone last was.
    public static let reframeMeters = 5_000.0

    /// True when a fix from the blue dot should move the map: the first one, or one far from the
    /// last (a cached fix from another city, then the real one). A small move only reorders.
    public static func shouldReframe(previous: ExploreCoordinate?, new: ExploreCoordinate) -> Bool {
        guard let previous else { return true }
        return previous.distance(to: new) > reframeMeters
    }

    /// The id `step` places from `id` (1 = next, -1 = previous), or nil past either end.
    public static func neighbor(of id: String?, in ids: [String], step: Int) -> String? {
        guard let id, let i = ids.firstIndex(of: id) else { return nil }
        let j = i + step
        return ids.indices.contains(j) ? ids[j] : nil
    }

    /// "2 of 9" over the card, or nil for a night that isn't in the list (or a list of one).
    public static func position(of id: String?, in ids: [String]) -> String? {
        guard ids.count > 1, let id, let i = ids.firstIndex(of: id) else { return nil }
        return "\(i + 1) of \(ids.count)"
    }

    /// The map around you: about 3 km across, nudged down so the sheet doesn't cover you.
    public static func nearMe(_ c: ExploreCoordinate) -> ExploreRegion? {
        guard c.isValid else { return nil }
        let delta = 0.03
        return ExploreRegion(center: ExploreCoordinate(latitude: c.latitude - delta * 0.18, longitude: c.longitude),
                             latitudeDelta: delta * 1.35, longitudeDelta: delta)
    }
}
