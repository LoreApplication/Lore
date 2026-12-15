import SwiftUI
import UIKit
import LoreCore

enum AppTab: String {
    case feed, profile
    /// Explore v1 (behind `LaunchFlags.exploreTab`): the map, and the Activity inbox. Both are
    /// drawn full-bleed, without the header.
    case explore, activity

    var isFullBleed: Bool { self == .explore || self == .activity }
}

/// Where Profile scrolls to: its top, or a night's card (the #1 hero for the #1 night).
enum ProfileScrollTarget: Equatable {
    case top
    case night(String)
}

/// The selected tab, the tab inside Profile (Nights, Spots, Map, Stats), and where Profile
/// should scroll. Profile is one scrolling page with its own tabs now: Nights and Spots are no
/// longer pushed, so there is no navigation path to pop.
struct TabNavigation: Equatable {
    var tab: AppTab
    var profileTab: ProfileTab = .nights
    /// Set when this change should scroll Profile; nil leaves it where it is.
    var scrollTarget: ProfileScrollTarget? = nil

    /// BB-42: a tab button selects its tab, including the one you're already on (standard
    /// iOS). Tapping Profile while on Profile scrolls it back to the top. Profile keeps the tab
    /// it was on (Nights, Spots, Map, Stats) when you come back to it.
    static func afterTabTap(_ tapped: AppTab, from current: TabNavigation) -> TabNavigation {
        var next = current
        next.tab = tapped
        next.scrollTarget = tapped == .profile && current.tab == .profile ? .top : nil
        return next
    }

    /// Where closing the add flow lands after a night was logged: Profile, on Nights, scrolled
    /// to that night's card (which keeps its `fresh` highlight).
    static func afterLoggingNight(_ nightId: String?, from current: TabNavigation) -> TabNavigation {
        var next = current
        next.tab = .profile
        next.profileTab = .nights
        next.scrollTarget = nightId.map { .night($0) } ?? .top
        return next
    }
}

/// One request to scroll Profile. `id` changes on every request, so asking for the same
/// target twice (two taps on Profile) still scrolls.
struct ProfileScrollRequest: Equatable {
    let id: Int
    let target: ProfileScrollTarget
}

/// True while `userId`, the account signed in when some work started, is still the signed-in
/// account. Work started for an account that has since signed out must not write anything: a
/// save would land under the next account, and a library load would refill its caches.
func isStillSignedIn(as userId: String?) -> Bool {
    SupabaseAPI.shared.userId?.lowercased() == userId?.lowercased()
}

final class AppModel: ObservableObject {
    /// Starts empty. A signed-in account's nights come from `loadFromServer()`.
    @Published var db: AppDatabase = emptyDatabase() {
        // Every change to the database invalidates the cached scores below.
        didSet { scoreCache = ScoreCache() }
    }
    @Published var justAdded: String? = nil
    /// Short message for the sync banner. Nil hides the banner.
    @Published var syncMessage: String? = nil {
        // A new message, or none: `report` turns this back on when the banner is about a night
        // that can be sent again.
        didSet { bannerRetriesNights = false }
    }
    /// True while the banner is about a night whose first save failed: it then has a Try again
    /// button, which runs `retryUnsavedNights`.
    @Published private(set) var bannerRetriesNights = false

    private var didStartLoad = false
    /// True once the signed-in user's nights have come back from the server. Until then (and
    /// if the load fails, e.g. offline) `db` is empty, so counts read from it aren't real.
    @Published private(set) var libraryLoaded = false
    /// True after a library load failed, or finished without being applied (`.keepLocal`), until
    /// the next one starts. Drives the rank step's Try again.
    @Published private(set) var libraryLoadFailed = false
    /// True from the moment a library load starts until it finishes: applied, kept out or failed.
    /// A load held for an open ranking screen (`deferredLoad`) is still in flight. Not
    /// `didStartLoad`, which stays set after a kept-out load and would read as loading for good.
    @Published private(set) var libraryLoadInFlight = false
    /// True once a load has put the server's library into `db`. A new night is ranked only then.
    /// Not `libraryLoaded`, which (before #154) is also set when a load is kept out (`.keepLocal`),
    /// and then `db` holds only this session's edits, not the library.
    @Published private(set) var serverLibraryApplied = false
    /// Nights whose first save failed: they exist only on this phone, so a reload must not
    /// replace `db` while there are any.
    /// "Add past nights" counts its own here, so it never says one of these is in your rankings.
    @Published private(set) var unsavedNights: Set<String> = []
    /// Whether a library load may start. Tests swap in a fake so no stored session is needed.
    var isSignedIn: () -> Bool = { SupabaseAPI.shared.isLoggedIn }
    /// Bumped on every local change, so a slow server load can't overwrite a new night.
    private var localEditCount = 0
    /// Ranking screens open now; see `rankingSessionStarted`.
    private var rankingSessions = 0
    /// A load that finished while a ranking screen was open, applied (or not) when it closes.
    private var deferredLoad: (lib: MyLibrary, editsAtStart: Int, userId: String?)? = nil
    /// Where library loads come from. Tests swap in fakes so nothing goes over the network.
    var fetchLibrary: () async throws -> MyLibrary = { try await SupabaseAPI.shared.fetchMyLibrary() }
    /// The running (or last) library load. Tests await it.
    private(set) var libraryLoadTask: Task<Void, Never>? = nil
    /// Server writes from Edit Night saves, its newly ranked stops, and re-ranks, run one after
    /// another in order. A new stop is saved after the Save that came before it, and
    /// back-to-back rank writes land in the order they were made, so older rank rows can't
    /// overwrite newer ones.
    private let rankWrites = SerialTaskQueue()
    /// Where Edit Night's server writes go. Tests swap in a fake so nothing goes over the network.
    var editNightServer: EditNightServer = SupabaseAPI.shared
    /// The first sentence of the banner when a night's or stop's new place in your rankings
    /// didn't reach the server (`saveFailureMessage` adds the reason).
    static let rankSaveLead = "Couldn't save your rankings."
    /// The same for a new night whose first save failed.
    static let nightSaveLead = "Your night didn't save to the server."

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

    /// Replaces the local database with the signed-in user's nights from Supabase.
    func loadFromServer() {
        guard !didStartLoad, isSignedIn() else { return }
        startLibraryLoad(afterQueuedWrites: false)
    }

    /// Starts a library load. `afterQueuedWrites` waits for queued server writes (Edit Night,
    /// re-rank) first, so a reload after local changes fetches them back instead of older rows.
    /// The edit count is read when the fetch starts: a change made after it keeps the result out.
    private func startLibraryLoad(afterQueuedWrites: Bool) {
        didStartLoad = true
        libraryLoadInFlight = true
        libraryLoadFailed = false
        let editsAtCall = localEditCount
        // The account this load is for. Log out (or a switch) while it runs ends it: see `finishLoad`.
        let userId = SupabaseAPI.shared.userId
        libraryLoadTask = Task { @MainActor in
            var editsAtStart = editsAtCall
            if afterQueuedWrites {
                await self.serverWritesDone()
                // Signed out while the queued writes ran: don't fetch for the next account.
                guard isStillSignedIn(as: userId) else { return }
                editsAtStart = self.localEditCount
            }
            do {
                let lib = try await self.fetchLibrary()
                self.finishLoad(lib, editsAtStart: editsAtStart, startedFor: userId)
            } catch {
                guard isStillSignedIn(as: userId) else { return }
                self.didStartLoad = false
                self.libraryLoadInFlight = false
                self.libraryLoadFailed = true
                self.report(["Couldn't load your nights. \(plainMessage(error, fallback: "Try again."))"])
            }
        }
    }

    /// Whether the add flow's rank step may rank a new night yet (see `rankStepGate`). It ranks
    /// only once the server's library is in `db`; a load that finished without applying it
    /// (failed, or kept out by a local change) offers Try again, never "Loading" for good.
    var rankGate: RankStepGate {
        rankStepGate(libraryLoaded: serverLibraryApplied, loadInFlight: libraryLoadInFlight,
                     lastLoadFailed: libraryLoadFailed)
    }

    /// A ranking session for a new night, against the whole library. Nil until the library has
    /// loaded: ranked against the empty list, the night was saved at rank 0, on top of the real #1.
    func newNightRankSession(_ flow: FlowState) -> RankSession? {
        guard rankGate == .rank else { return nil }
        return RankSession(flow: flow, db: db)
    }

    /// The rank step calls this while it waits, and from Try again: starts a load unless the
    /// library is in or a load is running. Unlike `retryLoadIfNeeded` it also reloads after a
    /// load was kept out by a local change (`.keepLocal`), once every local change is on the
    /// server: no first save still running and none failed. The reload then applies unless
    /// another change lands while it runs. If no load can start, it says so, so the step offers
    /// Try again instead of waiting for good. The load is for the account signed in now: if it
    /// signs out while the queued writes or the fetch run, the load changes nothing.
    func loadLibraryForRanking() {
        guard !serverLibraryApplied, !libraryLoadInFlight else { return }
        if isSignedIn(), syncingNights.isEmpty, unsavedNights.isEmpty {
            startLibraryLoad(afterQueuedWrites: true)
        } else {
            libraryLoadFailed = true
        }
    }

    /// Stops added from a friend's night ("+ Add to my night", overlapping nights) are written by
    /// the server, so your nights load again once every local change has reached it.
    func reloadAfterServerAdd() {
        guard isSignedIn(), !libraryLoadInFlight, syncingNights.isEmpty, unsavedNights.isEmpty else { return }
        startLibraryLoad(afterQueuedWrites: true)
    }

    /// Applies a finished load (see `libraryLoadOutcome`). While a ranking screen is open the
    /// result waits in `deferredLoad` (`didStartLoad` stays set, so no second load starts).
    /// Internal, not private, so tests can hand it a library without the network.
    /// `startedFor` is the account signed in when the load started. If that account has since
    /// signed out, the load is the old account's: it changes nothing, not even `RankedCopies`,
    /// which log out cleared.
    @MainActor
    func finishLoad(_ lib: MyLibrary, editsAtStart: Int,
                    startedFor userId: String? = SupabaseAPI.shared.userId) {
        guard isStillSignedIn(as: userId) else { return }
        let outcome = libraryLoadOutcome(editedSinceLoadStarted: localEditCount != editsAtStart,
                                         rankingInProgress: rankingSessions > 0)
        // For the rank step: a held load is still in flight; kept out offers Try again.
        if outcome != .waitForRanking { libraryLoadInFlight = false }
        if outcome == .apply { serverLibraryApplied = true }
        if outcome == .keepLocal { libraryLoadFailed = true }
        switch outcome {
        case .waitForRanking:
            deferredLoad = (lib, editsAtStart, userId)
            return
        case .apply:
            db = lib.db
            // Only now does `db` hold the server's library, so counts read from it are real.
            libraryLoaded = true
        case .keepLocal:
            // A local change landed during the load, so `db` holds only this session's edits,
            // not the library. Get started would count from it ("Rank 10 nights: 1 of 10" for
            // someone with dozens), so the library stays not loaded until the next launch.
            break
        }
        // "Rank it too" links come from the server; the phone's map is only a cache.
        if let links = lib.copyLinks {
            RankedCopies.refresh(serverNights: links,
                                 keepCopies: syncingNights.union(syncedNights))
        }
        if !lib.rankingColumnsAvailable {
            report(["Rankings aren't saved on the server yet. Your order will reset after relaunch until the ranking migration is applied."])
        }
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
        finishLoad(held.lib, editsAtStart: held.editsAtStart, startedFor: held.userId)
    }

    /// Called when the app returns to the foreground. Retries a launch load that failed (e.g.
    /// offline), so `libraryLoaded` doesn't stay false for the whole session. `didStartLoad` is
    /// true while a load runs (and after one succeeds), so this never starts a second load.
    /// Not after any local change: the load replaces `db`, which would drop a night logged
    /// offline since launch (its save failed, so the phone has the only copy).
    func retryLoadIfNeeded() {
        guard shouldRetryLibraryLoad(signedIn: SupabaseAPI.shared.isLoggedIn,
                                     libraryLoaded: libraryLoaded,
                                     loadInFlight: didStartLoad,
                                     hasLocalEdits: localEditCount > 0) else { return }
        loadFromServer()
    }

    /// Rank fields for every ranked night and stop, for `syncRankPositions`.
    private func rankRows(_ d: AppDatabase, excludingNights: Set<String> = [],
                          excludingStops: Set<String> = []) -> ([NightRankRow], [StopRankRow]) {
        let scores = eveningScoresFor(d, config: .standard)
        var nights: [NightRankRow] = []
        for (i, id) in d.eveningRank.enumerated() where !excludingNights.contains(id) {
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

    /// What a new night's first save (`syncNight`) sends: the night and its stops, with their
    /// ranks as they stand in `d`. Nil if the night isn't in `d`.
    private struct NewNightSave {
        let title: String
        let person: String
        let date: String
        let score: Double?
        let bucket: Bucket?
        let rankIndex: Int?
        let stops: [SyncStop]
    }

    private func newNightSave(_ d: AppDatabase, nightId: String) -> NewNightSave? {
        guard let ev = d.evenings[nightId] else { return nil }
        let stops: [SyncStop] = ev.stopIds.compactMap { sid in
            guard let v = d.items[sid] else { return nil }
            return SyncStop(id: sid, name: v.name, category: v.category, subtype: v.subtype,
                            area: v.area, highlight: d.highlights.contains(sid),
                            bucket: v.bucket,
                            categoryRank: v.bucket == nil ? nil : d.catRanks[v.category]?.firstIndex(of: sid),
                            timeMinutes: v.timeMinutes,
                            latitude: v.latitude, longitude: v.longitude)
        }
        let bucket = d.eveningBucket[nightId]
        return NewNightSave(title: ev.title, person: ev.person, date: ev.date,
                            score: eveningScoresFor(d, config: .standard)[nightId],
                            bucket: bucket,
                            rankIndex: bucket == nil ? nil : d.eveningRank.firstIndex(of: nightId),
                            stops: stops)
    }

    /// `offerRetry` puts Try again on the banner. A later message joins a banner that has it
    /// instead of replacing it: that button is the only way to send the night again.
    @MainActor
    func report(_ messages: [String], offerRetry: Bool = false) {
        guard !messages.isEmpty else { return }
        let keepsRetry = bannerRetriesNights && !offerRetry
        let shown = keepsRetry ? (syncMessage ?? "").components(separatedBy: "\n") : []
        var seen = Set<String>()
        syncMessage = (shown + messages).filter { seen.insert($0).inserted }.joined(separator: "\n")
        bannerRetriesNights = offerRetry || keepsRetry
    }

    /// Nights whose first save is still on its way, and nights that have reached the server.
    /// "Who was there?" runs after the reveal, so its writes wait for the night to exist.
    private var syncingNights: Set<String> = []
    private var syncedNights: Set<String> = []
    /// New nights whose insert hasn't run yet (it waits its turn in `rankWrites`). Their rows,
    /// and their stops' rows, are left out of rank writes that run before it: they'd match
    /// nothing on the server, and the night's own save sends them once it is there.
    private var nightsAwaitingInsert: Set<String> = []
    private var afterSync: [String: [() async -> [String]]] = [:]

    /// What a new night's first save needs besides the night itself, which is read from `db`.
    private struct FirstSave {
        let nightId: String
        /// The night as it was logged, if it is no longer in `db` when the save runs.
        let atCommit: NewNightSave
        let photoData: [Data]
        let taggedFromNightId: String?
        /// The account that logged the night. Nothing is sent once it has signed out.
        let userId: String?
    }
    /// First saves that failed, oldest first, for the banner's Try again.
    private var failedFirstSaves: [FirstSave] = []
    private static let peopleWaitLine = "Who was there didn't save, because the night didn't reach the server."

    /// Sets who a just-logged night was with, and tags friends on it. The local night changes
    /// right away; the server writes run once the night's first save lands (or now, if it has).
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
                    out.append(saveFailureMessage(error, lead: "Who you were with didn't save."))
                }
            }
            if let w = await SupabaseAPI.shared.addNightTags(friendIds: ids, nightId: nightId) { out.append(w) }
            return out
        }
        if syncingNights.contains(nightId) && !syncedNights.contains(nightId) {
            afterSync[nightId, default: []].append(job)
        } else if unsavedNights.contains(nightId) {
            // Its first save failed, so there is no night to write to yet. Goes with Try again.
            afterSync[nightId, default: []].append(job)
            Task { @MainActor in self.report([Self.peopleWaitLine], offerRetry: true) }
        } else {
            Task { @MainActor in self.report(await job()) }
        }
    }

    /// Overlapping nights (flag on only): new nights whose stops get linked to friends' stops at
    /// the same place and time (`link_my_night`) once their first save lands. Best effort, silent.
    private var nightsToLink: Set<String> = []
    var overlapService: OverlapService = OverlapServices.live

    func linkAfterSave(nightId: String, flag: Bool = LaunchFlags.overlappingNights) {
        guard flag else { return }
        nightsToLink.insert(nightId)
    }

    /// Whether a new night is waiting to be linked (tests).
    func willLink(_ nightId: String) -> Bool { nightsToLink.contains(nightId) }

    /// "You and Sam were both at Le Bain": shown once, when a new night links with a friend's.
    /// RootView shows it as soon as the add flow is closed.
    @Published var overlapMoment: OverlapMoment?

    /// Links a just-saved night to friends' stops (`link_my_night`) and, if anything linked, sets
    /// the moment, once per night (never twice, even after a relaunch).
    @MainActor
    /// With Settings > Privacy > "Link my nights with friends automatically" off, nothing links on
    /// its own (the server checks too) and the morning asks first instead.
    func linkAndCelebrate(nightId: String, meId: String? = SupabaseAPI.shared.userId,
                          seen: OverlapSeen = OverlapSeen(),
                          autoLink: Bool = AutoLinkNightsModel.cachedValue()) async {
        guard autoLink else { return }
        let linked = await overlapService.linkMyNight(nightId: nightId)
        guard linked > 0, let meId,
              let night = try? await overlapService.fetchSharedNight(nightId: nightId),
              let moment = night.display(for: meId).moment,
              seen.firstTime("moment:" + nightId.lowercased()) else { return }
        overlapMoment = moment
    }

    /// Who was at each stop of a just-logged night that was two groups ("New group from here",
    /// behind the flag): `set_stop_people`, one call per stop, written once the night's first save
    /// lands, like `addPeople`.
    func setStopPeople(nightId: String, writes: [StopPeopleWrite], service: OverlapService = OverlapServices.live) {
        guard !writes.isEmpty else { return }
        let job: () async -> [String] = {
            do {
                try await service.setStopPeople(nightId: nightId, stops: writes)
                return []
            } catch {
                return ["Your night saved, but who was at each stop didn't."]
            }
        }
        if syncingNights.contains(nightId) && !syncedNights.contains(nightId) {
            afterSync[nightId, default: []].append(job)
        } else {
            Task { @MainActor in self.report(await job()) }
        }
    }

    // MARK: Name-only people: one Theo, linked once

    /// "Link Theo on 3 other nights?": every one of those nights' "Theo" becomes the account
    /// (tagged, the name out of the "with" text) or the contact (a waiting invite row with the
    /// number's hash, no text sent). The local nights change at once; the server writes follow.
    /// Returns what Undo needs.
    @discardableResult
    func linkNameOnly(_ plan: NameOnlyLinkPlan, to target: NameOnlyTarget, phoneHash: String? = nil,
                      answers: NameOnlyAnswerStore = NameOnlyAnswerStore(),
                      writer: NameOnlyLinkWriter = .live) -> NameOnlyLinkUndo {
        let changes = nameOnlyLinkChanges(plan, to: target, evenings: db.evenings, nightTags: db.nightTags)
        let undo = NameOnlyLinkUndo(changes: changes)
        undo.phoneHash = phoneHash
        guard !changes.isEmpty else { return undo }
        var next = db
        for c in changes {
            next.evenings[c.nightId]?.person = c.newPerson
            if let f = c.tag { next.nightTags[c.nightId, default: []].append(NightTag(friend: f, stopId: nil)) }
        }
        db = next
        localEditCount += 1
        undo.writes = Task { @MainActor in
            var out: [String] = []
            for c in changes {
                if c.newPerson != c.oldPerson, let w = await writer.person(c.nightId, c.newPerson) { out.append(w) }
                if let f = c.tag, let w = await writer.tag(c.nightId, f.id) { out.append(w) }
                if case .account = target { await writer.clearInvites(c.nightId, c.name) }
                // The row carries the night's own spelling, so the claim tidies that name.
                if case .contact = target, let token = await writer.invite(c.nightId, c.name, phoneHash) {
                    undo.tokens.append(token)
                    if let phoneHash { answers.recordInvite(nightId: c.nightId, phoneHash: phoneHash) }
                }
            }
            self.report(out)
        }
        return undo
    }

    /// Undo after "Link": each night's "with" text goes back, and the tags and invite rows the
    /// link made are taken back (after its writes have finished).
    @discardableResult
    func undoLinkNameOnly(_ undo: NameOnlyLinkUndo, answers: NameOnlyAnswerStore = NameOnlyAnswerStore(),
                          writer: NameOnlyLinkWriter = .live) -> Task<Void, Never>? {
        guard !undo.changes.isEmpty else { return nil }
        var next = db
        for c in undo.changes {
            next.evenings[c.nightId]?.person = c.oldPerson
            if let f = c.tag { next.nightTags[c.nightId]?.removeAll { $0.friend.id == f.id && $0.stopId == nil } }
        }
        db = next
        localEditCount += 1
        return Task { @MainActor in
            await undo.writes?.value
            var out: [String] = []
            for c in undo.changes where c.newPerson != c.oldPerson || c.tag != nil {
                if let w = await writer.person(c.nightId, c.oldPerson) { out.append(w) }
                if let f = c.tag { await writer.untag(c.nightId, f.id) }
            }
            for token in undo.tokens { await writer.uninvite(token) }
            if let hash = undo.phoneHash, !undo.tokens.isEmpty {
                for c in undo.changes { answers.forgetInvite(nightId: c.nightId, phoneHash: hash) }
            }
            self.report(out)
        }
    }

    /// "Is this the Theo from your other 2 nights?": asked only of you, about your own nights.
    @Published private(set) var joinedOffers: [JoinedLinkOffer] = []

    /// Reads who joined from your links (your own claimed invite rows), tidies the night each
    /// claimed (the name you gave them comes out of its "with" text, since the claim tagged them
    /// there), and works out what to ask. Only once your nights are in.
    @MainActor
    func refreshJoinedOffers(claims: [ClaimedNightInvite]? = nil, answers: NameOnlyAnswerStore = NameOnlyAnswerStore(),
                             writer: NameOnlyLinkWriter = .live) async {
        guard serverLibraryApplied || claims != nil else { return }
        let found: [ClaimedNightInvite]
        if let claims { found = claims } else { found = await SupabaseAPI.shared.fetchClaimedNightInvites() }
        var next = db
        var tidied: [(String, String)] = []
        for c in found {
            guard let e = next.evenings[c.nightId] else { continue }
            let tagged = (next.nightTags[c.nightId] ?? []).map(\.friend)
            guard tagged.contains(where: { $0.id == c.claimedBy }),
                  let person = personAfterClaim(person: e.person, tagged: tagged, displayName: c.displayName) else { continue }
            next.evenings[c.nightId]?.person = person
            tidied.append((c.nightId, person))
        }
        if !tidied.isEmpty {
            db = next
            localEditCount += 1
            var out: [String] = []
            for (night, person) in tidied { if let w = await writer.person(night, person) { out.append(w) } }
            report(out)
        }
        joinedOffers = joinedLinkOffers(claims: found, evenings: Array(db.evenings.values), nightTags: db.nightTags,
                                        answered: answers.answered)
    }

    /// Link or Someone else. Either way it's never asked again.
    func answerJoinedOffer(_ offer: JoinedLinkOffer, link: Bool, answers: NameOnlyAnswerStore = NameOnlyAnswerStore(),
                           writer: NameOnlyLinkWriter = .live) {
        answers.answer(offer.id)
        joinedOffers.removeAll { $0.id == offer.id }
        if link { linkNameOnly(offer.plan, to: .account(offer.friend), writer: writer) }
    }

    /// Saves a newly logged night. The local database changes right away; the server writes go
    /// through `rankWrites`, behind any re-rank or Edit Night write made before, and ahead of any
    /// made after (an Edit Night save of this night then finds it on the server). The night, its
    /// stops' ranks and its neighbors' shifted places are read from `db` when the write runs,
    /// not now, so a re-rank or another new night logged meanwhile isn't overwritten with older
    /// rank rows.
    func commit(_ next: AppDatabase, addedId: String, pendingPhotos: [UIImage] = [],
                taggedFromNightId: String? = nil) {
        db = next
        // Recorded now so a second "Rank it too" tap during the save opens the comparison;
        // taken back below if the night doesn't reach the server.
        if let source = taggedFromNightId { RankedCopies.record(source: source, copy: addedId) }
        syncingNights.insert(addedId)
        linkAfterSave(nightId: addedId)
        localEditCount += 1
        justAdded = addedId
        if let atCommit = newNightSave(next, nightId: addedId) {
            // That night is logged, so the "Out last night?" reminder has nothing to ask.
            LastNightReminderScheduler.nightLogged(date: atCommit.date)
            let photoData = pendingPhotos.compactMap { $0.jpegData(compressionQuality: 0.8) }
            let unencodable = pendingPhotos.count - photoData.count
            var notes: [String] = []
            if unencodable > 0 {
                notes.append(unencodable == 1
                    ? "1 photo couldn't be prepared for upload, so it wasn't saved."
                    : "\(unencodable) photos couldn't be prepared for upload, so they weren't saved.")
            }
            sendFirstSave(FirstSave(nightId: addedId, atCommit: atCommit, photoData: photoData,
                                    taggedFromNightId: taggedFromNightId,
                                    userId: SupabaseAPI.shared.userId), notes: notes)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.justAdded == addedId { self?.justAdded = nil }
        }
    }

    /// The banner's Try again: sends every night whose first save failed, oldest first, the same
    /// way as the first time. Each goes as it stands now, so edits made since are in it. The
    /// banner goes away, and comes back if a save fails again. The list is emptied here, so a
    /// second tap sends nothing twice.
    @MainActor
    func retryUnsavedNights() {
        let saves = failedFirstSaves
        failedFirstSaves = []
        syncMessage = nil
        for save in saves where isStillSignedIn(as: save.userId) {
            if let source = save.taggedFromNightId { RankedCopies.record(source: source, copy: save.nightId) }
            syncingNights.insert(save.nightId)
            sendFirstSave(save)
        }
    }

    /// Queues a new night's first save (see `commit`). `notes` are banner lines to show whether or
    /// not it works. A night that doesn't reach the server waits in `failedFirstSaves`.
    private func sendFirstSave(_ first: FirstSave, notes: [String] = []) {
        let addedId = first.nightId
        let userId = first.userId
        nightsAwaitingInsert.insert(addedId)
        let server = editNightServer
        // The save waits its turn in the queue; if the account that logged the night has signed
        // out by then, nothing is sent (it would go under the next one).
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            var messages = notes
            var nightSaved = false
            // As the night stands now, after any re-rank queued ahead of this write.
            let save = self.newNightSave(self.db, nightId: addedId) ?? first.atCommit
            do {
                messages += try await server.syncNight(
                    id: addedId, title: save.title, person: save.person, date: save.date,
                    score: save.score, bucket: save.bucket, rankIndex: save.rankIndex,
                    stops: save.stops, taggedFromNightId: first.taggedFromNightId)
                nightSaved = true
            } catch let e as RankingColumnsMissingError {
                nightSaved = true
                messages.append(e.localizedDescription)
            } catch let e as NightSavedStopsFailedError {
                nightSaved = true
                messages.append(e.localizedDescription)
            } catch {
                messages.append(saveFailureMessage(error, lead: AppModel.nightSaveLead))
            }
            self.nightsAwaitingInsert.remove(addedId)
            // Neighbors' scores shift too. Without the rank columns this still
            // updates `score` (the rank fields are dropped on retry). Built from `db` now,
            // leaving out new nights still waiting for their own insert.
            if nightSaved, isStillSignedIn(as: userId) {
                let current = self.db
                let waiting = self.nightsAwaitingInsert
                let waitingStops = Set(waiting.flatMap { current.evenings[$0]?.stopIds ?? [] })
                let (nightRows, stopRows) = self.rankRows(current, excludingNights: waiting,
                                                          excludingStops: waitingStops)
                do {
                    try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                } catch {
                    messages.append(saveFailureMessage(error, lead: AppModel.rankSaveLead))
                }
            }
            // The rest doesn't touch ranks, so later rank writes needn't wait for it.
            let saved = nightSaved
            let soFar = messages
            Task { @MainActor in
                guard isStillSignedIn(as: userId) else { return }
                var messages = soFar
                if saved && !first.photoData.isEmpty {
                    messages += await SupabaseAPI.shared.uploadNightPhotos(first.photoData, nightId: addedId)
                }
                self.syncingNights.remove(addedId)
                guard saved else {
                    self.unsavedNights.insert(addedId)
                    self.failedFirstSaves.append(first)
                    // Overlapping nights: still linked once Try again saves it (#205 with main's retry).
                    // A copy that never saved can't be compared, and the night is gone after a
                    // relaunch: without this the feed card would say "Compare your ranks" for good.
                    if let source = first.taggedFromNightId {
                        RankedCopies.forget(source: source, copy: addedId)
                    }
                    // Who was there stays in `afterSync` and goes with Try again.
                    if self.afterSync[addedId]?.isEmpty == false { messages.append(Self.peopleWaitLine) }
                    self.report(messages, offerRetry: true)
                    return
                }
                self.syncedNights.insert(addedId)
                // Saved by Try again: its stop photos failed with the first try, so send them now.
                if self.unsavedNights.remove(addedId) != nil { StopPhotoUploads.shared.retry(nightId: addedId) }
                for job in self.afterSync.removeValue(forKey: addedId) ?? [] { messages += await job() }
                // Overlapping nights (flag on only): link its stops with friends' at the same
                // place and time, and show "You and Sam were both at …".
                if self.nightsToLink.remove(addedId) != nil {
                    await self.linkAndCelebrate(nightId: addedId)
                }
                self.report(messages)
            }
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

        let (nightRows, stopRows) = rankRows(next)
        let server = editNightServer
        let userId = SupabaseAPI.shared.userId
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            var messages: [String] = []
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(saveFailureMessage(error, lead: AppModel.rankSaveLead))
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
        let userId = SupabaseAPI.shared.userId
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            var messages: [String] = []
            do {
                try await server.updateNight(id: eveningId, title: title, person: person, date: date)
            } catch {
                messages.append(saveFailureMessage(error, lead: "Your changes didn't save to the server."))
            }
            if isServerUUID(eveningId) {
                do {
                    try await server.saveEditedStops(nightId: eveningId, ordered: serverStops)
                } catch {
                    messages.append(saveFailureMessage(error, lead: "Your stop changes didn't save."))
                }
            }
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
            } catch {
                messages.append(saveFailureMessage(error, lead: AppModel.rankSaveLead))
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
        let (nightRows, stopRows) = rankRows(next, excludingStops: [params.stopId ?? ""])
        let server = editNightServer
        let userId = SupabaseAPI.shared.userId
        return rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            var messages: [String] = []
            if isServerUUID(params.nightId) {
                do {
                    try await server.saveRankedNewStop(params)
                } catch {
                    self.report([saveFailureMessage(error, lead: "Your stop changes didn't save.")])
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
                messages.append(saveFailureMessage(error, lead: AppModel.rankSaveLead))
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
    /// True while the add flow is on screen (not just asked for): SwiftUI can't present it
    /// over another sheet.
    @State private var addFlowOnScreen = false
    @State private var showDebrief = false
    /// "The night writes itself": last night's draft, when the open debrief shows one. Set when
    /// the debrief is presented (`presentDebrief`).
    @State private var debriefDraft: AutoDraftModel? = nil
    @State private var showOnboarding = false
    /// Set by onboarding's "Log last night →"; the add flow opens once the cover is gone.
    @State private var logLastNightAfterOnboarding = false
    /// Set by onboarding to go on to its past-nights step, which opens once the cover is gone.
    @State private var pastNightsAfterOnboarding = false
    @State private var showPastNights = false
    /// A night was kept there: closing it lands on Nights, like closing the add flow does.
    @State private var didKeepPastNight = false
    @State private var debriefEditId: String? = nil
    @State private var didLogNight = false
    /// Profile's own tab (Nights, Spots, Map, Stats), kept while you're on Feed.
    @State private var profileTab: ProfileTab = .nights
    /// The last scroll Profile was asked for (a second tap on Profile, a night just logged).
    @State private var profileScroll: ProfileScrollRequest? = nil
    /// Want to try or Settings, from the header's buttons on Profile.
    @State private var profileSheet: ProfileHeaderSheet? = nil
    /// Follow requests waiting, as Profile last loaded them: the dot on the gear.
    @State private var followRequests = 0
    /// "Log a night with <name> →" on a friend's empty profile.
    @ObservedObject private var logWith = LogNightWithRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    /// Explore v1: the map's nights and window survive switching tabs; Activity's dot.
    @StateObject private var explore = ExploreModel()
    @ObservedObject private var activity = ActivityModel.shared
    /// BB-25: the "Let Lore notice your nights out" sheet before iOS's Always prompt.
    @ObservedObject private var location = LocationManager.shared
    @State private var showAlwaysAsk = false
    /// True while that sheet is on screen (not just asked for), like `addFlowOnScreen`.
    @State private var alwaysAskOnScreen = false
    /// "Continue" was tapped: iOS's prompt comes up once the sheet has gone.
    @State private var alwaysAskContinued = false

    var body: some View {
        lifecycle(moreModifiers(presentations(mainContent)))
    }

    // The body is split into parts the type checker takes one at a time: as one expression,
    // with every sheet and handler inline, it was "unable to type-check this expression in
    // reasonable time". No behaviour change.

    /// Rebuilds the feed when onboarding closes or a push asks for it.
    private var feedIdentity: String { "\(showOnboarding)-\(feedReload)" }

    private var mainContent: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if tab.isFullBleed {
                    fullBleedTab
                } else {
                HeaderView(tab: tab, onProfileSheet: { profileSheet = $0 }, followRequests: followRequests)
                if let message = model.syncMessage {
                    SyncBanner(message: message,
                               onRetry: model.bannerRetriesNights ? { model.retryUnsavedNights() } : nil) {
                        model.syncMessage = nil
                    }
                }
                NavigationStack {
                    Group {
                        switch tab {
                        // Rebuilt when onboarding closes, so follows made there reach the feed.
                        case .feed:
                            ScrollView {
                                FeedView(showScores: model.nightScoresVisible, joinedOffers: model.joinedOffers,
                                         onAnswerJoined: { model.answerJoinedOffer($0, link: $1) })
                                    .id(feedIdentity)
                            }
                        // Profile is its own scroll view: its tab bar (Nights, Spots, Map, Stats)
                        // pins under the header as it scrolls.
                        case .profile:
                            ProfileView(model: model, auth: auth, profileTab: $profileTab,
                                        scrollRequest: $profileScroll, headerSheet: $profileSheet,
                                        onLogLastNight: logLastNight,
                                        onAddPastNights: { showPastNights = true },
                                        onFollowRequests: { followRequests = $0 })
                        case .explore, .activity:
                            EmptyView()
                        }
                    }
                }
                }
                // The tab bar shows on both tabs. Full-screen moments cover it: onboarding and
                // the debrief are full-screen covers, and the add flow (logging, ranking, the reveal) is a sheet.
                TabBarView(tab: tab, onTab: tapTab, onAdd: { showAddFlow = true },
                           activityDot: activity.hasUnread)
            }
        }
    }

    private func presentations<Content: View>(_ content: Content) -> some View {
        content
            // Overlapping nights (flag off): "You and Sam were both at Le Bain", once, after the add
            // flow has closed. A tap or a few seconds puts it away.
            .overlay(alignment: .bottom) {
                if let moment = model.overlapMoment, !showAddFlow, !addFlowOnScreen {
                    OverlapMomentToast(moment: moment) { model.overlapMoment = nil }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 84)
                }
            }
            .onChange(of: rankToo.request?.id) { _, id in
                guard id != nil, let post = rankToo.request else { return }
                rankToo.request = nil
                Task { @MainActor in await openRankToo(post) }
            }
            .sheet(item: $compareSource, onDismiss: scheduleAlwaysAsk) { post in
                CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                            dateLabel: post.dateLabel ?? "",
                            isPresented: Binding(get: { compareSource != nil }, set: { if !$0 { compareSource = nil } }))
            }
            .sheet(isPresented: $showAddFlow, onDismiss: {
                addPrefill = nil
                addFlowOnScreen = false
                scheduleAlwaysAsk()
                // A reminder's date is for that one add flow, never the next "+".
                auth.prefillNightDate = nil
                if didLogNight {
                    didLogNight = false
                    apply(.afterLoggingNight(model.justAdded, from: navigation))
                }
            }) {
                AddFlowView(model: model, auth: auth, isPresented: $showAddFlow, didLogNight: $didLogNight,
                            prefill: addPrefill)
                    .onAppear { addFlowOnScreen = true }
            }
            // Overlapping nights (flag off): a stop added from a friend's night lands on yours.
            .onReceive(NotificationCenter.default.publisher(for: .overlapAddedToNight)) { _ in
                model.reloadAfterServerAdd()
            }
            #if DEBUG
            // PR screenshots only: opens New night out as "+" does.
            .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.openNewNightNotification)) { _ in
                showAddFlow = true
            }
            #endif
            // "I was out → Log it" and "Stayed in" (feed, add flow): the add flow dated to that night,
            // and the Stayed-in sheet.
            .engagementRoutes(showAddFlow: $showAddFlow, auth: auth)
            .fullScreenCover(isPresented: $showDebrief, onDismiss: {
                markMorningDebriefShown()
                debriefDraft = nil
                scheduleAlwaysAsk()
            }) {
                MorningDebriefView(
                    model: model, auth: auth,
                    isPresented: $showDebrief,
                    onEditNight: { id in debriefEditId = id },
                    onStartNight: {
                        // "Log it myself" on a draft: that night, empty. Otherwise last night.
                        if let night = debriefDraft?.nightDate {
                            auth.prefillNightDate = night
                            showAddFlow = true
                        } else {
                            openAddFlowForLastNight()
                        }
                    },
                    draft: debriefDraft,
                    onOpenDraft: { flow in
                        // "Review and post": New night out, filled in from the draft.
                        addPrefill = flow
                        showAddFlow = true
                    }
                )
            }
    }

    private func moreModifiers<Content: View>(_ content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { debriefEditId.map { IdentifiableStr(value: $0) } },
                set: { debriefEditId = $0?.value }
            ), onDismiss: scheduleAlwaysAsk) { item in
                EditNightView(eveningId: item.value, model: model,
                              isPresented: Binding(
                                get: { debriefEditId != nil },
                                set: { if !$0 { debriefEditId = nil } }))
            }
            .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
                if logLastNightAfterOnboarding {
                    logLastNightAfterOnboarding = false
                    openAddFlowForLastNight()
                } else if pastNightsAfterOnboarding {
                    pastNightsAfterOnboarding = false
                    showPastNights = true
                } else {
                    scheduleAlwaysAsk()
                }
            }) {
                OnboardingView(isPresented: $showOnboarding,
                               onLogLastNight: { logLastNightAfterOnboarding = true },
                               onAddPastNights: { pastNightsAfterOnboarding = true })
            }
            .sheet(isPresented: $showPastNights, onDismiss: {
                scheduleAlwaysAsk()
                if didKeepPastNight {
                    didKeepPastNight = false
                    apply(.afterLoggingNight(nil, from: navigation))
                }
            }) {
                ImportNightsView(model: model, auth: auth, isPresented: $showPastNights,
                                 onKept: { didKeepPastNight = true })
            }
            .sheet(isPresented: $showAlwaysAsk, onDismiss: {
                let wasOnScreen = alwaysAskOnScreen
                alwaysAskOnScreen = false
                guard wasOnScreen else { return }
                if alwaysAskContinued {
                    // iOS's prompt goes over the main screen, not over the closing sheet.
                    alwaysAskContinued = false
                    location.alwaysAskContinue()
                } else {
                    // "Not now", or swiped away.
                    location.alwaysAskNotNow()
                }
            }) {
                AlwaysLocationAskView(
                    onContinue: {
                        alwaysAskContinued = true
                        showAlwaysAsk = false
                    },
                    onNotNow: { showAlwaysAsk = false })
                    .onAppear { alwaysAskOnScreen = true }
            }
            .task {
                // The bell's dot: checked on launch, and again on coming back to Lore (below).
                if LaunchFlags.exploreTab { await activity.refreshForDot() }
            }
            .onAppear {
                PerfSignpost.endLaunch()
                model.loadFromServer()
                if !Onboarding.isDone {
                    // First run: onboarding is today's full-screen moment, so the debrief starts tomorrow.
                    markMorningDebriefShown()
                    showOnboarding = true
                } else if ImportResumeStore().take() {
                    // iOS closed Lore when calendar or photo access changed in Settings. Pick up there.
                    showPastNights = true
                } else {
                    presentMorningDebriefIfNeeded()
                }
                scheduleAlwaysAsk()
            }
            // BB-25: the Always ask comes up at a calm moment after it becomes due (a While Using
            // grant, or a session start), and again on coming back to a tab.
            .onChange(of: location.alwaysAskDue) { _, due in
                if due { scheduleAlwaysAsk() }
            }
    }

    private func lifecycle<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: tab) { _, _ in scheduleAlwaysAsk() }
            // The draft waits for your nights to load (`autoDraftNight`), so it can come up then.
            .onChange(of: model.serverLibraryApplied) { _, applied in
                if applied, Onboarding.isDone { presentMorningDebriefIfNeeded() }
                // Someone joined from one of your night links: is it the name-only person on your
                // other nights? (Asked of you only.)
                if applied { Task { await model.refreshJoinedOffers() } }
            }
            // Friend profiles (sheets opened from anywhere) read your library from here.
            .onReceive(model.$db) { db in MyNightsSnapshot.shared.db = db }
            .onAppear {
                MyNightsSnapshot.shared.userId = SupabaseAPI.shared.userId
                MyNightsSnapshot.shared.initial = String(auth.currentUsername.prefix(1)).uppercased()
            }
            .onChange(of: logWith.request?.id) { _, id in
                guard id != nil, let friend = logWith.request else { return }
                logWith.request = nil
                openAddFlow(loggingWith: friend)
            }
            // A friend's profile shows their nights the way the feed does: numbers once your own
            // scores unlock. Set here, after the sheets, so every way into a profile agrees,
            // including Profile → Follow requests and Edit night opened from the debrief.
            .environment(\.nightScoresVisible, model.nightScoresVisible)
            // The morning debrief comes up when Lore comes forward. The "Out last night?" reminder
            // is set when Lore leaves the screen during a night out (detected visit or not), and
            // dropped when Lore comes forward and that night is already logged or the debrief
            // already asked about it (`lastNightPrompt`).
            .onChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }
            .onReceive(PushManager.shared.$pendingRoute) { route in openPushRoute(route) }
    }

    // Kept out of `body`: with every sheet and handler inline, the modifier chain was too long
    // for the type checker ("unable to type-check this expression in reasonable time").

    private func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            model.retryLoadIfNeeded()
            if LaunchFlags.exploreTab { Task { await activity.refreshForDot() } }
            Task { await model.refreshJoinedOffers() }
            LastNightReminderScheduler.appDidBecomeActive(loggedNightDates: loggedNightDates)
            presentMorningDebriefIfNeeded()
            scheduleAlwaysAsk()
        case .background:
            LastNightReminderScheduler.appDidEnterBackground(loggedNightDates: loggedNightDates)
        default:
            break
        }
    }

    private func openPushRoute(_ route: PushRoute?) {
        guard let route else { return }
        PushManager.shared.pendingRoute = nil
        switch route {
        // A friend's night lives in the feed. Go there and rebuild it so the new night is loaded.
        case .feedNight:
            tab = .feed
            feedReload += 1
        // The "Out last night?" reminder: the morning debrief when the phone can draft that
        // night (`autoDraftNight`), otherwise start logging that night.
        case .logLastNight(let nightDate):
            let draftNight = autoDraftNight()
            let destination = LastNightReminderScheduler.destination(
                nightDate: nightDate, loggedNightDates: loggedNightDates,
                debriefShownNight: LastNightReminderScheduler.debriefShownNight(),
                locationAuthorized: draftNight != nil,
                visitNightDate: draftNight)
            switch destination {
            case .morningDebrief:
                // Not when it's already up (opening Lore brought it) or can't go over these.
                if !showDebrief, !showAddFlow, !showOnboarding, !showPastNights { presentDebrief() }
                return
            case .none:
                // Logged already, or the debrief already asked: nothing more to ask.
                return
            case .logFlow:
                break
            }
            guard !showAddFlow, !showDebrief else { break }
            auth.prefillNightDate = nightDate
            showAddFlow = true
            // With another sheet open (Settings, Edit night, onboarding…) the add flow
            // can't be presented. Then drop the date, so the next "+" isn't dated to
            // this night, and reset the flag so "+" still opens it.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !addFlowOnScreen else { return }
                auth.prefillNightDate = nil
                showAddFlow = false
            }
        }
    }

    /// BB-25: puts the Always ask up when it's due, after a second's wait so a closing sheet has
    /// gone and anything that opens next (the add flow after onboarding, the morning debrief)
    /// goes first. Then only at a calm moment (`AlwaysLocationAsk.isCalmMoment`); otherwise the
    /// next trigger (a tab, coming back to Lore, a sheet closing) tries again.
    /// Explore and Activity: full-bleed, no header.
    @ViewBuilder private var fullBleedTab: some View {
        switch tab {
        case .explore: ExploreView(model: model, explore: explore, onLogNight: { showAddFlow = true })
        case .activity: ActivityView(model: model, activity: activity)
        case .feed, .profile: EmptyView()
        }
    }

    /// A tab button (BB-42): selects the tab; a second tap on Profile scrolls it to the top.
    /// Not an `.onChange(of: tab)`, because closing the add flow sets the tab, Profile's tab and
    /// the scroll together.
    private func tapTab(_ tapped: AppTab) {
        apply(TabNavigation.afterTabTap(tapped, from: navigation))
    }

    private var navigation: TabNavigation {
        TabNavigation(tab: tab, profileTab: profileTab)
    }

    private func apply(_ nav: TabNavigation) {
        tab = nav.tab
        profileTab = nav.profileTab
        if let target = nav.scrollTarget {
            profileScroll = ProfileScrollRequest(id: (profileScroll?.id ?? 0) + 1, target: target)
        }
    }

    /// "Log a night with <name> →": the add flow with them as who you were with, which the
    /// "Who was there?" step shows filled in. The friend's profile sheet closes first, so the
    /// add flow can come up (SwiftUI can't present it over another sheet).
    private func openAddFlow(loggingWith friend: LogNightWithRouter.Request) {
        var flow = FlowState()
        flow.person = friend.name
        addPrefill = flow
        showAddFlow = true
    }

    private func scheduleAlwaysAsk() {
        guard location.alwaysAskDue else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            presentAlwaysAskIfCalm()
        }
    }

    private func presentAlwaysAskIfCalm() {
        // Re-checked now: permission or the account may have changed during the wait.
        location.refreshAlwaysAsk()
        guard location.alwaysAskDue, !showAlwaysAsk,
              AlwaysLocationAsk.isCalmMoment(
                appActive: scenePhase == .active,
                onboardingDone: Onboarding.isDone,
                somethingPresented: showOnboarding || showPastNights || showDebrief || showAddFlow || addFlowOnScreen
                    || compareSource != nil || debriefEditId != nil || Self.windowIsPresenting(),
                atTabRoot: true)
        else { return }
        alwaysAskContinued = false
        showAlwaysAsk = true
        // If SwiftUI couldn't present it (a sheet opened from deeper in the app), let go of it
        // so a later calm moment can try again.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !alwaysAskOnScreen { showAlwaysAsk = false }
        }
    }

    /// True when any sheet or cover is up, including ones opened from deeper in the app
    /// (Settings, Edit night, Find friends) that RootView has no flag for.
    private static func windowIsPresenting() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    /// "Log last night": the add flow with yesterday's date filled in.
    private func openAddFlowForLastNight() {
        auth.prefillNightDate = yesterdayNightDate()
        showAddFlow = true
    }

    /// Per-user key. A shared key would hide the debrief for everyone else on this phone.
    private var morningDebriefKey: String? {
        // Shared with "Were you out?" (`MorningPromptLog`): one morning prompt a day.
        MorningPromptLog.debriefKey(userId: SupabaseAPI.shared.userId)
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

    /// At most once per user per day, never over onboarding or the add flow, and only when
    /// there is something to debrief.
    private func presentMorningDebriefIfNeeded() {
        guard !showDebrief, !showOnboarding, !showPastNights, !showAddFlow, !morningDebriefShownToday,
              shouldShowDebrief() else { return }
        presentDebrief()
    }

    /// Shows the debrief. When the phone can draft last night (`autoDraftNight`), the debrief
    /// shows the draft, and that night is recorded as asked with its "Out last night?" reminder
    /// dropped (pending or delivered): one morning prompt, and neither the reminder nor this
    /// cover comes back for that night. The draft replaces the old "Looks like you were at …".
    private func presentDebrief() {
        if let night = autoDraftNight() {
            LastNightReminderScheduler.debriefAsked(nightDate: night)
            debriefDraft = AutoDraftModel(nightDate: night, sources: DeviceNightDraftSources.shared)
        } else {
            debriefDraft = nil
        }
        showDebrief = true
    }

    /// The night the morning debrief can draft ("the night writes itself"), or nil: last night,
    /// over and not logged, not already asked about (`NightDraftRules.promptNight`), with
    /// something on the phone to draft it from: a long enough visit, or photos taken at one
    /// place (`AutoDraftModel.hasMaterial`). Without location or photos it's nil, and the plain
    /// "Out last night?" reminder asks instead. Only once your nights have loaded: before that
    /// a night you already logged would look unlogged and get drafted again.
    @MainActor
    private func autoDraftNight() -> String? {
        guard model.serverLibraryApplied, let night = NightDraftRules.promptNight(
            now: Date(), calendar: .current, loggedNightDates: loggedNightDates,
            debriefShownNight: LastNightReminderScheduler.debriefShownNight()) else { return nil }
        return AutoDraftModel.hasMaterial(nightDate: night, sources: DeviceNightDraftSources.shared) ? night : nil
    }

    /// The nights (evenings) already logged, for the reminder.
    private var loggedNightDates: Set<String> {
        LastNightReminderScheduler.loggedNightDates(model.db.evenings.values, calendar: .current)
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
            model.report([rankTooCantCheckMessage])
        }
    }

    /// "Log last night →" on the empty Nights and Spots screens: the add flow, dated yesterday.
    private func logLastNight() {
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) {
            auth.prefillNightDate = isoString(yesterday)
        }
        showAddFlow = true
    }

    private func markMorningDebriefShown() {
        guard let key = morningDebriefKey else { return }
        UserDefaults.standard.set(localDayStamp(), forKey: key)
    }

    /// Only surface the morning debrief when there's something to debrief — last night to
    /// draft (`autoDraftNight`), or a night logged today or yesterday — so it never becomes a
    /// daily full-screen nag on quiet days.
    @MainActor
    private func shouldShowDebrief() -> Bool {
        if autoDraftNight() != nil { return true }
        let cal = Calendar.current
        let recent: Set<String> = [isoString(Date()),
                                   isoString(cal.date(byAdding: .day, value: -1, to: Date()) ?? Date())]
        return model.db.evenings.values.contains { recent.contains($0.date) }
    }
}

struct HeaderView: View {
    let tab: AppTab
    /// Profile's one header button: Settings (gear). Want to try moves to the feed card's •••
    /// ("Try this night", not built yet).
    var onProfileSheet: (ProfileHeaderSheet) -> Void = { _ in }
    /// Follow requests waiting: a dot on the gear while there are any.
    var followRequests: Int = 0
    var body: some View {
        // The wordmark and, on Profile, the gear. No subtitle and no hairline (round 3).
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            // The app icon's wordmark (main's #187). The padding gives it about the line height
            // the "Lore" title had, so the header keeps its height.
            LoreWordmark(isHeader: true)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            if tab == .profile {
                HeaderCircleButton(symbol: "gearshape", label: settingsButtonLabel(followRequests: followRequests),
                                   dot: showsFollowRequestDot(followRequests)) { onProfileSheet(.settings) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 44)
        .padding(.horizontal, Theme.pageEdge)
        .padding(.top, Theme.spaceLG)
        .padding(.bottom, Theme.spaceSM)
        .background(Theme.background)
    }
}

/// Blush, wine-colored row under the header for sync problems. Dismissible. With `onRetry` it has
/// a Try again button.
struct SyncBanner: View {
    let message: String
    var onRetry: (() -> Void)? = nil
    let onDismiss: () -> Void

    /// The message as shown. Next to the Try again button, the unsaved night's line drops its
    /// closing "Try again.", which the button now says.
    static func text(_ message: String, hasRetry: Bool) -> String {
        guard hasRetry else { return message }
        let ending = " Try again."
        return message.components(separatedBy: "\n").map { line in
            line.hasPrefix(AppModel.nightSaveLead) && line.hasSuffix(ending)
                ? String(line.dropLast(ending.count)) : line
        }.joined(separator: "\n")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(Self.text(message, hasRetry: onRetry != nil))
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                if let onRetry {
                    Button(action: onRetry) {
                        Text("Try again")
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                            .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                            .background(Theme.accent).clipShape(Capsule())
                            .minTapTarget(alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.leading, .top], 12)
            .padding(.bottom, onRetry == nil ? 12 : Theme.spaceXS)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Theme.caption).bold().foregroundColor(Theme.accent)
                    .minTapTarget()
            }
            .accessibilityLabel("Dismiss")
        }
        .background(Theme.accentWash)
        .cornerRadius(10)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

struct TabBarView: View {
    let tab: AppTab
    /// Called with the tapped tab; RootView pops to that tab's root and selects it.
    var onTab: (AppTab) -> Void
    var onAdd: () -> Void
    /// Something new in Activity (Explore v1).
    var activityDot = false
    /// Explore v1: Feed · Explore · + · Activity · Profile. Off: Feed · + · Profile.
    var fiveSlots = LaunchFlags.exploreTab

    var body: some View {
        HStack(spacing: 2) {
            tabButton(.feed, "newspaper", "Feed")
            if fiveSlots {
                // The compass stays outlined when selected (mockups/people-search, tab name).
                tabButton(.explore, "safari", "Explore", fills: false)
            }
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
            if fiveSlots {
                tabButton(.activity, "bell", "Activity", dot: activityDot)
            }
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
        // Five slots don't fit at accessibility sizes: the bar stops growing at XL, as iOS's own
        // tab bar does, and a long press shows the large content viewer instead.
        .dynamicTypeSize(...(fiveSlots ? DynamicTypeSize.xLarge : DynamicTypeSize.accessibility5))
    }

    private func tabButton(_ t: AppTab, _ icon: String, _ label: String, fills: Bool = true,
                           dot: Bool = false) -> some View {
        Button(action: { onTab(t) }) {
            VStack(spacing: 3) {
                Image(systemName: tab == t && fills ? icon + ".fill" : icon)
                    .font(Theme.body)
                    .overlay(alignment: .topTrailing) {
                        if dot {
                            Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                .offset(x: 3, y: -1)
                                .accessibilityHidden(true)
                        }
                    }
                Text(label).font(Theme.caption).fontWeight(.semibold)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundColor(tab == t ? Theme.accent : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .accessibilityShowsLargeContentViewer {
            Image(systemName: icon)
            Text(label)
        }
        .accessibilityLabel(dot ? "\(label), new activity" : label)
        .accessibilityAddTraits(tab == t ? .isSelected : [])
    }
}

struct IdentifiableStr: Identifiable {
    let value: String
    var id: String { value }
}
