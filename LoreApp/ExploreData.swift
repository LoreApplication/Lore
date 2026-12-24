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
    @Published private(set) var friendRoutes: [ExploreRoute] = [] {
        didSet { revision &+= 1 }
    }
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    /// True once a load has landed: until then an empty map is "still loading", not "none of
    /// your people posted".
    @Published private(set) var hasLoaded = false
    @Published var window: ExploreTimeWindow = .tonight
    /// The server layers (v2) and the request they answer. Empty in v1.
    @Published private var layers = ExploreModulesState() {
        didSet { revision &+= 1 }
    }
    /// Goes up when your people's nights, the server layers or the area change, for `ExploreListsCache`.
    private(set) var revision = 0

    /// The area Explore is about (`ExploreScope.reach`): your neighborhoods, or around you after a
    /// tap on the location button. Nil until the screen says.
    @Published private(set) var reach: ExploreReach? {
        didSet { revision &+= 1 }
    }

    private struct ModulesKey: Equatable {
        let revision: Int
        let window: ExploreTimeWindow
    }
    private let keptModules = LastAnswer<ModulesKey, ExploreServerModules>()
    private let keptNearby = LastAnswer<Int, [ExploreRoute]>()
    private let keptPlaces = LastAnswer<Int, NightRecommendationCatalog>()

    /// The server layers for the window on screen, in the area. An answer for another window is
    /// never drawn under this window's words: it reads as empty until this window's own answer lands.
    var modules: ExploreServerModules {
        keptModules.value(for: ModulesKey(revision: revision, window: window)) {
            let seen = layers.visible(for: window)
            return reach?.layers(seen) ?? seen
        }
    }

    /// Your people's nights in the area. The rest stay in the home feed (Noah, Dec 23).
    var nearbyFriendRoutes: [ExploreRoute] {
        keptNearby.value(for: revision) {
            guard let reach else { return friendRoutes }
            return friendRoutes.filter { reach.includes($0) }
        }
    }

    /// The curated places in the area.
    var nearbyRecommendations: NightRecommendationCatalog {
        keptPlaces.value(for: revision) { reach?.places(recommendations) ?? recommendations }
    }

    /// The screen's area, on opening and whenever it changes. The server layers follow it, never
    /// the map as you move it.
    /// `leads` is false on Near me, whose row is nearest first.
    func look(at next: ExploreReach, leads: Bool = true) {
        leadsHere = leads
        guard next != reach else { return }
        reach = next
        if hasLoaded || loadFailed { chooseLeads() }
        mapMoved(to: next.center)
    }

    // MARK: The night it leads with (`ExploreLead`)

    /// Your people's night each tab leads with, by route id. Nil until the first load is over.
    @Published private(set) var leads: [ExploreTimeWindow: String]? {
        didSet { revision &+= 1 }
    }
    /// What this phone remembers for it. Tests and screenshots keep their own.
    var leadStore = ExploreLeadStore.isTesting ? ExploreLeadStore(defaults: nil) : ExploreLeadStore.shared
    /// Nights out with each person, by lowercased id. Tests swap it.
    var closeness: () async -> [String: Int]? = { await ExploreModel.liveCloseness() }
    private var nightsTogether: [String: Int] = [:]
    private var leadsHere = true

    private static func liveCloseness() async -> [String: Int]? {
        guard let people = try? await SupabaseAPI.shared.fetchOwnPeople() else { return nil }
        return Dictionary(people.lore.map { ($0.userId.lowercased(), $0.nightsTogether) }, uniquingKeysWith: { max($0, $1) })
    }

    /// Picks the night to lead with, from the nights and the area as they are now. Returns the best
    /// of them all.
    @discardableResult
    func chooseLeads() -> ExploreRoute? {
        guard leadsHere else { return nil }
        guard let reach else {
            leads = [:]
            return nil
        }
        let facts = ExploreLead.Facts(now: now(), reach: reach, nightsTogether: nightsTogether,
                                      withPhotos: Set(ExplorePhotoIndex.shared.photos.keys),
                                      yourCopies: Set(RankedCopies.all.keys))
        let chosen = leadStore.choose(from: nearbyFriendRoutes, facts: facts)
        leads = chosen.byWindow
        return chosen.best
    }

    /// False between a change of window and its answer: the layers aren't known to be empty yet.
    var layersAnswerWindow: Bool { layers.answers(window) }

    /// Loading, loaded or failed, for the sheet's words.
    var phase: ExploreLoadPhase { ExploreLoadPhase.make(hasLoaded: hasLoaded, loadFailed: loadFailed) }

    /// Ben's v2 data (#240), live. Every layer is empty until its threshold is met.
    var server: ExploreServerSource = LiveExploreServer()
    /// Where nights come from. Tests and screenshots swap in fixtures.
    var nightsSource: (String) async throws -> ExploreNightsPage = { since in
        try await SupabaseAPI.shared.fetchExploreNights(since: since)
    }
    var now: () -> Date = { Date() }
    /// The New here shelves' places: the bundled New York list (NightRecommendations.swift).
    var recommendations: NightRecommendationCatalog = .newYork
    private var didPickWindow = false
    /// The load that is out. Everyone who asks for one meanwhile waits for this one.
    private var loadTask: Task<Void, Never>?
    /// People unfollowed while a load is out: its answer may still have their nights.
    private var leftDuringLoad: Set<String> = []
    /// When the nights on the map landed, for coming back to Lore (`ExploreRefreshRule`).
    private var loadedAt: Date?
    /// Only the newest request for the layers lands (two for one window used to race).
    private var layerRequests = LatestRequest<ExploreModulesKey>()
    /// The request that is out or landed last, so a pan doesn't ask twice for one place.
    private var askedKey: ExploreModulesKey?

    init(friendRoutes: [ExploreRoute] = [], window: ExploreTimeWindow = .tonight,
         modules: ExploreServerModules = .none) {
        self.friendRoutes = ExploreRouteFilter.visible(friendRoutes, blocked: [])
        self.window = window
        self.layers = ExploreModulesState(loaded: modules)
        self.didPickWindow = !friendRoutes.isEmpty
        self.hasLoaded = !friendRoutes.isEmpty
    }

    /// The person picked a window on the time control. It stays theirs: a load that lands
    /// afterwards doesn't move them to the first window with a night.
    func choose(_ picked: ExploreTimeWindow) {
        didPickWindow = true
        guard picked != window else { return }
        window = picked
    }

    /// Something was opened: the window on screen stays, as if it had been picked. The first load
    /// used to move to another window as it landed, which closed the night you'd just opened.
    func settleWindow() { didPickWindow = true }

    /// A place to open, from outside Explore (a pick on the feed). It waits here until the screen is
    /// up, which may be a moment later.
    @Published private(set) var requestedPlace: WeekPlace?

    func open(_ place: WeekPlace) { requestedPlace = place }

    /// The place to open, once: coming back to Explore later doesn't open it again.
    func takeRequestedPlace() -> WeekPlace? {
        defer { requestedPlace = nil }
        return requestedPlace
    }

    /// Loads a month of your people's nights. The first load opens on the first window that has
    /// one (Tonight, then This weekend, then This month), so the map opens alive.
    ///
    /// The load is the model's own, not its caller's: leaving Explore cancels the page's task, and
    /// that used to land as "couldn't load" while coming straight back skipped loading at all.
    func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { await self.performLoad() }
        loadTask = task
        await task.value
    }

    /// Coming back to Lore with Explore on screen: load again once what's here is old.
    func refreshIfStale() async {
        guard ExploreRefreshRule.isDue(loadedAt: loadedAt, now: now()) else { return }
        await load()
    }

    private func performLoad() async {
        defer { loadTask = nil }
        leftDuringLoad = []
        loading = true
        loadFailed = false
        let since = ExploreTimeWindow.month.earliestNightDate(now: now())
        // Who's close, asked at the same time. The nights wait for it a moment at most.
        let people = Task { if let fresh = await self.closeness() { self.nightsTogether = fresh } }
        do {
            let page = try await nightsSource(since)
            _ = await awaitTask(people, within: 1.5)
            // The server leaves blocked people out; a block made while this was out is applied here.
            friendRoutes = ExploreRouteFilter.visible(Self.routes(from: page),
                                                      blocked: SupabaseAPI.shared.blockedIds.union(leftDuringLoad))
            hasLoaded = true
            loadedAt = now()
            // It opens on the first tab with the night it leads with.
            let best = chooseLeads()
            let opening = ExploreWindowPick.opening(current: window, userPicked: didPickWindow,
                                                    routes: best.map { [$0] } ?? nearbyFriendRoutes, now: now())
            didPickWindow = true
            if opening != window { window = opening }
        } catch {
            loadFailed = true
            chooseLeads()
        }
        loading = false
        await reloadModules()
    }

    /// The server layers for the current window, around `center` (New York until the map moves).
    func reloadModules(near center: ExploreCoordinate? = nil) async {
        if let center, center.isValid { moduleCenter = center }
        let key = ExploreModulesKey(window: window, center: moduleCenter)
        askedKey = key
        let ticket = layerRequests.begin(key)
        let region = ExploreRegion(center: moduleCenter, latitudeDelta: 0.1, longitudeDelta: 0.1)
        let fresh = await server.modules(window: key.window, near: region)
        // An older answer (another window, or the same window around another place) is dropped.
        guard layerRequests.isCurrent(ticket) else { return }
        layerRequests.finish(ticket)
        layers.land(fresh, for: key)
        // The map moved away while this was out: ask again for where it is now.
        if layers.isLeftBehind(window: window, center: moduleCenter) { await reloadModules() }
    }

    private var moduleCenter = ExploreRegion.newYork.center

    /// The area is somewhere else. The layers follow it once it is far from the place they were
    /// asked for. Before the first answer, and for layers handed in whole (screenshots), the
    /// centre is only remembered.
    func mapMoved(to center: ExploreCoordinate) {
        guard center.isValid else { return }
        moduleCenter = center
        guard layers.key != nil, layers.needsReload(window: window, center: center) else { return }
        if let askedKey, askedKey.window == window,
           askedKey.center.distance(to: center) <= ExploreModulesState.reloadMeters { return }
        Task { await reloadModules(near: center) }
    }

    /// After a block, that person's nights leave the map straight away.
    func removeBlocked(_ blocked: Set<String>) {
        let kept = ExploreRouteFilter.visible(friendRoutes, blocked: blocked)
        if kept.count != friendRoutes.count { friendRoutes = kept }
    }

    /// A follow button anywhere changed: someone you unfollowed leaves the map now, and someone
    /// you just followed comes onto it.
    func followChanged(userId: String?, state: String?) async {
        switch ExploreFollowChange.make(userId: userId, state: state) {
        case .remove(let ownerId):
            if loadTask != nil { leftDuringLoad.insert(ownerId) }
            removeBlocked([ownerId])
        case .reload:
            // A load already out was asked before the follow: it's let land, then one more goes.
            if let loadTask { await loadTask.value }
            await load()
        case .nothing: break
        }
    }

    /// Crowd routes (v2) for this window: unnamed, no faces.
    var crowdRoutes: [ExploreRoute] { modules.crowdMapRoutes(window: window) }

    /// Your people's nights in the area, in the time control's window.
    var routesInWindow: [ExploreRoute] { exploreRoutes(nearbyFriendRoutes, in: window, now: now()) }

    /// Picks for this window. They step back wherever real data is: near your people's nights and
    /// near every place a server layer covers (heat, crowd routes, hot places), area by area. Only
    /// from places in the area.
    func picks(near center: ExploreCoordinate?) -> [ExploreRoute] {
        let tonight = storedDayString(ExploreTimeWindow.currentNight(now: now()))
        return ExplorePicks.picks(night: tonight, window: window, near: center,
                                  avoiding: routesInWindow.flatMap { $0.stops.map(\.coordinate) }
                                      + modules.coveredCoordinates,
                                  venues: reach.map { area in ExplorePicks.newYork.filter { area.includes($0.coordinate) } }
                                      ?? ExplorePicks.newYork)
    }

    /// Server nights as routes. A night without a single placed stop isn't drawn.
    static func routes(from page: ExploreNightsPage) -> [ExploreRoute] {
        ExploreRouteFilter.visible(placedRoutes(from: page), blocked: [])
    }

    private static func placedRoutes(from page: ExploreNightsPage) -> [ExploreRoute] {
        let me = SupabaseAPI.shared.userId?.lowercased()
        return page.nights.compactMap { night in
            let owner = page.owners[night.userId.lowercased()]
            // Someone's place is never on Explore, not even by name.
            let open = (night.stops ?? []).filter { !PrivatePlace.isPrivate(subtype: $0.subtype) && $0.placeKind != "private" }
            let stops = open.map {
                ExploreStopInput(name: $0.name, sortOrder: $0.sortOrder, timeMinutes: $0.timeMinutes,
                                 latitude: $0.latitude, longitude: $0.longitude,
                                 category: ExplorePlaceType.from(category: $0.category, subtype: $0.subtype).rawValue)
            }
            return ExploreRouteBuilder.route(
                id: "friend:" + night.id, kind: .friend, nightId: night.id, ownerId: night.userId,
                ownerUsername: owner?.username, ownerDisplayName: owner?.displayName,
                ownerAvatarURL: owner?.avatarUrl, title: night.title, score: night.score,
                nightDate: night.date, withLine: night.person,
                ownerRank: FriendRank.position(rankIndex: night.rankIndex),
                includesYou: (night.nightTags ?? []).contains { me != nil && $0.taggedUserId?.lowercased() == me },
                stops: stops)
        }
    }

    /// Your own nights as faint lines: every night you logged (imported ones too) with a place.
    static func ownRoutes(_ db: AppDatabase, scores: [String: Double]) -> [ExploreRoute] {
        let ranked = Set(db.eveningRank)
        let order = db.eveningRank + db.evenings.keys.filter { !ranked.contains($0) }.sorted()
        return order.compactMap { id in
            guard let ev = db.evenings[id] else { return nil }
            let open = ev.stopIds.compactMap { db.items[$0] }.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }
            let stops = open.map {
                ExploreStopInput(name: $0.name, timeMinutes: $0.timeMinutes,
                                 latitude: $0.latitude, longitude: $0.longitude,
                                 category: ExplorePlaceType.from(category: $0.category.rawValue, subtype: $0.subtype).rawValue)
            }
            return ExploreRouteBuilder.route(id: "mine:" + id, kind: .mine, nightId: id, title: ev.title,
                                             score: scores[id], nightDate: ev.date, withLine: ev.person,
                                             stops: stops)
        }
    }
}

/// What Explore's lead remembers (`ExploreLeadMemory`), on this phone only: nobody is told what you
/// opened.
@MainActor
final class ExploreLeadStore {
    static let shared = ExploreLeadStore(defaults: .standard)
    nonisolated static let key = "explore.lead"
    nonisolated static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    private(set) var memory: ExploreLeadMemory
    /// Nil keeps nothing (tests and screenshots).
    private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let kept = defaults?.data(forKey: Self.key)
        memory = kept.flatMap { try? JSONDecoder().decode(ExploreLeadMemory.self, from: $0) } ?? ExploreLeadMemory()
    }

    func choose(from nights: [ExploreRoute], facts: ExploreLead.Facts)
        -> (best: ExploreRoute?, byWindow: [ExploreTimeWindow: String]) {
        let before = memory
        let chosen = ExploreLead.leads(from: nights, facts: facts, memory: &memory)
        if memory != before { save() }
        return chosen
    }

    /// A friend's night was opened, on Explore or as its full page: it won't lead for a while.
    func opened(_ nightId: String?, now: Date = Date()) {
        guard let nightId else { return }
        let before = memory
        memory.open(nightId, on: WeekRhythm.dayString(now, calendar: .current))
        if memory != before { save() }
    }

    /// Signing out: this was the last account's.
    func clear() {
        memory = ExploreLeadMemory()
        defaults?.removeObject(forKey: Self.key)
    }

    private func save() {
        guard let defaults, let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// Explore's lists, kept between redraws. Dragging the sheet redraws the screen on every tick and
/// changes none of what these are made from, so nothing is rebuilt until something is.
@MainActor
final class ExploreListsCache {
    /// Your own nights only depend on your library and the day (scores can move with the date).
    struct OwnKey: Equatable {
        let dbRevision: Int
        let today: ExploreDay
    }

    struct Key: Equatable {
        let own: OwnKey
        let exploreRevision: Int
        let window: ExploreTimeWindow
        /// The windows move on with the night.
        let night: ExploreDay
        let center: ExploreCoordinate?
        let near: ExploreCoordinate?
    }

    /// What an open area or night adds.
    struct FocusKey: Equatable {
        let lists: Key
        let areaId: String?
        let selectedId: String?
    }

    private let keptOwn = LastAnswer<OwnKey, [ExploreRoute]>()
    private let keptLists = LastAnswer<Key, ExploreRouteLists>()
    private let keptAreaRoutes = LastAnswer<FocusKey, [ExploreRoute]>()
    private let keptMapFocus = LastAnswer<FocusKey, ExploreMapFocus?>()
    private let keptFaces = LastAnswer<Key, [ExploreFaceSpot]>()
    private let keptHome = LastAnswer<OwnKey, ExploreHome>()
    private let keptWeek = LastAnswer<WeekKey, [WeekNight]>()

    private struct WeekKey: Equatable {
        let nights: [WeekNight]
        let reach: ExploreReach
    }

    /// The feed's nights as the week's sections read them: only the ones in the area.
    func weekNights(_ nights: [WeekNight], in reach: ExploreReach) -> [WeekNight] {
        keptWeek.value(for: WeekKey(nights: nights, reach: reach)) {
            nights.filter { reach.includes($0) }
        }
    }

    /// How many times the lists, and your own nights' routes, were built (tests).
    var builds: (own: Int, lists: Int) { (keptOwn.builds, keptLists.builds) }

    static func key(model: AppModel, explore: ExploreModel, center: ExploreCoordinate?,
                    near: ExploreCoordinate?) -> Key {
        Key(own: OwnKey(dbRevision: model.dbRevision, today: ExploreDay(Date())),
            exploreRevision: explore.revision, window: explore.window,
            night: ExploreDay(explore.now()), center: center, near: near)
    }

    private func own(_ key: OwnKey, model: AppModel) -> [ExploreRoute] {
        keptOwn.value(for: key) { ExploreModel.ownRoutes(model.db, scores: model.eveningScores) }
    }

    /// Where Explore opens, from your own nights (`ExploreHome.make`).
    func home(model: AppModel, now: Date) -> ExploreHome {
        let key = OwnKey(dbRevision: model.dbRevision, today: ExploreDay(Date()))
        return keptHome.value(for: key) { ExploreHome.make(nights: own(key, model: model), now: now) }
    }

    func lists(_ key: Key, model: AppModel, explore: ExploreModel) -> ExploreRouteLists {
        keptLists.value(for: key) {
            let mine = own(key.own, model: model)
            return ExploreRouteLists(allFriends: explore.nearbyFriendRoutes, own: mine,
                                     picks: explore.picks(near: key.center), modules: explore.modules,
                                     layersAnswerWindow: explore.layersAnswerWindow, window: key.window,
                                     now: explore.now(), near: key.near, reach: explore.reach,
                                     leads: explore.leads != nil, leadId: explore.leads?[key.window])
        }
    }

    func areaRoutes(_ key: FocusKey, _ make: () -> [ExploreRoute]) -> [ExploreRoute] {
        keptAreaRoutes.value(for: key, make)
    }

    func mapFocus(_ key: FocusKey, _ make: () -> ExploreMapFocus?) -> ExploreMapFocus? {
        keptMapFocus.value(for: key, make)
    }

    func faces(_ key: Key, _ make: () -> [ExploreFaceSpot]) -> [ExploreFaceSpot] {
        keptFaces.value(for: key, make)
    }
}

/// Explore's v2 layers from the server (#240).
struct LiveExploreServer: ExploreServerSource {
    func modules(window: ExploreTimeWindow, near region: ExploreRegion) async -> ExploreServerModules {
        await SupabaseAPI.shared.fetchExploreModules(center: region.center, window: window)
    }
}

/// Fixed layers, for tests and screenshots.
struct FixedExploreServer: ExploreServerSource {
    let value: ExploreServerModules
    func modules(window: ExploreTimeWindow, near region: ExploreRegion) async -> ExploreServerModules { value }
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

    /// Where the next page starts (`p_before`). Nil: that was all of it.
    private var cursor: Date? {
        didSet { hasMore = cursor != nil }
    }

    var fetch: (Date?) async throws -> ActivityPage? = { before in
        try await SupabaseAPI.shared.fetchMyActivity(before: before)
    }

    init(events: [ActivityEvent] = []) {
        self.events = events
    }

    /// Activity is on screen, so what a refresh brings (a pull down, coming back to Lore) is seen as it
    /// lands. The bell's dot used to stay on for rows you were looking at.
    var isOnScreen = false

    private var lastSeenKey: String { "activity.lastSeen.\(SupabaseAPI.shared.userId ?? "")" }

    var lastSeen: Date? {
        let t = UserDefaults.standard.double(forKey: lastSeenKey)
        return t > 0 ? Date(timeIntervalSinceReferenceDate: t) : nil
    }

    var rows: [ActivityRow] { ActivityInbox.rows(events) }

    /// Under unit tests the app host doesn't check the dot on its own, so no test sees a request
    /// it didn't make.
    static let checksDotOnItsOwn = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil

    /// The dot's check on launch and on coming back to Lore.
    func refreshForDot() async {
        guard Self.checksDotOnItsOwn else { return }
        await refresh()
    }

    /// The account's turn. `reset` moves it on, so an answer asked for by the account that just
    /// left is dropped instead of filling the next account's inbox.
    private var generation = 0
    private var refreshTask: Task<Void, Never>?

    /// Logged out, or another account signed in: nothing of the last account's inbox stays.
    func reset() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        events = []
        loading = false
        loadFailed = false
        available = true
        hasUnread = false
        cursor = nil
    }

    /// The first page. Asked for again while it is out (the dot's check, then Activity opening),
    /// it waits for the same answer, so opening Activity marks what that answer brought as seen.
    func refresh() async {
        if let refreshTask { return await refreshTask.value }
        let started = generation
        let task = Task { await self.performRefresh(started: started) }
        refreshTask = task
        await task.value
    }

    private func performRefresh(started: Int) async {
        guard started == generation else { return }
        defer { if started == generation { refreshTask = nil } }
        guard !loading else { return }
        loading = true
        defer { if started == generation { loading = false } }
        do {
            let answer = try await fetch(nil)
            guard started == generation else { return }
            guard let page = answer else {
                available = false
                loadFailed = false
                events = []
                hasUnread = false
                return
            }
            available = true
            loadFailed = false
            events = page.events
            cursor = ActivityInbox.nextCursor(after: page)
            hasUnread = ActivityInbox.hasUnread(newest: page.events.first?.createdAt, lastSeen: lastSeen)
            if isOnScreen { markSeen() }
        } catch {
            guard started == generation else { return }
            loadFailed = events.isEmpty
        }
    }

    func loadMore() async {
        // The first page is being read again: its end is where the next one starts. Turned away here,
        // the end of the list never asked again while the page came back the same length.
        if let refreshTask { await refreshTask.value }
        guard !loading, cursor != nil else { return }
        let started = generation
        loading = true
        defer { if started == generation { loading = false } }
        // A page with nothing to show (all of it from people you've blocked, say) goes straight on
        // to the next: the list asks again only once it has grown.
        while let before = cursor {
            guard let page = try? await fetch(before), started == generation else { return }
            let known = Set(events.map(\.id))
            let fresh = page.events.filter { !known.contains($0.id) }
            events += fresh
            // Only ever further back, so this ends.
            cursor = ActivityInbox.nextCursor(after: page).flatMap { $0 < before ? $0 : nil }
            if !fresh.isEmpty { return }
        }
    }

    /// Opening Activity clears the dot. With nothing loaded (a failed load) nothing was seen, so
    /// what is waiting on the server still lights the dot next time.
    func markSeen() {
        guard let newest = events.map(\.createdAt).max() else { return }
        UserDefaults.standard.set(max(newest, lastSeen ?? .distantPast).timeIntervalSinceReferenceDate, forKey: lastSeenKey)
        hasUnread = false
    }

    /// After a block, that person's rows leave straight away.
    func removeBlocked() {
        events.removeAll { SupabaseAPI.shared.isBlocked($0.actorId) }
    }
}
