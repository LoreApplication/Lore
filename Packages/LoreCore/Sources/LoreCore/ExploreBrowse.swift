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

    /// The routes the map draws for your people: the window's, plus the open night when the list
    /// filled it in from another window (`ExploreListOrder.filled`). The map draws only what it is
    /// handed, so without this the open night had no line, pins or faces.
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

/// The sections of Explore's list.
public enum ExploreSection: Equatable, Hashable, CaseIterable {
    /// "From your people": your people's nights.
    case people
    case trends
    /// "Popular near you" (`popular_spots`).
    case popular
    case crowd
    case picks
    /// "Your nights".
    case yours
}

/// What Explore's list leads with, and what fills it, so it is always about you, friends or no
/// friends. It never says there isn't enough data: what's empty just isn't shown.
public enum ExploreListOrder {
    /// Your people lead once this many people you follow have posted nights. Before that, what's
    /// popular near you and Picks do, and your people's nights come after them.
    public static let friendsLeadAt = 3
    /// Was "Hot right now".
    public static let popularTitle = "Popular near you"

    public static func sections(postingFriends: Int) -> [ExploreSection] {
        postingFriends >= friendsLeadAt
            ? [.people, .trends, .popular, .crowd, .picks, .yours]
            : [.popular, .picks, .people, .trends, .crowd, .yours]
    }

    /// People you follow with a posted night: the different owners of their nights.
    public static func postingFriends(_ friendRoutes: [ExploreRoute]) -> Int {
        Set(friendRoutes.compactMap { $0.ownerId?.lowercased() }).count
    }

    /// The nights a list section shows: the window's, or, while the city layers have nothing
    /// for this window (they answer only above their privacy floors) and the window has none of
    /// these, the first `limit` from any window, so the list is never empty.
    public static func filled(inWindow: [ExploreRoute], all: [ExploreRoute], cityLayersEmpty: Bool,
                              limit: Int = 10) -> [ExploreRoute] {
        inWindow.isEmpty && cityLayersEmpty ? Array(all.prefix(limit)) : inWindow
    }

    /// The card's swipe order, in the list's order (`ExploreBrowse.order` takes it from here).
    public static func browseGroups(postingFriends: Int, people: [ExploreRoute], crowd: [ExploreRoute],
                                    picks: [ExploreRoute], yours: [ExploreRoute]) -> [[ExploreRoute]] {
        sections(postingFriends: postingFriends).compactMap { section in
            switch section {
            case .people: return people
            case .crowd: return crowd
            case .picks: return picks
            case .yours: return yours
            case .trends, .popular: return nil
            }
        }
    }
}
