import SwiftUI
import UIKit
import Network
import LoreCore

enum ProfileDestination: Hashable { case nights, spots }

enum AppTab: String { case feed, profile }

final class AppModel: ObservableObject {
    /// Starts empty. A signed-in account's nights come from `loadFromServer()`.
    @Published var db: AppDatabase = emptyDatabase() {
        // Every change to the database invalidates the cached scores below.
        didSet { scoreCache = ScoreCache() }
    }
    @Published var justAdded: String? = nil
    /// Short message for the sync banner. Nil hides the banner.
    @Published var syncMessage: String? = nil

    /// Whether the user's nights have come back from the server: not loaded, loading, loaded or
    /// failed. Kept apart from an empty list. Until this is `loaded`, nothing is ranked (a new
    /// night would be placed against a list missing the user's history: it is held instead) and
    /// no rank positions or pending nights are sent. The one load state; `historyLoop` is the one
    /// retry, and `deferredLoad` the one hold while a ranking screen is open.
    @Published private(set) var historyState: HistoryLoadState = .notLoaded
    /// True once the signed-in user's nights have come back from the server. Until then (and
    /// if the load fails, e.g. offline) `db` is empty, so counts read from it aren't real.
    var libraryLoaded: Bool { historyState.isLoaded }
    /// Nights logged before the history loaded, waiting to be ranked. Oldest first. Each opens
    /// as the one-screen log's draft once the history is in.
    @Published private(set) var heldNights: [HeldNight] = []

    /// Where loads and new-night saves go. Tests pass a fake.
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
    /// Nights the server confirmed in this run ("Rank it too" copies the server may not list yet).
    private var syncedNights: Set<String> = []

    /// Bumped on every local change, so a load that ran across one is loaded again instead of
    /// merged over it (see `libraryLoadOutcome`).
    private var localEditCount = 0
    /// Ranking screens open now; see `rankingSessionStarted`.
    private var rankingSessions = 0
    /// A load that finished while a ranking screen was open, applied (or not) when it closes.
    private var deferredLoad: (lib: MyLibrary, editsAtStart: Int)? = nil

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
    /// Server writes from Edit Night saves, its newly ranked stops, and re-ranks, run one after
    /// another in order. A new stop is saved after the Save that came before it, and
    /// back-to-back rank writes land in the order they were made, so older rank rows can't
    /// overwrite newer ones.
    private let rankWrites = SerialTaskQueue()
    /// Where Edit Night's server writes go. Tests swap in a fake so nothing goes over the network.
    var editNightServer: EditNightServer = SupabaseAPI.shared

    /// Waits until every server write queued so far has run. Used by tests.
    func serverWritesDone() async {
        await rankWrites.enqueue {}.value
    }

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

    // MARK: History load

    /// Loads the signed-in user's nights from Supabase, once. A failed load is tried again with
    /// backoff (2 s, 4 s, 8 s… up to 5 minutes) and right away when the phone reconnects or the
    /// app comes back to the front, until it works. Calling this again before then makes it try
    /// now. The result is merged with what the phone has, never put in its place.
    @MainActor
    func loadFromServer() {
        guard shouldRetryLibraryLoad(signedIn: server.userId != nil, libraryLoaded: historyState.isLoaded)
        else { return }
        historyLoop.kick()
    }

    /// One try at loading the history. True when there is nothing left to do (loaded, signed
    /// out, or a result waiting for a ranking screen to close).
    @MainActor
    private func attemptHistoryLoad() async -> Bool {
        guard shouldRetryLibraryLoad(signedIn: server.userId != nil, libraryLoaded: historyState.isLoaded),
              deferredLoad == nil else { return true }
        var failedBefore = 0
        if case .failed(let n) = historyState { failedBefore = n }
        historyState = .loading
        // Server writes already queued (an edit, a re-rank) go first, so the load reads them back.
        await rankWrites.enqueue {}.value
        let editsAtStart = localEditCount
        do {
            let lib = try await server.fetchMyLibrary()
            finishLoad(lib, editsAtStart: editsAtStart)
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

    /// Applies a finished load (see `libraryLoadOutcome`). Merged, not replaced: nights this
    /// phone still has to send stay in, at the places they were ranked, and nothing the server
    /// has is added twice. While a ranking screen is open the result waits in `deferredLoad`
    /// (and no second load starts); a load that ran across a local change is loaded again.
    @MainActor
    private func finishLoad(_ lib: MyLibrary, editsAtStart: Int) {
        switch libraryLoadOutcome(editedSinceLoadStarted: localEditCount != editsAtStart,
                                  rankingInProgress: rankingSessions > 0) {
        case .waitForRanking:
            deferredLoad = (lib, editsAtStart)
            return
        case .loadAgain:
            historyLoop.kick()
            return
        case .merge:
            db = mergeLibrary(server: lib.db, local: db, pending: pendingStore.nights)
        }
        // "Rank it too" links come from the server; the phone's map is only a cache.
        if let links = lib.copyLinks {
            RankedCopies.refresh(serverNights: links,
                                 keepCopies: Set(pendingStore.nights.map(\.id)).union(syncedNights))
        }
        historyState = .loaded
        if !lib.rankingColumnsAvailable {
            syncMessage = "Rankings aren't saved on the server yet. Your order will reset after relaunch until the ranking migration is applied."
        } else if let shown = historyFailureMessage, syncMessage == shown {
            syncMessage = nil
        }
        historyFailureMessage = nil
        // Waiting nights are only sent against the full history.
        if !pendingStore.nights.isEmpty { pendingLoop.kick() }
    }

    /// The add flow's rank step and re-rank call these as they appear and disappear. They rank
    /// on a copy of `db` and save it back, so a load must not land while one is open.
    @MainActor
    func rankingSessionStarted() { rankingSessions += 1 }

    @MainActor
    func rankingSessionEnded() {
        rankingSessions = max(0, rankingSessions - 1)
        guard rankingSessions == 0, let held = deferredLoad else { return }
        deferredLoad = nil
        finishLoad(held.lib, editsAtStart: held.editsAtStart)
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
        await rankWrites.enqueue {}.value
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
            // Gone since the pass began (another pass sent it).
            guard pendingStore.pendingNight(id: stored.id) != nil else { continue }
            // Noted on disk before any request, so a send cut short by the app closing still
            // counts as a repeat next time.
            pendingStore.markSendStarted(id: stored.id)
            // Sent as it stands now, so an edit, a re-rank or "Who was there?" made meanwhile goes too.
            var night = (pendingStore.pendingNight(id: stored.id) ?? stored).refreshed(from: db)
            // A repeat only if an earlier send had started (the flag just set is for the next one).
            night.sendStarted = stored.sendStarted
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
                // (a repeat), or the night changed while this send was out (an edit, "Who was
                // there?"), bring the server's copy up to what the phone has now.
                let current = pendingStore.pendingNight(id: night.id)?.refreshed(from: db) ?? night
                let newTags = current.tagsNotIn(night)
                if stored.sendStarted || !current.sameDetails(as: night) || !newTags.isEmpty {
                    do {
                        messages += try await server.updateSavedNight(current, newTags: newTags)
                    } catch {
                        allSaved = false
                        pendingStore.recordFailure(id: night.id, reason: error.localizedDescription)
                        if night.attempts == 0 { messages.append(Self.notSavedYetMessage(error)) }
                        report(messages)
                        continue
                    }
                }
                // Changed again during that follow-up: keep it, and send once more straight away.
                if let latest = pendingStore.pendingNight(id: night.id)?.refreshed(from: db),
                   !latest.sameDetails(as: current) || !latest.tagsNotIn(current).isEmpty {
                    report(messages)
                    pendingLoop.kick()
                    continue
                }
                pendingStore.removeNight(id: night.id)
                syncedNights.insert(night.id)
                // Every night's and stop's place, this one's included: a send that landed
                // earlier without its reply may hold an older rank, and the neighbours shifted
                // when it was ranked. Through `rankWrites`, with the rows read when it runs: sent
                // on its own, a re-rank or Edit night save made meanwhile could land first and
                // then be overwritten by these older rows.
                let server = self.server
                var rankError: String? = nil
                await rankWrites.enqueue { @MainActor in
                    let (nightRows, stopRows) = self.rankRows(self.db)
                    do {
                        try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                    } catch {
                        rankError = error.localizedDescription
                    }
                }.value
                if let rankError { messages.append(rankError) }
                if let photos = nightPhotos.removeValue(forKey: night.id) {
                    messages += await server.uploadNightPhotos(photos, nightId: night.id)
                }
            }
            report(messages)
        }
        return allSaved
    }

    /// Re-reads every pending night from the database after a local change (Edit night, a
    /// re-rank, "Who was there?"), so what's on disk matches what the user sees.
    private func refreshPendingNights() {
        guard !pendingStore.nights.isEmpty else { return }
        pendingStore.update(pendingStore.nights.map { $0.refreshed(from: db) })
    }

    /// Starts (or hurries) the pending queue from Edit night's saves, which aren't marked
    /// `@MainActor` but run on the main thread in the app.
    private func kickPendingQueue() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { pendingLoop.kick() }
        } else {
            Task { @MainActor in self.pendingLoop.kick() }
        }
    }

    /// True while the night is waiting on this phone for the server to confirm it.
    func isPending(_ nightId: String) -> Bool { pendingStore.pendingNight(id: nightId) != nil }

    // MARK: Held nights

    /// Keeps a night the user is logging while their history hasn't loaded, so it can be ranked
    /// once it has, in this run or the next. Its stops, photos and "Rank it too" link go to disk.
    /// Holding the same flow again (after going back to edit it) replaces it. Returns its id,
    /// which becomes the night's id. Also tries the history load again now.
    @MainActor
    @discardableResult
    func holdNight(_ flow: FlowState) -> String {
        let id = flow.heldNightId ?? UUID().uuidString.lowercased()
        var photos: [String: [Data]] = [:]
        let stops: [HeldStop] = flow.stops.map { s in
            let jpegs = s.photos.compactMap { $0.uploadJPEG() }
            if !jpegs.isEmpty { photos[s.tmpId] = jpegs }
            return HeldStop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                            subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                            latitude: s.latitude, longitude: s.longitude)
        }
        let held = HeldNight(id: id, ownerId: server.userId ?? "", title: flow.title, person: flow.person,
                             date: flow.date, stops: stops, taggedFromNightId: flow.taggedFromNightId,
                             createdAt: pendingStore.heldNight(id: id)?.createdAt ?? now())
        pendingStore.hold(held, photos: photos)
        heldNights = pendingStore.held
        loadFromServer()
        return id
    }

    /// The add flow for a held night, with everything it had: the user's own night opens on the
    /// one-screen log as its draft (`heldNightId` set, so ranking it keeps its id and removes the
    /// held copy); a "Rank it too" copy opens on ranking, as it did the first time.
    func flowForHeld(_ held: HeldNight) -> FlowState {
        var flow = FlowState()
        flow.phase = held.taggedFromNightId == nil ? "log" : "rank"
        flow.title = held.title
        flow.person = held.person
        flow.date = held.date
        flow.heldNightId = held.id
        flow.taggedFromNightId = held.taggedFromNightId
        flow.stops = held.stops.map { s in
            StopDraft(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                      subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                      latitude: s.latitude, longitude: s.longitude,
                      photos: pendingStore.heldPhotos(nightId: held.id, tmpId: s.tmpId).compactMap { UIImage(data: $0) })
        }
        return flow
    }

    /// The held night is thrown away (emptied on the log screen, or a "Rank it too" copy closed).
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

    /// Sets who a just-logged night was with, and tags friends on it ("Who was there?", after
    /// the reveal). The local night changes right away. While the night waits on this phone for
    /// the server (offline, or a held night just ranked), the person and the tags go on its
    /// `PendingNight` on disk and are sent with it, so they survive a relaunch too. Once the
    /// server has the night, they are written straight away.
    @MainActor
    func addPeople(nightId: String, person: String, friends: [SBFriend]) {
        let who = singleLineText(person)
        guard db.evenings[nightId] != nil, !who.isEmpty || !friends.isEmpty else { return }
        var next = db
        if !who.isEmpty { next.evenings[nightId]?.person = who }
        var tags = next.nightTags[nightId] ?? []
        let fresh = friends.filter { f in !tags.contains { $0.friend.id == f.id && $0.stopId == nil } }
        tags += fresh.map { NightTag(friend: $0, stopId: nil) }
        next.nightTags[nightId] = tags
        db = next
        localEditCount += 1

        if var pending = pendingStore.pendingNight(id: nightId) {
            // The person is read back from `db`; the tags are added by account, night-wide.
            pending = pending.refreshed(from: db)
            for f in fresh {
                let tag = PendingTag(taggedUserId: f.id, stopId: nil)
                if !pending.tags.contains(tag) { pending.tags.append(tag) }
            }
            pendingStore.save(pending)
            pendingLoop.kick()
            return
        }

        let ids = fresh.map(\.id)
        let job: () async -> [String] = {
            var out: [String] = []
            if !who.isEmpty {
                // Only the person, read when the write runs: the job can wait behind photo uploads,
                // and an Edit Night save made meanwhile must not be overwritten with older values.
                let current = (await MainActor.run { self.db.evenings[nightId]?.person }) ?? who
                do {
                    try await SupabaseAPI.shared.updateNightPerson(id: nightId, person: current)
                } catch {
                    out.append("Who you were with didn't save: \(error.localizedDescription)")
                }
            }
            if let w = await SupabaseAPI.shared.addNightTags(friendIds: ids, nightId: nightId) { out.append(w) }
            return out
        }
        Task { @MainActor in self.report(await job()) }
    }

    /// Adds a newly ranked night. It goes to disk as a pending night (with its stops and ranks,
    /// any staged tags, and its "Rank it too" link) before anything is sent, then to the server
    /// (with its neighbours' shifted places) through the pending queue, which keeps trying until
    /// the server confirms it, across launches. A held night that was just ranked stops being held.
    @MainActor
    func commit(_ next: AppDatabase, addedId: String, pendingPhotos: [UIImage] = [],
                taggedFromNightId: String? = nil) {
        db = next
        // Recorded now so a second "Rank it too" tap during the save opens the comparison. The
        // copy is kept on the phone until the server has it, so it isn't taken back on a failure.
        if let source = taggedFromNightId { RankedCopies.record(source: source, copy: addedId) }
        localEditCount += 1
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
               let night = PendingNight(nightId: addedId, in: next, ownerId: owner, tags: tags,
                                        taggedFromNightId: taggedFromNightId, createdAt: now()) {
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
        localEditCount += 1
        // A night still waiting for the server keeps its new place on disk and sends it with itself.
        refreshPendingNights()

        let (nightRows, stopRows) = rankRows(next)
        rankWrites.enqueue { @MainActor in
            var messages: [String] = []
            do {
                try await SupabaseAPI.shared.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(error.localizedDescription)
            }
            self.report(messages)
        }
    }

    /// Saves an Edit Night edit. Returns every stop id in timeline order (the index is the
    /// `sort_order` each stop gets).
    ///
    /// A stop in `stops` that isn't in the database yet (one just added in Edit Night) is not
    /// added here, locally or on the server: a stop is never saved without its rank. It keeps
    /// its slot in the timeline, so the other stops' `sort_order` leaves room for it. Edit Night
    /// ranks it next, then `saveRankedNewStop` adds it with its rank.
    @discardableResult
    func updateNight(eveningId: String, title: String, person: String, date: String,
                     stops: [StopDraft]) -> [String] {
        var next = db
        let previousStopIds = next.evenings[eveningId]?.stopIds ?? []
        // Same timeline order a newly logged night uses, so sort_order matches the rail.
        let ordered = stops.enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes)
            let kb = nightTimelineKey(b.element.timeMinutes)
            if ka != kb { return ka < kb }
            return a.offset < b.offset
        }.map { $0.element }

        // Both are one-line values: no newline is ever kept or saved (see `singleLineText`).
        let title = singleLineText(title)
        let person = singleLineText(person)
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

        // New stops (not in the database) are held back until they are ranked.
        for s in ordered where next.items[s.tmpId] != nil {
            if s.highlight { next.highlights.insert(s.tmpId) }
            else { next.highlights.remove(s.tmpId) }
            next.items[s.tmpId]?.timeMinutes = s.timeMinutes
            next.items[s.tmpId]?.name = s.name
            next.items[s.tmpId]?.category = s.category
            next.items[s.tmpId]?.subtype = s.subtype
            next.items[s.tmpId]?.area = s.area
            next.items[s.tmpId]?.price = s.price
        }

        next.evenings[eveningId]?.stopIds = ordered.map { $0.tmpId }.filter { next.items[$0] != nil }

        db = next
        localEditCount += 1
        refreshPendingNights()

        // Not confirmed on the server yet: the edit goes with the night's own save, which sends
        // it as it is now (and brings the server's copy up to date if an earlier send already
        // landed). Writing it here too could land before the night itself and be lost.
        if isPending(eveningId) {
            kickPendingQueue()
            return ordered.map { $0.tmpId }
        }

        // Every stop stays in this list, including ones that only exist on this phone and the
        // held-back new ones, so a real stop keeps the sort_order of its place on the timeline.
        // A new stop has no bucket here, and `saveEditedStops` never inserts a stop without one.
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
        let server = editNightServer
        rankWrites.enqueue { @MainActor in
            var messages: [String] = []
            do {
                try await server.updateNight(id: eveningId, title: title, person: person, date: date)
            } catch {
                messages.append("Your changes didn't save to the server: \(error.localizedDescription)")
            }
            if isServerUUID(eveningId) {
                do {
                    try await server.saveEditedStops(nightId: eveningId, ordered: serverStops)
                } catch {
                    messages.append(error.localizedDescription)
                }
            }
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(error.localizedDescription)
            }
            self.report(messages)
        }
        return ordered.map { $0.tmpId }
    }

    /// Adds a stop Edit Night held back at Save, now that it is ranked. `next` is the database
    /// with the stop in it and ranked, and `params` the save-together call, both from
    /// `EditNightNewStops.finishRanking`. The stop reaches the server in that one call, stop and
    /// rank together, after any earlier Edit Night writes; then the other stops' shifted places
    /// follow, as for any rank. Once saved, a matching Want to Try row is marked done. If the call
    /// fails, the banner says so and nothing unranked is left on the server. The returned task
    /// finishes when the server writes are done.
    @discardableResult
    func saveRankedNewStop(_ next: AppDatabase, params: AddStopWithRankParams) -> Task<Void, Never> {
        db = next
        localEditCount += 1
        refreshPendingNights()
        // The night itself isn't on the server yet: `add_stop_with_rank` needs it there. The
        // stop (ranked, in `db` now) goes with the night's own save, through the same call.
        if isPending(params.nightId) {
            kickPendingQueue()
            return Task {}
        }
        let (nightRows, stopRows) = rankRows(next, excludingStops: [params.stopId ?? ""])
        let server = editNightServer
        return rankWrites.enqueue { @MainActor in
            var messages: [String] = []
            if isServerUUID(params.nightId) {
                do {
                    try await server.saveRankedNewStop(params)
                } catch {
                    self.report([EditedStopsFailedError(reason: error.localizedDescription).localizedDescription])
                    return
                }
                // Logging a place ticks it off Want to Try, as Save did when it inserted new stops.
                do {
                    try await server.markWantToTryDone(matching: [(name: params.name, placeId: nil)])
                } catch { /* best effort */ }
            }
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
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
    /// Set by "Rank it too" on a feed card: the add flow starts at ranking with the friend's night.
    @State private var addPrefill: FlowState? = nil
    @ObservedObject private var rankToo = RankTooRouter.shared
    /// A tagged night you already ranked: "Rank it too" opens the comparison instead.
    @State private var compareSource: FeedPost? = nil
    @State private var showDebrief = false
    @State private var showOnboarding = false
    @State private var debriefEditId: String? = nil
    @State private var didLogNight = false
    @State private var profilePath: [ProfileDestination] = []
    /// Held nights already opened by themselves this run, so closing one doesn't reopen it at
    /// once. The "+" button still opens it.
    @State private var autoOpenedHeld: Set<String> = []
    /// Held nights there were when the add flow opened. One that appears while it is open was
    /// held by that flow, so closing it once the history is in mustn't open it again at once.
    @State private var heldWhenAddFlowOpened: Set<String> = []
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
                    // A night held while the history loaded is finished first: it opens as the
                    // one-screen log's draft.
                    if model.historyState.isLoaded, let held = model.heldNights.first {
                        // Counts as its one automatic opening, so closing it doesn't reopen it.
                        autoOpenedHeld.insert(held.id)
                        addPrefill = model.flowForHeld(held)
                    }
                    showAddFlow = true
                })
            }
        }
        .onChange(of: rankToo.request?.id) { _, id in
            guard id != nil, let post = rankToo.request else { return }
            rankToo.request = nil
            Task { @MainActor in await openRankToo(post) }
        }
        .sheet(item: $compareSource) { post in
            CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                        dateLabel: post.dateLabel ?? "",
                        isPresented: Binding(get: { compareSource != nil }, set: { if !$0 { compareSource = nil } }))
        }
        .onChange(of: showAddFlow) { _, showing in
            if showing { heldWhenAddFlowOpened = Set(model.heldNights.map(\.id)) }
        }
        .sheet(isPresented: $showAddFlow, onDismiss: {
            addPrefill = nil
            if didLogNight {
                didLogNight = false
                tab = .profile
                profilePath = [.nights]
            }
            // A night this flow held (offline, then back to the log screen) and the user just
            // closed with the history in: that was its chance. Still offline, it opens once the
            // history arrives, as the waiting screen promised; "+" opens it either way.
            if model.historyState.isLoaded {
                autoOpenedHeld.formUnion(Set(model.heldNights.map(\.id)).subtracting(heldWhenAddFlowOpened))
            }
            presentHeldNightIfNeeded()
        }) {
            AddFlowView(model: model, auth: auth, isPresented: $showAddFlow, didLogNight: $didLogNight,
                        prefill: addPrefill)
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

    /// Opens the oldest held night as the one-screen log's draft, once the history has loaded
    /// and nothing else is on screen. Once per held night per run, so closing it doesn't bring it
    /// straight back; the "+" button opens it after that. If a sheet is up (Settings, Edit
    /// night…), it waits for the next chance (a sheet closing, or coming back to the app).
    private func presentHeldNightIfNeeded() {
        guard model.historyState.isLoaded, !showAddFlow, !showDebrief, !showOnboarding,
              debriefEditId == nil, compareSource == nil, !Self.somethingIsPresented(),
              let held = model.heldNights.first(where: { !autoOpenedHeld.contains($0.id) }) else { return }
        autoOpenedHeld.insert(held.id)
        addPrefill = model.flowForHeld(held)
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
    /// "Rank it too": if you already ranked this night (another device, a reinstall), compare
    /// instead of making a second copy. Otherwise rank it as your own night, linked to theirs.
    /// If compare_night fails, the copy on this phone (filled from the server when your nights
    /// load) decides; with none, it says it couldn't check rather than risk a duplicate copy.
    @MainActor
    private func openRankToo(_ post: FeedPost) async {
        guard let source = post.nightId else { return }
        let me = SupabaseAPI.shared.userId?.lowercased()
        let lookup: RankTooLookup
        do {
            let rows = try await SupabaseAPI.shared.compareNight(nightId: source)
            if let copyId = myRankedCopyId(in: rows, me: me) {
                RankedCopies.record(source: source, copy: copyId)
                lookup = .found(copyId: copyId)
            } else {
                lookup = .notFound
            }
        } catch {
            lookup = .failed
        }
        switch rankTooAction(lookup: lookup, knownCopy: RankedCopies.copy(of: source)) {
        case .compare:
            compareSource = post
        case .rank:
            addPrefill = FlowState(rankingTaggedNight: post)
            showAddFlow = true
        case .cantCheck:
            model.syncMessage = rankTooCantCheckMessage
        }
    }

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

#if DEBUG
/// Debug builds only: the offline-sync screens for PR screenshots, opened with the launch
/// argument `-LoreOfflineShot <name>`. Never signs in and makes no network calls: the model talks
/// to `ShotNightServer`, which answers from memory, and its pending store is memory only.
///
/// - `waiting`: the ranking step while the nights are still loading (a load that never returns).
/// - `load-failed`: the banner after the history load failed (offline).
/// - `save-failed`: the banner after a night's save failed (offline); the night stays on the phone.
struct OfflineSyncShot: View {
    let screen: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model: AppModel
    @State private var showAdd = false
    @State private var didLog = false

    init(screen: String, auth: AuthModel) {
        self.screen = screen
        self.auth = auth
        let mode: ShotNightServer.Mode = screen == "waiting" ? .hang : screen == "load-failed" ? .offline : .loads
        let store = PendingWriteStore(directory: nil, ownerId: ShotNightServer.owner)
        if screen == "save-failed" { store.save(ShotNightServer.pendingNight) }
        _model = StateObject(wrappedValue: AppModel(
            server: ShotNightServer(mode: mode), store: store,
            sleep: { _ in try await Task.sleep(nanoseconds: 3_600_000_000_000) }))
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: .profile)
                if let message = model.syncMessage {
                    SyncBanner(message: message) { model.syncMessage = nil }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        Text(model.db.eveningRank.isEmpty ? "No nights on this phone yet." : "Your nights")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        ForEach(Array(model.db.eveningRank.enumerated()), id: \.element) { i, id in
                            HStack(spacing: Theme.spaceMD) {
                                Text("#\(i + 1)").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                                Text(model.db.evenings[id]?.title ?? "").font(Theme.body).foregroundColor(Theme.text)
                                Spacer()
                            }
                            .padding(Theme.spaceMD)
                            .background(Theme.surface)
                            .cornerRadius(Theme.radiusMD)
                        }
                    }
                    .padding(18)
                }
                TabBarView(tab: .constant(.profile), onAdd: {})
            }
        }
        .sheet(isPresented: $showAdd) {
            AddFlowView(model: model, auth: auth, isPresented: $showAdd, didLogNight: $didLog,
                        prefill: Self.demoNight)
        }
        .onAppear {
            model.loadFromServer()
            if screen == "waiting" { showAdd = true }
        }
    }

    /// A made-up night, ranked next (so the add flow opens on ranking).
    static let demoNight: FlowState = {
        var flow = FlowState()
        flow.phase = "rank"
        flow.title = "Tacos and a long walk"
        flow.date = "2026-12-06"
        flow.stops = [
            StopDraft(tmpId: IDGen.next(), name: "Taco Spot", category: .dinner, area: "Chelsea",
                      timeMinutes: 19 * 60 + 30),
            StopDraft(tmpId: IDGen.next(), name: "Wine Bar", category: .drinks, highlight: true,
                      area: "West Village", timeMinutes: 22 * 60 + 30),
        ]
        return flow
    }()
}

/// Answers `AppModel` from memory for `OfflineSyncShot`. Debug builds only.
final class ShotNightServer: NightSyncServer {
    enum Mode { case hang, offline, loads }
    static let owner = "00000000-0000-4000-8000-000000000001"
    let mode: Mode
    init(mode: Mode) { self.mode = mode }

    var userId: String? { Self.owner }

    /// What URLSession throws with no connection, message included (a bare `URLError` has none).
    static let offline = URLError(.notConnectedToInternet,
                                  userInfo: [NSLocalizedDescriptionKey: "The Internet connection appears to be offline."])

    func fetchMyLibrary() async throws -> MyLibrary {
        switch mode {
        case .hang:
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            throw URLError(.timedOut)
        case .offline:
            throw Self.offline
        case .loads:
            return MyLibrary(db: Self.history, rankingColumnsAvailable: true)
        }
    }

    func savePendingNight(_ night: PendingNight) async throws -> [String] {
        throw Self.offline
    }

    func updateSavedNight(_ night: PendingNight, newTags: [PendingTag]) async throws -> [String] {
        throw Self.offline
    }

    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
    func uploadNightPhotos(_ images: [Data], nightId: String) async -> [String] { [] }

    /// Two made-up nights already on the "server".
    static let history: AppDatabase = {
        var db = emptyDatabase()
        db.evenings["a"] = Evening(id: "a", title: "Ramen and karaoke", person: "", date: "2026-11-21", stopIds: ["s-a"])
        db.evenings["b"] = Evening(id: "b", title: "Rooftop birthday", person: "", date: "2026-11-28", stopIds: ["s-b"])
        db.items["s-a"] = Venue(id: "s-a", name: "Noodle Bar", category: .dinner, eveningId: "a", bucket: .loved)
        db.items["s-b"] = Venue(id: "s-b", name: "Sky Lounge", category: .drinks, eveningId: "b", bucket: .fine)
        db.catRanks[.dinner] = ["s-a"]
        db.catRanks[.drinks] = ["s-b"]
        db.eveningRank = ["a", "b"]
        db.eveningBucket = ["a": .loved, "b": .fine]
        return db
    }()

    /// A night ranked between them on the phone that hasn't reached the server.
    static let pendingNight = PendingNight(
        id: "11111111-2222-4333-8444-555555555555", ownerId: owner, title: "Tacos and a long walk",
        person: "", date: "2026-12-06", bucket: .loved, rankIndex: 1,
        stops: [PendingStop(id: "66666666-7777-4888-8999-000000000000", name: "Taco Spot", category: .dinner,
                            area: "Chelsea", timeMinutes: 19 * 60 + 30, bucket: .loved, categoryRank: 1)],
        createdAt: Date(timeIntervalSince1970: 1_796_000_000))
}
#endif
