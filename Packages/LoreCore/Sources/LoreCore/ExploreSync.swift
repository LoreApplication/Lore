import Foundation

// Explore's state rules from the Launch 1.1 audit: which server answer is on screen, which
// window Explore opens on, who is left off after a block, what the week's sections read, when
// an open night closes, what a place opens, and when "Try this night" is offered. Foundation
// only, so every rule has a test (ExploreSyncTests).

// MARK: - Scores as text

/// A night's score as a card shows it.
public enum NightScoreText {
    /// "8.9": one decimal, always inside 0...10. Nil for a missing score or one that isn't a
    /// number, so a card never reads "nan", "-0.0" or "10.4".
    public static func text(_ score: Double?) -> String? {
        guard let score, score.isFinite else { return nil }
        let kept = min(10, max(0, score))
        // -0.04 rounds to "-0.0": zero is written as zero.
        return String(format: "%.1f", abs(kept) < 0.05 ? 0 : kept)
    }

    /// The score for sorting: a missing or unreadable one sorts below every real score.
    public static func sortValue(_ score: Double?) -> Double {
        guard let score, score.isFinite else { return -1 }
        return score
    }
}

// MARK: - Server layers: which answer is on screen

/// What one request for the server layers asks: the window, and the centre as it is sent
/// (rounded to 2 decimals, `ExploreServerRequest.coordinate`).
public struct ExploreModulesKey: Equatable, Hashable {
    public let window: ExploreTimeWindow
    public let latitude: Double
    public let longitude: Double

    public init(window: ExploreTimeWindow, center: ExploreCoordinate) {
        self.window = window
        let sent = ExploreServerRequest.coordinate(center)
        latitude = sent.lat
        longitude = sent.lng
    }

    public var center: ExploreCoordinate { ExploreCoordinate(latitude: latitude, longitude: longitude) }
}

/// The server layers Explore holds, and the request they answer.
///
/// The layers used to be one value: after a change of window the last window's places, heat and
/// crowd routes stayed on screen under the new window's words ("Popular this month" over
/// tonight's places) until the next answer landed, and they were only ever asked for around the
/// centre Explore opened on.
public struct ExploreModulesState: Equatable {
    public private(set) var loaded: ExploreServerModules
    /// Nil for layers handed in whole (screenshots and tests): they fit every window.
    public private(set) var key: ExploreModulesKey?

    public init(loaded: ExploreServerModules = .none, key: ExploreModulesKey? = nil) {
        self.loaded = loaded
        self.key = key
    }

    /// How far the map's centre must be from the loaded answer's before the layers are asked
    /// for again. The server reaches 10 km around the point it is sent.
    public static let reloadMeters = 4_000.0

    /// The layers to draw for `window`: the loaded ones when they answer it, else none.
    public func visible(for window: ExploreTimeWindow) -> ExploreServerModules {
        guard let key else { return loaded }
        return key.window == window ? loaded : .none
    }

    /// Whether what's loaded is this window's answer. While another window's is still the one
    /// held, the layers aren't known to be empty: the lists wait for the answer before they
    /// fill in from other windows, instead of filling and then un-filling.
    public func answers(_ window: ExploreTimeWindow) -> Bool {
        guard let key else { return true }
        return key.window == window
    }

    /// Whether to ask again for `window` around `center`: nothing has landed yet, the window
    /// changed, or the map moved more than `reloadMeters` from the loaded answer's centre.
    public func needsReload(window: ExploreTimeWindow, center: ExploreCoordinate) -> Bool {
        guard let key else { return true }
        if key.window != window { return true }
        guard center.isValid else { return false }
        return key.center.distance(to: center) > Self.reloadMeters
    }

    /// An answer landed.
    public mutating func land(_ modules: ExploreServerModules, for key: ExploreModulesKey) {
        loaded = modules
        self.key = key
    }
}

// MARK: - The window Explore opens on

public enum ExploreWindowPick {
    /// The window after the first load: the first that has one of your people's nights (Tonight,
    /// then This weekend, then This month), so the map opens alive. Once the person has picked a
    /// window themselves it stays theirs: the load used to land and move them off it.
    public static func opening(current: ExploreTimeWindow, userPicked: Bool, routes: [ExploreRoute],
                               now: Date, calendar: Calendar = .current) -> ExploreTimeWindow {
        guard !userPicked else { return current }
        return ExploreTimeWindow.allCases.first { window in
            !exploreRoutes(routes, in: window, now: now, calendar: calendar).isEmpty
        } ?? .tonight
    }
}

// MARK: - Who is on the map

public enum ExploreRouteFilter {
    /// The routes Explore may show: nobody you've blocked (ids match in any case), and each
    /// night once. The server leaves blocked people out when it loads; this is for a block made
    /// while their nights are already on the map.
    public static func visible(_ routes: [ExploreRoute], blocked: Set<String>) -> [ExploreRoute] {
        let hidden = Set(blocked.map { $0.lowercased() })
        var seen = Set<String>()
        return routes.filter { route in
            if let owner = route.ownerId?.lowercased(), hidden.contains(owner) { return false }
            return seen.insert(route.id).inserted
        }
    }
}

/// The nights Explore's week sections read from the feed.
public enum WeekNightIndexing {
    /// The feed's nights as the index keeps them: only the ones handed in (so a night that left
    /// the feed, or another account's on the same phone, is gone), nobody you've blocked, each
    /// once, newest first. Nights on the same date keep one order (by id): they came out of a
    /// dictionary, so the rows under "where your people went" could change from launch to launch.
    public static func nights(_ nights: [WeekNight], blocked: Set<String> = []) -> [WeekNight] {
        let hidden = Set(blocked.map { $0.lowercased() })
        var seen = Set<String>()
        let kept = nights.filter { night in
            if hidden.contains(night.ownerId.lowercased()) { return false }
            return seen.insert(night.id.lowercased()).inserted
        }
        return kept.sorted { a, b in
            a.nightDate != b.nightDate ? a.nightDate > b.nightDate : a.id < b.id
        }
    }
}

// MARK: - The open night

extension ExploreBrowse {
    /// Whether the open night is still one Explore has. After a refresh, a block or a deleted
    /// night it may not be: the sheet then showed "ideas" for its area with a pager pointing at
    /// a night that was gone. False means close it.
    public static func keepsSelection(_ selectedId: String?, in routes: [ExploreRoute]) -> Bool {
        guard let selectedId else { return true }
        return routes.contains { $0.id == selectedId }
    }
}

/// What opening a place (from search, a tile or a shelf) does to the map.
public enum ExplorePlaceOpen: Equatable {
    /// The place is in a glowing area: open that area.
    case area(String)
    /// It isn't: frame the map around it.
    case region(ExploreRegion)
    /// The place has no spot on the map: nothing moves.
    case nothing

    /// How wide the map is framed around a lone place, in degrees.
    public static let placeDelta = 0.012

    public static func action(for coordinate: ExploreCoordinate?, highlightIds: Set<String>,
                              table: [ExploreNeighbourhood] = ExploreNeighbourhoods.newYork) -> ExplorePlaceOpen {
        guard let coordinate, coordinate.isValid else { return .nothing }
        let area = ExploreNeighbourhoods.area(for: coordinate, in: table)
        if highlightIds.contains(area.id) { return .area(area.id) }
        return .region(ExploreRegion(center: coordinate, latitudeDelta: placeDelta, longitudeDelta: placeDelta))
    }
}

// MARK: - Try this night

public enum ExploreTryOffer {
    /// Whether an open night on Explore offers "Try this night".
    ///
    /// - A Pick or a crowd route: always (they name public places and nobody).
    /// - A friend's night: always. Only public posted nights reach Explore.
    /// - Your own night: only once it's known to be public, as on the feed
    ///   (`TryThisNight.isOffered`). A private ("Only me") night, or one whose visibility hasn't
    ///   loaded, doesn't offer it: the text names every place on the night.
    public static func isOffered(kind: ExploreRouteKind, stopCount: Int, ownNightIsPrivate: Bool?) -> Bool {
        guard stopCount > 0 else { return false }
        switch kind {
        case .pick, .crowd, .friend: return true
        case .mine: return ownNightIsPrivate == false
        }
    }
}

// MARK: - The map's redraw key

public enum ExploreMapSignature {
    /// What the focused map draws, as one string: the open night, how much of it is revealed,
    /// the appearance, and every stop and place with where it is. The map redraws its route and
    /// pins only when this changes. It used to leave the coordinates out, so a night whose stops
    /// moved (it was edited) or two places with one name kept the old pins.
    public static func focus(selected: ExploreRoute?, revealCount: Int, dark: Bool,
                             venues: [(routeId: String, stop: ExploreStop)]) -> String {
        func at(_ c: ExploreCoordinate) -> String { String(format: "%.5f,%.5f", c.latitude, c.longitude) }
        let night = selected.map { r in
            r.id + "#" + r.stops.map { "\($0.name)@\(at($0.coordinate))" }.joined(separator: ">")
        } ?? "-"
        let places = venues.map { "\($0.routeId):\($0.stop.name)@\(at($0.stop.coordinate))" }.joined(separator: ",")
        return [night, String(revealCount), dark ? "d" : "l", places].joined(separator: "|")
    }
}
