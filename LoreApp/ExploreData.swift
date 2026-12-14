import Foundation
import SwiftUI
import LoreCore

// Explore v1's and Activity's data on the app side (behind `LaunchFlags.exploreTab`). The rules
// and the words live in LoreCore (ExploreMap, ExplorePicks, PeopleSearch, ActivityInbox); this
// file loads from the server and turns app models into LoreCore's.

// MARK: - Explore

@MainActor
final class ExploreModel: ObservableObject {
    /// Your people's public posted nights from the last month, newest first.
    @Published private(set) var friendRoutes: [ExploreRoute] = []
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    @Published var window: ExploreTimeWindow = .tonight
    /// The server layers (v2). Empty in v1.
    @Published private(set) var modules: ExploreServerModules = .none

    var server: ExploreServerSource = NoExploreServerModules()
    /// Where nights come from. Tests and screenshots swap in fixtures.
    var nightsSource: (String) async throws -> ExploreNightsPage = { since in
        try await SupabaseAPI.shared.fetchExploreNights(since: since)
    }
    var now: () -> Date = { Date() }
    private var didPickWindow = false

    init(friendRoutes: [ExploreRoute] = [], window: ExploreTimeWindow = .tonight) {
        self.friendRoutes = friendRoutes
        self.window = window
        self.didPickWindow = !friendRoutes.isEmpty
    }

    /// Loads a month of your people's nights. The first load opens on the first window that has
    /// one (Tonight, then This weekend, then This month), so the map opens alive.
    func load() async {
        guard !loading else { return }
        loading = true
        loadFailed = false
        let since = ExploreTimeWindow.month.earliestNightDate(now: now())
        do {
            let page = try await nightsSource(since)
            friendRoutes = Self.routes(from: page)
            if !didPickWindow {
                didPickWindow = true
                window = ExploreTimeWindow.allCases.first { w in
                    !exploreRoutes(friendRoutes, in: w, now: now()).isEmpty
                } ?? .tonight
            }
        } catch {
            loadFailed = true
        }
        modules = await server.modules(window: window, near: .newYork)
        loading = false
    }

    /// Your people's nights in the time control's window.
    var routesInWindow: [ExploreRoute] { exploreRoutes(friendRoutes, in: window, now: now()) }

    /// Picks for this window, stepping back near your people's nights, and gone once a real
    /// server layer fills the map.
    func picks(near center: ExploreCoordinate?) -> [ExploreRoute] {
        guard !modules.replacesPicks else { return [] }
        let tonight = storedDayString(ExploreTimeWindow.currentNight(now: now()))
        return ExplorePicks.picks(night: tonight, window: window, near: center,
                                  avoiding: routesInWindow.flatMap { $0.stops.map(\.coordinate) })
    }

    /// Server nights as routes. A night without a single placed stop isn't drawn.
    static func routes(from page: ExploreNightsPage) -> [ExploreRoute] {
        page.nights.compactMap { night in
            let owner = page.owners[night.userId.lowercased()]
            let stops = (night.stops ?? []).map {
                ExploreStopInput(name: $0.name, sortOrder: $0.sortOrder, timeMinutes: $0.timeMinutes,
                                 latitude: $0.latitude, longitude: $0.longitude)
            }
            return ExploreRouteBuilder.route(
                id: "friend:" + night.id, kind: .friend, nightId: night.id, ownerId: night.userId,
                ownerUsername: owner?.username, ownerDisplayName: owner?.displayName,
                ownerAvatarURL: owner?.avatarUrl, title: night.title, score: night.score,
                nightDate: night.date, withLine: night.person, stops: stops)
        }
    }

    /// Your own nights as faint lines: every night you logged (imported ones too) with a place.
    static func ownRoutes(_ db: AppDatabase, scores: [String: Double]) -> [ExploreRoute] {
        let order = db.eveningRank + db.evenings.keys.filter { !db.eveningRank.contains($0) }.sorted()
        return order.compactMap { id in
            guard let ev = db.evenings[id] else { return nil }
            let stops = ev.stopIds.compactMap { db.items[$0] }.map {
                ExploreStopInput(name: $0.name, timeMinutes: $0.timeMinutes,
                                 latitude: $0.latitude, longitude: $0.longitude)
            }
            return ExploreRouteBuilder.route(id: "mine:" + id, kind: .mine, nightId: id, title: ev.title,
                                             score: scores[id], nightDate: ev.date, withLine: ev.person,
                                             stops: stops)
        }
    }
}

// MARK: - Search inputs from your library

enum LibrarySearch {
    static func nights(_ db: AppDatabase) -> [SearchNight] {
        db.eveningRank.compactMap { db.evenings[$0] }.map { ev in
            let venues = ev.stopIds.compactMap { db.items[$0] }
            return SearchNight(id: ev.id, title: ev.title, person: ev.person, date: ev.date,
                               stopNames: venues.map(\.name), stopAreas: venues.compactMap(\.area))
        }
    }

    static func places(_ db: AppDatabase) -> [SearchPlace] {
        LoreCore.Category.allCases.flatMap { db.catRanks[$0] ?? [] }.compactMap { db.items[$0] }.map { v in
            let c = (v.latitude != nil && v.longitude != nil)
                ? ExploreCoordinate(latitude: v.latitude!, longitude: v.longitude!) : nil
            return SearchPlace(id: v.id, name: v.name, category: v.category.label, area: v.area,
                               coordinate: c?.isValid == true ? c : nil)
        }
    }
}

// MARK: - Recent searches (this phone only)

enum RecentSearchStore {
    private static var key: String { "explore.recent.\(SupabaseAPI.shared.userId ?? "")" }

    static func load() -> [RecentSearch] {
        RecentSearches.removingBlocked(RecentSearches.decode(UserDefaults.standard.data(forKey: key)),
                                       blocked: SupabaseAPI.shared.blockedIds)
    }

    static func add(_ item: RecentSearch) {
        save(RecentSearches.adding(item, to: load()))
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    private static func save(_ list: [RecentSearch]) {
        if let data = RecentSearches.encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// The first-run line on Explore's sheet, dismissed once per account on this phone.
enum ExploreFirstRun {
    private static var key: String { "explore.firstRunNoteDismissed.\(SupabaseAPI.shared.userId ?? "")" }
    static var noteDismissed: Bool { UserDefaults.standard.bool(forKey: key) }
    static func dismissNote() { UserDefaults.standard.set(true, forKey: key) }
}

// MARK: - Activity

/// Activity's rows and the bell's dot. One shared instance, so the tab bar and the tab agree.
@MainActor
final class ActivityModel: ObservableObject {
    static let shared = ActivityModel()

    @Published private(set) var events: [ActivityEvent] = []
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    /// False until the `my_activity` migration is applied: Activity shows its empty state.
    @Published private(set) var available = true
    @Published private(set) var hasUnread = false
    @Published private(set) var hasMore = false

    var fetch: (Date?) async throws -> [ActivityEvent]? = { before in
        try await SupabaseAPI.shared.fetchMyActivity(before: before)
    }

    init(events: [ActivityEvent] = []) {
        self.events = events
    }

    private var lastSeenKey: String { "activity.lastSeen.\(SupabaseAPI.shared.userId ?? "")" }

    var lastSeen: Date? {
        let t = UserDefaults.standard.double(forKey: lastSeenKey)
        return t > 0 ? Date(timeIntervalSinceReferenceDate: t) : nil
    }

    var rows: [ActivityRow] { ActivityInbox.rows(events) }

    /// The first page. Also how the dot is checked on launch and on coming back to Lore.
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            guard let page = try await fetch(nil) else {
                available = false
                events = []
                hasUnread = false
                return
            }
            available = true
            loadFailed = false
            events = page
            hasMore = ActivityInbox.nextCursor(after: page) != nil
            hasUnread = ActivityInbox.hasUnread(newest: page.first?.createdAt, lastSeen: lastSeen)
        } catch {
            loadFailed = events.isEmpty
        }
    }

    func loadMore() async {
        guard hasMore, !loading, let cursor = ActivityInbox.nextCursor(after: events) else { return }
        loading = true
        defer { loading = false }
        guard let page = try? await fetch(cursor) else { return }
        let known = Set(events.map(\.id))
        events += page.filter { !known.contains($0.id) }
        hasMore = ActivityInbox.nextCursor(after: page) != nil
    }

    /// Opening Activity clears the dot.
    func markSeen() {
        let newest = events.map(\.createdAt).max() ?? Date()
        UserDefaults.standard.set(max(newest, lastSeen ?? .distantPast).timeIntervalSinceReferenceDate, forKey: lastSeenKey)
        hasUnread = false
    }

    /// After a block, that person's rows leave straight away.
    func removeBlocked() {
        events.removeAll { SupabaseAPI.shared.isBlocked($0.actorId) }
    }
}
