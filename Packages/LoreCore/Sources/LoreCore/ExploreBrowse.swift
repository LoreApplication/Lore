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
    /// The groups' nights in the order they come, each once.
    public static func order(_ groups: [[ExploreRoute]]) -> [ExploreRoute] {
        var seen = Set<String>()
        return groups.joined().filter { seen.insert($0.id).inserted }
    }

    /// The card the row belongs on after its nights changed (a refresh, a block), when you'd swiped to
    /// `stopped`. A row keeps only how far it was scrolled, so a new night in front of it used to leave
    /// one card on screen and another's route on the map. The same card wherever it is now; the first
    /// when that night is gone; nil to leave the row alone (you never swiped, or nothing is left).
    public static func rowCard(stopped: String?, in ids: [String]) -> String? {
        guard let stopped else { return nil }
        return ids.contains(stopped) ? stopped : ids.first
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

    /// The nights the map's focus is built from: the open area's, plus the open night when it isn't
    /// one of them. The map draws only what it is handed, so without this its places were missing.
    public static func withSelected(_ inArea: [ExploreRoute], from listed: [ExploreRoute],
                                    selectedId: String?) -> [ExploreRoute] {
        guard let selectedId, !inArea.contains(where: { $0.id == selectedId }),
              let chosen = listed.first(where: { $0.id == selectedId }) else { return inArea }
        return inArea + [chosen]
    }

    /// The map around you: about 3 km across, nudged down so the sheet doesn't cover you.
    public static func nearMe(_ c: ExploreCoordinate) -> ExploreRegion? {
        guard c.isValid else { return nil }
        let delta = 0.03
        return ExploreRegion(center: ExploreCoordinate(latitude: c.latitude - delta * 0.18, longitude: c.longitude),
                             latitudeDelta: delta * 1.35, longitudeDelta: delta)
    }
}

/// Explore's list, pulled up: its sections, each shown only when it has something in it.
public enum ExploreSection: Equatable, Hashable, CaseIterable {
    /// Your friends' nights; with none here, the way to find friends.
    case people
    /// The places those nights add up to (`ExploreFriendPlace`).
    case friendPlaces
    /// What the area has been up to: its popular places and crowd favorites.
    case nearby
    /// A plan from your saved places, Lore's picks and the curated shelves.
    case places
    /// Your own nights.
    case yours

    /// Friends first. With no friend's night here, what there is to open comes before what isn't yet.
    public static func order(hasFriends: Bool) -> [ExploreSection] {
        hasFriends ? [.people, .friendPlaces, .nearby, .places, .yours] : [.nearby, .people, .places, .yours]
    }

    /// None of them says when: each section's nights and places are from more than one day.
    public var title: String {
        switch self {
        case .people: return "Your friends' nights"
        case .friendPlaces: return ExplorePeekCopy.placesTitle
        case .nearby: return "Popular around here"
        case .places: return "Places to try"
        case .yours: return "Your nights"
        }
    }
}
