import Foundation
import SwiftUI
import LoreCore

// Explore v1's and Activity's data on the app side (behind `LaunchFlags.exploreTab`). The rules
// and the words live in LoreCore (ExploreMap, ExploreFriends, PeopleSearch, ActivityInbox); this
// file loads from the server and turns app models into LoreCore's.

// MARK: - Explore

@MainActor
final class ExploreModel: ObservableObject {
    /// Your people's public posted nights, newest first.
    @Published private(set) var friendRoutes: [ExploreRoute] = [] {
        didSet { revision &+= 1 }
    }
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    /// True once a load has landed: until then an empty map is "still loading", not "none of
    /// your people posted".
    @Published private(set) var hasLoaded = false
    /// The server layers (v2) and the request they answer.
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

    private let keptModules = LastAnswer<Int, ExploreServerModules>()
    private let keptNearby = LastAnswer<Int, [ExploreRoute]>()
    private let keptPlaces = LastAnswer<Int, NightRecommendationCatalog>()

    /// The server layers in the area.
    var modules: ExploreServerModules {
        keptModules.value(for: revision) { reach?.layers(layers.loaded) ?? layers.loaded }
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
    func look(at next: ExploreReach) {
        guard next != reach else { return }
        reach = next
        if hasLoaded || loadFailed { chooseLead() }
        mapMoved(to: next.center)
    }

    // MARK: The time control

    /// What the time control at the top asks for (`ExploreTimeFilter` says what's shown). It opens on everything.
    @Published private(set) var window = ExploreTimeWindow.allTime {
        didSet { revision &+= 1 }
    }

    /// Your people's nights in the area from that time.
    private var latest: ExploreLatest {
        ExploreTimeFilter.make(friends: nearbyFriendRoutes, own: [], asked: window, now: now()).latest
    }

    func show(_ next: ExploreTimeWindow) {
        guard next != window else { return }
        window = next
        if hasLoaded || loadFailed { chooseLead() }
    }

    // MARK: The night it leads with (`ExploreLead`)

    /// The route id of the friend's night on the first card. Nil until the first load is over, and
    /// when none can lead (the newest is first then).
    @Published private(set) var leadId: String? {
        didSet { revision &+= 1 }
    }
    /// The first load is over, landed or failed: suggested nights may fill the row (`ExploreRouteLists`).
    private(set) var firstLoadOver = false
    /// What this phone remembers for it. Tests and screenshots keep their own.
    var leadStore = ExploreLeadStore.isTesting ? ExploreLeadStore(defaults: nil) : ExploreLeadStore.shared
    /// Nights out with each person, by lowercased id. Tests swap it.
    var closeness: () async -> [String: Int]? = { await ExploreModel.liveCloseness() }
    private var nightsTogether: [String: Int] = [:]

    private static func liveCloseness() async -> [String: Int]? {
        guard let people = try? await SupabaseAPI.shared.fetchOwnPeople() else { return nil }
        return Dictionary(people.lore.map { ($0.userId.lowercased(), $0.nightsTogether) }, uniquingKeysWith: { max($0, $1) })
    }

    /// Picks the first card, from the nights Explore shows now.
    func chooseLead() {
        // Before `leadId`, which has the lists made again.
        firstLoadOver = true
        guard let reach else {
            leadId = nil
            return
        }
        let facts = ExploreLead.Facts(now: now(), reach: reach, nightsTogether: nightsTogether,
                                      withPhotos: Set(ExplorePhotoIndex.shared.photos.keys),
                                      yourCopies: Set(RankedCopies.all.keys))
        leadId = leadStore.choose(from: latest.nights, facts: facts)?.id
    }

    /// Loading, loaded or failed, for the sheet's words.
    var phase: ExploreLoadPhase { ExploreLoadPhase.make(hasLoaded: hasLoaded, loadFailed: loadFailed) }

    /// Ben's v2 data (#240), live. Every layer is empty until its threshold is met.
    var server: ExploreServerSource = LiveExploreServer()
    /// Where nights come from. Tests and screenshots swap in fixtures.
    var nightsSource: (String) async throws -> ExploreNightsPage = { since in
        try await SupabaseAPI.shared.fetchExploreNights(since: since)
    }
    var now: () -> Date = { Date() }
    /// The suggested spots: the bundled New York list (NightRecommendations.swift).
    var recommendations: NightRecommendationCatalog = .newYork
    /// The load that is out. Everyone who asks for one meanwhile waits for this one.
    private var loadTask: Task<Void, Never>?
    /// People unfollowed while a load is out: its answer may still have their nights.
    private var leftDuringLoad: Set<String> = []
    /// When the nights on the map landed, for coming back to Lore (`ExploreRefreshRule`).
    private var loadedAt: Date?
    /// Only the newest request for the layers lands (two used to race).
    private var layerRequests = LatestRequest<ExploreModulesKey>()
    /// The request that is out or landed last, so a pan doesn't ask twice for one place.
    private var askedKey: ExploreModulesKey?

    init(friendRoutes: [ExploreRoute] = [], modules: ExploreServerModules = .none) {
        self.friendRoutes = ExploreRouteFilter.visible(friendRoutes, blocked: [])
        self.layers = ExploreModulesState(loaded: modules)
        self.hasLoaded = !friendRoutes.isEmpty
    }

    /// A place to open, from outside Explore (a pick on the feed). It waits here until the screen is
    /// up, which may be a moment later.
    @Published private(set) var requestedPlace: WeekPlace?

    /// A whole night to open: the feed's trending one. Only the last thing asked for opens.
    @Published private(set) var requestedRoute: ExploreRoute?

    func open(_ place: WeekPlace) {
        requestedRoute = nil
        requestedPlace = place
    }

    func open(_ route: ExploreRoute) {
        requestedPlace = nil
        requestedRoute = route
    }

    /// The place to open, once: coming back to Explore later doesn't open it again.
    func takeRequestedPlace() -> WeekPlace? {
        defer { requestedPlace = nil }
        return requestedPlace
    }

    func takeRequestedRoute() -> ExploreRoute? {
        defer { requestedRoute = nil }
        return requestedRoute
    }

    /// Loads your people's nights, the newest first.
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
        // Last time's nights, until the server's are in.
        let owner = SupabaseAPI.shared.userId
        if !hasLoaded, friendRoutes.isEmpty, OfflineCopies.store != nil,
           let saved = await Task.detached(priority: .userInitiated, operation: { SavedExplore.load() }).value {
            friendRoutes = ExploreRouteFilter.visible(Self.routes(from: saved), blocked: SupabaseAPI.shared.blockedIds)
        }
        // Who's close, asked at the same time. The nights wait for it a moment at most.
        let people = Task { if let fresh = await self.closeness() { self.nightsTogether = fresh } }
        do {
            let page = try await nightsSource(ExploreTimeWindow.earliestNight)
            _ = await awaitTask(people, within: 1.5)
            // The server leaves blocked people out; a block made while this was out is applied here.
            friendRoutes = ExploreRouteFilter.visible(Self.routes(from: page),
                                                      blocked: SupabaseAPI.shared.blockedIds.union(leftDuringLoad))
            hasLoaded = true
            loadedAt = now()
            SavedExplore.save(page, owner: owner)
        } catch {
            loadFailed = true
        }
        chooseLead()
        loading = false
        await reloadModules()
    }

    /// The server layers around `center` (New York until the map moves).
    func reloadModules(near center: ExploreCoordinate? = nil) async {
        if let center, center.isValid { moduleCenter = center }
        let key = ExploreModulesKey(center: moduleCenter)
        askedKey = key
        let ticket = layerRequests.begin(key)
        let region = ExploreRegion(center: moduleCenter, latitudeDelta: 0.1, longitudeDelta: 0.1)
        let fresh = await server.modules(near: region)
        // An older answer, around another place, is dropped.
        guard layerRequests.isCurrent(ticket) else { return }
        layerRequests.finish(ticket)
        layers.land(fresh, for: key)
        // The map moved away while this was out: ask again for where it is now.
        if layers.isLeftBehind(center: moduleCenter) { await reloadModules() }
    }

    private var moduleCenter = ExploreRegion.newYork.center

    /// The area is somewhere else. The layers follow it once it is far from the place they were
    /// asked for. Before the first answer, and for layers handed in whole (screenshots), the
    /// centre is only remembered.
    func mapMoved(to center: ExploreCoordinate) {
        guard center.isValid else { return }
        moduleCenter = center
        guard layers.key != nil, layers.needsReload(center: center) else { return }
        if let askedKey, askedKey.center.distance(to: center) <= ExploreModulesState.reloadMeters { return }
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

    /// Lore's suggested nights, from places in the area. They step back wherever real data is: near your
    /// friends' nights and near every place a server layer covers.
    var picks: [ExploreRoute] {
        let tonight = storedDayString(ExploreTimeWindow.currentNight(now: now()))
        // The last month's: every night anyone ever posted would leave nowhere for a pick.
        let recent = ExploreTimeWindow.recentNight(now: now())
        let friends = nearbyFriendRoutes.filter { ($0.nightDate ?? "") >= recent }
        return ExplorePicks.picks(night: tonight, near: reach?.center,
                                  avoiding: friends.flatMap { $0.stops.map(\.coordinate) } + modules.coveredCoordinates,
                                  limit: ExplorePicks.templates.count,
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
            // Whoever posted it and everyone tagged, each once.
            let people = Set((night.nightTags ?? []).compactMap { $0.taggedUserId?.lowercased() } + [night.userId.lowercased()])
            return ExploreRouteBuilder.route(
                id: "friend:" + night.id, kind: .friend, nightId: night.id, ownerId: night.userId,
                ownerUsername: owner?.username, ownerDisplayName: owner?.displayName,
                ownerAvatarURL: owner?.avatarUrl, title: night.title, score: night.score,
                nightDate: night.date, withLine: night.person,
                ownerRank: FriendRank.position(rankIndex: night.rankIndex),
                includesYou: (night.nightTags ?? []).contains { me != nil && $0.taggedUserId?.lowercased() == me },
                peopleCount: people.count,
                stops: stops)
        }
    }

    /// Your own nights: every one you logged (imported ones too) with a place. They choose the area Explore is
    /// about, and are drawn only where it has nothing else (`ExploreRouteLists.yours`).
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
                                             peopleCount: 1 + Set((db.nightTags[id] ?? []).map(\.friend.id)).count,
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

    func choose(from nights: [ExploreRoute], facts: ExploreLead.Facts) -> ExploreRoute? {
        let before = memory
        let chosen = ExploreLead.choose(from: nights, facts: facts, memory: &memory)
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
        /// "Last night" moves on with the night.
        let night: ExploreDay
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
    private let keptHome = LastAnswer<HomeKey, ExploreHome>()
    private let keptWeek = LastAnswer<WeekKey, [WeekNight]>()

    private struct HomeKey: Equatable {
        let own: OwnKey
        let friends: [ExploreRoute]
    }

    private struct WeekKey: Equatable {
        let nights: [WeekNight]
        let reach: ExploreReach
    }

    /// The feed's nights in the area, for the plans from your saved places.
    func weekNights(_ nights: [WeekNight], in reach: ExploreReach) -> [WeekNight] {
        keptWeek.value(for: WeekKey(nights: nights, reach: reach)) {
            nights.filter { reach.includes($0) }
        }
    }


    /// How many times the lists, and your own nights' routes, were built (tests).
    var builds: (own: Int, lists: Int) { (keptOwn.builds, keptLists.builds) }

    static func key(model: AppModel, explore: ExploreModel) -> Key {
        Key(own: OwnKey(dbRevision: model.dbRevision, today: ExploreDay(Date())),
            exploreRevision: explore.revision, night: ExploreDay(explore.now()))
    }

    private func own(_ key: OwnKey, model: AppModel) -> [ExploreRoute] {
        keptOwn.value(for: key) { ExploreModel.ownRoutes(model.db, scores: model.eveningScores) }
    }

    /// Where Explore opens, from your own nights, else your friends' (`ExploreHome.make`).
    func home(model: AppModel, friends: [ExploreRoute] = [], now: Date, timeZone: TimeZone = .current) -> ExploreHome {
        let key = HomeKey(own: OwnKey(dbRevision: model.dbRevision, today: ExploreDay(Date())), friends: friends)
        return keptHome.value(for: key) {
            ExploreHome.make(own: own(key.own, model: model), friends: friends,
                             you: LocationManager.shared.lastKnownCoordinate, now: now, timeZone: timeZone)
        }
    }

    func lists(_ key: Key, model: AppModel, explore: ExploreModel) -> ExploreRouteLists {
        keptLists.value(for: key) {
            ExploreRouteLists(friends: explore.nearbyFriendRoutes, own: own(key.own, model: model),
                              picks: explore.picks, modules: explore.modules, now: explore.now(),
                              window: explore.window, reach: explore.reach,
                              leadId: explore.leadId, loaded: explore.firstLoadOver)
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
    func modules(near region: ExploreRegion) async -> ExploreServerModules {
        await SupabaseAPI.shared.fetchExploreModules(center: region.center)
    }
}

/// Fixed layers, for tests and screenshots.
struct FixedExploreServer: ExploreServerSource {
    let value: ExploreServerModules
    func modules(near region: ExploreRegion) async -> ExploreServerModules { value }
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

    /// Tests of the dot's own check turn it on, with a `fetch` of theirs.
    var checksDot = ActivityModel.checksDotOnItsOwn

    /// The last answer from the server, whoever asked for it. Nil: the next check asks.
    private var lastCheck: BellCheck?

    // Tests swap these.
    var now: () -> Date = { Date() }
    var account: () -> String? = { SupabaseAPI.shared.userId }
    /// Whether a push has come since then, with Lore not open to hear of it.
    var pushCame: (_ since: Date) async -> Bool = { await PushManager.pushCame(since: $0) }

    /// The dot's check on launch and on coming back to Lore. `my_activity` reads some 15 tables, so coming
    /// back within `BellCheck.window` keeps the last answer. Not with Activity on screen: those
    /// rows are what you came back to.
    func refreshForDot() async {
        guard checksDot else { return }
        if !isOnScreen, let lastCheck, lastCheck.stillDoes(account: account(), now: now()),
           await !pushCame(lastCheck.at) { return }
        await refresh()
    }

    /// A push from the server, as it came or as it was tapped: what it's about goes to the dot now,
    /// unless a check made since has it.
    func pushArrived(at date: Date) async {
        guard checksDot else { return }
        // One on its way may have been asked too early to have it.
        if let refreshTask { await refreshTask.value }
        if let lastCheck, lastCheck.covers(pushAt: date) { return }
        // So a check that fails now is made again on coming back.
        lastCheck = nil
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
        lastCheck = nil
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
        let asking = BellCheck(account: account(), at: now())
        do {
            let answer = try await fetch(nil)
            guard started == generation else { return }
            lastCheck = asking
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
