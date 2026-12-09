import SwiftUI
import UIKit
import Network
import LoreCore

enum ProfileDestination: Hashable { case nights, spots }

enum AppTab: String { case feed, profile }

/// Where the add flow starts: a fresh night, or a held night picked up at the ranking step.
struct AddFlowStart {
    var flow = FlowState()
    var tags = TagDraft()
}

final class AppModel: ObservableObject {
    /// Starts empty. A signed-in account's nights come from `loadFromServer()`.
    @Published var db: AppDatabase = emptyDatabase() {
        // Every change to the database invalidates the cached scores below.
        didSet { scoreCache = ScoreCache() }
    }
    @Published var justAdded: String? = nil
    /// Short message for the sync banner. Nil hides the banner.
    @Published var syncMessage: String? = nil
    /// Whether the user's nights have come back from the server. Kept apart from an empty
    /// list: until this is `loaded`, nothing is ranked (a new night would be placed against a
    /// list missing the user's history) and no rank positions are sent.
    @Published private(set) var historyState: HistoryLoadState = .notLoaded
    /// Nights logged before the history loaded, waiting to be ranked. Oldest first.
    @Published private(set) var heldNights: [HeldNight] = []

    /// Where loads and saves go. Tests pass a fake.
    let server: NightSyncServer
    /// New nights that haven't been confirmed on the server, and held nights, on disk.
    let pendingStore: PendingWriteStore
    private let backoff: RetryBackoff
    private let sleep: RetryLoop.Sleep
    private let now: () -> Date
    private var connectivity = ConnectivityTracker()
    private var pathMonitor: NWPathMonitor? = nil
    /// The banner line a failed history load showed, so a later success can clear it.
    private var historyFailureMessage: String? = nil
    /// Whole-night photos for nights logged this run, uploaded once the night is on the server.
    private var nightPhotos: [String: [Data]] = [:]

    /// Loads the history until it works: backoff between tries, and at once on reconnect.
    private lazy var historyLoop = RetryLoop(backoff: backoff, sleep: sleep) { [weak self] in
        await self?.attemptHistoryLoad() ?? true
    }
    /// Sends pending nights until the server has them all, the same way.
    private lazy var pendingLoop = RetryLoop(backoff: backoff, sleep: sleep) { [weak self] in
        await self?.attemptPendingSync() ?? true
    }

    /// `store` defaults to this account's file in Application Support (memory only when no one
    /// is signed in). Tests pass a fake `server`, their own `store`, and a `sleep` that doesn't wait.
    init(server: NightSyncServer = SupabaseAPI.shared, store: PendingWriteStore? = nil,
         backoff: RetryBackoff = RetryBackoff(), sleep: @escaping RetryLoop.Sleep = RetryLoop.taskSleep,
         now: @escaping () -> Date = Date.init) {
        self.server = server
        let owner = server.userId ?? ""
        pendingStore = store ?? PendingWriteStore(
            directory: owner.isEmpty ? nil : PendingWriteStore.defaultDirectory(), ownerId: owner)
        self.backoff = backoff
        self.sleep = sleep
        self.now = now
        pendingStore.onWriteError = { error in
            ErrorReporter.shared.report(error, source: "PendingWriteStore write")
        }
        heldNights = pendingStore.held
    }

    deinit { pathMonitor?.cancel() }

    /// Scores are computed once per database change instead of on every read. Views read
    /// `eveningScores[id]` once per row, so recomputing each time made lists O(n²).
    /// The day is part of the key because the recency factor (when `recencyWeight != 0`)
    /// depends on today's date.
    private struct ScoreCache {
        var day: Int? = nil
        var venue: [String: Double]? = nil
        var evening: [String: Double]? = nil
    }
    private var scoreCache = ScoreCache()

    private func validScoreCache() -> ScoreCache {
        let today = Calendar.current.ordinality(of: .day, in: .era, for: Date())
        if scoreCache.day != today { scoreCache = ScoreCache(day: today) }
        return scoreCache
    }

    var venueScores: [String: Double] {
        if let cached = validScoreCache().venue { return cached }
        let computed = venueScoresFor(db, config: .standard)
        scoreCache.venue = computed
        return computed
    }

    var eveningScores: [String: Double] {
        if let cached = validScoreCache().evening { return cached }
        let computed = eveningScoresFor(db, config: .standard)
        scoreCache.evening = computed
        return computed
    }

    /// Night numbers unlock once enough nights are ranked; stops are counted separately.
    var nightScoresVisible: Bool { scoresAreVisible(rankedCount: rankedNightCount(db), config: .standard) }
    var stopScoresVisible: Bool { scoresAreVisible(rankedCount: rankedStopCount(db), config: .standard) }
    var nightsToUnlockScores: Int { rankedNeededForScores(rankedCount: rankedNightCount(db), config: .standard) }
    var stopsToUnlockScores: Int { rankedNeededForScores(rankedCount: rankedStopCount(db), config: .standard) }

    /// Re-rank controls show only while `allowRerank` is on.
    var rerankEnabled: Bool { RankingConfig.standard.allowRerank != 0 }

    var aggregate: [String: Double] {
        let vs = venueScores
        var out: [String: Double] = [:]
        for ev in db.evenings.values {
            out[ev.id] = stopAverage(ev, scores: vs, highlights: db.highlights, config: .standard)
        }
        return out
    }

    /// Loads the signed-in user's nights from Supabase, once. A failed load is tried again with
    /// backoff (2 s, 4 s, 8 s… up to 5 minutes) and right away when the phone reconnects or the
    /// app comes back to the front, until it works. Calling this again before then makes it try
    /// now.
    @MainActor
    func loadFromServer() {
        guard !historyState.isLoaded, server.userId != nil else { return }
        historyLoop.kick()
    }

    /// One try at loading the history. True when there is nothing left to do.
    @MainActor
    private func attemptHistoryLoad() async -> Bool {
        guard !historyState.isLoaded, server.userId != nil else { return true }
        var failedBefore = 0
        if case .failed(let n) = historyState { failedBefore = n }
        historyState = .loading
        do {
            let lib = try await server.fetchMyLibrary()
            // Merged, not replaced: nights this phone still has to send stay in, at the places
            // they were ranked, and nothing the server has is added twice.
            db = mergeLibrary(server: lib.db, local: db, pending: pendingStore.nights)
            historyState = .loaded
            if !lib.rankingColumnsAvailable {
                syncMessage = "Rankings aren't saved on the server yet. Your order will reset after relaunch until the ranking migration is applied."
            } else if let shown = historyFailureMessage, syncMessage == shown {
                syncMessage = nil
            }
            historyFailureMessage = nil
            // Waiting nights are only sent against the full history.
            if !pendingStore.nights.isEmpty { pendingLoop.kick() }
            return true
        } catch {
            historyState = .failed(attempts: failedBefore + 1)
            // Shown once, not again on every retry.
            if failedBefore == 0 {
                let message = "Couldn't load your nights: \(error.localizedDescription)"
                historyFailureMessage = message
                syncMessage = message
            }
            return false
        }
    }

    /// Network on/off reports. Coming back online retries the history and waiting nights at once.
    @MainActor
    func connectivityChanged(online: Bool) {
        if connectivity.update(online: online) { retryNow() }
    }

    /// Back online or back in the front: try the history and the waiting nights now instead of
    /// at the end of their backoff.
    @MainActor
    func retryNow() {
        loadFromServer()
        if historyState.isLoaded, !pendingStore.nights.isEmpty { pendingLoop.kick() }
    }

    @MainActor
    func startConnectivityMonitoring() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.connectivityChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "Lore.connectivity"))
        pathMonitor = monitor
    }

    /// Waits until no history load or pending save is running. For tests.
    @MainActor
    func syncIdle() async {
        await historyLoop.untilIdle()
        await pendingLoop.untilIdle()
        await historyLoop.untilIdle()
    }

    // MARK: Pending nights

    /// The line shown the first time a night doesn't reach the server. Later retries stay quiet.
    static func notSavedYetMessage(_ error: Error) -> String {
        if let e = error as? NightSavedStopsFailedError {
            return "\(e.localizedDescription) They're kept on this phone and Lore will keep trying."
        }
        return "Couldn't save your night to the server yet: \(error.localizedDescription) It's kept on this phone and Lore will keep trying."
    }

    /// One pass over the nights waiting on this phone, oldest first. Each is removed only once
    /// the server confirms it. True when none are left.
    @MainActor
    private func attemptPendingSync() async -> Bool {
        // Never against a history that hasn't loaded: the ranks and the neighbours' new places
        // come from the full list. The history load starts this again once it's in.
        guard historyState.isLoaded, let owner = server.userId else { return true }
        var allSaved = true
        for stored in pendingStore.nights where stored.ownerId == owner {
            // Signed out (or into another account) since this pass began: stop. The nights stay
            // on disk for their own account.
            guard server.userId == owner else { return true }
            // Noted on disk before any request, so a send cut short by the app closing still
            // counts as a repeat next time.
            pendingStore.markSendStarted(id: stored.id)
            // Sent as it stands now, so an edit or re-rank made meanwhile goes too.
            let night = stored.refreshed(from: db)
            var messages: [String] = []
            var saved = false
            do {
                messages += try await server.savePendingNight(night)
                saved = true
            } catch let e as RankingColumnsMissingError {
                saved = true
                messages.append(e.localizedDescription)
            } catch {
                allSaved = false
                pendingStore.recordFailure(id: night.id, reason: error.localizedDescription)
                if night.attempts == 0 { messages.append(Self.notSavedYetMessage(error)) }
            }
            if saved {
                // Inserts never change a row that is already there. If an earlier send landed
                // (a repeat), or the night was edited while this send was out, bring the
                // server's copy up to what the phone has now. Only then is it done.
                let current = pendingStore.pendingNight(id: night.id)?.refreshed(from: db) ?? night
                if night.sendStarted || !current.sameDetails(as: night) {
                    do {
                        try await server.updateNight(id: current.id, title: current.title,
                                                     person: current.person, date: current.date)
                        try await server.saveEditedStops(nightId: current.id, ordered: current.syncStops)
                    } catch {
                        allSaved = false
                        pendingStore.recordFailure(id: night.id, reason: error.localizedDescription)
                        if night.attempts == 0 { messages.append(Self.notSavedYetMessage(error)) }
                        report(messages)
                        continue
                    }
                }
                pendingStore.removeNight(id: night.id)
                // Every night's and stop's place, this one's included: a send that landed
                // earlier without its reply may hold an older rank, and the neighbours shifted
                // when it was ranked.
                let (nightRows, stopRows) = rankRows(db)
                do {
                    try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                } catch {
                    messages.append(error.localizedDescription)
                }
                if let photos = nightPhotos.removeValue(forKey: night.id) {
                    messages += await server.uploadNightPhotos(photos, nightId: night.id)
                }
            }
            report(messages)
        }
        return allSaved
    }

    /// Re-reads every pending night from the database after a local change (Edit night, a
    /// re-rank), so what's on disk matches what the user sees.
    private func refreshPendingNights() {
        guard !pendingStore.nights.isEmpty else { return }
        pendingStore.update(pendingStore.nights.map { $0.refreshed(from: db) })
    }

    // MARK: Held nights

    /// Keeps a night the user is logging while their history hasn't loaded, so it can be ranked
    /// once it has, in this run or the next. Its stops, friend tags and photos go to disk.
    /// Holding the same flow again (after going back to edit it) replaces it. Returns its id,
    /// which becomes the night's id.
    @MainActor
    @discardableResult
    func holdNight(_ flow: FlowState, tags: TagDraft) -> String {
        let id = flow.heldNightId ?? UUID().uuidString.lowercased()
        var photos: [String: [Data]] = [:]
        let stops: [HeldStop] = flow.stops.map { s in
            let jpegs = s.photos.compactMap { $0.uploadJPEG() }
            if !jpegs.isEmpty { photos[s.tmpId] = jpegs }
            return HeldStop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                            subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                            latitude: s.latitude, longitude: s.longitude)
        }
        let stopIds = Set(flow.stops.map { $0.tmpId })
        let held = HeldNight(id: id, ownerId: server.userId ?? "", title: flow.title, person: flow.person,
                             date: flow.date, stops: stops, nightTags: tags.night,
                             stopTags: tags.stops.filter { stopIds.contains($0.key) },
                             createdAt: pendingStore.heldNight(id: id)?.createdAt ?? now())
        pendingStore.hold(held, photos: photos)
        heldNights = pendingStore.held
        loadFromServer()
        return id
    }

    /// The add flow for a held night, opened at the ranking step with everything it had.
    func addFlowStart(for held: HeldNight) -> AddFlowStart {
        var flow = FlowState()
        flow.phase = "rank"
        flow.title = held.title
        flow.person = held.person
        flow.date = held.date
        flow.heldNightId = held.id
        flow.stops = held.stops.map { s in
            StopDraft(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                      subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                      latitude: s.latitude, longitude: s.longitude,
                      photos: pendingStore.heldPhotos(nightId: held.id, tmpId: s.tmpId).compactMap { UIImage(data: $0) })
        }
        return AddFlowStart(flow: flow, tags: TagDraft(night: held.nightTags, stops: held.stopTags))
    }

    /// The user backed out of a held night before ranking it.
    @MainActor
    func discardHeld(id: String) {
        pendingStore.removeHeld(id: id)
        heldNights = pendingStore.held
    }

    /// Rank fields for every ranked night and stop, for `syncRankPositions`.
    private func rankRows(_ d: AppDatabase, excludingNight: String? = nil,
                          excludingStops: Set<String> = []) -> ([NightRankRow], [StopRankRow]) {
        let scores = eveningScoresFor(d, config: .standard)
        var nights: [NightRankRow] = []
        for (i, id) in d.eveningRank.enumerated() where id != excludingNight {
            guard let b = d.eveningBucket[id] else { continue }
            nights.append(NightRankRow(id: id, bucket: b, rankIndex: i, score: scores[id]))
        }
        var stops: [StopRankRow] = []
        for (_, ids) in d.catRanks {
            for (i, sid) in ids.enumerated() where !excludingStops.contains(sid) {
                guard let b = d.items[sid]?.bucket else { continue }
                stops.append(StopRankRow(id: sid, bucket: b, categoryRank: i))
            }
        }
        return (nights, stops)
    }

    @MainActor
    private func report(_ messages: [String]) {
        var seen = Set<String>()
        let unique = messages.filter { seen.insert($0).inserted }
        if !unique.isEmpty { syncMessage = unique.joined(separator: "\n") }
    }

    /// Adds a newly ranked night. It goes to disk as a pending night before anything is sent,
    /// then to the server (with its neighbours' shifted places) through the pending queue, which
    /// keeps trying until the server confirms it, across launches.
    @MainActor
    func commit(_ next: AppDatabase, addedId: String, pendingPhotos: [UIImage] = []) {
        db = next
        justAdded = addedId
        if let ev = next.evenings[addedId] {
            // The queue gives a stop tag as the stop's place in the night; kept by stop id from
            // here, so an edit before the night reaches the server can't move it.
            let stopIds = ev.stopIds.filter { next.items[$0] != nil }
            let tags = NightTagQueue.shared.take(nightId: addedId).compactMap { t -> PendingTag? in
                guard let i = t.stopIndex else { return PendingTag(taggedUserId: t.taggedUserId, stopId: nil) }
                return stopIds.indices.contains(i) ? PendingTag(taggedUserId: t.taggedUserId, stopId: stopIds[i]) : nil
            }
            if let owner = server.userId,
               let night = PendingNight(nightId: addedId, in: next, ownerId: owner, tags: tags, createdAt: now()) {
                pendingStore.save(night)
            } else {
                syncMessage = "Not signed in, so this night was not saved to the server."
            }
            // It was held while the history loaded; now it's ranked.
            if pendingStore.heldNight(id: addedId) != nil { discardHeld(id: addedId) }

            let photoData = pendingPhotos.compactMap { $0.jpegData(compressionQuality: 0.8) }
            let unencodable = pendingPhotos.count - photoData.count
            if unencodable > 0 {
                syncMessage = unencodable == 1
                    ? "1 photo couldn't be prepared for upload, so it wasn't saved."
                    : "\(unencodable) photos couldn't be prepared for upload, so they weren't saved."
            }
            if !photoData.isEmpty { nightPhotos[addedId] = photoData }
            pendingLoop.kick()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.justAdded == addedId { self?.justAdded = nil }
        }
    }

    /// Saves a finished re-rank. Only the rank fields (night order and buckets, each
    /// category's order, and stop buckets) are taken from `ranked`; scores recompute from
    /// them. The server gets the same rows as any other save, through `syncRankPositions`.
    func applyRerank(_ ranked: AppDatabase) {
        var next = db
        next.eveningRank = ranked.eveningRank
        next.eveningBucket = ranked.eveningBucket
        next.catRanks = ranked.catRanks
        for (id, v) in ranked.items { next.items[id]?.bucket = v.bucket }

        let unchanged = next.eveningRank == db.eveningRank
            && next.eveningBucket == db.eveningBucket
            && next.catRanks == db.catRanks
            && next.items.mapValues { $0.bucket } == db.items.mapValues { $0.bucket }
        guard !unchanged else { return }

        db = next
        refreshPendingNights()

        let (nightRows, stopRows) = rankRows(next)
        Task { @MainActor in
            var messages: [String] = []
            do {
                try await SupabaseAPI.shared.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(error.localizedDescription)
            }
            self.report(messages)
        }
    }

    @MainActor
    func updateNight(eveningId: String, title: String, person: String, date: String, stops: [StopDraft]) {
        var next = db
        let previousStopIds = next.evenings[eveningId]?.stopIds ?? []
        // Same timeline order a newly logged night uses, so sort_order matches the rail.
        let ordered = stops.enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes)
            let kb = nightTimelineKey(b.element.timeMinutes)
            if ka != kb { return ka < kb }
            return a.offset < b.offset
        }.map { $0.element }

        next.evenings[eveningId]?.title = title
        next.evenings[eveningId]?.person = person
        next.evenings[eveningId]?.date = date

        let oldIds = Set(previousStopIds)
        let newIds = Set(ordered.map { $0.tmpId })

        for sid in oldIds.subtracting(newIds) {
            if let v = next.items[sid] {
                next.catRanks[v.category]?.removeAll { $0 == sid }
            }
            next.items.removeValue(forKey: sid)
            next.highlights.remove(sid)
        }

        for s in ordered {
            if s.highlight { next.highlights.insert(s.tmpId) }
            else { next.highlights.remove(s.tmpId) }
            next.items[s.tmpId]?.timeMinutes = s.timeMinutes
            next.items[s.tmpId]?.name = s.name
            next.items[s.tmpId]?.category = s.category
            next.items[s.tmpId]?.subtype = s.subtype
            next.items[s.tmpId]?.area = s.area
            next.items[s.tmpId]?.price = s.price
        }

        for s in ordered where next.items[s.tmpId] == nil {
            next.items[s.tmpId] = Venue(id: s.tmpId, name: s.name, category: s.category,
                                        eveningId: eveningId, bucket: nil,
                                        subtype: s.subtype, area: s.area, price: s.price,
                                        timeMinutes: s.timeMinutes,
                                        latitude: s.latitude, longitude: s.longitude)
            next.catRanks[s.category, default: []].append(s.tmpId)
        }

        next.evenings[eveningId]?.stopIds = ordered.map { $0.tmpId }

        db = next
        refreshPendingNights()

        // Not confirmed on the server yet: the edit goes with the night's own save, which sends
        // it as it is now (and updates the server's copy if an earlier send already landed).
        // Writing it here too could land before the night itself and be lost.
        if pendingStore.pendingNight(id: eveningId) != nil {
            pendingLoop.kick()
            return
        }

        // Every stop stays in this list, including ones that only exist on this phone, so a
        // real stop keeps the sort_order of its place on the timeline.
        let serverStops: [SyncStop] = ordered.map { s in
            let v = next.items[s.tmpId]
            let category = v?.category ?? s.category
            let bucket = v?.bucket
            let rank = bucket == nil ? nil : next.catRanks[category]?.firstIndex(of: s.tmpId)
            return SyncStop(id: s.tmpId, name: v?.name ?? s.name, category: category,
                            subtype: v?.subtype ?? s.subtype, area: v?.area ?? s.area,
                            highlight: next.highlights.contains(s.tmpId),
                            bucket: bucket, categoryRank: rank,
                            timeMinutes: v?.timeMinutes ?? s.timeMinutes,
                            latitude: v?.latitude ?? s.latitude, longitude: v?.longitude ?? s.longitude)
        }
        let (nightRows, stopRows) = rankRows(next)
        Task { @MainActor in
            var messages: [String] = []
            do {
                try await SupabaseAPI.shared.updateNight(id: eveningId, title: title,
                                                         person: person, date: date)
            } catch {
                messages.append("Your changes didn't save to the server: \(error.localizedDescription)")
            }
            if isServerUUID(eveningId) {
                do {
                    try await SupabaseAPI.shared.saveEditedStops(nightId: eveningId, ordered: serverStops)
                } catch {
                    messages.append(error.localizedDescription)
                }
            }
            do {
                try await SupabaseAPI.shared.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(error.localizedDescription)
            }
            self.report(messages)
        }
    }
}

struct RootView: View {
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: AppTab = .feed
    /// Bumped when a notification is tapped, so the feed reloads.
    @State private var feedReload = 0
    @State private var showAddFlow = false
    /// Set when the add flow opens for a held night instead of a new one.
    @State private var addFlowStart: AddFlowStart? = nil
    @State private var showDebrief = false
    @State private var showOnboarding = false
    @State private var debriefEditId: String? = nil
    @State private var didLogNight = false
    @State private var profilePath: [ProfileDestination] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: tab)
                if let message = model.syncMessage {
                    SyncBanner(message: message) { model.syncMessage = nil }
                }
                NavigationStack(path: $profilePath) {
                    ScrollView {
                        Group {
                            switch tab {
                            // Rebuilt when onboarding closes, so follows made there reach the feed.
                            case .feed: FeedView(showScores: model.nightScoresVisible).id("\(showOnboarding)-\(feedReload)")
                            case .profile: ProfileView(model: model, auth: auth)
                            }
                        }
                    }
                    .navigationDestination(for: ProfileDestination.self) { dest in
                        switch dest {
                        case .nights: ScrollView { NightsView(model: model) }.navigationTitle("Nights")
                        case .spots: ScrollView { SpotsView(model: model) }.navigationTitle("Spots")
                        }
                    }
                }
                TabBarView(tab: $tab, onAdd: {
                    // A night held while the history loaded is finished first.
                    if model.historyState.isLoaded, let held = model.heldNights.first {
                        addFlowStart = model.addFlowStart(for: held)
                    }
                    showAddFlow = true
                })
            }
        }
        .sheet(isPresented: $showAddFlow, onDismiss: {
            addFlowStart = nil
            if didLogNight {
                didLogNight = false
                tab = .profile
                profilePath = [.nights]
            }
            presentHeldNightIfNeeded()
        }) {
            AddFlowView(model: model, auth: auth, isPresented: $showAddFlow, didLogNight: $didLogNight,
                        start: addFlowStart)
        }
        .fullScreenCover(isPresented: $showDebrief, onDismiss: {
            markMorningDebriefShown()
            presentHeldNightIfNeeded()
        }) {
            MorningDebriefView(
                model: model, auth: auth,
                isPresented: $showDebrief,
                detectedPlace: LocationManager.shared.pendingVisit?.placeName,
                onEditNight: { id in debriefEditId = id },
                onStartNight: {
                    let cal = Calendar.current
                    if let yesterday = cal.date(byAdding: .day, value: -1, to: Date()) {
                        auth.prefillNightDate = isoString(yesterday)
                    }
                    showAddFlow = true
                }
            )
        }
        .sheet(item: Binding(
            get: { debriefEditId.map { IdentifiableStr(value: $0) } },
            set: { debriefEditId = $0?.value }
        )) { item in
            EditNightView(eveningId: item.value, model: model,
                          isPresented: Binding(
                            get: { debriefEditId != nil },
                            set: { if !$0 { debriefEditId = nil } }))
        }
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: presentHeldNightIfNeeded) {
            OnboardingView(isPresented: $showOnboarding)
        }
        .onAppear {
            PerfSignpost.endLaunch()
            model.loadFromServer()
            model.startConnectivityMonitoring()
            if !Onboarding.isDone {
                // First run: onboarding is today's full-screen moment, so the debrief starts tomorrow.
                markMorningDebriefShown()
                showOnboarding = true
            } else {
                presentMorningDebriefIfNeeded()
            }
        }
        // A friend's profile shows their nights the way the feed does: numbers once your own
        // scores unlock. Set here, after the sheets, so every way into a profile agrees,
        // including Profile → Follow requests and Edit night opened from the debrief.
        .environment(\.nightScoresVisible, model.nightScoresVisible)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.retryNow()
                presentMorningDebriefIfNeeded()
                presentHeldNightIfNeeded()
            }
        }
        // A night logged before the history loaded is ranked as soon as the history is in.
        .onChange(of: model.historyState) { _, _ in presentHeldNightIfNeeded() }
        // A tapped notification is about a friend's night, which lives in the feed.
        // Go there and rebuild it so the new night is loaded.
        .onReceive(PushManager.shared.$pendingRoute) { route in
            guard route != nil else { return }
            profilePath = []
            tab = .feed
            feedReload += 1
            PushManager.shared.pendingRoute = nil
        }
    }

    /// Opens the add flow at the ranking step for the oldest held night, once the history has
    /// loaded and nothing else is on screen. One at a time; the next opens when this one closes.
    /// If a sheet is up (Settings, Edit night…), it waits: the "+" button opens the held night
    /// next, and so does the next return to the app.
    private func presentHeldNightIfNeeded() {
        guard model.historyState.isLoaded, !showAddFlow, !showDebrief, !showOnboarding,
              debriefEditId == nil, !Self.somethingIsPresented(),
              let held = model.heldNights.first else { return }
        addFlowStart = model.addFlowStart(for: held)
        showAddFlow = true
    }

    /// True while any sheet or cover is on screen, including ones a child view opened.
    /// SwiftUI can't present a second one over it.
    private static func somethingIsPresented() -> Bool {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    /// Per-user key. A shared key would hide the debrief for everyone else on this phone.
    private var morningDebriefKey: String? {
        guard let uid = SupabaseAPI.shared.userId, !uid.isEmpty else { return nil }
        return "lastDebriefDate.\(uid)"
    }

    /// Calendar day in the device timezone, so "today" matches the user's local midnight.
    private func localDayStamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar.current
        f.timeZone = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private var morningDebriefShownToday: Bool {
        guard let key = morningDebriefKey else { return false }
        return UserDefaults.standard.string(forKey: key) == localDayStamp()
    }

    /// At most once per user per day, never over onboarding, and only when there is
    /// something to debrief.
    private func presentMorningDebriefIfNeeded() {
        guard !showDebrief, !showOnboarding, !morningDebriefShownToday, shouldShowDebrief() else { return }
        showDebrief = true
    }

    /// Log last night, Nothing to log, and the close button all dismiss the cover.
    private func markMorningDebriefShown() {
        guard let key = morningDebriefKey else { return }
        UserDefaults.standard.set(localDayStamp(), forKey: key)
    }

    /// Only surface the morning debrief when there's something to debrief — a
    /// night logged today or yesterday, or a location visit we detected — so it
    /// never becomes a daily full-screen nag on quiet days.
    @MainActor
    private func shouldShowDebrief() -> Bool {
        if LocationManager.shared.pendingVisit != nil { return true }
        let cal = Calendar.current
        let recent: Set<String> = [isoString(Date()),
                                   isoString(cal.date(byAdding: .day, value: -1, to: Date()) ?? Date())]
        return model.db.evenings.values.contains { recent.contains($0.date) }
    }
}

struct HeaderView: View {
    let tab: AppTab
    var subtitle: String {
        switch tab {
        case .feed: return "What your friends are up to"
        case .profile: return "Your taste, by the numbers"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Lore")
                .font(Theme.display)
                .foregroundColor(Theme.text)
            Text(subtitle)
                .font(Theme.caption)
                .foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, Theme.spaceMD)
        .background(Theme.surface)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

/// Blush, wine-colored row under the header for sync problems. Dismissible.
struct SyncBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(message)
                .font(Theme.caption).foregroundColor(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Theme.caption).bold().foregroundColor(Theme.accent)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(Theme.accentWash)
        .cornerRadius(10)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

struct TabBarView: View {
    @Binding var tab: AppTab
    var onAdd: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            tabButton(.feed, "newspaper", "Feed")
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(Theme.title)
                    .foregroundColor(Theme.onAccent)
                    .frame(width: 52, height: 52)
                    .background(Theme.accent)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Log a night")
            .padding(6)
            .background(Theme.surface)
            .clipShape(Circle())
            .offset(y: -22)
            .zIndex(1)
            tabButton(.profile, "person", "Profile")
        }
        .padding(.horizontal, Theme.spaceSM)
        .padding(.top, Theme.spaceSM)
        .padding(.bottom, 14)
        .background {
            ZStack(alignment: .top) {
                Theme.surface
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
    }

    private func tabButton(_ t: AppTab, _ icon: String, _ label: String) -> some View {
        Button(action: { tab = t }) {
            VStack(spacing: 3) {
                Image(systemName: tab == t ? icon + ".fill" : icon)
                    .font(Theme.body)
                Text(label).font(Theme.caption).fontWeight(.semibold)
            }
            .foregroundColor(tab == t ? Theme.accent : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }
}

struct IdentifiableStr: Identifiable {
    let value: String
    var id: String { value }
}
