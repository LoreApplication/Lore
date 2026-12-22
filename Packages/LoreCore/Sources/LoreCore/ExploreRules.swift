import Foundation

// Explore's rules from the second Launch 1.1 audit (item 18): when the map may move on its own,
// which answers are asked for again, what a neighbourhood or a place in the week's sections
// opens, and what leaves the map when you unfollow someone. Foundation only (ExploreRulesTests).

// MARK: - The map after a load

public enum ExploreFirstFrame {
    /// Whether the map may frame itself once Explore's load is over. Not when something was
    /// opened while it loaded, or the map was sent to a place: it used to yank the camera back
    /// out to the city under an open night.
    /// Nor when the person moved the map while it loaded (`movedByHand`).
    public static func frames(focusOpen: Bool, atPlace: Bool, movedByHand: Bool = false) -> Bool {
        !focusOpen && !atPlace && !movedByHand
    }

    /// Whether to frame the map before the load too, so it opens where it will stay: only when
    /// there's something to frame already (`knowsWhere`: you, or the nights from last time), and
    /// not when a night or an area is about to open.
    public static func framesBeforeLoad(knowsWhere: Bool, opensOnNight: Bool, focusOpen: Bool,
                                        atPlace: Bool, movedByHand: Bool) -> Bool {
        knowsWhere && !opensOnNight
            && frames(focusOpen: focusOpen, atPlace: atPlace, movedByHand: movedByHand)
    }
}

public enum ExploreRefreshRule {
    /// How old Explore's nights may be before coming back to Lore loads them again.
    public static let staleAfter: TimeInterval = 10 * 60

    /// Whether to load again on coming back to Lore with Explore on screen. Never loaded (or the
    /// load failed): yes.
    public static func isDue(loadedAt: Date?, now: Date) -> Bool {
        guard let loadedAt else { return true }
        let age = now.timeIntervalSince(loadedAt)
        // A clock set back reads as a load from the future: load again rather than never.
        return age >= staleAfter || age < 0
    }
}

extension ExploreModulesState {
    /// Whether the answer on screen is this window's but for somewhere the map has since left.
    /// The map often moves (to you) while the first answer is out, and that move was only
    /// remembered, so the layers stayed around where Explore opened until the next pan.
    public func isLeftBehind(window: ExploreTimeWindow, center: ExploreCoordinate) -> Bool {
        guard let key, key.window == window else { return false }
        return needsReload(window: window, center: center)
    }
}

// MARK: - Following and unfollowing

public enum ExploreFollowChange: Equatable {
    /// That person's nights leave the map now.
    case remove(ownerId: String)
    /// Their nights may be on the map now: load.
    case reload
    case nothing

    /// What a follow button's new state ("none", "requested", "following") does to Explore's
    /// nights.
    public static func make(userId: String?, state: String?) -> ExploreFollowChange {
        guard let userId, !userId.isEmpty else { return .nothing }
        switch state {
        case "none": return .remove(ownerId: userId)
        case "following": return .reload
        default: return .nothing
        }
    }
}

// MARK: - The week's neighbourhoods and places

/// What a neighbourhood's row or pill in the week's sections does to the map.
public enum ExploreAreaOpen: Equatable {
    /// It glows: open it.
    case area(String)
    /// It doesn't: show it on the map.
    case region(ExploreRegion)
    /// Not a neighbourhood Lore knows.
    case nothing

    /// How wide the map is framed around a neighbourhood that isn't glowing.
    public static let areaDelta = 0.022

    /// `name` is a neighbourhood's name as the week's data has it; the catalogue's names for the
    /// same place ("Financial District" for "FiDi") count too. A pill came from the picks, which
    /// never glow, so most of them did nothing at all when tapped.
    public static func action(name: String, highlightIds: Set<String>,
                              table: [ExploreNeighbourhood] = ExploreNeighbourhoods.newYork) -> ExploreAreaOpen {
        let exact = "hood:" + name
        if highlightIds.contains(exact) { return .area(exact) }
        guard let hood = table.first(where: { ExploreShelves.matches(name, $0.name) }) else { return .nothing }
        let id = "hood:" + hood.name
        if highlightIds.contains(id) { return .area(id) }
        return .region(ExploreRegion(center: hood.center, latitudeDelta: areaDelta, longitudeDelta: areaDelta))
    }
}

/// Where a place in the week's sections is, from what Explore already holds. Their cards were
/// buttons that did nothing.
public enum ExplorePlaceFinder {
    /// The first of `places` with this name (`WeekPlace.key`) and a spot on the map. When more
    /// than one place has the name, the one in `area` wins.
    public static func coordinate(name: String, area: String? = nil,
                                  in places: [WeekPlace]) -> ExploreCoordinate? {
        let key = WeekPlace.key(name)
        guard !key.isEmpty else { return nil }
        let found = places.compactMap { p -> (area: String?, at: ExploreCoordinate)? in
            guard p.key == key, let lat = p.latitude, let lng = p.longitude else { return nil }
            let c = ExploreCoordinate(latitude: lat, longitude: lng)
            return c.isValid ? (p.area, c) : nil
        }
        if let area, let match = found.first(where: { $0.area.map { ExploreShelves.matches($0, area) } ?? false }) {
            return match.at
        }
        return found.first?.at
    }

    /// The recommendation with this name, for a place with no spot known here: it can still be
    /// looked up on the map.
    public static func recommendation(name: String, area: String? = nil,
                                      in catalog: [NightRecommendation]) -> NightRecommendation? {
        let key = WeekPlace.key(name)
        let named = catalog.filter { WeekPlace.key($0.name) == key }
        if let area, let match = named.first(where: { ExploreShelves.matches($0.neighborhood, area) }) { return match }
        return named.first
    }

    /// Every stop on `routes` as a place.
    public static func places(on routes: [ExploreRoute]) -> [WeekPlace] {
        routes.flatMap { $0.stops }.map {
            WeekPlace(name: $0.name, area: ExploreNeighbourhoods.area(for: $0.coordinate).name,
                      latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
        }
    }
}

// MARK: - A picture that loads

public enum ExplorePictureRule {
    /// Whether "Apple has no Look Around here" may be remembered: only when Apple said so. A
    /// failed request (offline) used to count too, so a place opened once with no signal had no
    /// picture until the next launch.
    public static func remembersMissing(gotPicture: Bool, requestFailed: Bool) -> Bool {
        !gotPicture && !requestFailed
    }
}
