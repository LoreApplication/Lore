import Foundation

/// What Explore is showing: the neighborhoods you go out in, or around you.
public enum ExploreScope: String, CaseIterable, Identifiable {
    case home
    /// Only after a tap on the location button.
    case nearMe

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .home: return "Your neighborhoods"
        case .nearMe: return "Near me"
        }
    }

    /// Explore always opens on your home area, whether or not location is allowed (Noah, Dec 23).
    public static let opening = ExploreScope.home

    /// Whose nights show: around you once you've asked and there's a fix, else your home area's.
    public func reach(home: ExploreHome, you: ExploreCoordinate?) -> ExploreReach {
        guard self == .nearMe, let you, you.isValid else { return home.reach }
        return home.reach.around(you)
    }

    /// What the map frames.
    public func region(home: ExploreHome, you: ExploreCoordinate?) -> ExploreRegion {
        guard self == .nearMe, let you, let around = ExploreBrowse.nearMe(you) else { return home.region }
        return around
    }

    /// Whether a fix from the blue dot may move the map: only the one the location button is
    /// waiting for (`awaited`), and not once you've opened something or moved the map (`inUse`).
    /// Never on open, and never because you've gone somewhere.
    public func followsFix(awaited: Bool, inUse: Bool) -> Bool {
        self == .nearMe && awaited && !inUse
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

    /// How far your home area must have moved to frame the map again, in meters: your nights
    /// finished loading after Explore opened, and they're somewhere else.
    public static let reframeMeters = 5_000.0

    /// True when the home area moved far enough to frame it again. One more night only nudges it.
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

    /// The nights the map's focus is built from: the window's, plus the open night when the list
    /// filled it in from another window (`ExploreListOrder.filled`). The map draws only what it is
    /// handed, so without this the open night's places were missing.
    public static func withSelected(_ inWindow: [ExploreRoute], from listed: [ExploreRoute],
                                    selectedId: String?) -> [ExploreRoute] {
        guard let selectedId, !inWindow.contains(where: { $0.id == selectedId }),
              let chosen = listed.first(where: { $0.id == selectedId }) else { return inWindow }
        return inWindow + [chosen]
    }

    /// The map around you: about 3 km across, nudged down so the sheet doesn't cover you.
    public static func nearMe(_ c: ExploreCoordinate) -> ExploreRegion? {
        guard c.isValid else { return nil }
        let delta = 0.03
        return ExploreRegion(center: ExploreCoordinate(latitude: c.latitude - delta * 0.18, longitude: c.longitude),
                             latitudeDelta: delta * 1.35, longitudeDelta: delta)
    }
}

/// Explore's list: four sections, always in this order (Noah, Dec 23). An empty one isn't shown.
public enum ExploreSection: Equatable, Hashable, CaseIterable {
    /// What the area has been up to: its neighborhoods, its popular places and crowd favorites.
    case nearby
    /// Your people's nights.
    case people
    /// A plan from your saved places, Lore's picks and the curated shelves.
    case places
    /// Your own nights.
    case yours

    /// The first is named for the time tab that's picked, so it's always true.
    public func title(_ window: ExploreTimeWindow) -> String {
        switch self {
        case .nearby: return window.label + " near you"
        case .people: return "Your people"
        case .places: return "Places to try"
        case .yours: return "Your nights"
        }
    }
}

/// What fills Explore's list. It never says there isn't enough data: what's empty just isn't shown.
public enum ExploreListOrder {
    /// The nights a list section shows: the window's, or, while the city layers have nothing
    /// for this window (they answer only above their privacy floors) and the window has none of
    /// these, the first `limit` from any window, so the list is never empty.
    public static func filled(inWindow: [ExploreRoute], all: [ExploreRoute], cityLayersEmpty: Bool,
                              limit: Int = 10) -> [ExploreRoute] {
        inWindow.isEmpty && cityLayersEmpty ? Array(all.prefix(limit)) : inWindow
    }

    /// The card's swipe order, in the list's order (`ExploreBrowse.order` takes it from here).
    public static func browseGroups(people: [ExploreRoute], crowd: [ExploreRoute], picks: [ExploreRoute],
                                    yours: [ExploreRoute]) -> [[ExploreRoute]] {
        ExploreSection.allCases.map { section in
            switch section {
            case .nearby: return crowd
            case .people: return people
            case .places: return picks
            case .yours: return yours
            }
        }
    }
}
