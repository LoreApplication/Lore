import SwiftUI
import UIKit
import LoreCore

/// The main tabs. The enum, and which tabs the bar shows for which launch flags, live in
/// LoreCore (MainNav.swift).
typealias AppTab = MainTab

extension AppTab {
    /// Explore v1 (behind `LaunchFlags.exploreTab`): the map, and the Activity inbox. Profile v2
    /// (behind `LaunchFlags.profileV2`): Lists. All drawn full-bleed, without the header.
    var isFullBleed: Bool { self == .explore || self == .activity || self == .lists }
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
    /// Profile v2: Activity, opened from Feed's bell, is on top of Feed. Always false without it.
    var activityOpen = false

    /// BB-42: a tab button selects its tab, including the one you're already on (standard
    /// iOS). Tapping Profile while on Profile scrolls it back to the top. Profile keeps the tab
    /// it was on (Nights, Spots, Map, Stats) when you come back to it. Profile v2: tapping Feed
    /// on Feed closes Activity (`MainNav.activityOpenAfterTap`).
    static func afterTabTap(_ tapped: AppTab, from current: TabNavigation,
                            nav: MainNav = MainNav()) -> TabNavigation {
        var next = current
        next.tab = nav.resolve(tapped)
        next.scrollTarget = next.tab == .profile && current.tab == .profile ? .top : nil
        next.activityOpen = nav.activityOpenAfterTap(next.tab, from: current.tab, activityOpen: current.activityOpen)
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
        didSet {
            scoreCache = ScoreCache()
            dbRevision &+= 1
            keepLibrary()
        }
    }
    /// Goes up with every change to `db`, so a screen can keep a list it made from it (`LastAnswer`)
    /// without comparing the whole library.
    private(set) var dbRevision = 0
    @Published var justAdded: String? = nil
    /// The night the add flow logged, for where the flow lands when it closes. `justAdded` (the
    /// card's highlight) fades 2.6 s after the save, which is while the reveal and "Who was
    /// there?" are still on screen, so it can't say which night that was.
    private(set) var loggedNightToShow: String? = nil
    /// Short message for the sync banner. Nil hides the banner.
    @Published var syncMessage: String? = nil {
        // A new message, or none: `report` turns this back on when the banner is about a night
        // that can be sent again.
        didSet { bannerRetriesNights = false }
    }
    /// True while the banner is about a night whose first save failed: it then has a Try again
    /// button, which runs `retryUnsavedNights`.
    @Published private(set) var bannerRetriesNights = false
    /// Queued edits held because the night changed on another device (`EditConflict`), oldest
    /// first. Kept on disk in the outbox; this is what the screen shows.
    @Published private(set) var editConflicts: [HeldNightEdit] = []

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
    /// `db` is the library this phone kept from last time (`SavedLibrary`), up until the server's lands.
    /// It is for reading, and for ranking a new night in: no order, edit or new night made from it is
    /// sent. A night logged meanwhile waits in the outbox, and goes once the server's library is in and
    /// the night has been placed in that (`OutboxNight.placeByNeighbors`), so an older order never goes
    /// over a newer one. Who can see a night (`setOnlyMe`) can still be switched: it writes that one
    /// field and nothing else from the copy, and making a night private must never have to wait.
    @Published private(set) var isShowingSavedLibrary = false
    /// New nights waiting for the server's library before they are sent.
    @Published private(set) var nightsWaitingForLibrary: Set<String> = []
    /// Where the library is kept between launches. The app passes `OfflineCopies.store`; without it, or
    /// without an outbox to hold new nights, nothing is kept or shown.
    private let copies: SavedCopies?
    /// The account `db` was loaded for.
    private var libraryOwner: String?
    /// Reads the kept library. Tests await it.
    private(set) var savedLibraryTask: Task<Void, Never>?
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
    /// Where Delete night goes. Tests swap in a fake.
    var nightExitServer: NightExitServer = SupabaseAPI.shared
    /// The first sentence of the banner when a night's or stop's new place in your rankings
    /// didn't reach the server (`saveFailureMessage` adds the reason).
    static let rankSaveLead = "Couldn't save your rankings."
    /// The same for a new night whose first save failed.
    static let nightSaveLead = "Your night didn't save to the server."
    /// The same for an Edit Night save of a night on the server, and for its stops.
    static let editSaveLead = "Your changes didn't save to the server."
    static let stopEditLead = "Your stop changes didn't save."

    /// Where new nights wait on disk until the server has them (`NightOutbox`), so a night
    /// logged offline survives a relaunch. The app passes `.shared`; tests pass an outbox in a
    /// temporary folder, or nothing to keep nothing on disk.
    let outbox: NightOutbox?
    /// The backoff timers: a failed first save, and a failed history load, are tried again on
    /// their own after `OutboxRetryPolicy`'s wait. On in the app; off in tests unless one turns it
    /// on, so no test sees a retry it didn't ask for.
    var retriesOnItsOwn: Bool
    /// Stop photos that landed leave the outbox (`StopPhotoUploads.finish`).
    private var photoLandedObserver: NSObjectProtocol?

    /// Overlapping nights: friends' stops added to your nights ("+ Add to my night", the
    /// morning's "You too? [Add]"), kept on this phone until the server has them. A failed one
    /// goes on the banner with Try again, and kept ones go again with the nights below (reconnect,
    /// foreground, the next launch, Try again). The app passes `.shared`; tests pass their own.
    let overlapAdds: OverlapAddOutbox?
    /// Banner lines about adds that failed, taken off once every add has landed.
    private var stopAddLines: Set<String> = []
    /// Kept adds go once per launch after the first library load (later ones would repeat it).
    private var sentKeptStopAdds = false

    init(outbox: NightOutbox? = nil, retriesOnItsOwn: Bool = false, overlapAdds: OverlapAddOutbox? = nil,
         copies: SavedCopies? = nil) {
        self.outbox = outbox
        self.copies = outbox == nil ? nil : copies
        self.retriesOnItsOwn = retriesOnItsOwn
        self.overlapAdds = overlapAdds
        if let outbox {
            photoLandedObserver = NotificationCenter.default.addObserver(
                forName: .stopPhotoLanded, object: nil, queue: nil) { note in
                guard let id = note.userInfo?["id"] as? String, let owner = SupabaseAPI.shared.userId else { return }
                outbox.dropPhoto(id, ownerId: owner)
            }
        }
        overlapAdds?.connect(onFailure: { [weak self] lines in
            Task { @MainActor in self?.reportStopAddFailures(lines) }
        }, onLanded: { [weak self] fromRetry in
            Task { @MainActor in self?.stopAddLanded(fromRetry: fromRetry) }
        })
    }

    deinit {
        if let photoLandedObserver { NotificationCenter.default.removeObserver(photoLandedObserver) }
    }

    /// Waits until every server write queued so far has run. Used by tests.
    func serverWritesDone() async {
        await rankWrites.enqueue {}.value
    }

    #if DEBUG
    /// Who-was-there saves under way are done: a test that starts one waits, so it can't run into the next.
    func peopleWritesDoneForTesting() async {
        for write in peopleWrites.values { await write.value }
    }
    #endif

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

    // MARK: The library kept from last time

    /// Keeps the library as it stands, once it is the server's. Written off the main thread.
    private func keepLibrary() {
        guard serverLibraryApplied, let copies, let owner = libraryOwner else { return }
        let turn = copies.turn
        guard isSignedIn(), isStillSignedIn(as: owner) else { return }
        copies.save(SavedLibrary(db), OfflineCopies.Name.library.rawValue, for: owner, turn: turn)
    }

    /// Opens on what this phone had last time, with the nights, edits and rankings it hasn't sent yet on
    /// top. Only before anything has loaded or changed. Read off the main thread: years of nights take
    /// longer than a frame. Lore opens on the feed, so nobody is looking at an empty list meanwhile.
    private func showSavedLibrary() {
        guard let copies, let outbox, !serverLibraryApplied, !isShowingSavedLibrary,
              let owner = SupabaseAPI.shared.userId else { return }
        savedLibraryTask = Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) { () -> (db: AppDatabase, waiting: Set<String>)? in
                guard let saved = copies.load(SavedLibrary.self, OfflineCopies.Name.library.rawValue, for: owner) else { return nil }
                let kept = outbox.nights(for: owner)
                return (saved.database(with: kept, ranks: outbox.ranks(for: owner)),
                        Set(kept.filter { !$0.nightSaved }.map(\.id)))
            }.value
            // The server's may have landed first.
            guard let found, isStillSignedIn(as: owner), !self.serverLibraryApplied, !self.isShowingSavedLibrary,
                  self.localEditCount == 0, self.db.evenings.isEmpty else { return }
            self.isShowingSavedLibrary = true
            self.libraryOwner = owner
            self.nightsWaitingForLibrary = found.waiting
            self.db = found.db
            self.visibility.libraryLoaded(found.db.evenings, notSaved: found.waiting)
        }
    }

    /// Shown when a change to a night already on the server is asked for over the kept library.
    private func refuseWhileSaved() -> Bool {
        guard isShowingSavedLibrary else { return false }
        Task { @MainActor in self.report([OfflineCopy.editingWaits]) }
        return true
    }

    /// Replaces the local database with the signed-in user's nights from Supabase.
    func loadFromServer() {
        guard !didStartLoad, isSignedIn() else { return }
        showSavedLibrary()
        startLibraryLoad(afterQueuedWrites: false)
    }

    /// Starts a library load. `afterQueuedWrites` waits for queued server writes (Edit Night,
    /// re-rank) first, so a reload after local changes fetches them back instead of older rows.
    /// The edit count is read when the fetch starts: a change made after it keeps the result out.
    private func startLibraryLoad(afterQueuedWrites: Bool) {
        didStartLoad = true
        libraryLoadInFlight = true
        libraryLoadFailed = false
        reloadAgain = false
        let editsAtCall = localEditCount
        // The account this load is for. Log out (or a switch) while it runs ends it: see `finishLoad`.
        let userId = SupabaseAPI.shared.userId
        // Places in your rankings that didn't save go first, or the load would put the old ones back.
        if afterQueuedWrites { resendRanks() }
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
                self.historyLoadFailures = 0
                self.finishLoad(lib, editsAtStart: editsAtStart, startedFor: userId)
            } catch {
                // What this phone kept goes up before anything is said about the failure.
                await self.savedLibraryTask?.value
                guard isStillSignedIn(as: userId) else { return }
                self.didStartLoad = false
                self.libraryLoadInFlight = false
                self.libraryLoadFailed = true
                // With last time's nights on screen, the quiet line says it (`OfflineLine`).
                if !self.isShowingSavedLibrary {
                    self.report(["Couldn't load your nights. \(plainMessage(error, fallback: "Try again."))"])
                }
                self.historyLoadFailures += 1
                self.scheduleHistoryRetry()
            }
        }
    }

    /// Failed history loads in a row, for the backoff.
    private var historyLoadFailures = 0
    private var historyRetryTimer: Task<Void, Never>?

    /// After a failed load (offline at launch, say): tries again on its own after the backoff
    /// (`OutboxRetryPolicy.historyLoad`), as well as on reconnect and on coming to the foreground.
    @MainActor
    private func scheduleHistoryRetry() {
        guard retriesOnItsOwn else { return }
        let wait = OutboxRetryPolicy.historyLoad.delay(afterFailures: historyLoadFailures,
                                                       random: Double.random(in: 0..<1))
        historyRetryTimer?.cancel()
        historyRetryTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.retryLoadIfNeeded()
        }
    }

    /// Whether the add flow's rank step may rank a new night yet (see `rankStepGate`). It ranks
    /// only once the server's library is in `db`, or the one this phone kept, where its place is worked
    /// out again before it is sent (`isShowingSavedLibrary`). A load that finished without applying it
    /// (failed, or kept out by a local change) offers Try again, never "Loading" for good.
    var rankGate: RankStepGate {
        rankStepGate(libraryLoaded: serverLibraryApplied || isShowingSavedLibrary, loadInFlight: libraryLoadInFlight,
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
        if isSignedIn(), newNightsAreSafeFromALoad {
            startLibraryLoad(afterQueuedWrites: true)
        } else {
            libraryLoadFailed = true
        }
    }

    /// Stops added from a friend's night ("+ Add to my night", overlapping nights) are written by
    /// the server, so your nights load again once every local change has reached it.
    func reloadAfterServerAdd() {
        guard isSignedIn(), newNightsAreSafeFromALoad else { return }
        // The load that's out may have read the server before the stop was added: one more after it.
        guard !libraryLoadInFlight else {
            reloadAgain = true
            return
        }
        startLibraryLoad(afterQueuedWrites: true)
    }

    /// Something was added on the server while a load was out.
    private var reloadAgain = false

    /// Whether a load may land now without losing a new night the server doesn't have yet. With
    /// the outbox every such night is on disk, and a load merges them back in at their ranks
    /// (`restoreUnsentNights`), so it always may. Without one (tests), only when none is waiting.
    private var newNightsAreSafeFromALoad: Bool {
        outbox != nil || (syncingNights.isEmpty && unsavedNights.isEmpty)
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
        var resend: [FirstSave] = []
        switch outcome {
        case .waitForRanking:
            deferredLoad = (lib, editsAtStart, userId)
            return
        case .apply:
            keptOutReloads = 0
            // Nights kept on this phone that the server doesn't have yet go back in, in their
            // places, and are sent again below.
            var library = lib.db
            let shownTags = isShowingSavedLibrary ? db.nightTags : [:]
            // Those ranked in the kept library, and those the server doesn't have.
            let unplaced = nightsWaitingForLibrary.union((userId.flatMap { outbox?.nights(for: $0) } ?? [])
                .filter { !$0.nightSaved && lib.db.evenings[$0.id] == nil }.map(\.id))
            isShowingSavedLibrary = false
            nightsWaitingForLibrary = []
            libraryOwner = userId
            libraryStamp += 1
            library.libraryStamp = libraryStamp
            resend = restoreUnsentNights(into: &library, ownerId: userId)
            // Rankings that never reached the server (a re-rank made offline, then the app closed):
            // back in over the ones that loaded, and sent below.
            if let owner = userId, let ranks = outbox?.ranks(for: owner) {
                ranks.apply(to: &library)
                ranksUnsent = true
            }
            // Ranked in a list that may be old by now: each goes by the same neighbors in this one.
            if let owner = userId, let store = outbox, !unplaced.isEmpty {
                OutboxNight.placeByNeighbors(store.nights(for: owner).filter { unplaced.contains($0.id) }, in: &library)
            }
            for (id, tags) in shownTags where library.evenings[id] != nil { library.nightTags[id] = tags }
            db = library
            if !unplaced.isEmpty { refreshUnsent(unplaced, ownerId: userId) }
            visibility.libraryLoaded(library.evenings, notSaved: unsavedNights)
            // Stop photos this account hadn't sent when it was signed out here.
            if StopPhotoUploads.shared.bringBack(ownerId: userId) {
                StopPhotoUploads.shared.retryFailed(except: nightsNotYetSaved)
            }
            // And its photos for friends' nights.
            if SavedFriendPhoto.bringBack(owner: userId) {
                Task { await FriendNightPhotos.shared.resume() }
            }
            refreshEditConflicts()
            // Only now does `db` hold the server's library, so counts read from it are real.
            libraryLoaded = true
            if reloadAgain {
                reloadAgain = false
                Task { @MainActor [weak self] in self?.reloadAfterServerAdd() }
            }
        case .keepLocal:
            // A local change landed during the load, so `db` holds only this session's edits,
            // not the library. Get started would count from it ("Rank 10 nights: 1 of 10" for
            // someone with dozens), so the library stays not loaded for now. With the outbox the
            // load is tried again once the change's writes have gone out (#171): it merges, so
            // the new night isn't lost. A few times at most, then the usual triggers take over.
            if outbox != nil {
                if keptOutReloads < 3, isStillSignedIn(as: userId) {
                    keptOutReloads += 1
                    startLibraryLoad(afterQueuedWrites: true)
                } else {
                    // Left to reconnect, the foreground and the rank step's Try again.
                    didStartLoad = false
                }
            }
        }
        // "Rank it too" links come from the server; the phone's map is only a cache.
        if let links = lib.copyLinks {
            RankedCopies.refresh(serverNights: links,
                                 keepCopies: syncingNights.union(syncedNights))
        }
        if !lib.rankingColumnsAvailable {
            report(["Rankings aren't saved on the server yet. Your order will reset after relaunch until the ranking migration is applied."])
        }
        // A night logged in an earlier run that never reached the server.
        for save in resend {
            if let source = save.taggedFromNightId { RankedCopies.record(source: source, copy: save.nightId) }
            syncingNights.insert(save.nightId)
            // Overlapping nights (flag on only): `nightsToLink` doesn't survive a relaunch, so a
            // kept night is queued to link again once this try saves it.
            linkAfterSave(nightId: save.nightId)
            sendFirstSave(save)
        }
        // Nights on the server from an earlier run with a tag, stop or photo still to send.
        let finish = savedNightsToFinish
        savedNightsToFinish = []
        if let owner = userId {
            for id in finish { finishSavedNight(id, owner: owner) }
        }
        // Behind those nights, so their rows are there to rank.
        if outcome == .apply { resendRanks() }
        // Nights kept as drafts (they failed too often, or were never ranked): in your nights,
        // and sent when you tap Try again.
        if restoredDrafts > 0 {
            report([Self.keptDraftsLine(restoredDrafts)], offerRetry: true)
            restoredDrafts = 0
        }
        // Friends' stops added in an earlier run that never reached the server (overlapping
        // nights): sent once per launch, and a failure shows on the banner with Try again.
        if !sentKeptStopAdds {
            sentKeptStopAdds = true
            retryKeptStopAdds(announce: true)
        }
    }

    /// Goes up with every library the server's load puts in (`AppDatabase.libraryStamp`).
    private var libraryStamp = 0

    /// How many waiting nights the last restore put back as drafts (not sent on their own).
    private var restoredDrafts = 0
    /// Nights the last restore found on the server already with writes still to send
    /// (`OutboxNight.nightSaved`), finished once the library is in.
    private var savedNightsToFinish: [String] = []
    /// Loads started again after one was kept out by a local change (`.keepLocal`).
    private var keptOutReloads = 0

    /// The banner line for nights kept as drafts. The banner's Try again sends them.
    static func keptDraftsLine(_ count: Int) -> String {
        count == 1 ? "1 night is saved only on this phone. Try again."
                   : "\(count) nights are saved only on this phone. Try again."
    }

    /// Puts the account's kept nights (`outbox`) into a library that just loaded, and
    /// returns the ones to send again. A night this run is already sending (or has sent) is put
    /// back in place but not sent twice. Only `ownerId`'s own folder is read. A night kept as a
    /// draft goes back in too, but waits for Try again (`failedFirstSaves`).
    ///
    /// A kept night the library already has is sent again too, in full. `syncNight` saves in
    /// separate calls (the night row, its friend tags, then each stop), so a try whose reply was
    /// lost, or a relaunch partway through, can leave the server with the night row and none of
    /// its stops. The kept record is the night as it was logged: it goes back in over the
    /// library's copy and through `syncNight` again, which turns the repeat into an update and
    /// skips the stops already saved.
    @MainActor
    private func restoreUnsentNights(into d: inout AppDatabase, ownerId: String?) -> [FirstSave] {
        guard let store = outbox, let owner = ownerId, !owner.isEmpty else { return [] }
        store.removeOrphanPhotos(ownerId: owner)
        var resend: [FirstSave] = []
        // Nights the library doesn't have, oldest first.
        var putBack: [OutboxNight] = []
        for night in store.nights(for: owner) {
            let id = night.id
            let isNew = !d.eveningRank.contains(id)
            // The kept record can be older than a switch made on another phone.
            let onServer = d.evenings[id]
            defer {
                if let onServer {
                    d.evenings[id]?.privacy = NightPrivacy.merged(kept: night.evening.privacy, server: onServer.privacy,
                                                                  savedBefore: night.nightSaved)
                }
            }
            let handledThisRun = syncingNights.contains(id) || syncedNights.contains(id)
                || unsavedNights.contains(id) || failedFirstSaves.contains { $0.nightId == id }
            // The server's copy may be missing stops; the kept one has them all. A night on the
            // server with writes still to send is kept up to date with every edit
            // (`refreshUnsent`), so its kept copy goes in even when this run saved it.
            if night.goesAsEdit, d.evenings[id] == nil {
                // Saved long ago and gone from the library, deleted on another phone: then so is the
                // edit or the friend tag still to send.
                store.remove(id, ownerId: owner)
                continue
            }
            if night.unsentEdits > 0 {
                // An Edit Night save the server doesn't have yet: newer than the library.
                night.replace(in: &d)
            } else if night.goesAsEdit {
                // Only a friend tag is left to send: the library's night is as new as this one.
            } else {
                if d.evenings[id] != nil, !handledThisRun || night.nightSaved { d.evenings[id] = nil }
                night.insert(into: &d)
                if isNew { putBack.append(night) }
            }
            // On the server already, with a tag, stop or photo still to send: not an unsaved
            // night. What is left goes once the library is in (`finishSavedNights`).
            if night.nightSaved {
                if !handledThisRun { savedNightsToFinish.append(id) }
                continue
            }
            guard !handledThisRun, let atCommit = newNightSave(d, nightId: id) else { continue }
            unsavedNights.insert(id)
            if !night.tags.isEmpty { NightTagQueue.shared.stage(pendingNightTags(night), nightId: id) }
            // Stop photos that log out took out of the upload queue go back in it.
            restageStopPhotos(night, from: store)
            // Only the photos not yet on the server: each one goes from the record as it lands.
            let photos = night.nightPhotos.compactMap { p in store.photoData(p, ownerId: owner).map { (p.id, $0) } }
            let save = FirstSave(nightId: id, atCommit: atCommit, photoData: photos.map { $0.1 },
                                 photoIds: photos.map { $0.0 },
                                 taggedFromNightId: night.taggedFromNightId, userId: owner, resumed: true)
            if night.state == .draft {
                failedFirstSaves.append(save)
                restoredDrafts += 1
                // Overlapping nights (flag on only): linked once Try again saves it.
                linkAfterSave(nightId: id)
            } else {
                resend.append(save)
            }
        }
        // Before anything is sent: the places the resends and the rank write take are these.
        OutboxNight.settleRanks(of: putBack, in: &d)
        return resend
    }

    /// Writes a new night's own photos to `outbox` off the main thread, ahead of `commit`, which
    /// is then given what this returns. Call between `rankingSessionStarted` and `commit`: the
    /// held load is what keeps these files, named by no record yet, from being cleared away.
    @MainActor
    func writeNightPhotos(_ photos: [UIImage]) async -> WrittenPhotos? {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId, !owner.isEmpty, !photos.isEmpty else { return nil }
        return await store.writeNewPhotos(photos.compactMap { $0.uploadJPEG() }, ownerId: owner)
    }

    /// Writes a new night to `outbox` before its first save is sent, with its photos and the
    /// friends tagged in the add flow, so it survives a relaunch. Photos in `written` are on
    /// disk already.
    private func keepUnsent(_ first: FirstSave, written: Set<String> = []) {
        guard let store = outbox, let owner = first.userId, !owner.isEmpty else { return }
        var photos: [OutboxPhoto] = []
        for (data, id) in zip(first.photoData, first.photoIds)
        where written.contains(id) || store.writePhoto(data, photoId: id, ownerId: owner) {
            photos.append(OutboxPhoto(id: id))
        }
        let stopIds = db.evenings[first.nightId]?.stopIds ?? []
        guard let night = OutboxNight(nightId: first.nightId, in: db, ownerId: owner,
                                      taggedFromNightId: first.taggedFromNightId,
                                      tags: outboxTags(NightTagQueue.shared.peek(nightId: first.nightId), stopIds: stopIds),
                                      photos: photos, createdAt: Date()) else { return }
        store.save(night)
    }

    /// Brings the kept records of these nights up to date with `db` (Edit Night, a re-rank, who
    /// was there), so a relaunch sends the night as it stands. Nights with no record are skipped.
    /// Nights on the server with writes still to send (`nightSaved`) are always brought up to
    /// date too, so their resend never puts back an older title or stop list.
    private func refreshUnsent(_ ids: Set<String>, ownerId: String?) {
        guard let store = outbox, let owner = ownerId, !owner.isEmpty else { return }
        let current = db
        // Not from the kept library: it may be older than what is being sent.
        let saved = isShowingSavedLibrary ? [] : store.nights(for: owner).filter(\.nightSaved).map(\.id)
        let which = Set(ids.union(saved).map { $0.lowercased() })
        guard !which.isEmpty else { return }
        // One write, however many nights wait.
        store.updateAll(ownerId: owner) { if which.contains($0.id.lowercased()) { $0 = $0.refreshed(from: current) } }
    }

    /// New nights whose first save hasn't landed yet, sent or waiting.
    private var nightsNotYetSaved: Set<String> {
        unsavedNights.union(syncingNights).subtracting(syncedNights).union(nightsWaitingForLibrary)
    }

    /// Its first save has landed: friends, and the feed, can have it.
    func isOnServer(_ id: String) -> Bool { !nightsNotYetSaved.contains(id) }

    /// `id` when this night of yours can offer "Text the link", else nil.
    func textLinkNightId(_ id: String) -> String? {
        TextNightLink.isOffered(nightId: id, isOwnNight: db.evenings[id] != nil,
                                isFriendsNightCopy: RankedCopies.source(of: id) != nil,
                                isSaved: !nightsNotYetSaved.contains(id),
                                hidesSharing: visibility.hidesSharing(id)) ? id : nil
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
    /// Without the outbox, not after any local change: the load replaces `db`, which would drop a
    /// night logged offline since launch (its save failed, so the phone has the only copy). With
    /// it, that night is on disk and the load merges it back in (`restoreUnsentNights`), so a
    /// local change only makes the load wait for its writes to go out first (#171).
    func retryLoadIfNeeded() {
        guard shouldRetryLibraryLoad(signedIn: SupabaseAPI.shared.isLoggedIn,
                                     libraryLoaded: libraryLoaded,
                                     loadInFlight: didStartLoad,
                                     hasLocalEdits: localEditCount > 0 && outbox == nil) else { return }
        guard localEditCount > 0 else { return loadFromServer() }
        guard isSignedIn() else { return }
        startLibraryLoad(afterQueuedWrites: true)
    }

    /// Rank fields for every ranked night and stop, for `syncRankPositions`, which sends only the ones
    /// the server doesn't have. One left out here isn't counted as saved, and goes with a later order.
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
        /// Only me: saved private from its first write (`NightPrivacy`).
        let onlyMe: Bool
    }

    private func newNightSave(_ d: AppDatabase, nightId: String) -> NewNightSave? {
        guard let ev = d.evenings[nightId] else { return nil }
        let last = ev.stopIds.last { d.items[$0] != nil }
        let stops: [SyncStop] = ev.stopIds.compactMap { sid in
            guard let v = d.items[sid] else { return nil }
            return SyncStop(id: sid, name: v.name, category: v.category, subtype: v.subtype,
                            area: v.area, highlight: d.highlights.contains(sid),
                            bucket: v.bucket,
                            categoryRank: v.bucket == nil ? nil : d.catRanks[v.category]?.firstIndex(of: sid),
                            timeMinutes: v.timeMinutes,
                            latitude: v.latitude, longitude: v.longitude, savesUnranked: v.bucket == nil,
                            leftMinutes: sid == last ? NightEnd.kept(v.leftMinutes, after: v.timeMinutes) : nil)
        }
        let bucket = d.eveningBucket[nightId]
        return NewNightSave(title: ev.title, person: ev.person, date: ev.date,
                            score: eveningScoresFor(d, config: .standard)[nightId],
                            bucket: bucket,
                            rankIndex: bucket == nil ? nil : d.eveningRank.firstIndex(of: nightId),
                            stops: stops, onlyMe: ev.privacy != nil)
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
    /// Published: "Your followers can see this once it saves" changes when it has.
    @Published private var syncedNights: Set<String> = []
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
        /// Each photo's own id (made on the phone), in the same order as `photoData`. It names the
        /// photo in the outbox and its object on the server, so a resend lands on the same object;
        /// the photo leaves the outbox as soon as it lands.
        var photoIds: [String] = []
        var taggedFromNightId: String?
        /// The account that logged the night. Nothing is sent once it has signed out.
        let userId: String?
        /// Sent before (an earlier run, or a try that failed): stops that try left on the server may
        /// be older than the night is now.
        var resumed = false
    }
    /// First saves that failed, oldest first, for the banner's Try again.
    private var failedFirstSaves: [FirstSave] = []
    private static let peopleWaitLine = "Who was there didn't save, because the night didn't reach the server."

    /// Friends taken off a night on "Who was there?" this run, by night (lowercased ids). A tag for
    /// one of them that is still on its way, or failed, is dropped instead of being sent again.
    private var takenOff: [String: Set<String>] = [:]
    /// The same friends until the server has dropped their tags. The outbox record has them too,
    /// for after a relaunch.
    private var untagsToSend: [String: Set<String>] = [:]
    /// The last who-was-there write of a night already on the server. The next one waits for it, so
    /// a tag and its removal can't land in the wrong order.
    private var peopleWrites: [String: Task<Void, Never>] = [:]

    /// Sets who a just-logged night was with, and tags friends on it. The local night changes
    /// right away; the server writes run once the night's first save lands (or now, if it has).
    /// `replacing` is what an earlier save from the same screen put on the night (this function's
    /// last answer): anyone in it who isn't in `friends` any more comes off the night again.
    @discardableResult
    func addPeople(nightId: String, person: String, friends: [SBFriend], replacing: WhoSaved? = nil) -> WhoSaved? {
        guard let night = db.evenings[nightId] else { return replacing }
        let waits = nightsWaitingForLibrary.contains(nightId)
        if isShowingSavedLibrary, !waits {
            _ = refuseWhileSaved()
            return replacing
        }
        let tags = db.nightTags[nightId] ?? []
        let save = WhoSave(person: person, friends: friends, tags: tags, current: night.person, replacing: replacing)
        guard !save.isEmpty || (replacing == nil && !friends.isEmpty) else { return save.saved }
        let base = NightEditSnapshot(nightId: nightId, in: db)
        var next = db
        if let who = save.person { next.evenings[nightId]?.person = who }
        next.nightTags[nightId] = nightTagsWithout(save.removed, in: tags)
            + save.added.map { NightTag(friend: $0, stopId: nil) }
        db = next
        localEditCount += 1

        let ids = save.added.map(\.id)
        let removed = save.removed
        let owner = SupabaseAPI.shared.userId
        let now = Set(ids.map { $0.lowercased() }), gone = Set(removed.map { $0.lowercased() })
        takenOff[nightId] = (takenOff[nightId] ?? []).subtracting(now).union(gone)
        untagsToSend[nightId] = (untagsToSend[nightId] ?? []).subtracting(now).union(gone)
        NightTagQueue.shared.drop(friendIds: removed, nightId: nightId)
        // Off the night, or just added to it: nothing said about its places before is about them.
        placeTags[nightId]?.removeAll { now.union(gone).contains($0.friend.id.lowercased()) }
        // On disk first, the name and the friends together: a connection that drops between the two, or
        // closing Lore, must not leave a night with a friend's name and no friend.
        let kept = save.person != nil ? keepEdit(nightId, ownerId: owner, removed: [], base: base) : 0
        if let store = outbox, let owner {
            let unsaved = nightsNotYetSaved.contains(nightId)
            var record: OutboxNight?
            if !unsaved, isServerUUID(nightId) {
                if !removed.isEmpty {
                    record = .forUntag(nightId: nightId, in: db, ownerId: owner, now: Date())
                } else if !ids.isEmpty {
                    record = .forEdit(nightId: nightId, in: db, ownerId: owner, now: Date())
                }
            }
            store.update(nightId, ownerId: owner, creating: record) { n in
                n.putBack(ids)
                n.takeOff(removed)
                n.addTags(ids.map { OutboxTag(taggedUserId: $0, stopId: nil) })
                n.joinStopPeople(ids)
            }
            refreshUnsent([nightId], ownerId: owner)
        }
        // Its record has all of it, and goes with the night.
        if waits { return save.saved }
        let who = save.person
        let job: () async -> [String] = {
            var out: [String] = []
            let waits = await MainActor.run { () -> Bool in
                guard who != nil, self.personWaits(nightId, counted: kept) else { return false }
                if kept == 0 { _ = self.keepEdit(nightId, ownerId: owner, removed: [], base: base) }
                if let owner { self.finishSavedNight(nightId, owner: owner) }
                return true
            }
            if let who, !waits {
                let current = (await MainActor.run { self.db.evenings[nightId]?.person }) ?? who
                do {
                    try await SupabaseAPI.shared.updateNightPerson(id: nightId, person: current)
                    await MainActor.run { self.editsLanded(nightId, ownerId: owner, count: kept) }
                } catch {
                    let line = saveFailureMessage(error, lead: "Who you were with didn't save.")
                    let kind = sendFailureKind(error)
                    out.append(line)
                    await MainActor.run {
                        _ = self.editFailed(nightId, ownerId: owner, removed: [], counted: kept, base: base,
                                            reason: line, kind: kind)
                    }
                }
            }
            let still = await MainActor.run { ids.filter { !self.isTakenOff($0, nightId: nightId) } }
            if let w = await SupabaseAPI.shared.addNewNightTags(friendIds: still, nightId: nightId) { out.append(w) }
            return out
        }
        if syncingNights.contains(nightId) && !syncedNights.contains(nightId) {
            afterSync[nightId, default: []].append(job)
        } else if unsavedNights.contains(nightId) {
            afterSync[nightId, default: []].append(job)
            Task { @MainActor in self.report([Self.peopleWaitLine], offerRetry: true) }
        } else {
            let before = peopleWrites[nightId]
            peopleWrites[nightId] = Task { @MainActor in
                await before?.value
                guard isStillSignedIn(as: owner) else { return }
                var lines = await job()
                self.tagsLanded(ids, nightId: nightId, owner: owner)
                lines += await self.finishUntags(nightId, owner: owner)
                self.keepTagsLeftAfterSave(nightId)
                self.report(lines)
            }
        }
        return save.saved
    }

    /// Who is tagged on your nights, from the server. `db.nightTags` only has tags added since Lore
    /// opened: read alone, a friend you tagged last week looked like just a name.
    @Published private(set) var savedTags: NightTagFetch = .idle
    /// The nights `savedTags` was asked about.
    private var savedTagNights: Set<String> = []

    /// Reads every night's tags. A failed read keeps the last answer.
    @MainActor
    func loadSavedTags(fetch: ([String]) async -> NightTagFetch = { await NightTagFetch.load(nightIds: $0) }) async {
        let owner = SupabaseAPI.shared.userId
        let ids = db.evenings.keys.filter(SupabaseAPI.isUUID)
        let answer = await fetch(ids)
        guard isStillSignedIn(as: owner), case .loaded = answer else { return }
        savedTagNights = Set(ids)
        savedTags = answer
    }

    var savedTagsLoaded: Bool {
        if case .loaded = savedTags { return true }
        return false
    }

    /// Every friend tagged on your nights: the server's tags and this phone's, without anyone taken
    /// off since.
    var allTags: [String: [NightTag]] { tags(adding: savedTags, to: db.nightTags) }

    func tags(adding saved: NightTagFetch, to local: [String: [NightTag]]) -> [String: [NightTag]] {
        guard case .loaded(let byNight) = saved else { return local }
        var out = local
        for (night, tags) in byNight {
            let here = Set((local[night] ?? []).map { "\($0.friend.id)|\($0.stopId ?? "")" })
            let more = tags.filter {
                !here.contains("\($0.friend.id)|\($0.stopId ?? "")") && !isTakenOff($0.friend.id, nightId: night)
                    && !SupabaseAPI.shared.isBlocked($0.friend.id)
            }
            if !more.isEmpty { out[night] = more + (local[night] ?? []) }
        }
        return out
    }

    /// The nights whose tags are all known: read from the server, or only ever on this phone. A name
    /// on any other night might be a friend who is tagged there.
    var nightsWithKnownTags: [Evening] {
        db.evenings.values.filter {
            !SupabaseAPI.isUUID($0.id) || savedTagNights.contains($0.id) || syncedNights.contains($0.id)
                || nightsNotYetSaved.contains($0.id)
        }
    }

    /// The Lore accounts on one of your nights: the server's tags and this phone's, without anyone
    /// taken off since the server's were read.
    func friendsOn(_ nightId: String, fetch: NightTagFetch) -> [SBFriend] {
        let local = db.nightTags[nightId] ?? []
        let here = Set(local.map(\.friend.id))
        return fetch.friends(on: nightId, local: local).filter { here.contains($0.id) || !isTakenOff($0.id, nightId: nightId) }
    }

    /// Whether this friend was taken off the night this run and not added again.
    private func isTakenOff(_ friendId: String, nightId: String) -> Bool {
        takenOff[nightId]?.contains(friendId.lowercased()) ?? false
    }

    /// Tags that didn't land, without anyone taken off the night since they were sent.
    private func withoutTakenOff(_ tags: [PendingNightTag], nightId: String) -> [PendingNightTag] {
        tags.filter { !isTakenOff($0.taggedUserId, nightId: nightId) }
    }

    /// Friends to take off the night on the server, from this run and from its outbox record.
    private func untagsWaiting(_ nightId: String, owner: String?) -> Set<String> {
        let kept = owner.flatMap { outbox?.night(nightId, ownerId: $0)?.untags } ?? []
        return (untagsToSend[nightId] ?? []).union(kept.map { $0.lowercased() })
    }

    /// Drops the tags of everyone taken off the night, until nobody is waiting (someone can be
    /// taken off while this runs). Returns the banner line when the server couldn't be reached.
    @MainActor
    private func sendUntags(_ nightId: String, owner: String?) async -> [String] {
        guard isServerUUID(nightId) else { untagsToSend[nightId] = nil; return [] }
        // A few rounds at most: if the record can't be written now, they stay in it.
        for _ in 0..<5 {
            let ids = untagsWaiting(nightId, owner: owner).sorted()
            guard !ids.isEmpty, isStillSignedIn(as: owner) else { return [] }
            do {
                try await SupabaseAPI.shared.removeNightTags(nightId: nightId, friendIds: ids)
            } catch {
                return [saveFailureMessage(error, lead: "Taking someone off your night didn't save.")]
            }
            guard isStillSignedIn(as: owner) else { return [] }
            untagsToSend[nightId]?.subtract(ids)
            if let owner { outbox?.update(nightId, ownerId: owner) { $0.untagsLanded(ids) } }
            // Added again while that was out: the tag may have landed first and gone with the rest.
            let onNight = Set((db.nightTags[nightId] ?? []).map { $0.friend.id.lowercased() })
            let back = ids.filter { onNight.contains($0) && !isTakenOff($0, nightId: nightId) }
            if let w = await SupabaseAPI.shared.addNewNightTags(friendIds: back, nightId: nightId) { return [w] }
        }
        return []
    }

    /// `sendUntags` for a night on the server, outside its own save. A save of the night on its way
    /// takes them off itself once its tags are in: before that they could be tagged again. Done, a
    /// record kept only for this goes; not done, it waits the backoff.
    @MainActor
    private func finishUntags(_ nightId: String, owner: String?) async -> [String] {
        guard !finishingNights.contains(nightId.lowercased()) else { return [] }
        let lines = await sendUntags(nightId, owner: owner)
        guard let store = outbox, let owner, isStillSignedIn(as: owner),
              let night = store.night(nightId, ownerId: owner) else { return lines }
        if !night.untags.isEmpty {
            let reason = lines.first ?? "Taking someone off your night didn't save."
            let random = Double.random(in: 0..<1)
            store.update(nightId, ownerId: owner) { $0.recordFailure(reason, at: Date(), random: random) }
            scheduleNightRetry()
        } else if night.isDone, !finishingNights.contains(nightId.lowercased()) {
            store.remove(nightId, ownerId: owner)
        }
        return lines
    }

    /// Friends tagged on a night already on the server, after their send: each one that landed leaves
    /// its record, which goes if that was all. The others are still in `NightTagQueue`'s leftovers.
    @MainActor
    private func tagsLanded(_ ids: [String], nightId: String, owner: String?) {
        guard !ids.isEmpty, let store = outbox, let owner, isStillSignedIn(as: owner) else { return }
        let waiting = NightTagQueue.shared.takeLeft(nightId: nightId)
        NightTagQueue.shared.keepLeft(waiting, nightId: nightId)
        let left = Set(waiting.map { $0.taggedUserId.lowercased() })
        let landed = ids.filter { !left.contains($0.lowercased()) }
        let after = store.update(nightId, ownerId: owner) { n in landed.forEach { n.removeNightTag($0) } }
        if after?.isDone == true, !finishingNights.contains(nightId.lowercased()) {
            store.remove(nightId, ownerId: owner)
        }
    }

    /// Who-was-there tags that didn't save on a night already on the server stay in its outbox
    /// record (`keepSavedNightLeftovers`), and are sent again with the backoff.
    @MainActor
    private func keepTagsLeftAfterSave(_ nightId: String) {
        let left = withoutTakenOff(NightTagQueue.shared.takeLeft(nightId: nightId), nightId: nightId)
        guard !left.isEmpty, let owner = SupabaseAPI.shared.userId, isStillSignedIn(as: owner) else { return }
        keepSavedNightLeftovers(nightId, owner: owner, tags: left, stopIds: db.evenings[nightId]?.stopIds ?? [],
                                reason: "Friend tags didn't save.")
    }

    /// Overlapping nights (flag on only): new nights whose stops get linked to friends' stops at
    /// the same place and time (`link_my_night`) once their first save lands. Best effort, silent.
    private var nightsToLink: Set<String> = []
    var overlapService: OverlapService = OverlapServices.live

    /// `LaunchFlags.overlappingNights` (on). Tests set it to follow a night through a relaunch with
    /// linking on or off.
    var overlapLinkingOn = LaunchFlags.overlappingNights

    func linkAfterSave(nightId: String, flag: Bool? = nil) {
        guard flag ?? overlapLinkingOn else { return }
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
    /// its own (the server checks too) and the morning asks first instead. `autoLink` nil (the app):
    /// the signed-in account's value, waiting for its refresh from the server if that's still out
    /// or nothing is known yet, and off until it's known (`AutoLinkNightsModel.valueForLinking`).
    func linkAndCelebrate(nightId: String, meId: String? = SupabaseAPI.shared.userId,
                          seen: OverlapSeen = OverlapSeen(),
                          autoLink: Bool? = nil) async {
        let account = SupabaseAPI.shared.userId
        let on: Bool
        if let autoLink {
            on = autoLink
        } else {
            on = await AutoLinkNightsModel.valueForLinking(flag: overlapLinkingOn)
        }
        guard on else { return }
        let linked = await overlapService.linkMyNight(nightId: nightId)
        guard linked > 0, let meId,
              let night = try? await overlapService.fetchSharedNight(nightId: nightId),
              // Logged out, or into another account, while that was out: not theirs to see.
              SupabaseAPI.shared.userId == account,
              let moment = night.display(for: meId).moment,
              seen.firstTime("moment:" + nightId.lowercased()) else { return }
        overlapMoment = moment
    }

    /// Who was at each stop of a just-logged night that was two groups ("New group from here",
    /// behind the flag): `set_stop_people`, one call per stop, written once the night's first save
    /// lands, like `addPeople`. Until then they are kept on disk with the night (`OutboxNight.stopPeople`),
    /// so closing the app doesn't lose them.
    func setStopPeople(nightId: String, writes: [StopPeopleWrite], service: OverlapService? = nil) {
        guard !writes.isEmpty else { return }
        let service = service ?? overlapService
        let stopIds = db.evenings[nightId]?.stopIds ?? []
        let people = writes.compactMap { w in
            stopIds.indices.contains(w.sortOrder)
                ? OutboxStopPeople(stopId: stopIds[w.sortOrder], userIds: w.userIds) : nil
        }
        note(people, nightId: nightId)
        write(people, nightId: nightId, keepsAll: people.count == writes.count) {
            try await service.setStopPeople(nightId: nightId, stops: writes)
        }
    }

    // MARK: Who was at which place (`LaunchFlags.peopleAtPlaces`)

    /// The tags of a night whose places were changed this run. They say more than a read from before it.
    @Published private(set) var placeTags: [String: [NightTag]] = [:]

    /// The night's tags, place by place: what the server said, then what this phone changed since. Nil while
    /// they aren't known, which is never "nobody".
    private func tagsByPlace(_ nightId: String, fetch: NightTagFetch) -> [NightTag]? {
        guard let night = db.evenings[nightId] else { return nil }
        var tags: [NightTag]
        if let changed = placeTags[nightId] {
            tags = changed
        } else {
            if case .loaded(let byNight) = fetch {
                tags = byNight[nightId] ?? []
            } else if case .loaded(let byNight) = savedTags, savedTagNights.contains(nightId) {
                tags = byNight[nightId] ?? []
            } else if !SupabaseAPI.isUUID(nightId) || nightsNotYetSaved.contains(nightId) || syncedNights.contains(nightId) {
                tags = []
            } else {
                return nil
            }
        }
        let here = Set(tags.map { $0.friend.id.lowercased() })
        tags += (db.nightTags[nightId] ?? []).filter { !here.contains($0.friend.id.lowercased()) }
        tags = tags.filter { !isTakenOff($0.friend.id, nightId: nightId) && !SupabaseAPI.shared.isBlocked($0.friend.id) }
        // Changed before Lore was closed, and not on the server yet.
        if placeTags[nightId] == nil, let owner = SupabaseAPI.shared.userId {
            for p in outbox?.night(nightId, ownerId: owner)?.stopPeople ?? [] {
                guard let stop = night.stopIds.first(where: { $0.lowercased() == p.stopId.lowercased() }) else { continue }
                tags = PlacePeople.setting(Set(p.userIds), at: stop, of: night.stopIds, in: tags)
            }
        }
        return tags
    }

    /// Who was at each place of one of your nights, and who could have been. Nil when there's nothing to choose
    /// (one place, nobody on Lore, Only me), or it isn't known. `linked` and `said` are friends' nights with it.
    func nightPlaces(_ nightId: String, fetch: NightTagFetch, linked: SharedNightDisplay? = nil, said: [PlaceSaid]? = []) -> NightPlaces? {
        guard LaunchFlags.peopleAtPlaces, let night = db.evenings[nightId],
              !isShowingSavedLibrary || nightsWaitingForLibrary.contains(nightId),
              !OwnNightVisibility.shared.hidesSharing(nightId),
              let tags = tagsByPlace(nightId, fetch: fetch) else { return nil }
        let places = night.stopIds.compactMap { id in db.items[id].map { NightPlaces.Place(id: id, name: $0.name) } }
        let all = NightPlaces(places: places, tags: tags, linked: linked, said: said)
        guard !all.people.isEmpty, places.count > 1 || (linked != nil && !places.isEmpty) else { return nil }
        return all
    }

    /// The people your night has at some of its places, whole. On the phone at once, and until the server has it.
    /// `adding`: people who may not be on the night yet.
    func setPeople(at places: [String: Set<String>], nightId: String, fetch: NightTagFetch = .idle, adding: [SBFriend] = [],
                   service: OverlapService? = nil) {
        guard let night = db.evenings[nightId], var tags = tagsByPlace(nightId, fetch: fetch) else { return }
        let now = PlacePeople.at(night.stopIds, tags: tags)
        let changed = night.stopIds.compactMap { stop -> OutboxStopPeople? in
            guard let there = places[stop], there != now[stop] else { return nil }
            return OutboxStopPeople(stopId: stop, userIds: there.sorted())
        }
        guard !changed.isEmpty else { return }
        // Where someone is now before where they aren't: with no place left in between, the server takes them
        // off the night.
        func gains(_ p: OutboxStopPeople) -> Bool { !Set(p.userIds).isSubset(of: now[p.stopId] ?? []) }
        let people = changed.filter(gains) + changed.filter { !gains($0) }
        let known = Set(tags.map { $0.friend.id.lowercased() })
        for p in people { tags = PlacePeople.setting(Set(p.userIds), at: p.stopId, of: night.stopIds, in: tags, adding: adding) }
        let new = tags.filter { !known.contains($0.friend.id.lowercased()) }
        if !new.isEmpty {
            // Put at a place of yours from a friend's night: they're on yours now.
            takenOff[nightId]?.subtract(new.map { $0.friend.id.lowercased() })
            var next = db
            next.nightTags[nightId, default: []] += new
            db = next
        }
        placeTags[nightId] = tags
        let service = service ?? overlapService
        write(people, nightId: nightId, keepsAll: true) {
            try await service.setStopPeople(nightId: nightId, people: people, order: night.stopIds)
        }
    }

    /// By the stop's id, before some come off the night (`keepOnNight`).
    func whoWasAt(_ nightId: String, fetch: NightTagFetch) -> [String: Set<String>]? {
        guard LaunchFlags.peopleAtPlaces, let night = db.evenings[nightId], let tags = tagsByPlace(nightId, fetch: fetch) else { return nil }
        return PlacePeople.at(night.stopIds, tags: tags)
    }

    /// Places just came off a night. Anyone who was only at those is at the ones left, or they'd be off the
    /// night with them.
    func keepOnNight(_ nightId: String, was: [String: Set<String>]?, fetch: NightTagFetch = .idle) {
        guard let was, let night = db.evenings[nightId] else { return }
        let alone = PlacePeople.stranded(was: was, left: night.stopIds)
        guard !alone.isEmpty, !night.stopIds.isEmpty else { return }
        let people = night.stopIds.filter { was[$0] != nil }
            .map { OutboxStopPeople(stopId: $0, userIds: (was[$0] ?? []).union(alone).sorted()) }
        if placeTags[nightId] == nil { placeTags[nightId] = tagsByPlace(nightId, fetch: fetch) }
        note(people, nightId: nightId)
        let service = overlapService
        write(people, nightId: nightId, keepsAll: true) {
            try await service.setStopPeople(nightId: nightId, people: people, order: night.stopIds)
        }
    }

    private func note(_ people: [OutboxStopPeople], nightId: String) {
        guard let night = db.evenings[nightId], var tags = tagsByPlace(nightId, fetch: .idle) else { return }
        for p in people {
            guard let stop = night.stopIds.first(where: { $0.lowercased() == p.stopId.lowercased() }) else { continue }
            tags = PlacePeople.setting(Set(p.userIds), at: stop, of: night.stopIds, in: tags)
        }
        placeTags[nightId] = tags
    }

    /// Sends who was at each of a night's stops, once the night is on the server. `keepsAll`: every stop in it
    /// has an id, so the phone can keep them until then.
    private func write(_ people: [OutboxStopPeople], nightId: String, keepsAll: Bool, send: @escaping () async throws -> Void) {
        let owner = SupabaseAPI.shared.userId
        if nightsNotYetSaved.contains(nightId), keepsAll, let owner,
           outbox?.update(nightId, ownerId: owner, { $0.setStopPeople(people) }) != nil { return }
        let job: () async -> [String] = {
            do {
                try await send()
                return []
            } catch {
                return [Self.stopPeopleLine]
            }
        }
        if syncingNights.contains(nightId) && !syncedNights.contains(nightId) {
            afterSync[nightId, default: []].append(job)
        } else if unsavedNights.contains(nightId) {
            // Its first save failed, so there are no stops to write to yet. Goes with Try again.
            afterSync[nightId, default: []].append(job)
        } else {
            // On disk until the server has it. It replaces an older list still waiting for these stops.
            let keeps = keepStopPeople(people, nightId: nightId, owner: owner)
            // Behind any who-was-there write: someone taken off must not come back by a stop.
            let before = peopleWrites[nightId]
            peopleWrites[nightId] = Task { @MainActor in
                await before?.value
                // Another account now: this isn't its night to write, nor its banner to read.
                guard owner == nil || isStillSignedIn(as: owner) else { return }
                let lines = await job()
                if keeps { self.stopPeopleSent(people, nightId: nightId, owner: owner, failure: lines.first) }
                self.report(lines)
            }
        }
    }

    private static let stopPeopleLine = "Your night saved, but who was at each stop didn't."

    /// Keeps who was at each stop of a night already on the server before it is sent. Returns whether
    /// there is anywhere to keep it.
    private func keepStopPeople(_ people: [OutboxStopPeople], nightId: String, owner: String?) -> Bool {
        guard !people.isEmpty, let store = outbox, let owner, isServerUUID(nightId) else { return false }
        let record = OutboxNight.forEdit(nightId: nightId, in: db, ownerId: owner, now: Date())
        return store.update(nightId, ownerId: owner, creating: record) { $0.setStopPeople(people) } != nil
    }

    /// Who was at each stop reached the server, and its record goes if that was all. Or it didn't: it
    /// stays kept and waits the backoff.
    @MainActor
    private func stopPeopleSent(_ people: [OutboxStopPeople], nightId: String, owner: String?, failure: String?) {
        guard let store = outbox, let owner, isStillSignedIn(as: owner) else { return }
        guard let failure else {
            let after = store.update(nightId, ownerId: owner) { $0.stopPeopleLanded(people) }
            if after?.isDone == true, !finishingNights.contains(nightId.lowercased()) {
                store.remove(nightId, ownerId: owner)
            }
            return
        }
        // The night's own save ending meanwhile can have taken the record, and this list with it.
        if store.night(nightId, ownerId: owner)?.stopPeople.isEmpty != false {
            _ = keepStopPeople(people, nightId: nightId, owner: owner)
        }
        let random = Double.random(in: 0..<1)
        store.update(nightId, ownerId: owner) { $0.recordFailure(failure, at: Date(), kind: .passing, random: random) }
        scheduleNightRetry()
    }

    /// Sends who was at each stop, kept with the night until its stops were on the server. `order`
    /// is the night's stops as sent. Returns the banner line when it didn't save; it stays kept.
    @MainActor
    private func sendStopPeople(_ nightId: String, owner: String?, order: [String]) async -> [String] {
        guard let store = outbox, let owner, isStillSignedIn(as: owner),
              let people = store.night(nightId, ownerId: owner)?.stopPeople, !people.isEmpty else { return [] }
        do {
            try await overlapService.setStopPeople(nightId: nightId, people: people, order: order)
        } catch {
            return [Self.stopPeopleLine]
        }
        store.update(nightId, ownerId: owner) { $0.stopPeopleLanded(people) }
        return []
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
        let changes = nameOnlyLinkChanges(plan, to: target, evenings: db.evenings, nightTags: allTags)
            .filter { !isShowingSavedLibrary || nightsWaitingForLibrary.contains($0.nightId) }
        let undo = NameOnlyLinkUndo(changes: changes)
        undo.phoneHash = phoneHash
        guard !changes.isEmpty else { return undo }
        var next = db
        for c in changes {
            next.evenings[c.nightId]?.person = c.newPerson
            if let f = c.tag {
                next.nightTags[c.nightId, default: []].append(NightTag(friend: f, stopId: nil))
                takenOff[c.nightId]?.remove(f.id.lowercased())
            }
        }
        let before = db
        db = next
        localEditCount += 1
        let owner = SupabaseAPI.shared.userId
        // On disk first, the name and the tag together, so a connection that drops between the two
        // (or closing the app) never leaves a night with the friend's name and no friend.
        var toSend: [(change: NameOnlyLinkChange, kept: Int)] = []
        for c in changes {
            if nightsNotYetSaved.contains(c.nightId) {
                // The night goes first: its record holds the tag, and the link follows its save.
                keepLinkTag(c, ownerId: owner)
                refreshUnsent([c.nightId], ownerId: owner)
                afterSync[c.nightId, default: []].append { @MainActor in
                    guard !undo.undone else { return [] }
                    return await self.sendLink(c, to: target, phoneHash: phoneHash, ownerId: owner, kept: 0,
                                               afterFirstSave: true, undo: undo, answers: answers, writer: writer)
                }
            } else {
                let base = NightEditSnapshot(nightId: c.nightId, in: before)
                let kept = c.newPerson != c.oldPerson
                    ? keepEdit(c.nightId, ownerId: owner, removed: [], base: base) : 0
                keepLinkTag(c, ownerId: owner)
                toSend.append((c, kept))
            }
        }
        undo.writes = Task { @MainActor in
            var out: [String] = []
            for (c, kept) in toSend {
                out += await self.sendLink(c, to: target, phoneHash: phoneHash, ownerId: owner, kept: kept,
                                           afterFirstSave: false, undo: undo, answers: answers, writer: writer)
            }
            self.report(out)
        }
        return undo
    }

    /// One night's writes of a link: the name, the friend's tag, and the waiting invites. What
    /// doesn't save stays in the night's outbox record and goes again on its own. `kept` is what
    /// `keepEdit` returned for the name. `afterFirstSave`: run by the night's own first save, which
    /// decides afterwards what its record still holds (`NightTagQueue.takeLeft`).
    @MainActor
    private func sendLink(_ c: NameOnlyLinkChange, to target: NameOnlyTarget, phoneHash: String?, ownerId: String?,
                          kept: Int, afterFirstSave: Bool, undo: NameOnlyLinkUndo,
                          answers: NameOnlyAnswerStore, writer: NameOnlyLinkWriter) async -> [String] {
        var out: [String] = []
        if c.newPerson != c.oldPerson {
            if personWaits(c.nightId, counted: kept) {
                // Goes with the night's earlier edit, after the check for a change made elsewhere.
                if let ownerId { finishSavedNight(c.nightId, owner: ownerId) }
            } else if let w = await writer.person(c.nightId, c.newPerson) {
                out.append(w)
                keepPersonEdit(c.nightId, ownerId: ownerId, counted: kept, reason: w)
            } else {
                editsLanded(c.nightId, ownerId: ownerId, count: kept)
            }
        }
        if let f = c.tag {
            if let w = await writer.tag(c.nightId, f.id) {
                out.append(w)
                if afterFirstSave {
                    NightTagQueue.shared.keepLeft([PendingNightTag(taggedUserId: f.id, stopIndex: nil)], nightId: c.nightId)
                } else {
                    linkTagFailed(c.nightId, ownerId: ownerId, reason: w)
                }
            } else {
                dropLinkTag(c, ownerId: ownerId)
            }
        }
        if case .account = target { await writer.clearInvites(c.nightId, c.name) }
        // The row carries the night's own spelling, so the claim tidies that name.
        if case .contact = target, let token = await writer.invite(c.nightId, c.name, phoneHash) {
            undo.tokens.append(token)
            if let phoneHash { answers.recordInvite(nightId: c.nightId, phoneHash: phoneHash) }
        }
        return out
    }

    /// Keeps the friend a link tags in the night's outbox record until the tag is on the server.
    private func keepLinkTag(_ c: NameOnlyLinkChange, ownerId: String?) {
        guard let f = c.tag, let store = outbox, let owner = ownerId, !owner.isEmpty, isServerUUID(c.nightId) else { return }
        // A night whose first save hasn't landed has its record already.
        let record = nightsNotYetSaved.contains(c.nightId)
            ? nil : OutboxNight.forEdit(nightId: c.nightId, in: db, ownerId: owner, now: Date())
        store.update(c.nightId, ownerId: owner, creating: record) {
            $0.addTags([OutboxTag(taggedUserId: f.id, stopId: nil)])
        }
    }

    /// The link's tag landed, or was undone: it leaves the night's record, which goes if that was all.
    private func dropLinkTag(_ c: NameOnlyLinkChange, ownerId: String?) {
        guard let f = c.tag, let store = outbox, let owner = ownerId,
              store.night(c.nightId, ownerId: owner) != nil else { return }
        let after = store.update(c.nightId, ownerId: owner) { $0.removeNightTag(f.id) }
        if after?.isDone == true { store.remove(c.nightId, ownerId: owner) }
    }

    /// The link's tag didn't save. It is in the night's record: that waits the backoff.
    @MainActor
    private func linkTagFailed(_ id: String, ownerId: String?, reason: String) {
        guard let store = outbox, let owner = ownerId, isStillSignedIn(as: owner),
              store.night(id, ownerId: owner) != nil else { return }
        let random = Double.random(in: 0..<1)
        store.update(id, ownerId: owner) { $0.recordFailure(reason, at: Date(), kind: .passing, random: random) }
        scheduleNightRetry()
    }

    /// Undo after "Link": each night's "with" text goes back, and the tags and invite rows the
    /// link made are taken back (after its writes have finished).
    @discardableResult
    func undoLinkNameOnly(_ undo: NameOnlyLinkUndo, answers: NameOnlyAnswerStore = NameOnlyAnswerStore(),
                          writer: NameOnlyLinkWriter = .live) -> Task<Void, Never>? {
        guard !undo.changes.isEmpty else { return nil }
        undo.undone = true
        var next = db
        for c in undo.changes {
            next.evenings[c.nightId]?.person = c.oldPerson
            if let f = c.tag {
                next.nightTags[c.nightId]?.removeAll { $0.friend.id == f.id && $0.stopId == nil }
                takenOff[c.nightId, default: []].insert(f.id.lowercased())
            }
        }
        let before = db
        db = next
        localEditCount += 1
        let owner = SupabaseAPI.shared.userId
        var kept: [String: Int] = [:]
        for c in undo.changes {
            // A tag still waiting to be sent is never sent now.
            dropLinkTag(c, ownerId: owner)
            if c.newPerson != c.oldPerson {
                let base = NightEditSnapshot(nightId: c.nightId, in: before)
                kept[c.nightId] = keepEdit(c.nightId, ownerId: owner, removed: [], base: base)
            }
        }
        refreshUnsent(nightsNotYetSaved, ownerId: owner)
        return Task { @MainActor in
            await undo.writes?.value
            var out: [String] = []
            for c in undo.changes where c.newPerson != c.oldPerson || c.tag != nil {
                // The link's own try may have left its tag there meanwhile.
                self.dropLinkTag(c, ownerId: owner)
                // Not on the server yet, so neither was the link: the night goes as it is now.
                guard !self.nightsNotYetSaved.contains(c.nightId) else { continue }
                let counted = kept[c.nightId] ?? 0
                if self.personWaits(c.nightId, counted: counted) {
                    if let owner { self.finishSavedNight(c.nightId, owner: owner) }
                } else if let w = await writer.person(c.nightId, c.oldPerson) {
                    out.append(w)
                    self.keepPersonEdit(c.nightId, ownerId: owner, counted: counted, reason: w)
                } else {
                    self.editsLanded(c.nightId, ownerId: owner, count: counted)
                }
                if let f = c.tag, let w = await writer.untag(c.nightId, f.id) { out.append(w) }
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
                             writer: NameOnlyLinkWriter = .live,
                             tags: ([String]) async -> NightTagFetch = { await NightTagFetch.load(nightIds: $0) }) async {
        guard serverLibraryApplied || claims != nil else { return }
        let account = SupabaseAPI.shared.userId
        let found: [ClaimedNightInvite]
        if let claims { found = claims } else { found = await SupabaseAPI.shared.fetchClaimedNightInvites() }
        // The claim tagged them on the server, so that is where to look: this phone never knew, and
        // nobody was asked about.
        if !found.isEmpty || !savedTagsLoaded { await loadSavedTags(fetch: tags) }
        guard isStillSignedIn(as: account) else { return }
        let nightTags = allTags
        var next = db
        var tidied: [(String, String)] = []
        for c in found {
            guard let e = next.evenings[c.nightId] else { continue }
            let tagged = (nightTags[c.nightId] ?? []).map(\.friend)
            guard tagged.contains(where: { $0.id == c.claimedBy }),
                  let person = personAfterClaim(person: e.person, tagged: tagged, displayName: c.displayName) else { continue }
            next.evenings[c.nightId]?.person = person
            tidied.append((c.nightId, person))
        }
        if !tidied.isEmpty {
            let before = db
            db = next
            localEditCount += 1
            var out: [String] = []
            let owner = SupabaseAPI.shared.userId
            for (night, person) in tidied {
                let base = NightEditSnapshot(nightId: night, in: before)
                if personWaits(night, counted: 0) {
                    _ = keepEdit(night, ownerId: owner, removed: [], base: base)
                    if let owner { finishSavedNight(night, owner: owner) }
                } else if let w = await writer.person(night, person) {
                    out.append(w)
                    keepPersonEdit(night, ownerId: owner, base: base, reason: w)
                }
            }
            report(out)
        }
        joinedOffers = joinedLinkOffers(claims: found, evenings: nightsWithKnownTags, nightTags: allTags,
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
                writtenPhotos: WrittenPhotos? = nil, taggedFromNightId: String? = nil) {
        // `next` was copied from `db` when ranking started. Who was on your other nights can have
        // changed since (a name tidied to an account, a tag that landed): that stays as it is now.
        // If the server's library landed after that copy was made, only the new night comes from it: the
        // rest is an older order, and would be sent over the newer one.
        var next = next.libraryStamp == db.libraryStamp ? next : SavedCopyRanks.adding(addedId, from: next, to: db)
        for (id, night) in db.evenings where id != addedId && next.evenings[id] != nil {
            next.evenings[id]?.person = night.person
            next.nightTags[id] = db.nightTags[id]
            next.evenings[id]?.privacy = night.privacy
        }
        db = next
        if let privacy = next.evenings[addedId]?.privacy { visibility.follow(addedId, privacy) }
        // Recorded now so a second "Rank it too" tap during the save opens the comparison;
        // taken back below if the night doesn't reach the server.
        let waits = isShowingSavedLibrary
        if waits {
            nightsWaitingForLibrary.insert(addedId)
        } else {
            if let source = taggedFromNightId { RankedCopies.record(source: source, copy: addedId) }
            syncingNights.insert(addedId)
        }
        linkAfterSave(nightId: addedId)
        localEditCount += 1
        justAdded = addedId
        loggedNightToShow = addedId
        if let atCommit = newNightSave(next, nightId: addedId) {
            // That night is logged, so the "Out last night?" reminder has nothing to ask.
            LastNightReminderScheduler.nightLogged(date: atCommit.date, id: addedId)
            EveningNudgeScheduler.nightLogged(date: atCommit.date)
            // What was changed on its morning draft is on the night now.
            NightDraftEditStore().clear(date: atCommit.date)
            // Encoded in the background while the night was ranked (`UploadJPEGs`).
            let photoData = pendingPhotos.compactMap { $0.uploadJPEG() }
            let unencodable = pendingPhotos.count - photoData.count
            var notes: [String] = []
            if unencodable > 0 {
                notes.append(unencodable == 1
                    ? "1 photo couldn't be prepared for upload, so it wasn't saved."
                    : "\(unencodable) photos couldn't be prepared for upload, so they weren't saved.")
            }
            // Written ahead (`writeNightPhotos`), unless the account changed in between.
            let ahead = writtenPhotos.flatMap {
                isStillSignedIn(as: $0.ownerId) && $0.ids.count == photoData.count ? $0 : nil
            }
            let first = FirstSave(nightId: addedId, atCommit: atCommit, photoData: photoData,
                                  photoIds: ahead?.ids ?? photoData.map { _ in UUID().uuidString.lowercased() },
                                  taggedFromNightId: taggedFromNightId,
                                  userId: SupabaseAPI.shared.userId)
            // On disk first: if the save fails, or the app is closed before it lands, the night
            // is sent again from here (on reconnect, foreground, the backoff timer, the next
            // launch, or Try again).
            keepUnsent(first, written: ahead?.written ?? [])
            // It may have moved nights still waiting down: their records say where they are now, or a
            // relaunch would put them back in the wrong order (`OutboxNight.settleRanks`).
            refreshUnsent(nightsNotYetSaved, ownerId: first.userId)
            if waits {
                holdForLibrary(first, notes: notes)
            } else {
                sendFirstSave(first, notes: notes)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.justAdded == addedId { self?.justAdded = nil }
        }
    }

    /// A night ranked against the kept library: on disk with everything it needs, and sent by the load
    /// that brings the server's (`finishLoad`), as a night from an earlier run is.
    private func holdForLibrary(_ first: FirstSave, notes: [String]) {
        // The record has its tags now, and hands them back when it is sent.
        _ = NightTagQueue.shared.take(nightId: first.nightId)
        Task { @MainActor in
            if let store = outbox, let owner = first.userId { keepStopPhotos(in: store, ownerId: owner) }
            self.report(notes)
            self.retryLoadIfNeeded()
        }
    }

    /// The night to show when the add flow closes after logging one, once: the night just logged,
    /// if it is still on the phone. Read when the flow closes, however long the reveal and "Who
    /// was there?" took (OfflineMidLogTests: Profile v2 landed on People, the night nowhere).
    func takeLoggedNightToShow() -> String? {
        defer { loggedNightToShow = nil }
        guard let id = loggedNightToShow, db.evenings[id] != nil else { return nil }
        return id
    }

    /// The banner's Try again: sends every night whose first save failed, oldest first, the same
    /// way as the first time. Each goes as it stands now, so edits made since are in it. The
    /// banner goes away, and comes back if a save fails again. The list is emptied here, so a
    /// second tap sends nothing twice.
    @MainActor
    func retryUnsavedNights() {
        syncMessage = nil
        // One already on its way again (sent on reconnect) says so if that try fails: the banner
        // that would have shown it is gone now.
        announceNextFailure.formUnion(unsavedNights.intersection(syncingNights))
        // A tap: drafts go too, and the backoff starts over.
        if let store = outbox, let owner = SupabaseAPI.shared.userId {
            let ids = Set(failedFirstSaves.map { $0.nightId.lowercased() })
            store.updateAll(ownerId: owner) { if ids.contains($0.id.lowercased()) { $0.resetForRetry() } }
        }
        resendFailedFirstSaves(announceFailure: true)
        // An edit that fails again says so too; the other leftovers stay quiet.
        editLines = []
        announceNextEditFailure = unsentEditNights
        finishSavedNights(only: { _ in true })
        resendRanks()
        // Friends' stops added to your nights that didn't save go again too.
        stopAddLines = []
        retryKeptStopAdds(announce: true)
    }

    /// On reconnect and on coming to the foreground: sends every night whose first save failed,
    /// as Try again does, but quietly. The banner is left as it is, and a try that fails again
    /// adds nothing to it: the night stays kept, and goes on the next trigger or Try again.
    /// A night kept as a draft (refused `OutboxRetryPolicy.maxAttempts` times) waits for Try again.
    /// Nights already on the server with a tag, stop or photo still to send go too (always quietly).
    /// Kept adds of friends' stops go the same way.
    @MainActor
    func retryUnsavedNightsQuietly() {
        finishSavedNights(only: { _ in true })
        retryKeptStopAdds(announce: false)
        resendRanks()
        retryStopPhotos()
        guard !failedFirstSaves.isEmpty else { return }
        resendFailedFirstSaves(announceFailure: false, only: { $0.state == .waiting })
    }

    /// The backoff timer: sends the nights whose wait is over, and what is left of nights already
    /// on the server whose wait is over.
    @MainActor
    func retryDueNights(now: Date = Date()) {
        finishSavedNights(only: { $0.isDue(at: now) })
        if !failedFirstSaves.isEmpty {
            resendFailedFirstSaves(announceFailure: false, only: { $0.isDue(at: now) })
        }
        scheduleNightRetry()
    }

    private var nightRetryTimer: Task<Void, Never>?

    /// When stop photos were last sent again on their own (uptime, so the clock can't matter).
    private var stopPhotosRetriedAt: TimeInterval?
    /// The shortest wait between two such tries. On a connection that answers small requests but
    /// drops uploads, every answer looks like "back online": without a wait each one would start
    /// the same uploads again.
    static let stopPhotoRetryGap: TimeInterval = 120
    /// The wait this model uses. Tests shorten it.
    var stopPhotoRetryGap = AppModel.stopPhotoRetryGap

    /// The try that comes once the wait is over, for a reconnect that came during it.
    private var stopPhotoRetryLater: Task<Void, Never>?

    /// Stop photos that didn't upload go again on their own, as nights do. Not for a night whose
    /// own save is still to come: that sends them. Asked before the wait is over, they go when it is.
    @MainActor
    private func retryStopPhotos() {
        guard retriesOnItsOwn else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = stopPhotosRetriedAt, now - last < stopPhotoRetryGap {
            guard stopPhotoRetryLater == nil else { return }
            let wait = last + stopPhotoRetryGap - now
            stopPhotoRetryLater = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                self?.stopPhotoRetryLater = nil
                // Only the signed-in account's photos are in the queue, and only they are sent.
                self?.retryStopPhotos()
            }
            return
        }
        stopPhotosRetriedAt = now
        StopPhotoUploads.shared.retryFailed(except: nightsNotYetSaved)
    }

    // MARK: Places in your rankings that didn't save

    /// The last write of your rankings didn't get through. `db` has the right order, so the whole
    /// of it is sent again (`resendRanks`) on reconnect, in the foreground, on Try again, and
    /// before your nights load again.
    private var ranksUnsent = false
    /// Goes up with every order sent, so only the newest one landing clears what is kept on disk.
    private var rankVersion = 0
    /// The newest order the server has taken.
    private var landedRankVersion = 0

    /// Keeps your rankings on disk as they stand, before a write of them is sent: closed or offline
    /// before it lands, the app puts them back and sends them on the next launch (`finishLoad`).
    /// Returns what `ranksLanded` and `rankFailureLine` need to tell this order from a newer one.
    private func keepRanks(ownerId: String?) -> Int {
        rankVersion += 1
        writeRanks(ownerId: ownerId)
        return rankVersion
    }

    private func writeRanks(ownerId: String?) {
        // Only your whole library: an order read from part of it would replace the real one.
        guard serverLibraryApplied, let store = outbox, let owner = ownerId, !owner.isEmpty else { return }
        store.saveRanks(UnsentRanks(ownerId: owner, db: db, savedAt: Date()))
    }

    /// An order reached the server. A newer one is still on its way if `version` isn't the last.
    /// Every write covers the whole order, so an earlier one that failed no longer matters: its line
    /// leaves the banner.
    @MainActor
    private func ranksLanded(_ version: Int, ownerId: String?) {
        ranksUnsent = false
        landedRankVersion = max(landedRankVersion, version)
        forgetRanks(version, ownerId: ownerId)
        clearRankLines()
    }

    private func forgetRanks(_ version: Int, ownerId: String?) {
        guard version == rankVersion, serverLibraryApplied, let owner = ownerId else { return }
        outbox?.removeRanks(ownerId: owner)
    }

    /// The banner line for a failed rank write, noting whether it is worth sending again. One the
    /// server refused isn't kept: the same order would be refused again.
    @MainActor
    private func rankFailureLine(_ error: Error, version: Int, ownerId: String?) -> String {
        if isStillSignedIn(as: ownerId) {
            ranksUnsent = sendFailureKind(error) == .passing
            if ranksUnsent { writeRanks(ownerId: ownerId) } else { forgetRanks(version, ownerId: ownerId) }
        }
        return saveFailureMessage(error, lead: Self.rankSaveLead)
    }

    /// Sends your rankings again as they stand, if the last write of them didn't get through.
    /// Whether it did is only known once the writes already queued have run: one sent just before
    /// the connection came back can still fail after this is called, and nothing else would send
    /// your rankings again or take their line off the banner.
    private func resendRanks() {
        let server = editNightServer
        let userId = SupabaseAPI.shared.userId
        rankWrites.enqueue { @MainActor in
            // Only from your whole library: places read from part of it would be wrong.
            guard self.ranksUnsent, self.serverLibraryApplied, isStillSignedIn(as: userId) else { return }
            self.ranksUnsent = false
            let version = self.rankVersion
            let current = self.db
            let waiting = self.nightsAwaitingInsert
            let waitingStops = Set(waiting.flatMap { current.evenings[$0]?.stopIds ?? [] })
            let (nightRows, stopRows) = self.rankRows(current, excludingNights: waiting,
                                                      excludingStops: waitingStops)
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                self.ranksLanded(version, ownerId: userId)
            } catch {
                _ = self.rankFailureLine(error, version: version, ownerId: userId)
            }
        }
    }

    /// Takes "Couldn't save your rankings." off the banner once they have saved. Other lines stay,
    /// with their Try again.
    @MainActor
    private func clearRankLines() {
        guard let message = syncMessage else { return }
        let lines = message.components(separatedBy: "\n")
        let rest = lines.filter { !$0.hasPrefix(Self.rankSaveLead) }
        guard rest.count < lines.count else { return }
        let retries = bannerRetriesNights
        syncMessage = rest.isEmpty ? nil : rest.joined(separator: "\n")
        if syncMessage != nil && retries { bannerRetriesNights = true }
    }

    // MARK: Edits the server doesn't have yet

    /// Banner lines about edits kept in the outbox, taken off once every edit has landed.
    private var editLines: Set<String> = []
    /// Nights whose edit says so on the banner if it fails again (after Try again).
    private var announceNextEditFailure: Set<String> = []

    /// The signed-in account's nights with an edit still to send.
    private var unsentEditNights: Set<String> {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId else { return [] }
        // One held for a conflict waits for the person, not for Try again.
        return Set(store.nights(for: owner).filter { $0.unsentEdits > 0 && !$0.isHeldForConflict }.map(\.id))
    }

    /// Keeps an edit of a night on the server before it is sent, so closing the app or losing the
    /// connection halfway doesn't lose it, and a load meanwhile doesn't put the old night back.
    /// Returns how many edits of the night are now unsent, this one included; 0 if none is kept.
    /// A night whose first save is still to land isn't: that save sends it as it stands.
    /// `base` is the night before this edit, to check the server against when it is sent later.
    private func keepEdit(_ id: String, ownerId: String?, removed: [String], base: NightEditSnapshot?) -> Int {
        guard let store = outbox, let owner = ownerId, !owner.isEmpty, isServerUUID(id),
              !nightsNotYetSaved.contains(id) else { return 0 }
        let current = db
        let record = OutboxNight.forEdit(nightId: id, in: current, ownerId: owner, now: Date())
        return store.update(id, ownerId: owner, creating: record) { n in
            n = n.refreshed(from: current)
            n.editFailed(removed: removed, base: base)
        }?.unsentEdits ?? 0
    }

    /// `count` edits of the night reached the server. Its record goes if nothing else is left.
    @MainActor
    private func editsLanded(_ id: String, ownerId: String?, count: Int) {
        guard count > 0, let store = outbox, let owner = ownerId else { return }
        let after = store.update(id, ownerId: owner) { $0.editsLanded(count) }
        if after?.isDone == true { store.remove(id, ownerId: owner) }
        clearEditLines()
    }

    /// An edit didn't reach the server: it stays kept and waits the backoff. `counted` is what
    /// `keepEdit` returned for it (0: not counted yet). Returns whether it is kept, so the banner
    /// only offers Try again when that will send it.
    @MainActor
    private func editFailed(_ id: String, ownerId: String?, removed: [String], counted: Int,
                            base: NightEditSnapshot?, reason: String, kind: SendFailureKind) -> Bool {
        guard let store = outbox, let owner = ownerId, !owner.isEmpty, isServerUUID(id) else { return false }
        let current = db
        // A night whose first save hasn't landed has a record already, or nothing to add to.
        let record = nightsNotYetSaved.contains(id)
            ? nil : OutboxNight.forEdit(nightId: id, in: current, ownerId: owner, now: Date())
        let random = Double.random(in: 0..<1)
        let tried = NightEditSnapshot(nightId: id, in: current)
        let kept = store.update(id, ownerId: owner, creating: record) { n in
            if counted == 0 || n.unsentEdits == 0 {
                n = n.refreshed(from: current)
                n.editFailed(removed: removed, base: base)
            }
            // It may have landed with only the reply lost: that version on the server is ours.
            if let tried { n.noteSentVersion(tried) }
            // The first save counts its own failures.
            if n.nightSaved { n.recordFailure(reason, at: Date(), kind: kind, random: random) }
        }
        guard kept != nil else { return false }
        scheduleNightRetry()
        return true
    }

    /// The "with" text of a night didn't save (`NameOnlyLinkWriter.person`, which only says so in
    /// words): the night is kept as an edit and sent again on its own.
    @MainActor
    private func keepPersonEdit(_ id: String, ownerId: String?, counted: Int = 0, base: NightEditSnapshot? = nil,
                                reason: String) {
        _ = editFailed(id, ownerId: ownerId, removed: [], counted: counted, base: base, reason: reason,
                       kind: .refused)
    }

    // MARK: Edits held for a change made on another device

    /// What a queued edit does next, after looking at the server.
    private enum QueuedEditCheck {
        /// Send it. The server's night, when it was read, so stops added elsewhere are kept.
        case send(NightEditSnapshot?)
        /// Held for the person to choose: nothing of the edit is sent.
        case held
        /// The server couldn't be read: not sent this time.
        case failed(Error)
    }

    /// Before an edit that waited is sent: has the night changed on another device since
    /// (`EditConflict`)? If it has, the edit is held on disk and the screen asks.
    @MainActor
    private func checkQueuedEdit(_ id: String, ownerId: String?, mine: NightEditSnapshot?,
                                 server: EditNightServer) async -> QueuedEditCheck {
        guard let store = outbox, let owner = ownerId, let night = store.night(id, ownerId: owner),
              night.unsentEdits > 0 else { return .send(nil) }
        if night.isHeldForConflict {
            refreshEditConflicts()
            return .held
        }
        guard night.editBase != nil, let mine, isServerUUID(id) else { return .send(nil) }
        let theirs: NightEditSnapshot?
        do {
            theirs = try await server.fetchEditedNight(nightId: id)
        } catch {
            return .failed(error)
        }
        // Signed out while reading: nothing goes.
        guard isStillSignedIn(as: owner) else { return .held }
        guard let theirs, let now = store.night(id, ownerId: owner) else { return .send(theirs) }
        guard now.queuedEditDecision(mine: mine, server: theirs) == .hold else {
            store.update(id, ownerId: owner) { $0.noteSentVersion(mine) }
            return .send(theirs)
        }
        store.update(id, ownerId: owner) { $0.holdForConflict(theirs) }
        refreshEditConflicts()
        clearEditLines()
        return .held
    }

    /// `ordered`, with the stops added elsewhere since kept in, so sending it doesn't delete them.
    private func keepingAddedStops(_ ordered: [SyncStop], server: NightEditSnapshot?,
                                   removed: Set<String>) -> [SyncStop] {
        guard let server else { return ordered }
        var byId: [String: SyncStop] = [:]
        for s in server.stops {
            byId[s.id] = SyncStop(id: s.id, name: s.name, category: Category(rawValue: s.category) ?? .other,
                                  subtype: s.subtype, area: s.area, highlight: s.highlight, bucket: nil,
                                  categoryRank: nil, timeMinutes: s.timeMinutes, latitude: nil, longitude: nil,
                                  leftMinutes: s.leftMinutes)
        }
        for s in ordered { byId[s.id.lowercased()] = s }
        var all = EditConflict.stopOrder(mine: ordered.map(\.id), server: server.stops.map(\.id), removed: removed)
            .compactMap { byId[$0.lowercased()] }
        // Only the night's last stop has an end.
        for i in all.indices.dropLast() { all[i].leftMinutes = nil }
        return all
    }

    private func isHeldForConflict(_ id: String) -> Bool {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId else { return false }
        return store.night(id, ownerId: owner)?.isHeldForConflict == true
    }

    /// Whether a new "with" text must wait for an earlier edit of the night: one held for a
    /// conflict, or one that failed and hasn't been checked against the server yet. `counted` is
    /// what `keepEdit` returned for this change (0: not counted).
    private func personWaits(_ id: String, counted: Int) -> Bool {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId,
              let night = store.night(id, ownerId: owner) else { return false }
        return night.isHeldForConflict
            || (night.nightSaved && night.lastError != nil && night.unsentEdits > min(counted, 1))
    }

    @MainActor
    private func refreshEditConflicts() {
        var held: [HeldNightEdit] = []
        if let store = outbox, let owner = SupabaseAPI.shared.userId {
            held = store.heldEdits(for: owner).map {
                HeldNightEdit(nightId: $0.id, title: db.evenings[$0.id]?.title ?? $0.evening.title)
            }
        }
        if held != editConflicts { editConflicts = held }
    }

    /// The person's answer to a held edit. Keep mine sends it; keep newer drops it and shows what
    /// the server has.
    @MainActor
    func resolveEditConflict(_ nightId: String, _ choice: EditConflictChoice) {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId,
              let theirs = store.night(nightId, ownerId: owner)?.editConflict else {
            refreshEditConflicts()
            return
        }
        switch choice {
        case .keepMine:
            store.update(nightId, ownerId: owner) { $0.resolveConflict(.keepMine) }
        case .keepNewer:
            var next = db
            theirs.apply(nightId: nightId, to: &next)
            db = next
            localEditCount += 1
            // What is left of the record (tags, photos) follows the version kept.
            let current = db
            let after = store.update(nightId, ownerId: owner) {
                $0.resolveConflict(.keepNewer)
                $0 = $0.refreshed(from: current)
            }
            if after?.isDone == true { store.remove(nightId, ownerId: owner) }
        }
        refreshEditConflicts()
        finishSavedNight(nightId, owner: owner)
        if choice == .keepNewer { reloadAfterServerAdd() }
    }

    /// Puts lines about a kept edit on the banner, with Try again.
    @MainActor
    private func reportKeptEdit(_ lines: [String]) {
        editLines.formUnion(lines)
        // Lines already up with Try again (a night that didn't save) stay above these.
        let earlier = bannerRetriesNights ? (syncMessage ?? "").components(separatedBy: "\n") : []
        report(earlier + lines, offerRetry: true)
    }

    @MainActor
    private func clearEditLines() {
        guard !editLines.isEmpty, unsentEditNights.isEmpty else { return }
        let lines = editLines
        editLines = []
        clearRetryLines { lines.contains($0) }
    }

    /// Sets the backoff timer for the earliest night still waiting (`OutboxNight.nextAttemptAt`):
    /// a failed first save, or a night on the server with writes left. One being sent right now
    /// is left out (its try sets its next wait when it ends).
    @MainActor
    private func scheduleNightRetry() {
        guard retriesOnItsOwn, let store = outbox, let owner = SupabaseAPI.shared.userId else { return }
        let waiting = Set(failedFirstSaves.map { $0.nightId.lowercased() })
        let finishing = finishingNights
        let next = store.nights(for: owner)
            .filter { night in
                let key = night.id.lowercased()
                return (waiting.contains(key) || (night.nightSaved && !finishing.contains(key))) && night.state == .waiting
            }
            .compactMap(\.nextAttemptAt).min()
        nightRetryTimer?.cancel()
        guard let next else { return }
        let wait = max(0, next.timeIntervalSinceNow)
        nightRetryTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.retryDueNights()
        }
    }

    /// Sends every add of a friend's stop kept for the signed-in account (`overlapAdds`).
    /// `announce` puts one that fails again on the banner with Try again.
    @MainActor
    func retryKeptStopAdds(announce: Bool) {
        guard let outbox = overlapAdds, let owner = SupabaseAPI.shared.userId else { return }
        let service = overlapService
        Task { await outbox.retryKept(ownerId: owner, service: service, announce: announce) }
    }

    /// An add whose every try failed: its line goes on the banner, with Try again.
    @MainActor
    func reportStopAddFailures(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        // Earlier adds' lines stay with the new ones: Try again sends them all. A banner that already
        // has Try again keeps every line ("saved only on this phone"); any other message makes way.
        let current = (syncMessage ?? "").components(separatedBy: "\n")
        let earlier = bannerRetriesNights ? current : current.filter { stopAddLines.contains($0) }
        stopAddLines.formUnion(lines)
        report(earlier + lines, offerRetry: true)
    }

    /// An add landed: once none has failed since, their lines leave the banner. One a retry sent
    /// (not its own screen) reloads your nights, as the screen's own add does.
    @MainActor
    private func stopAddLanded(fromRetry: Bool) {
        if fromRetry { reloadAfterServerAdd() }
        guard overlapAdds?.hasFailures != true, !stopAddLines.isEmpty else { return }
        let lines = stopAddLines
        stopAddLines = []
        clearRetryLines { lines.contains($0) }
    }

    /// The connection came back (`ConnectionWatch`): a failed launch load and every night whose
    /// first save failed are tried again.
    @MainActor
    func connectionCameBack() {
        retryLoadIfNeeded()
        retryUnsavedNightsQuietly()
        // A night deleted with no connection may still be on the server, in friends' feeds.
        let server = nightExitServer
        let userId = SupabaseAPI.shared.userId
        rankWrites.enqueue {
            guard isStillSignedIn(as: userId) else { return }
            await server.removeDeletedNightFiles()
        }
    }

    /// The list is emptied first and a night is back in it only once its try has failed, so two
    /// triggers close together (a tap and a reconnect) never send the same night twice at once.
    /// A night logged by another account stays on disk for that account.
    /// `only` picks, by the outbox's record, which nights go now; the rest stay in the list. A
    /// night with no record (no outbox) always goes.
    @MainActor
    private func resendFailedFirstSaves(announceFailure: Bool, only: ((OutboxNight) -> Bool)? = nil) {
        var saves = failedFirstSaves
        if let only, let store = outbox {
            let kept = Dictionary(store.nights(for: SupabaseAPI.shared.userId ?? "").map { ($0.id.lowercased(), $0) },
                                  uniquingKeysWith: { a, _ in a })
            let goes: (FirstSave) -> Bool = { save in kept[save.nightId.lowercased()].map(only) ?? true }
            saves = failedFirstSaves.filter(goes)
            failedFirstSaves = failedFirstSaves.filter { !goes($0) }
        } else {
            failedFirstSaves = []
        }
        for save in saves where isStillSignedIn(as: save.userId) {
            if let source = save.taggedFromNightId { RankedCopies.record(source: source, copy: save.nightId) }
            syncingNights.insert(save.nightId)
            sendFirstSave(save, announceFailure: announceFailure)
        }
    }

    /// Nights on their way again whose failure must show on the banner (`retryUnsavedNights`).
    private var announceNextFailure: Set<String> = []

    /// Takes the unsaved-night lines (and their Try again) off the banner once every night has
    /// landed. Other lines stay.
    @MainActor
    private func clearNightRetryLines() {
        // "saved only on this phone": the line about nights kept as drafts (`keptDraftsLine`).
        clearRetryLines {
            $0.hasPrefix(Self.nightSaveLead) || $0 == Self.peopleWaitLine || $0.contains("saved only on this phone")
        }
    }

    /// Takes these lines off a banner that has Try again. Other lines stay, and keep Try again
    /// while a night or a friend's stop still waits to be sent again.
    @MainActor
    private func clearRetryLines(where gone: (String) -> Bool) {
        guard bannerRetriesNights, let message = syncMessage else { return }
        let rest = message.components(separatedBy: "\n").filter { !gone($0) }
        syncMessage = rest.isEmpty ? nil : rest.joined(separator: "\n")
        // Setting `syncMessage` turned Try again off.
        let stillWaiting = !failedFirstSaves.isEmpty || !unsavedNights.isEmpty || overlapAdds?.hasFailures == true
            || !editLines.isEmpty
        if syncMessage != nil && stillWaiting { bannerRetriesNights = true }
    }

    // MARK: Nights on the server with writes still to send

    /// Nights on the server whose leftover writes are being sent right now (`finishSavedNight`),
    /// so two triggers close together never send them twice at once.
    private var finishingNights: Set<String> = []

    /// A new night reached the server but a friend tag, a stop or a night photo didn't. Its
    /// outbox record stays, marked `nightSaved`, holding the tags still to send (by stop id) and
    /// any photo still to upload, and waits the backoff (`OutboxRetryPolicy.savedNightLeftovers`,
    /// never a draft). A night with no record yet gets one from `db`. A record already marked
    /// keeps the tags it holds and adds these.
    @MainActor
    private func keepSavedNightLeftovers(_ id: String, owner: String, tags: [PendingNightTag], stopIds: [String],
                                         reason: String) {
        guard let store = outbox else { return }
        let left = outboxTags(tags, stopIds: stopIds)
        // A night saved on another day never goes as a new one: it may be deleted elsewhere since.
        let record = syncedNights.contains(id)
            ? OutboxNight(nightId: id, in: db, ownerId: owner, createdAt: Date())
            : OutboxNight.forEdit(nightId: id, in: db, ownerId: owner, now: Date())
        let random = Double.random(in: 0..<1)
        store.update(id, ownerId: owner, creating: record) { n in
            if n.nightSaved {
                n.addTags(left)
            } else {
                n.markNightSaved(tagsLeft: left)
            }
            n.recordFailure(reason, at: Date(), kind: .passing, random: random)
        }
        scheduleNightRetry()
    }

    /// Sends what is left of each of the signed-in account's nights that are on the server with
    /// writes still to send (`OutboxNight.nightSaved`) and that `only` picks.
    @MainActor
    private func finishSavedNights(only: (OutboxNight) -> Bool) {
        guard let store = outbox, let owner = SupabaseAPI.shared.userId else { return }
        for night in store.nights(for: owner) where night.nightSaved && only(night) {
            finishSavedNight(night.id, owner: owner)
        }
    }

    /// Sends what is left of a night already on the server: the same idempotent save as its first
    /// (`syncNight`), in the same queue, so it goes in order (the night, its tags, its stops, then
    /// tags on those stops) and lands on the same rows: the night and any stop already there
    /// answer 23505 and count as saved, a stop that didn't save before is saved now, and a stop
    /// tag goes only once its stop is on the server. Then any night photo still kept. Quiet: the
    /// banner said what didn't save the first time, so a try here never adds to it. Only while
    /// `owner` is signed in. Done, the record goes; not done, it keeps what is still left and
    /// waits the backoff.
    @MainActor
    private func finishSavedNight(_ id: String, owner: String) {
        let key = id.lowercased()
        guard let store = outbox, !finishingNights.contains(key), isStillSignedIn(as: owner) else { return }
        // The night as it stands isn't known until the server's library is in; that sends it.
        guard !isShowingSavedLibrary else { return }
        // A held edit with nothing else to send waits for the person.
        if let n = store.night(id, ownerId: owner), n.isHeldForConflict, n.tags.isEmpty, n.photos.isEmpty { return }
        finishingNights.insert(key)
        let server = editNightServer
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: owner), let kept = store.night(id, ownerId: owner), kept.nightSaved else {
                self.finishingNights.remove(key)
                return
            }
            // The night as it stands (the record follows every edit), with every stop it has.
            var d = self.db
            kept.insert(into: &d)
            guard let save = self.newNightSave(d, nightId: id) else {
                self.finishingNights.remove(key)
                return
            }
            NightTagQueue.shared.stage(pendingNightTags(kept), nightId: id)
            restageStopPhotos(kept, from: store)
            var failure: String? = nil
            var failureKind: SendFailureKind = .passing
            // Every edit so far is in `save`; one made from here on is counted on top.
            var editsSent = kept.unsentEdits
            // An edit that waited may be older than a change made elsewhere since.
            var held = false
            var unchecked = false
            var theirs: NightEditSnapshot? = nil
            if editsSent > 0 {
                switch await self.checkQueuedEdit(id, ownerId: owner, mine: NightEditSnapshot(nightId: id, in: d),
                                                  server: server) {
                case .send(let night):
                    theirs = night
                case .held:
                    held = true
                    editsSent = 0
                case .failed(let error):
                    unchecked = true
                    failure = saveFailureMessage(error, lead: Self.editSaveLead)
                    failureKind = sendFailureKind(error)
                }
            }
            do {
                // Held or unchecked, nothing that writes the night or its stops goes: only tags.
                if kept.goesAsEdit || kept.isOnlyUntags || held || unchecked {
                    // Never `syncNight`: a night deleted on another phone must not come back. Someone
                    // taken off goes below (`sendUntags`), which is all `isOnlyUntags` has. A friend
                    // linked to it goes first, so a refused edit can't hold the tag back.
                    let tags = NightTagQueue.shared.take(nightId: id)
                    if !tags.isEmpty {
                        let sent = await self.sendKeptTags(tags, id)
                        NightTagQueue.shared.keepLeft(sent.left, nightId: id)
                    }
                    if editsSent > 0 && !unchecked {
                        try await server.updateNight(id: id, title: save.title, person: save.person, date: save.date)
                    }
                } else {
                    _ = try await server.syncNight(
                        id: id, title: save.title, person: save.person, date: save.date,
                        score: save.score, bucket: save.bucket, rankIndex: save.rankIndex,
                        stops: save.stops, taggedFromNightId: kept.taggedFromNightId, onlyMe: save.onlyMe)
                    // Stops already there may be from before an edit. `saveEditedStops`, below, does
                    // this and more when one is counted.
                    if editsSent == 0 { try await server.refreshSavedStops(nightId: id, ordered: save.stops) }
                }
            } catch let e as AlreadyRankedCopyError {
                // Deleted elsewhere, and ranked again there: this one doesn't come back beside it.
                self.finishingNights.remove(key)
                if kept.photos.isEmpty {
                    self.dropSecondCopy(id, source: kept.taggedFromNightId, existing: e.copyId)
                } else {
                    self.keepSecondCopyUnlinked(id, source: kept.taggedFromNightId, existing: e.copyId, ownerId: owner)
                    self.finishSavedNight(id, owner: owner)
                }
                return
            } catch is RankingColumnsMissingError {
                // Saved; only the rank columns are missing on the server.
            } catch let e as NightSavedStopsFailedError {
                failure = e.localizedDescription
                failureKind = e.kind
            } catch {
                failure = plainMessage(error, fallback: "Try again.")
                failureKind = sendFailureKind(error)
            }
            if failure == nil && editsSent > 0 {
                // `syncNight` adds stops but never changes or removes one already there.
                do {
                    let removed = store.night(id, ownerId: owner)?.removedStopIds ?? kept.removedStopIds
                    try await server.saveEditedStops(
                        nightId: id, ordered: self.keepingAddedStops(save.stops, server: theirs, removed: removed),
                        removed: removed)
                    self.editsLanded(id, ownerId: owner, count: editsSent)
                } catch {
                    failure = saveFailureMessage(error, lead: Self.stopEditLead)
                    failureKind = sendFailureKind(error)
                }
            }
            // Tags still not on the server: left by a try that saved the night, or all of them
            // back in the queue if this try couldn't reach the night at all.
            let tagsLeft = NightTagQueue.shared.takeLeft(nightId: id) + NightTagQueue.shared.take(nightId: id)
            let sentStopIds = save.stops.map(\.id)
            let sentTags = Set(kept.tags)
            let failed = failure
            let kind = failureKind
            let editsTried = editsSent
            Task { @MainActor in
                guard isStillSignedIn(as: owner) else {
                    self.finishingNights.remove(key)
                    return
                }
                let photos = kept.nightPhotos.compactMap { p in store.photoData(p, ownerId: owner).map { (id: p.id, data: $0) } }
                let photoLines = await self.uploadKeptNightPhotos(photos, nightId: id, userId: owner)
                // Only with every stop on the server, and never around an edit held for the person.
                let peopleLines = failed == nil && !held
                    ? await self.sendStopPeople(id, owner: owner, order: sentStopIds) : []
                let untagLines = await self.sendUntags(id, owner: owner)
                guard isStillSignedIn(as: owner) else {
                    self.finishingNights.remove(key)
                    return
                }
                let stillLeft = self.withoutTakenOff(tagsLeft, nightId: id)
                // An edit made while this try ran, and not sent yet, keeps the record.
                let now = store.night(id, ownerId: owner)
                let isHeld = now?.isHeldForConflict == true
                let newerEdit = !isHeld && (now?.unsentEdits ?? 0) > 0
                var goAgain = false
                if failed == nil && stillLeft.isEmpty && photoLines.isEmpty && isHeld
                    && self.untagsWaiting(id, owner: owner).isEmpty {
                    store.update(id, ownerId: owner) { n in
                        n.tags.removeAll { sentTags.contains($0) }
                        n.resetForRetry()
                    }
                } else if failed == nil && stillLeft.isEmpty && photoLines.isEmpty && peopleLines.isEmpty && !newerEdit
                    && now?.stopPeople.isEmpty != false
                    && self.untagsWaiting(id, owner: owner).isEmpty {
                    store.remove(id, ownerId: owner)
                } else if failed == nil && stillLeft.isEmpty && photoLines.isEmpty && peopleLines.isEmpty {
                    store.update(id, ownerId: owner) { n in
                        let added = n.tags.filter { !sentTags.contains($0) }
                        if added.isEmpty { n.markOnlyEditsLeft() } else { n.markNightSaved(tagsLeft: added) }
                    }
                    goAgain = true
                } else {
                    let left = outboxTags(stillLeft, stopIds: sentStopIds)
                    let reason = failed ?? photoLines.first ?? peopleLines.first ?? untagLines.first ?? "Friend tags didn't save."
                    let random = Double.random(in: 0..<1)
                    let after = store.update(id, ownerId: owner) { n in
                        // Tags added while this try ran (who was there) stay.
                        let added = n.tags.filter { !sentTags.contains($0) }
                        n.tags = []
                        n.addTags(left + added)
                        n.recordFailure(reason, at: Date(), kind: kind, random: random)
                    }
                    if editsTried > 0, let after {
                        let line = "\(Self.editSaveLead) \(plainReason(reason))"
                        if after.goesAsEdit, after.refusals >= OutboxRetryPolicy.standard.maxAttempts {
                            // The server won't take this edit however often it is sent, and while it
                            // is kept it hides what the server has. It stops here, and says so.
                            store.remove(id, ownerId: owner)
                            self.clearEditLines()
                            self.report([line])
                        } else if self.announceNextEditFailure.remove(id) != nil {
                            self.reportKeptEdit([line])
                        }
                    }
                }
                self.finishingNights.remove(key)
                // Behind the newer edit's own write: if that lands, there is nothing left to send.
                if goAgain { self.finishSavedNight(id, owner: owner) }
                self.scheduleNightRetry()
            }
        }
    }

    /// Sends friend tags kept for a night saved long ago (`OutboxNight.goesAsEdit`). Tests swap it.
    var sendKeptTags: ([PendingNightTag], String) async -> NightTagSendResult = { tags, nightId in
        guard let uid = SupabaseAPI.shared.userId else { return NightTagSendResult(left: tags) }
        return await SupabaseAPI.shared.sendNightTags(tags, nightId: nightId, taggedBy: uid)
    }

    // MARK: A second copy of a friend's night

    /// You already have your own copy of the friend's night this one was ranked from
    /// (`AlreadyRankedCopyError`), and nothing here is only on this phone: this one goes, the banner
    /// says so, and your nights load again so the one you have is there.
    @MainActor
    private func dropSecondCopy(_ id: String, source: String?, existing: String) {
        syncingNights.remove(id)
        nightsToLink.remove(id)
        announceNextFailure.remove(id)
        _ = NightTagQueue.shared.take(nightId: id)
        _ = NightTagQueue.shared.takeLeft(nightId: id)
        forgetNight(id)
        if let source { RankedCopies.record(source: source, copy: existing) }
        report([AlreadyRankedCopyError(copyId: existing).localizedDescription])
        reloadAfterServerAdd()
    }

    /// The same, but it has photos the other copy doesn't: it stays, as a night of its own.
    @MainActor
    private func keepSecondCopyUnlinked(_ id: String, source: String?, existing: String, ownerId: String?) {
        if let owner = ownerId { outbox?.update(id, ownerId: owner) { $0.taggedFromNightId = nil } }
        if let source { RankedCopies.record(source: source, copy: existing) }
    }

    /// Uploads a new night's photos kept in the outbox (`id` is each photo's own id), so sending
    /// one again never stores it twice: its object is named by its id, and where it landed is
    /// noted before its row is added. Each photo leaves the record the moment it lands, not when
    /// the record goes: an app closed in between would upload it again. Returns a banner line
    /// for each photo that didn't upload (empty when all did).
    @MainActor
    private func uploadKeptNightPhotos(_ photos: [(id: String, data: Data)], nightId: String,
                                       userId: String?) async -> [String] {
        let store = outbox
        var lines: [String] = []
        for (i, photo) in photos.enumerated() {
            // The rest wait for this account: said, or the record holding them would be dropped as
            // finished.
            guard isStillSignedIn(as: userId) else {
                lines.append("Photos are waiting for you to sign in again.")
                break
            }
            let photoId = photo.id
            let known = userId.flatMap { owner in
                store?.night(nightId, ownerId: owner)?.photos.first { $0.id == photoId }?.uploadedURL
            }
            do {
                try await SupabaseAPI.shared.uploadKeptNightPhoto(photo.data, nightId: nightId, photoId: photoId,
                                                                  landedAt: known) { url in
                    guard let owner = userId else { return }
                    store?.update(nightId, ownerId: owner) { n in
                        if let j = n.photos.firstIndex(where: { $0.id == photoId }) { n.photos[j].uploadedURL = url }
                    }
                }
                if let owner = userId { store?.dropPhoto(photoId, nightId: nightId, ownerId: owner) }
            } catch {
                lines.append("Photo \(i + 1) didn't upload. \(plainMessage(error, fallback: "Try again."))")
            }
        }
        return lines
    }

    // MARK: Only me

    /// Who can see your nights, as the screens read it. Tests pass their own.
    var visibility = OwnNightVisibility.shared

    /// Where one of your nights stands, for the line that says who can see it. Nil for a night that isn't
    /// yours, or that has no id the server could know.
    @MainActor
    func nightStanding(_ id: String) -> NightStanding? {
        guard let night = db.evenings[id] else { return nil }
        switch visibility.mark(id) {
        case .switching: return .switching
        case .waiting: return .onlyMeWaiting
        case .onlyMe: return .onlyMe
        case .none:
            // Before the screens have been told.
            if let privacy = night.privacy { return privacy == .onlyMe ? .onlyMe : .onlyMeWaiting }
            return isServerUUID(id) ? .shared(saved: !nightsNotYetSaved.contains(id)) : nil
        }
    }

    /// Why this night can't be switched right now, or nil.
    @MainActor
    func onlyMeProblem(_ id: String, toOnlyMe on: Bool) -> String? {
        if syncingNights.contains(id) || finishingNights.contains(id.lowercased()) || visibility.isSwitching(id) {
            return OnlyMeCopy.stillSaving
        }
        // An earlier try may have landed as Only me: shared waits until the server is known to have it.
        if unsavedNights.contains(id) || nightsWaitingForLibrary.contains(id) { return on ? nil : OnlyMeCopy.shareOnceSaved }
        return isServerUUID(id) ? nil : OnlyMeCopy.notSaved
    }

    /// Switches one of your nights to Only me, or back to shared. Returns nil once the server has it
    /// that way, else the line to show. Until then the night is never shown as private, and a reply
    /// that never came counts as shared.
    ///
    /// A night still waiting to save has nothing to switch: it is asked for, and its save says so.
    @MainActor
    func setOnlyMe(_ id: String, _ on: Bool) async -> String? {
        if let problem = onlyMeProblem(id, toOnlyMe: on) { return problem }
        let owner = SupabaseAPI.shared.userId
        if unsavedNights.contains(id) || nightsWaitingForLibrary.contains(id) {
            if db.evenings[id]?.privacy == nil { setPrivacy(id, .onlyMePending, owner: owner) }
            return nil
        }
        let server = editNightServer
        visibility.beginSwitch(id)
        // A library that began loading before this must not put the old answer back.
        localEditCount += 1
        var line: String? = OnlyMeCopy.unchanged(toOnlyMe: on)
        // In the night's own queue, so a resend of it that is on its way can't land after this.
        await rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: owner) else { return }
            var isPrivate: Bool? = on
            do {
                try await server.setNightPrivate(nightId: id, on)
            } catch {
                // Refused, or only the reply was lost: the server says which.
                isPrivate = await server.nightIsPrivate(nightId: id)
                // A switch to shared that timed out can still land after that answer: "still private"
                // is then only a guess, and a guess is never shown as private.
                if !on, isPrivate == true, sendFailureKind(error) == .passing { isPrivate = nil }
            }
            guard isStillSignedIn(as: owner) else { return }
            self.setPrivacy(id, isPrivate == true ? .onlyMe : nil, owner: owner)
            // Nor one that began while it was out.
            self.localEditCount += 1
            if isPrivate == on {
                line = nil
            } else if isPrivate == nil {
                line = OnlyMeCopy.unsure(toOnlyMe: on)
            }
        }.value
        visibility.endSwitch(id)
        return line
    }

    /// Writes down who can see a night: here, in its outbox record, and for the screens.
    @MainActor
    private func setPrivacy(_ id: String, _ privacy: NightPrivacy?, owner: String?) {
        if db.evenings[id] != nil, db.evenings[id]?.privacy != privacy {
            db.evenings[id]?.privacy = privacy
            localEditCount += 1
        }
        refreshUnsent([id], ownerId: owner)
        visibility.follow(id, privacy)
    }

    /// Queues a new night's first save (see `commit`). `notes` are banner lines to show whether or
    /// not it works. A night that doesn't reach the server waits in `failedFirstSaves` (and on
    /// disk, in `outbox`); `announceFailure` false keeps that failure off the banner. Once
    /// it lands, with its photos, its record on disk goes.
    private func sendFirstSave(_ first: FirstSave, notes: [String] = [], announceFailure: Bool = true) {
        let addedId = first.nightId
        let userId = first.userId
        guard !wasDeleted(addedId) else { return dropDeletedSave(addedId) }
        nightsAwaitingInsert.insert(addedId)
        let server = editNightServer
        // The save waits its turn in the queue; if the account that logged the night has signed
        // out by then, nothing is sent (it would go under the next one).
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            // Deleted while this waited its turn: `atCommit` must not bring it back.
            guard !self.wasDeleted(addedId) else { return self.dropDeletedSave(addedId) }
            var messages = notes
            var nightSaved = false
            var failure: String? = nil
            var failureKind: SendFailureKind = .refused
            // A stop that didn't save with the night: it goes again with what is left.
            var stopsFailed: String? = nil
            // Your rankings, sent after it, that didn't save.
            var ranksFailed: (line: String, version: Int)? = nil
            // As the night stands now, after any re-rank queued ahead of this write.
            let save = self.newNightSave(self.db, nightId: addedId) ?? first.atCommit
            do {
                messages += try await server.syncNight(
                    id: addedId, title: save.title, person: save.person, date: save.date,
                    score: save.score, bucket: save.bucket, rankIndex: save.rankIndex,
                    stops: save.stops, taggedFromNightId: first.taggedFromNightId, onlyMe: save.onlyMe)
                nightSaved = true
                if first.resumed {
                    // An earlier try may have left stops there, as they were then.
                    do {
                        try await server.refreshSavedStops(nightId: addedId, ordered: save.stops)
                    } catch {
                        // Goes again with what is left of the night (`finishSavedNight`).
                        let line = saveFailureMessage(error, lead: AppModel.stopEditLead)
                        stopsFailed = line
                        messages.append(line)
                    }
                }
            } catch let e as AlreadyRankedCopyError {
                self.nightsAwaitingInsert.remove(addedId)
                guard isStillSignedIn(as: userId) else { return }
                if first.photoData.isEmpty {
                    self.dropSecondCopy(addedId, source: first.taggedFromNightId, existing: e.copyId)
                } else {
                    self.keepSecondCopyUnlinked(addedId, source: first.taggedFromNightId, existing: e.copyId, ownerId: userId)
                    var own = first
                    own.taggedFromNightId = nil
                    self.sendFirstSave(own, notes: notes, announceFailure: announceFailure)
                }
                return
            } catch let e as RankingColumnsMissingError {
                nightSaved = true
                messages.append(e.localizedDescription)
            } catch let e as NightSavedStopsFailedError {
                nightSaved = true
                stopsFailed = e.localizedDescription
                messages.append(e.localizedDescription)
            } catch {
                let line = saveFailureMessage(error, lead: AppModel.nightSaveLead)
                failure = line
                failureKind = sendFailureKind(error)
                messages.append(line)
            }
            self.nightsAwaitingInsert.remove(addedId)
            // Saved with Only me on: only now is a night that asked for it late private.
            if nightSaved, isStillSignedIn(as: userId) {
                if save.onlyMe {
                    self.setPrivacy(addedId, .onlyMe, owner: userId)
                } else {
                    self.visibility.follow(addedId, nil)
                }
            }
            // Neighbors' scores shift too. Without the rank columns this still
            // updates `score` (the rank fields are dropped on retry). Built from `db` now,
            // leaving out new nights still waiting for their own insert.
            if nightSaved, isStillSignedIn(as: userId) {
                let version = self.keepRanks(ownerId: userId)
                let current = self.db
                let waiting = self.nightsAwaitingInsert
                let waitingStops = Set(waiting.flatMap { current.evenings[$0]?.stopIds ?? [] })
                let (nightRows, stopRows) = self.rankRows(current, excludingNights: waiting,
                                                          excludingStops: waitingStops)
                do {
                    try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                    self.ranksLanded(version, ownerId: userId)
                } catch {
                    let line = self.rankFailureLine(error, version: version, ownerId: userId)
                    ranksFailed = (line, version)
                    messages.append(line)
                }
            }
            let sentStopIds = save.stops.map(\.id)
            // The rest doesn't touch ranks, so later rank writes needn't wait for it.
            let saved = nightSaved
            let soFar = messages
            let failed = failure
            let kind = failureKind
            let stopsLeft = stopsFailed
            let ranksLeft = ranksFailed
            Task { @MainActor in
                guard isStillSignedIn(as: userId) else { return }
                var messages = soFar
                var photosLeft = false
                if saved && !first.photoData.isEmpty {
                    let photos = first.photoData.enumerated().map { i, data in
                        (id: i < first.photoIds.count ? first.photoIds[i] : UUID().uuidString.lowercased(), data: data)
                    }
                    let lines = await self.uploadKeptNightPhotos(photos, nightId: addedId, userId: userId)
                    // Logged out meanwhile: the record keeps what's left, and the banner isn't theirs.
                    guard isStillSignedIn(as: userId) else { return }
                    photosLeft = !lines.isEmpty
                    messages += lines
                }
                self.syncingNights.remove(addedId)
                let announce = self.announceNextFailure.remove(addedId) != nil || announceFailure
                guard saved else {
                    self.unsavedNights.insert(addedId)
                    var again = first
                    again.resumed = true
                    self.failedFirstSaves.append(again)
                    // A copy that never saved can't be compared until it is sent again: without
                    // this the feed card would say "Compare your ranks" for a night not there.
                    // Overlapping nights: it stays in `nightsToLink`, so the try that saves it links it.
                    if let source = first.taggedFromNightId {
                        RankedCopies.forget(source: source, copy: addedId)
                    }
                    // The record on disk follows edits made since it was kept, keeps the night's
                    // stop photos (log out empties their queue), and counts the failure for the
                    // backoff. Refused too often in a row and it is kept as a draft, sent only on
                    // Try again; being offline never does that (`sendFailureKind`).
                    self.refreshUnsent(self.nightsNotYetSaved.union([addedId]), ownerId: userId)
                    var becameDraft = false
                    if let store = self.outbox, let owner = userId {
                        keepStopPhotos(in: store, ownerId: owner)
                        let kept = store.update(addedId, ownerId: owner) {
                            $0.recordFailure(failed ?? AppModel.nightSaveLead, at: Date(), kind: kind,
                                             random: Double.random(in: 0..<1))
                        }
                        becameDraft = kept?.state == .draft
                    }
                    self.scheduleNightRetry()
                    if becameDraft && !announce {
                        self.report([Self.keptDraftsLine(1)], offerRetry: true)
                        return
                    }
                    guard announce else { return }
                    // Who was there stays in `afterSync` and goes with Try again.
                    let stopPeople = userId.flatMap { self.outbox?.night(addedId, ownerId: $0)?.stopPeople } ?? []
                    if self.afterSync[addedId]?.isEmpty == false || !stopPeople.isEmpty {
                        messages.append(Self.peopleWaitLine)
                    }
                    self.report(messages, offerRetry: true)
                    return
                }
                self.syncedNights.insert(addedId)
                // The night is on Lore's server: what the person said its stops were, when
                // Deepvision asked, goes to the crowd data (behind
                // `LaunchFlags.deepvisionFeedback`, on). Never waited on, and it can't fail the save.
                // Nothing about an Only me night goes to it (docs/privacy-policy.md).
                if save.onlyMe {
                    DeepvisionFeedbackOutbox.shared.discard(nightDate: save.date)
                } else {
                    DeepvisionFeedbackOutbox.shared.nightSaved(
                        date: save.date, venues: PrivatePlace.publicNames(save.stops.map { ($0.name, $0.subtype) }))
                }
                // Saved by a second try: its stop photos failed with the first, so send them now.
                if self.unsavedNights.remove(addedId) != nil { StopPhotoUploads.shared.retry(nightId: addedId) }
                // Someone taken off meanwhile leaves it to `sendUntags` below, once their tag is in.
                self.finishingNights.insert(addedId.lowercased())
                for job in self.afterSync.removeValue(forKey: addedId) ?? [] { messages += await job() }
                // A stop that didn't save has nowhere to put them yet: they go with what is left.
                let peopleLines = stopsLeft == nil
                    ? await self.sendStopPeople(addedId, owner: userId, order: sentStopIds) : []
                messages += peopleLines
                messages += await self.sendUntags(addedId, owner: userId)
                self.finishingNights.remove(addedId.lowercased())
                guard isStillSignedIn(as: userId) else { return }
                // Friend tags that didn't land though the night did (a failed tag write, in the
                // save or in who was there just now, or a stop not on the server yet): they move
                // into the night's outbox record, which sends them again with the backoff. A
                // night that didn't save keeps its tags in the queue for its own next try.
                let tagsLeft = self.withoutTakenOff(NightTagQueue.shared.takeLeft(nightId: addedId), nightId: addedId)
                if let owner = userId {
                    let editLeft = (self.outbox?.night(addedId, ownerId: owner)?.unsentEdits ?? 0) > 0
                    let untagsLeft = !self.untagsWaiting(addedId, owner: owner).isEmpty
                    let peopleLeft = !peopleLines.isEmpty
                    if tagsLeft.isEmpty && stopsLeft == nil && !photosLeft && !editLeft && !untagsLeft && !peopleLeft {
                        // On the server with everything: nothing left to keep on the phone.
                        self.outbox?.remove(addedId, ownerId: owner)
                    } else if tagsLeft.isEmpty && stopsLeft == nil && !photosLeft && !peopleLeft {
                        // Everything but an edit made while it was being saved: that goes now.
                        self.outbox?.update(addedId, ownerId: owner) { $0.markOnlyEditsLeft() }
                        self.finishSavedNight(addedId, owner: owner)
                    } else {
                        // A tag, stop or photo didn't land: the record stays, holding what is left,
                        // and is sent again with the backoff (`finishSavedNight`). The banner
                        // already says what didn't save; the tries after this are quiet.
                        self.keepSavedNightLeftovers(addedId, owner: owner, tags: tagsLeft, stopIds: sentStopIds,
                                                     reason: stopsLeft ?? peopleLines.first
                                                        ?? (photosLeft ? "A photo didn't upload." : "Friend tags didn't save."))
                    }
                }
                if self.failedFirstSaves.isEmpty && self.unsavedNights.isEmpty { self.clearNightRetryLines() }
                // Overlapping nights (flag on only): link its stops with friends' at the same
                // place and time, and show "You and Sam were both at …".
                if self.nightsToLink.remove(addedId) != nil, !save.onlyMe {
                    await self.linkAndCelebrate(nightId: addedId)
                }
                // Sent again on a reconnect, your rankings may have saved while the rest went out.
                if let ranksLeft, self.landedRankVersion >= ranksLeft.version {
                    messages.removeAll { $0 == ranksLeft.line }
                }
                self.report(messages)
            }
        }
    }

    /// Saves a finished re-rank. Only the rank fields (night order and buckets, each
    /// category's order, and stop buckets) are taken from `ranked`; scores recompute from
    /// them. The server gets the same rows as any other save, through `syncRankPositions`.
    /// `target` is what was re-ranked: all that is taken if the library landed since `ranked` was copied.
    func applyRerank(_ ranked: AppDatabase, target: RerankTarget? = nil) {
        guard !refuseWhileSaved() else { return }
        var ranked = ranked
        if let target, ranked.libraryStamp != db.libraryStamp {
            switch target {
            case .night(let id): ranked = SavedCopyRanks.moving(nights: [id], from: ranked, to: db)
            case .stop(let id): ranked = SavedCopyRanks.moving(stops: [id], from: ranked, to: db)
            }
        }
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
        refreshUnsent(nightsNotYetSaved, ownerId: userId)
        let version = keepRanks(ownerId: userId)
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            var messages: [String] = []
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                self.ranksLanded(version, ownerId: userId)
            } catch {
                messages.append(self.rankFailureLine(error, version: version, ownerId: userId))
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
    ///
    /// `opened`: the stops Edit Night opened with. Only one of those that is no longer in `stops` was
    /// removed. A stop on the night that is in neither arrived while the sheet was open (a sync,
    /// another phone), and stays. Nil: `stops` is the whole night.
    @discardableResult
    func updateNight(eveningId: String, title: String, person: String, date: String,
                     stops: [StopDraft], opened: [String]? = nil) -> [String] {
        guard !refuseWhileSaved() else { return [] }
        let base = NightEditSnapshot(nightId: eveningId, in: db)
        var next = db
        let previousStopIds = next.evenings[eveningId]?.stopIds ?? []
        var stops = stops
        if let opened {
            let seen = Set(opened).union(stops.map(\.tmpId))
            stops += StopDraft.saved(previousStopIds.compactMap { next.items[$0] }, highlights: next.highlights)
                .filter { !seen.contains($0.tmpId) }
        }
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

        // New stops (not in the database) are held back until they are ranked. One that comes last only
        // takes the night's end over then (`saveRankedNewStop`): it may still be removed.
        let onNight = ordered.filter { next.items[$0.tmpId] != nil }
        for s in ordered where next.items[s.tmpId] != nil {
            if s.highlight { next.highlights.insert(s.tmpId) }
            else { next.highlights.remove(s.tmpId) }
            next.items[s.tmpId]?.timeMinutes = s.savedTime
            next.items[s.tmpId]?.leftMinutes = onNight.leftToSave(s.tmpId)
            next.items[s.tmpId]?.name = s.name
            moveStop(s.tmpId, to: s.category, in: &next)
            if s.placeChanged {
                let spot = PrivatePlace.coordinates(subtype: s.subtype, latitude: s.latitude, longitude: s.longitude)
                next.items[s.tmpId]?.latitude = spot.latitude
                next.items[s.tmpId]?.longitude = spot.longitude
            }
            next.items[s.tmpId]?.subtype = s.subtype
            next.items[s.tmpId]?.area = s.area
            next.items[s.tmpId]?.price = s.price
        }

        next.evenings[eveningId]?.stopIds = ordered.map { $0.tmpId }.filter { next.items[$0] != nil }

        db = next
        localEditCount += 1

        // Every stop stays in this list, including ones that only exist on this phone and the
        // held-back new ones, so a real stop keeps the sort_order of its place on the timeline.
        // A new stop has no bucket here, and `saveEditedStops` only inserts one without it when it
        // is on the night already (`savesUnranked`).
        let serverStops: [SyncStop] = ordered.map { s in
            let v = next.items[s.tmpId]
            let category = v?.category ?? s.category
            let bucket = v?.bucket
            let rank = bucket == nil ? nil : next.catRanks[category]?.firstIndex(of: s.tmpId)
            return SyncStop(id: s.tmpId, name: v?.name ?? s.name, category: category,
                            subtype: v?.subtype ?? s.subtype, area: v?.area ?? s.area,
                            highlight: next.highlights.contains(s.tmpId),
                            bucket: bucket, categoryRank: rank,
                            timeMinutes: v == nil ? s.savedTime : v?.timeMinutes,
                            latitude: v?.latitude ?? s.latitude, longitude: v?.longitude ?? s.longitude,
                            savesUnranked: v != nil && bucket == nil,
                            leftMinutes: onNight.leftToSave(s.tmpId))
        }
        let (nightRows, stopRows) = rankRows(next)
        let server = editNightServer
        let userId = SupabaseAPI.shared.userId
        refreshUnsent(nightsNotYetSaved, ownerId: userId)
        let removed = Array(oldIds.subtracting(newIds))
        // On disk first, as a new night is: the edit is sent again if it fails or the app is closed.
        let kept = keepEdit(eveningId, ownerId: userId, removed: removed, base: base)
        let mine = NightEditSnapshot(nightId: eveningId, in: next)
        let version = keepRanks(ownerId: userId)
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            // Made while the night was being saved for the first time: that save is over, and took the
            // night's record with it. Kept now, or closing Lore before this is sent lost the edit.
            let kept = kept > 0 ? kept : self.keepEdit(eveningId, ownerId: userId, removed: removed, base: base)
            var messages: [String] = []
            var editError: Error? = nil
            var held = false
            var ordered = serverStops
            // An earlier edit of this night didn't get through (or is held): look at the server
            // before writing over it.
            let record = userId.flatMap { self.outbox?.night(eveningId, ownerId: $0) }
            if let record, record.isHeldForConflict || record.lastError != nil {
                switch await self.checkQueuedEdit(eveningId, ownerId: userId, mine: mine, server: server) {
                case .send(let theirs):
                    let gone = userId.flatMap { self.outbox?.night(eveningId, ownerId: $0)?.removedStopIds }
                    ordered = self.keepingAddedStops(serverStops, server: theirs, removed: gone ?? [])
                case .held:
                    held = true
                case .failed(let error):
                    editError = error
                    messages.append(saveFailureMessage(error, lead: AppModel.editSaveLead))
                }
            } else if let userId, let mine {
                self.outbox?.update(eveningId, ownerId: userId) { $0.noteSentVersion(mine) }
            }
            if !held && editError == nil {
                do {
                    try await server.updateNight(id: eveningId, title: title, person: person, date: date)
                } catch {
                    editError = error
                    messages.append(saveFailureMessage(error, lead: AppModel.editSaveLead))
                }
                if isServerUUID(eveningId) {
                    do {
                        // This edit's removals, and those of earlier edits that didn't get through.
                        let gone = userId.flatMap { self.outbox?.night(eveningId, ownerId: $0)?.removedStopIds }
                        try await server.saveEditedStops(nightId: eveningId, ordered: ordered,
                                                         removed: (gone ?? []).union(removed))
                    } catch {
                        editError = editError ?? error
                        messages.append(saveFailureMessage(error, lead: AppModel.stopEditLead))
                    }
                }
            }
            var retries = false
            if let editError {
                retries = self.editFailed(eveningId, ownerId: userId, removed: removed, counted: kept,
                                          base: base, reason: messages.first ?? AppModel.editSaveLead,
                                          kind: sendFailureKind(editError))
            } else if !held {
                self.editsLanded(eveningId, ownerId: userId, count: kept)
            }
            if retries {
                self.reportKeptEdit(messages)
                messages = []
            }
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                self.ranksLanded(version, ownerId: userId)
            } catch {
                messages.append(self.rankFailureLine(error, version: version, ownerId: userId))
            }
            self.report(messages)
        }
        return ordered.map { $0.tmpId }
    }

    /// Deletes one of your nights for good. Returns nil once it is gone, or the line to show.
    /// Unlike the edits above, the night leaves the phone only after the server has deleted it: a
    /// night that looks deleted but is still in friends' feeds would be worse than a short wait.
    /// A night whose first save failed goes from the phone either way. The server is still asked,
    /// because a save can land and only its reply get lost.
    @MainActor
    func deleteNight(_ id: String) async -> String? {
        // A photo that lands in Storage after its night is gone would be left behind.
        guard !syncingNights.contains(id), !finishingNights.contains(id.lowercased()),
              !StopPhotoUploads.shared.isBusy(id) else {
            return "This night is still saving. Give it a moment, then try again."
        }
        let waits = nightsWaitingForLibrary.contains(id)
        if isShowingSavedLibrary, !waits { return OfflineCopy.editingWaits }
        let onServer = isServerUUID(id)
        let neverSaved = unsavedNights.contains(id) || waits
        let server = nightExitServer
        let userId = SupabaseAPI.shared.userId
        var failure: String? = nil
        // Behind the writes already queued, so an earlier edit doesn't land on a deleted night.
        await rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else {
                failure = "Couldn't delete this night. Try again."
                return
            }
            if onServer {
                do {
                    try await server.deleteNight(id: id)
                } catch {
                    if !neverSaved {
                        failure = nightExitFailureMessage(error, .delete)
                        return
                    }
                    // Its save may have landed with only the reply lost. It goes from the phone now,
                    // so nothing else would ever take it off the server: asked again later.
                    if sendFailureKind(error) == .passing { server.deleteNightLater(id: id) }
                }
                guard isStillSignedIn(as: userId) else { return }
            }
            self.forgetNight(id)
        }.value
        // The kept library has no places to send.
        guard failure == nil, onServer, !isShowingSavedLibrary, isStillSignedIn(as: userId) else { return failure }

        // The nights and stops below it move up one. Then the files, which can take a while.
        let rankServer = editNightServer
        let version = keepRanks(ownerId: userId)
        rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            let current = self.db
            let waiting = self.nightsAwaitingInsert
            let waitingStops = Set(waiting.flatMap { current.evenings[$0]?.stopIds ?? [] })
            let (nightRows, stopRows) = self.rankRows(current, excludingNights: waiting,
                                                      excludingStops: waitingStops)
            do {
                try await rankServer.syncRankPositions(nights: nightRows, stops: stopRows)
                self.ranksLanded(version, ownerId: userId)
            } catch {
                self.report([self.rankFailureLine(error, version: version, ownerId: userId)])
            }
        }
        rankWrites.enqueue {
            guard isStillSignedIn(as: userId) else { return }
            await server.removeDeletedNightFiles()
        }
        return nil
    }

    /// Nights deleted since Lore opened: a list read from the server before that still has them.
    private(set) var deletedNights: Set<String> = []

    private func wasDeleted(_ id: String) -> Bool { deletedNights.contains(id.lowercased()) }

    /// The first save of a night deleted meanwhile: nothing is sent, and nothing waits for it.
    private func dropDeletedSave(_ id: String) {
        nightsAwaitingInsert.remove(id)
        syncingNights.remove(id)
        unsavedNights.remove(id)
        nightsToLink.remove(id)
        announceNextFailure.remove(id)
        failedFirstSaves.removeAll { $0.nightId == id }
        afterSync[id] = nil
        _ = NightTagQueue.shared.take(nightId: id)
    }

    /// Drops a deleted night from everything this phone keeps about it.
    @MainActor
    private func forgetNight(_ id: String) {
        deletedNights.insert(id.lowercased())
        db = removingNight(id, from: db)
        localEditCount += 1
        unsavedNights.remove(id)
        nightsWaitingForLibrary.remove(id)
        syncedNights.remove(id)
        // A night whose first save failed is sent again on its own (reconnect, foreground, the
        // next launch): once deleted, nothing may bring it back.
        failedFirstSaves.removeAll { $0.nightId == id }
        afterSync[id] = nil
        if let owner = SupabaseAPI.shared.userId {
            outbox?.remove(id, ownerId: owner)
            // The waiting nights under it moved up one.
            refreshUnsent(nightsNotYetSaved.subtracting([id]), ownerId: owner)
        }
        refreshEditConflicts()
        if failedFirstSaves.isEmpty && unsavedNights.isEmpty { clearNightRetryLines() }
        if justAdded == id { justAdded = nil }
        if loggedNightToShow == id { loggedNightToShow = nil }
        StopPhotoUploads.shared.discard(nightId: id)
        if let source = RankedCopies.source(of: id) { RankedCopies.forget(source: source, copy: id) }
        hallOfFame.forget(nightId: id)
        OfflineCopies.drop(night: id)
    }

    /// Where a deleted night's Hall of Fame mark is dropped. Tests swap it.
    var hallOfFame = HallOfFameStore.shared

    /// Adds a stop Edit Night held back at Save, now that it is ranked. `next` is the database
    /// with the stop in it and ranked, and `params` the save-together call, both from
    /// `EditNightNewStops.finishRanking`. The stop reaches the server in that one call, stop and
    /// rank together, after any earlier Edit Night writes; then the other stops' shifted places
    /// follow, as for any rank. Once saved, a matching Want to Try row is marked done. If the call
    /// fails, the banner says so, nothing unranked is left on the server, and the stop is kept to go
    /// again with its night (`editFailed`). The returned task finishes when the server writes are done.
    @discardableResult
    func saveRankedNewStop(_ next: AppDatabase, params: AddStopWithRankParams) -> Task<Void, Never> {
        guard !refuseWhileSaved() else { return Task {} }
        let base = NightEditSnapshot(nightId: params.nightId, in: db)
        // `next` was copied when the stop was added: a night switched since stays switched.
        var next = next
        next.keepPrivacy(from: db)
        // The night goes on to the new stop, so it no longer ends where it did.
        let ended = Self.oldEnds(on: params.nightId, in: next)
        for id in ended { next.items[id]?.leftMinutes = nil }
        db = next
        localEditCount += 1
        let userId = SupabaseAPI.shared.userId
        // A night still on its way for the first time goes as it is now, with this stop: closing Lore
        // before it was saved lost the stop.
        refreshUnsent(nightsNotYetSaved, ownerId: userId)
        let (nightRows, stopRows) = rankRows(next, excludingStops: [params.stopId ?? ""])
        let server = editNightServer
        let kept = keepEdit(params.nightId, ownerId: userId, removed: [], base: base)
        let mine = NightEditSnapshot(nightId: params.nightId, in: next)
        let version = keepRanks(ownerId: userId)
        return rankWrites.enqueue { @MainActor in
            guard isStillSignedIn(as: userId) else { return }
            // As in `updateNight`: the first save took the night's record with it.
            let kept = kept > 0 ? kept : self.keepEdit(params.nightId, ownerId: userId, removed: [], base: base)
            var messages: [String] = []
            var held = false
            var checkError: Error? = nil
            let record = userId.flatMap { self.outbox?.night(params.nightId, ownerId: $0) }
            if let record, record.isHeldForConflict || record.lastError != nil {
                switch await self.checkQueuedEdit(params.nightId, ownerId: userId, mine: mine, server: server) {
                case .send: break
                // The stop is kept with the night, and goes if the person keeps their edit.
                case .held: held = true
                case .failed(let error): checkError = error
                }
            } else if let userId, let mine {
                self.outbox?.update(params.nightId, ownerId: userId) { $0.noteSentVersion(mine) }
            }
            if isServerUUID(params.nightId) && !held {
                do {
                    if let checkError { throw checkError }
                    do {
                        try await server.saveRankedNewStop(params)
                    } catch let error where isStopAlreadySaved(error) {
                        // Its id was made on this phone: an earlier try saved it and only its reply was lost.
                    }
                    for id in ended { try await server.clearStopEnd(stopId: id, nightId: params.nightId) }
                } catch {
                    let line = saveFailureMessage(error, lead: AppModel.stopEditLead)
                    // The places it moved weren't sent either: they go with the next resend.
                    self.ranksUnsent = true
                    // Kept with the night, stop and rank together, and sent again with it.
                    if self.editFailed(params.nightId, ownerId: userId, removed: [], counted: kept,
                                       base: base, reason: line, kind: sendFailureKind(error)) {
                        self.reportKeptEdit([line])
                    } else {
                        self.report([line])
                    }
                    return
                }
                // This one only: an earlier edit of the night that failed is still to send.
                self.editsLanded(params.nightId, ownerId: userId, count: min(kept, 1))
                // Logging a place ticks it off Want to Try, as Save did when it inserted new stops.
                do {
                    try await server.markWantToTryDone(matching: [(name: params.name, placeId: nil)])
                } catch { /* best effort */ }
            }
            do {
                try await server.syncRankPositions(nights: nightRows, stops: stopRows)
                self.ranksLanded(version, ownerId: userId)
            } catch {
                messages.append(self.rankFailureLine(error, version: version, ownerId: userId))
            }
            self.report(messages)
        }
    }

    /// The stops with an end that aren't where the night ends.
    private static func oldEnds(on nightId: String, in db: AppDatabase) -> [String] {
        let stops = (db.evenings[nightId]?.stopIds ?? []).compactMap { db.items[$0] }
        let last = StopDraft.saved(stops, highlights: []).lastStopId
        return stops.filter { $0.leftMinutes != nil && $0.id != last }.map(\.id)
    }

    // MARK: "I was there" on a shared route

    /// How saving a stop from "I was there" ended.
    enum AddedStopOutcome: Equatable {
        case saved
        /// Not sent yet: kept on the phone with its night, and sent again, like any edit.
        case kept
        /// It couldn't be saved, and is off the night again.
        case refused
        /// Taken off before it was sent.
        case gone
    }

    @MainActor
    private final class AddedStopResult {
        var outcome: AddedStopOutcome = .kept
    }

    /// Puts a stop on one of your nights with no rank, and saves it as an Edit Night save does
    /// (`saveEditedStops`, in the same queue, kept on disk until it lands). The night has it when
    /// this returns; the task ends with how the save went. Your rankings, and everyone else's
    /// nights, aren't written. Nil, with nothing changed, when it couldn't be saved at all.
    @MainActor
    func addUnrankedStop(_ stop: UnsavedStop, to nightId: String) -> Task<AddedStopOutcome, Never>? {
        guard !isShowingSavedLibrary, isServerUUID(nightId), let userId = SupabaseAPI.shared.userId,
              let next = RouteWereYouThere.adding(stop, to: nightId, in: db) else { return nil }
        let base = NightEditSnapshot(nightId: nightId, in: db)
        db = next
        localEditCount += 1
        refreshUnsent(nightsNotYetSaved, ownerId: userId)
        let kept = keepEdit(nightId, ownerId: userId, removed: [], base: base)
        let result = AddedStopResult()
        let write = rankWrites.enqueue { @MainActor in
            result.outcome = await self.sendUnrankedStop(stop.id, nightId: nightId, base: base, kept: kept,
                                                         userId: userId)
        }
        return Task { @MainActor in
            await write.value
            return result.outcome
        }
    }

    @MainActor
    private func sendUnrankedStop(_ stopId: String, nightId: String, base: NightEditSnapshot?, kept: Int,
                                  userId: String) async -> AddedStopOutcome {
        // Signed out meanwhile: it stays on disk for this account.
        guard isStillSignedIn(as: userId) else { return .kept }
        guard db.items[stopId] != nil, let night = newNightSave(db, nightId: nightId) else {
            editsLanded(nightId, ownerId: userId, count: min(kept, 1))
            return .gone
        }
        let server = editNightServer
        let mine = NightEditSnapshot(nightId: nightId, in: db)
        var ordered = night.stops
        do {
            // As `updateNight`: after an edit that didn't get through, look before writing over it.
            let record = outbox?.night(nightId, ownerId: userId)
            if let record, record.isHeldForConflict || record.lastError != nil {
                switch await checkQueuedEdit(nightId, ownerId: userId, mine: mine, server: server) {
                case .send(let theirs):
                    let gone = outbox?.night(nightId, ownerId: userId)?.removedStopIds ?? []
                    ordered = keepingAddedStops(ordered, server: theirs, removed: gone)
                // The person chooses, and the stop goes with their edit.
                case .held: return .kept
                case .failed(let error): throw error
                }
            } else if let mine {
                outbox?.update(nightId, ownerId: userId) { $0.noteSentVersion(mine) }
            }
            try await server.saveEditedStops(nightId: nightId, ordered: ordered,
                                             removed: outbox?.night(nightId, ownerId: userId)?.removedStopIds ?? [])
        } catch {
            guard isStillSignedIn(as: userId) else { return .kept }
            let kind = sendFailureKind(error)
            let line = saveFailureMessage(error, lead: AppModel.stopEditLead)
            // Ranked while it was on its way: it is more than a tap now, so it isn't thrown away.
            let ranked = db.items[stopId]?.bucket != nil
            if kind == .passing || ranked,
               editFailed(nightId, ownerId: userId, removed: [], counted: kept, base: base, reason: line, kind: kind) {
                reportKeptEdit([line])
                return .kept
            }
            guard db.items[stopId] != nil else { return .gone }
            db = RouteWereYouThere.removing(stopId, from: nightId, in: db)
            localEditCount += 1
            // Nothing of it is left to send. An earlier edit still waiting stays kept.
            refreshUnsent([nightId], ownerId: userId)
            editsLanded(nightId, ownerId: userId, count: min(kept, 1))
            return .refused
        }
        editsLanded(nightId, ownerId: userId, count: min(kept, 1))
        return .saved
    }

    /// Takes a stop off one of your nights, as removing it on Edit night does.
    func removeStop(_ stopId: String, from nightId: String) {
        guard let night = db.evenings[nightId], night.stopIds.contains(stopId) else { return }
        let opened = night.stopIds.filter { db.items[$0] != nil }
        let stops = StopDraft.saved(opened.compactMap { db.items[$0] }, highlights: db.highlights)
        updateNight(eveningId: nightId, title: night.title, person: night.person, date: night.date,
                    stops: stops.filter { $0.tmpId != stopId }, opened: opened)
    }
}

struct RootView: View {
    @ObservedObject var auth: AuthModel
    /// Keeps new nights on disk until the server has them, so one logged offline isn't lost.
    @StateObject private var model = AppModel(outbox: .shared, retriesOnItsOwn: true, overlapAdds: .shared,
                                              copies: OfflineCopies.store)
    @State private var tab: AppTab = .feed
    /// Profile v2: Activity is open on top of Feed (from Feed's bell). Never set without it.
    @State private var activityOpen = false
    /// Asked several times each time this draws.
    @State private var lastLoggedDates = LastAnswer<LastNightReminderScheduler.LoggedNightsKey, Set<String>>()
    /// Your last week in numbers, for the feed's recap: counted again only when a night changes.
    @State private var lastWeekNumbers = LastAnswer<String, WeekNumbers?>()
    /// Which tabs the bar shows, and the Activity bell (LoreCore's MainNav, from the launch flags).
    private let mainNav = MainNav()
    @State private var showAddFlow = false
    /// Set by "Rank it too" on a feed card: the add flow starts at ranking with the friend's night.
    @State private var addPrefill: FlowState? = nil
    @ObservedObject private var rankToo = RankTooRouter.shared
    /// "Noah added you to a night" (AddedNightSheet.swift).
    @StateObject private var addedNight = AddedNightPresenter()
    /// A tagged night you already ranked: "Rank it too" opens the comparison instead.
    @State private var compareSource: FeedPost? = nil
    /// "I was there" on a friend's night when you have a night of your own that date: its stops go on yours.
    @State private var addToMine: FeedPost? = nil
    /// True while the add flow is on screen (not just asked for): SwiftUI can't present it
    /// over another sheet.
    @State private var addFlowOnScreen = false
    /// Set while the add flow was opened by the nav's sun: whether the nav was folded then.
    @State private var addFlowSunFolded: Bool? = nil
    /// Set by `openNewYearsEve`: the next add flow says "Log your New Year's Eve".
    @State private var addFlowIsNewYearsEve = false
    /// The New Year's Eve whose prompt was closed while this screen is up. Kept here as well as
    /// in `NewYearsEvePromptStore` so closing it redraws the feed.
    @State private var dismissedNewYearsEve: String? = nil
    /// The feed has the "Your New Year's Eve pack is ready" pop-up or card (`NYEPackPopup`).
    @State private var newYearsPackCard = false
    @State private var showDebrief = false
    /// A line over the feed (a pick saved, or why it wasn't), and whose turn it is.
    @State private var feedToast: String? = nil
    @State private var feedToastTurn = LatestRequest<String>()
    /// "The night writes itself": last night's draft, when the open debrief shows one. Set when
    /// the debrief is presented (`presentDebrief`).
    @State private var debriefDraft: AutoDraftModel? = nil
    /// The draft being worked out before it comes up, or closed with changes on it: the same night
    /// goes on from there.
    @State private var leftDraft: AutoDraftModel? = nil
    /// The open debrief was asked for (the reminder tapped): with nothing to draft it goes to the log.
    @State private var debriefWasTapped = false
    /// The feed's card was closed, or a friend built that night: redraws the feed (`LogNightCardStore`).
    @State private var logCardSkips = 0
    /// The check for something to debrief that is out now. A newer one replaces it.
    @State private var debriefCheck: Task<Void, Never>? = nil
    @State private var showOnboarding = false
    /// First run has closed and led where it leads (`firstRunFinished`), or was done before.
    @State private var firstRunOver = false
    /// Someone a friend's night brought, until first run's steps start: the night opens before them
    /// (`NightFirst`).
    @State private var nightGoesFirst = false
    /// The night sign-up just ended on, at the top of the feed until you leave it.
    @ObservedObject private var firstNight = FirstNightArrival.shared
    /// The night they came for: the server has none to show, or couldn't be asked.
    @State private var firstNightLook: FirstRunNightLook?
    /// "Rank it too" is finding out whether it's ranked already.
    @State private var openingRankToo = false
    /// "Add your side" on a night you have a copy of already.
    @State private var sideEdit: SideEdit?
    /// Onboarding's "Log last night" was picked: once that night is logged or skipped, the
    /// past-nights step (connect calendar and photos) comes next, whatever happened (OnboardingPath).
    @State private var pastNightsAfterFirstNight = false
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
    /// Bumped each time a tab is switched to, so it reloads its data in place (`TabScrollPages`).
    @State private var feedVisits = 0
    /// Feed or Profile: the one shown, or the one waiting under Explore, Lists or Activity. The header
    /// keeps its shape for it, so nothing moves on coming back.
    @State private var headerPage: AppTab = .feed
    @State private var profileVisits = 0
    @Environment(\.scenePhase) private var scenePhase
    /// Explore v1: the map's nights survive switching tabs; Activity's dot.
    @StateObject private var explore = ExploreModel()
    @ObservedObject private var activity = ActivityModel.shared
    @ObservedObject private var ambassador = AmbassadorStore.shared
    /// The night a link opened (`lore://night/<id>`), or a tapped notification.
    @State private var openNight: IdentifiableStr? = nil
    /// The night of a tapped notification, until it opens: one that's gone says so over the feed.
    @State private var pushedNight: String? = nil
    /// The person a follow notification opened.
    @State private var pushedPerson: FriendRef? = nil
    /// The person a follow notification asked for, until the sheet can open.
    @State private var pendingPersonId: String? = nil
    /// What's New after a big update (docs/whats-new.md): asked for, and actually on screen. Only
    /// one that was on screen is marked seen when it closes.
    @State private var whatsNew: WhatsNewPresentation? = nil
    @State private var whatsNewOnScreen: WhatsNewPresentation? = nil
    /// The Orbit nav folding as the page scrolls (#370, `OrbitCollapse`), and whether it's drawn folded.
    /// A box, so following every scrolled point doesn't redraw RootView; only `navCollapsed` does.
    @State private var navCollapse = OrbitCollapseBox()
    @State private var navCollapsed = false
    /// The star trails behind the tabs (`TabSkyHost`): who you follow, once the feed knows, and a
    /// pulse for each night logged.
    @State private var skyFollowing: Int? = nil
    @State private var skyPulses = 0
    @Environment(\.accessibilityReduceMotion) private var navReduceMotion

    var body: some View {
        lifecycle(moreModifiers(presentations(mainContent)))
            .task(id: nightGoesFirst) { await startFirstRunAfterTheNight() }
            .modifier(NightOutAskHost(isCalm: {
                Onboarding.isDone && firstRunOver && !nightGoesFirst && !anythingPresented && !anythingInTheWay
            }))
            .task(id: firstNight.nightId) { await showFirstNightOnceSaved() }
            .modifier(FollowRuleHost())
            .modifier(FindableByNumberHost())
    }

    // The body is split into parts the type checker takes one at a time: as one expression,
    // with every sheet and handler inline, it was "unable to type-check this expression in
    // reasonable time". No behaviour change.

    /// Rebuilds the feed when onboarding closes. (Never for a tab: `mainContent` keeps it.)
    private var feedIdentity: String { "\(showOnboarding)" }

    private var mainContent: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                // Feed and Profile stay built, hidden, while Explore, Lists or Activity is over them:
                // coming back finds the feed where it was. It used to be thrown away, and loaded from
                // nothing every time you came back (Noah, Dec 30 2026).
                KeptUnderFullBleed(tab: tab) {
                    VStack(spacing: 0) { headerTab }
                        .allowsHitTesting(!activityOverFeed)
                        .accessibilityHidden(activityOverFeed)
                        .overlay {
                            if activityOverFeed {
                                ActivityView(model: model, activity: activity, onBack: { activityOpen = false })
                            }
                        }
                } over: {
                    fullBleedTab
                }
            }
            // The tab bar shows on every tab. Full-screen moments cover it: onboarding and
            // the debrief are full-screen covers, and the add flow (logging, ranking, the reveal) is a sheet.
            // Orbit: an inset, not a row under the page, so the page scrolls under its fade and
            // stops above the planets.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TabBarView(tab: tab, onTab: tapTab, onAdd: { openAddFlowFromPlus() },
                           activityDot: activity.hasUnread, initial: OrbitNav.initial(for: auth.currentUsername),
                           followRequests: followRequests,
                           collapsed: navCollapsed, onExpand: { FaceliftHaptics.play(.open); setNav(expanded: true) })
                    .environment(\.orbitCovered, navCovered)
            }
            .modifier(OrbitFoldWatcher(tab: tab, onOffset: navScrolled, onTab: { setNav(expanded: true) }))
        }
        // The nav bar stays put, behind the keyboard; a list under a field makes its own room
        // (`keyboardRoom`). It used to ride up on top of the keyboard.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .modifier(TabSkyHost(following: skyFollowing, pulses: skyPulses, covered: skyCovered))
        .modifier(firstStepsHost)
        .modifier(FirstTipsHost(model: model, tab: tab, covered: tipsCovered, isLogging: showAddFlow))
        // Overlapping nights (flag on): "You and Sam were both at Le Bain", once, after the add
        // flow has closed. A tap or a few seconds puts it away.
        .overlay(alignment: .bottom) {
            if let moment = model.overlapMoment, !showAddFlow, !addFlowOnScreen {
                OverlapMomentToast(moment: moment) { model.overlapMoment = nil }
                    .padding(.horizontal, 18)
                    // Clear of the Orbit nav's planets.
                    .padding(.bottom, CGFloat(OrbitNav.heightAboveSafeArea) - 8)
            }
        }
        .overlay(alignment: .bottom) {
            if let feedToast, tab == .feed {
                WeekToast(text: feedToast)
                    .padding(.bottom, CGFloat(OrbitNav.heightAboveSafeArea) - 8)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The feed's guide and the unlit pieces (FirstStepsStore.swift).
    private var firstStepsHost: FirstStepsHost {
        FirstStepsHost(model: model, tab: tab, following: skyFollowing, covered: skyCovered,
                       newYearsCard: newYearsEvePromptDate != nil || newYearsPackCard,
                       onLogLastNight: { openAddFlowForLastNight() },
                       onLog: { night in
                           auth.prefillNightDate = night
                           showAddFlow = true
                       },
                       onPastNights: { showPastNights = true },
                       onExplore: { tapTab(.explore) })
    }

    /// Something is over the tabs, so their star trails rest.
    private var skyCovered: Bool { navCovered || activityOverFeed }

    /// The nav is covered too: Activity leaves it in view.
    private var navCovered: Bool { showAddFlow || showDebrief || showOnboarding || showPastNights }

    /// Something other than logging is over the tabs, or about to be: the first-open tips wait.
    private var tipsCovered: Bool {
        if !firstRunOver || showOnboarding || showDebrief || showPastNights || activityOverFeed { return true }
        if openNight != nil || auth.pendingNightId != nil || profileSheet != nil { return true }
        return compareSource != nil || addToMine != nil || debriefEditId != nil || sideEdit != nil || whatsNew != nil || addedNight.shown != nil || ambassador.isPresenting
    }

    /// Shows a line over the feed for two seconds, as Explore does. A newer one takes its place.
    private func showFeedToast(_ text: String, seconds: Double = 2) {
        let turn = feedToastTurn.begin(text)
        withAnimation(Facelift.Motion.quick) { feedToast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard feedToastTurn.isCurrent(turn) else { return }
            feedToastTurn.finish(turn)
            withAnimation(Facelift.Motion.quick) { feedToast = nil }
        }
    }

    /// Feed and Profile: under the header.
    @ViewBuilder private var headerTab: some View {
        VStack(spacing: 0) { headerRows }
            // Not drawn while another tab is over it: that one has its own.
            .background { if !tab.isFullBleed { TabSkyGround(tab: tab, edges: [.top, .horizontal]) } }
        // The ground goes inside the stack: a NavigationStack has an opaque one of its own, which
        // would cover anything behind it.
        NavigationStack {
            headerPages
                .background { if !tab.isFullBleed { TabSkyGround(tab: tab, edges: [.bottom, .horizontal]) } }
                .overlay(alignment: .top) {
                    NYEPackPopup(model: model, visit: feedVisits, isFront: tab == .feed, isShowing: $newYearsPackCard)
                }
        }
    }

    /// The header, and the banners under it.
    @ViewBuilder private var headerRows: some View {
        HeaderView(tab: tab.isFullBleed ? headerPage : tab, onProfileSheet: { profileSheet = $0 }, followRequests: followRequests,
                   activityBell: mainNav.hasActivityBell, activityDot: activity.hasUnread,
                   onActivity: { activityOpen = true })
        if let message = model.syncMessage {
            SyncBanner(message: message,
                       onRetry: model.bannerRetriesNights ? { model.retryUnsavedNights() } : nil) {
                model.syncMessage = nil
            }
        }
        if firstRunOver { FollowRuleBanner() }
        OfflineLine(model: model)
        if let held = model.editConflicts.first {
            EditConflictBanner(title: held.title) { model.resolveEditConflict(held.nightId, $0) }
        }
    }

    private var headerPages: some View {
        // Each tab has its own scroll view, kept while the other is shown, so switching tabs
        // keeps each one's place. Explore and Activity are full-bleed (`fullBleedTab`).
        TabScrollPages(tab: tab, feed: {
            VStack(spacing: 0) {
                newYearsEvePrompt
                NYEPackSlot()
                // Rebuilt when onboarding closes, so follows made there reach the feed.
                FeedView(showScores: model.nightScoresVisible, visit: feedVisits,
                         joinedOffers: model.joinedOffers,
                         onAnswerJoined: { model.answerJoinedOffer($0, link: $1) },
                         logCard: logNightCard, onLogCard: openLogCard, onCloseLogCard: closeLogCard,
                         onOpenExplore: { tapTab(.explore) },
                         onOpenPlace: { place in
                             explore.open(place)
                             tapTab(.explore)
                         },
                         onOpenRoute: { route in
                             explore.open(route)
                             tapTab(.explore)
                         },
                         weekNumbers: {
                             lastWeekNumbers.value(for: "\(model.dbRevision)|\(currentNightDate(now: Date(), calendar: .current))") {
                                 model.weekNumbers()
                             }
                         },
                         onFollowing: { skyFollowing = $0 })
                    .id(feedIdentity)
            }
        }, profile: {
            // Profile is its own scroll view: its tab bar (Nights, Spots, Map, Stats)
            // pins under the header as it scrolls.
            ProfileView(model: model, auth: auth, profileTab: $profileTab,
                        scrollRequest: $profileScroll, headerSheet: $profileSheet,
                        onLogLastNight: openAddFlowForLastNight,
                        onAddPastNights: { showPastNights = true },
                        onFollowRequests: { followRequests = $0 },
                        visit: profileVisits)
        }, profileScrollsItself: true)
    }

    private func presentations<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: rankToo.request?.id) { _, id in
                guard id != nil, let post = rankToo.request else { return }
                rankToo.request = nil
                Task { @MainActor in await openRankToo(post) }
            }
            .sheet(item: $compareSource, onDismiss: scheduleWhatsNew) { post in
                CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                            dateLabel: post.dateLabel ?? "", nightDate: post.nightDate,
                            isPresented: Binding(get: { compareSource != nil }, set: { if !$0 { compareSource = nil } }))
            }
            .sheet(item: $pushedPerson) { person in
                FriendProfileSheet(root: person)
            }
            .task(id: pendingPersonId) { await openPendingPerson() }
            .sheet(item: $openNight, onDismiss: {
                // The debrief waited for the night to close.
                presentMorningDebriefIfNeeded()
                scheduleWhatsNew()
            }) { night in
                // A share link's token lets someone not on the night ask to be added (invite loop).
                OpenedNightPage(nightId: night.value, shareToken: auth.shareToken(forNight: night.value), model: model,
                                fromLink: auth.nightsFromLinks.contains(night.value.lowercased()))
                    .id(night.value)
            }
            .task(id: auth.pendingNightId) { await openPendingNight() }
            // A plan link: joins the plan, then says so.
            .modifier(PlanJoinHost(auth: auth, isBusy: { somethingOnScreen || openNight != nil }))
            // The Home Screen widget: what it draws, and the plan a tap on it opens.
            .modifier(HomeWidgetHost(model: model, isBusy: { somethingOnScreen || openNight != nil }))
            // A friend's invite link, opened with an account: their profile, or one line.
            .modifier(InviterHost(auth: auth, isBusy: { somethingOnScreen || openNight != nil }))
            // "Noah added you to a night": a claimed invite, or a friend's tag. "Add your side" opens
            // Edit night on your copy, or "Rank it too" when you have none yet.
            // A tapped notification's night goes first: it's often the same one.
            .addedNightSheet(addedNight, auth: auth,
                             isBusy: { somethingOnScreen || openNight != nil || pushedNight != nil }) { night in
                let copy = RankedCopies.copy(of: night.nightId)
                let friend = OverlapUI.joinStops(night.rankPost.stops)
                let own = OverlapUI.ownNightId(on: night.rankPost.nightDate, in: model.db,
                                               friendStops: friend, excluding: copy)
                switch AddYoursRoute.route(nightId: night.nightId, knownCopy: copy, ownNightId: own,
                                           copyStops: OverlapUI.stops(of: copy, in: model.db),
                                           ownStops: OverlapUI.stops(of: own, in: model.db)) {
                case .edit(let copyId): sideEdit = SideEdit(copyId: copyId, post: night.rankPost)
                case .addToExisting: addToMine = night.rankPost
                case .repair(let nightId):
                    if let copy { OverlapUI.saveRepair(model: model, copyId: copy, ownNightId: nightId) }
                    sideEdit = SideEdit(copyId: nightId, post: night.rankPost)
                case .rankIt: rankToo.request = night.rankPost
                }
            }
            // The sheet below reads addPrefill as it opens. Reading it here too makes SwiftUI
            // rebuild the sheet's content when it changes; without it a prefilled open ("Rank it
            // too", "+ Add to my night" when the night can't be shown) came up as an empty New
            // night out (InvitedFriendJourneyTests).
            .onChange(of: addPrefill?.taggedFromNightId) { _, _ in }
            .sheet(isPresented: $showAddFlow, onDismiss: {
                addPrefill = nil
                addFlowIsNewYearsEve = false
                addFlowOnScreen = false
                addFlowSunFolded = nil
                // A reminder's date is for that one add flow, never the next "+".
                auth.prefillNightDate = nil
                if didLogNight {
                    didLogNight = false
                    skyPulses += 1
                    apply(.afterLoggingNight(model.takeLoggedNightToShow(), from: navigation))
                    if !pastNightsAfterFirstNight { scheduleRatingAsk() }
                }
                // Onboarding goes on to connect calendar and photos, logged or skipped. Past
                // nights' own close looks for What's New too.
                switch OnboardingPath.next(pastNightsPending: pastNightsAfterFirstNight) {
                case .pastNights:
                    pastNightsAfterFirstNight = false
                    showPastNights = true
                case .whatsNew: scheduleWhatsNew()
                case .wait: break
                }
            }) {
                AddFlowView(model: model, auth: auth, isPresented: $showAddFlow, didLogNight: $didLogNight,
                            prefill: addPrefill, newYearsEve: addFlowIsNewYearsEve,
                            sunFolded: addFlowSunFolded)
                    .onAppear { addFlowOnScreen = true }
            }
            // Overlapping nights (flag on): a stop added from a friend's night lands on yours.
            .onReceive(NotificationCenter.default.publisher(for: .overlapAddedToNight)) { _ in
                model.reloadAfterServerAdd()
            }
            #if DEBUG
            // PR screenshots only: opens New night out as "+" does.
            .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.openNewNightNotification)) { _ in
                showAddFlow = true
            }
            #endif
            // "I was out → Log it" (feed): the add flow dated to that night.
            .engagementRoutes(showAddFlow: $showAddFlow, auth: auth)
            .fullScreenCover(isPresented: $showDebrief, onDismiss: {
                markMorningDebriefShown()
                if let debriefDraft { leftDraft = debriefDraft.isEdited ? debriefDraft : nil }
                debriefDraft = nil
                // Onboarding's last night came up as a draft: closed, on to calendar and photos;
                // "Rank it" or "Log another night", the add flow's close does that instead.
                switch OnboardingPath.next(pastNightsPending: pastNightsAfterFirstNight, addFlowOpening: showAddFlow) {
                case .pastNights:
                    pastNightsAfterFirstNight = false
                    showPastNights = true
                case .whatsNew: scheduleWhatsNew()
                case .wait: break
                }
            }) {
                MorningDebriefView(
                    model: model, auth: auth,
                    isPresented: $showDebrief,
                    onEditNight: { id in debriefEditId = id },
                    draft: debriefDraft,
                    onOpenDraft: { flow in
                        // "Rank it →" (straight to ranking) or "Log another night" (New night out,
                        // empty).
                        addPrefill = flow
                        showAddFlow = true
                    },
                    onNothing: {
                        guard debriefWasTapped, let night = debriefDraft?.nightDate else { return }
                        auth.prefillNightDate = night
                        showAddFlow = true
                    }
                )
            }
            .sheet(item: Binding(
                get: { debriefEditId.map { IdentifiableStr(value: $0) } },
                set: { debriefEditId = $0?.value }
            ), onDismiss: scheduleWhatsNew) { item in
                EditNightView(eveningId: item.value, model: model,
                              isPresented: Binding(
                                get: { debriefEditId != nil },
                                set: { if !$0 { debriefEditId = nil } }))
            }
            .modifier(AddToMineSheet(night: $addToMine, onDismiss: scheduleWhatsNew) { post in
                Task { @MainActor in await openRankToo(post, asOwn: true) }
            })
            .modifier(SideEditSheet(side: $sideEdit, model: model, onDismiss: scheduleWhatsNew))
            .fullScreenCover(isPresented: $showOnboarding, onDismiss: firstRunFinished) {
                if LaunchFlags.simpleSignUp {
                    SimpleStartView(app: model, handle: auth.currentUsername, loggedDates: { loggedNightDates }) { night in
                        firstNight.nightId = night
                        endSignUp()
                        showOnboarding = false
                    }
                } else {
                    FirstRunFlowView(name: FirstRunName.kept, handle: auth.currentUsername,
                                     loggedDates: { loggedNightDates }) { back in
                        permissionSteps(onBack: back)
                    }
                }
            }
    }

    private func endSignUp() {
        Onboarding.markDone()
        PermissionNudgeStore().finishOnboarding()
    }

    /// Sign-up that ends on one night, or no pages at all: closed after the night was saved, or after a
    /// friend's night was seen, or an account with nights already (a new phone).
    @MainActor
    private func beginSimpleStart() async {
        let store = SimpleStartStore()
        var isOver = store.start == .done || (!store.hasBegun && FirstRunBegan().seenNight != nil)
        if !isOver, !store.hasBegun, FirstRunName.kept.isEmpty {
            await waitForLibrary()
            isOver = !model.db.evenings.isEmpty
        }
        guard !Task.isCancelled, auth.isLoggedIn, !Onboarding.isDone, !showOnboarding else { return }
        if isOver { skipSignUpPages() } else { showFirstRunSteps() }
    }

    /// The look through their photos waits on the profile (`PastNightsRow`).
    private func skipSignUpPages() {
        if model.db.evenings.isEmpty, SimpleStartStore().saved == nil { FoundNightsStore().change { $0.startFresh() } }
        endSignUp()
        firstRunFinished()
    }

    /// The feed loaded before the night, or its photos, had landed: again once they have.
    @MainActor
    private func showFirstNightOnceSaved() async {
        guard let id = firstNight.nightId, let me = SupabaseAPI.shared.userId else { return }
        // It's up there itself, so its outline on the feed doesn't light too.
        defer { FirstStepsStore.shared.seen(.night) }
        func waits() -> Bool { !model.isOnServer(id) || model.outbox?.night(id, ownerId: me) != nil }
        guard waits() else { return }
        for _ in 0..<60 where waits() {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
        }
        if !waits() { feedVisits += 1 }
    }

    /// First run is over (`FirstRunEnding`). A friend's night that couldn't open before the steps opens now
    /// (`openPendingNight`, once this cover is gone; a claimed one has its own sheet). January 1 to 7,
    /// straight to building New Year's Eve. Otherwise your own profile, with the name, font and color you
    /// just picked, and over it the nights added from your photos, to rank.
    private func firstRunFinished() {
        let ending = firstRunEnding
        firstRunOver = true
        // An invite's night that couldn't be claimed before: asked for again.
        if PendingClaimStore().waits(for: SupabaseAPI.shared.userId) { Task { await auth.claimPendingNight() } }
        // A claimed night's sheet comes up now (`AddedNightPresenter`), so it needs no keeping.
        if auth.pendingNightId == nil { HeldNight().keep(nil) }
        if auth.pendingNightId != nil { return }
        // On the feed, with the night they added first. New Year's Eve is a card there.
        if LaunchFlags.simpleSignUp { return tab = .feed }
        if case .newYearsEve(let night) = ending { return openNewYearsEve(night) }
        tab = .profile
        // With nights already on it, the page opens on them by itself.
        if ending == .friendsNight || model.db.evenings.isEmpty { OwnProfileRouter.shared.request = .init() }
        if ending == .nightsToRank { showPastNights = true }
    }

    /// Read when it's needed, not when first run began: it may have crossed midnight.
    private var firstRunEnding: FirstRunEnding {
        .at(nightWaits: cameForANight,
            newYearsEve: NewYearsEveOnboarding.night(now: NewYearsClock.now(), calendar: .current,
                                                     loggedNightDates: loggedNightDates),
            seenNight: FirstRunBegan().seenNight, hasNightsToRank: hasNightsToRank)
    }

    /// Nights added from the photos, not ranked yet.
    private var hasNightsToRank: Bool { !FoundNightsStore().waiting(logged: loggedNightDates).dates.isEmpty }

    /// A friend's night brought them here and hasn't opened yet: a link's, or an invite's still to be claimed.
    private var cameForANight: Bool {
        auth.pendingNightId != nil || HeldNight().current() != nil
            || PendingClaimStore().waits(for: SupabaseAPI.shared.userId)
    }

    /// First run opens on the night they came for, once, else on its steps.
    private func beginFirstRun() {
        if cameForANight, !FirstRunBegan().hasBegun {
            nightGoesFirst = true
        } else if LaunchFlags.simpleSignUp {
            Task { await beginSimpleStart() }
        } else {
            showFirstRunSteps()
        }
    }

    private func showFirstRunSteps() {
        FirstRunBegan().begin()
        showOnboarding = true
    }

    /// While the night is up, or on its way, the steps wait. Then they start, with one line first when there
    /// was no night to show (`NightFirst`).
    @MainActor
    private func startFirstRunAfterTheNight() async {
        guard nightGoesFirst else { return }
        var first = NightFirst()
        while true {
            try? await Task.sleep(nanoseconds: UInt64(NightFirst.beat * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // In the background nothing opens, and no time passes.
            guard UIApplication.shared.applicationState == .active else { continue }
            if let night = addedNight.shown ?? addedNight.straightOn {
                FirstRunBegan().begin(night: night.date)
                // Up now, so it needs no keeping.
                if auth.pendingNightId == nil { HeldNight().keep(nil) }
            }
            guard case .start(let line) = first.tick(firstNightNow) else { continue }
            if let line {
                showFeedToast(line, seconds: 3)
                UIAccessibility.post(notification: .announcement, argument: line)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                while !Task.isCancelled, firstNightNow.isBusy { try? await Task.sleep(nanoseconds: 400_000_000) }
                guard !Task.isCancelled else { return }
            }
            // They have what they came for, so nothing more is asked.
            if LaunchFlags.simpleSignUp, first.hasSeenNight { skipSignUpPages() } else { showFirstRunSteps() }
            nightGoesFirst = false
            return
        }
    }

    private var firstNightNow: NightFirst.Now {
        let claimWaits = PendingClaimStore().waits(for: SupabaseAPI.shared.userId)
        let isClaiming = auth.claimingNight || auth.claimedNightId != nil || auth.claimedNightNotice != nil
            || addedNight.isOpening
        return NightFirst.Now(
            nightIsUp: openNight != nil || addedNight.shown != nil,
            isBusy: somethingOnScreen || addFlowOnScreen || rankToo.request != nil || openingRankToo,
            isOnItsWay: isClaiming || claimWaits || auth.pendingNightId != nil || auth.inviteNotice != nil,
            isGone: firstNightLook == .gone && !isClaiming && !claimWaits,
            // A claim that kept its token got no answer.
            couldNotAsk: !isClaiming && (firstNightLook == .couldNotAsk || (claimWaits && auth.hasAskedForNight && auth.pendingNightId == nil)))
    }

    private func moreModifiers<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $showPastNights, onDismiss: {
                scheduleWhatsNew()
                if didKeepPastNight {
                    didKeepPastNight = false
                    apply(.afterLoggingNight(nil, from: navigation))
                }
            }) {
                ImportNightsView(model: model, auth: auth, isPresented: $showPastNights,
                                 onKept: { didKeepPastNight = true },
                                 startsLooking: hasNightsToRank)
            }
            // What's New: once per big release, at a calm moment (`presentWhatsNewIfCalm`).
            // Continue or a swipe down both mark it seen.
            .sheet(item: $whatsNew, onDismiss: {
                if let shown = whatsNewOnScreen {
                    WhatsNewEvaluator.live.dismissed(shown, userId: SupabaseAPI.shared.userId)
                }
                whatsNewOnScreen = nil
                // What waited for it: the debrief, if Lore came forward while it was up.
                presentMorningDebriefIfNeeded()
            }) { shown in
                WhatsNewView(release: shown.release) { whatsNew = nil }
                    .onAppear { whatsNewOnScreen = shown }
            }
            // A place shared from Maps (lore://save…): "Save to Want to try" (MapsImportViews.swift).
            .mapsSaveSheet(isBusy: { somethingOnScreen || openNight != nil })
            .task {
                // The bell's dot: checked on launch, and again on coming back to Lore (below).
                if mainNav.hasActivity { await activity.refreshForDot() }
            }
            .onAppear {
                PerfSignpost.endLaunch()
                ConnectionWatch.shared.start()
                model.loadFromServer()
                // Files of a night deleted earlier that couldn't be removed then, if any.
                Task {
                    await AfterLaunch.shared.wait()
                    await SupabaseAPI.shared.removeDeletedNightFiles()
                }
                // Share cards of nights that aren't public (made private here, elsewhere, or before
                // this build): the files go. Does nothing until 20261216210000 is applied.
                Task {
                    await AfterLaunch.shared.wait()
                    await SupabaseAPI.shared.removePrivateNightCards()
                }
                // Friends' nights you left, for Rejoin.
                Task { await LeftNightsStore.shared.refresh() }
                // "Link my nights with friends automatically" for this account, from the server
                // (overlapping nights flag only), before the save path needs it.
                Task { await AutoLinkNightsModel.refreshSignedInAccount() }
                firstRunOver = Onboarding.isDone
                if !Onboarding.isDone {
                    // First run: onboarding is today's full-screen moment, so the debrief starts tomorrow.
                    markMorningDebriefShown()
                    beginFirstRun()
                } else if ImportResumeStore().take() {
                    // iOS closed Lore when calendar or photo access changed in Settings. Pick up there.
                    showPastNights = true
                } else {
                    presentMorningDebriefIfNeeded()
                }
                // What's New: a fresh install or a new account saves the version it starts on now,
                // so that version's popup never shows to it. An upgrader's popup waits for the calm
                // moment below.
                WhatsNewEvaluator.live.recordVersion(userId: SupabaseAPI.shared.userId)
                scheduleWhatsNew()
            }
            .onChange(of: tab) { _, now in
                if !now.isFullBleed { headerPage = now }
                if now != .feed { firstNight.nightId = nil }
                scheduleWhatsNew()
            }
            // The draft waits for your nights to load (`autoDraftNight`), so it can come up then.
            .onChange(of: model.serverLibraryApplied) { _, applied in
                if applied, Onboarding.isDone { presentMorningDebriefIfNeeded() }
                // Someone joined from one of your night links: is it the name-only person on your
                // other nights? (Asked of you only.)
                if applied { Task { await model.refreshJoinedOffers() } }
                // Which nights are logged is known now: a reminder about one of them goes.
                if applied {
                    let logged = loggedNightDates
                    LastNightReminderScheduler.appDidBecomeActive(loggedNightDates: logged)
                    Task { await LastNightReminderScheduler.refreshNewYears(loggedNightDates: logged) }
                }
            }
    }

    private func lifecycle<Content: View>(_ content: Content) -> some View {
        content
            // Friend profiles (sheets opened from anywhere) read your library from here.
            .onReceive(model.$db) { db in
                var mine = db
                mine.nightTags = model.tags(adding: model.savedTags, to: db.nightTags)
                MyNightsSnapshot.shared.db = mine
            }
            .onReceive(model.$savedTags) { saved in
                MyNightsSnapshot.shared.db.nightTags = model.tags(adding: saved, to: model.db.nightTags)
            }
            .onAppear {
                OnlyMeHost.model = model
                MyNightsSnapshot.shared.userId = SupabaseAPI.shared.userId
                MyNightsSnapshot.shared.initial = String(auth.currentUsername.prefix(1)).uppercased()
            }
            .onChange(of: auth.currentUsername) { old, new in
                guard !old.isEmpty, !new.isEmpty else { return }
                MyNightsSnapshot.shared.initial = String(new.prefix(1)).uppercased()
                // Nights Lore named after you ("Sam's Friday night") have the new name now.
                model.reloadAfterServerAdd()
            }
            .onChange(of: logWith.request?.id) { _, id in
                guard id != nil, let friend = logWith.request else { return }
                logWith.request = nil
                openAddFlow(loggingWith: friend)
            }
            // Profile v2: "You" tapped in someone else's circle switches to your own Profile.
            .onReceive(OwnProfileRouter.shared.$request) { request in
                guard request != nil else { return }
                if tab != .profile { tapTab(.profile) }
                DispatchQueue.main.async { OwnProfileRouter.shared.request = nil }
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
            // Back online: nights kept on the phone go now, without waiting for Try again.
            .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
                model.connectionCameBack()
                FriendNightPhotos.shared.connectionCameBack()
            }
            .onReceive(NotificationCenter.default.publisher(for: FriendNightPhotos.gaveUp)) { note in
                if let line = note.object as? String { model.report([line]) }
            }
            .onReceive(PushManager.shared.$pendingRoute) { route in openPushRoute(route) }
            .modifier(FollowRequestRecount(count: $followRequests))
            // Hall of Fame moments: the Jan 1 pack (once, at a calm moment), the "A year ago
            // tonight" memory screen, and that push kept in step with your marks.
            .hallOfFameMoments(model: model, auth: auth, busy: anythingPresented || newYearsEveToOpen != nil)
            // "You're a Lore ambassador.", once, with nothing else up (AmbassadorViews.swift).
            .modifier(AmbassadorWelcomeHost(isCalm: { isCalmForWelcome }, onProfile: { tapTab(.profile) }))
    }

    // Kept out of `body`: with every sheet and handler inline, the modifier chain was too long
    // for the type checker ("unable to type-check this expression in reasonable time").

    private func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            Task { await SupabaseAPI.shared.refreshSessionIfExpiring() }
            model.retryLoadIfNeeded()
            Task { await model.refreshJoinedOffers() }
            model.retryUnsavedNightsQuietly()
            if mainNav.hasActivity { Task { await activity.refreshForDot() } }
            LastNightReminderScheduler.appDidBecomeActive(loggedNightDates: loggedNightDates)
            let logged = knownLoggedNightDates
            let nights = eveningNudgeNights
            // January 1's reminder, whatever the nudge does: New Year's Eve gets both.
            // Then "On this day", which sees the nudge and gives way to it (one push a day).
            let hallOfFameNights = OnThisDayScheduler.knownNights(model: model)
            Task {
                await LastNightReminderScheduler.refreshNewYears(loggedNightDates: logged)
                await EveningNudgeScheduler.refresh(nights: nights)
                await OnThisDayScheduler.refresh(nights: hallOfFameNights)
            }
            // A debrief left up since the morning doesn't greet you at night.
            if showDebrief, !isMorningPromptTime(now: Date(), calendar: .current) { showDebrief = false }
            presentMorningDebriefIfNeeded()
            newYearsEvePromptSeen()
            scheduleWhatsNew()
        case .background:
            firstNight.nightId = nil
            // Tonight's photo nudge first, then the morning reminder, which steps aside for a
            // night the nudge has (one push a night). Kept running briefly in the background.
            // "On this day" last: it gives way to both on their day (one push a day).
            let logged = knownLoggedNightDates
            let nights = eveningNudgeNights
            let hallOfFameNights = OnThisDayScheduler.knownNights(model: model)
            EveningNudgeScheduler.withBackgroundTime {
                await LastNightReminderScheduler.refreshNewYears(loggedNightDates: logged)
                await EveningNudgeScheduler.refresh(nights: nights)
                await LastNightReminderScheduler.appDidEnterBackground(loggedNightDates: logged)
                await OnThisDayScheduler.refresh(nights: hallOfFameNights)
            }
        default:
            break
        }
    }

    private func openPushRoute(_ route: PushRoute?) {
        guard let route else { return }
        PushManager.shared.pendingRoute = nil
        switch route {
        // The feed, refreshed in place, with the night itself over it. It opens as a link's does:
        // once what's on screen is closed.
        case .feedNight(let nightId):
            tab = .feed
            activityOpen = false
            feedVisits += 1
            pushedNight = nightId
            auth.pendingNightId = nightId
        case .person(let userId):
            pendingPersonId = userId
        // "A year ago tonight": the memory screen for that Hall of Fame night (HallOfFameMoments.swift).
        case .onThisDay(let nightId):
            OnThisDayRouter.shared.open(nightId)
        // The "Out last night?" reminder: the morning debrief when the phone can draft that
        // night (`autoDraftNight`), otherwise start logging that night.
        case .logLastNight(let nightDate):
            Task { @MainActor in await openLastNightReminder(nightDate) }
        }
    }

    /// The reminder tapped. What the phone can draft from is read off the main thread first, so
    /// everything about what's on screen is checked after that.
    @MainActor
    private func openLastNightReminder(_ nightDate: String?) async {
        let account = SupabaseAPI.shared.userId
        // A tap that starts Lore gets here before your nights do. Until then a night you've logged, or
        // one a friend built with you on it, looks like neither, and an empty night opened.
        await waitForLibrary()
        guard isStillSignedIn(as: account) else { return }
        if nightDate == nil || nightDate == MorningRecap.lastNight(now: Date(), calendar: .current),
           await openFriendsLastNight(evenIfSeen: true) { return }
        let draftNight = await autoDraftNight()
        guard isStillSignedIn(as: account) else { return }
        let destination = LastNightReminderScheduler.destination(
            nightDate: nightDate, loggedNightDates: loggedNightDates,
            debriefShownNight: LastNightReminderScheduler.debriefShownNight(),
            locationAuthorized: draftNight != nil,
            visitNightDate: draftNight)
        // On January 1 the reminder is the New Year's Eve prompt: straight to logging it.
        let isNewYearsEve = nightDate != nil && nightDate == unloggedNewYearsEve
        switch isNewYearsEve ? .logFlow : destination {
        case .morningDebrief:
            // Not when it's already up (opening Lore brought it) or can't go over these.
            guard !anythingInTheWay else { return }
            // Known to come to nothing: straight to the log.
            if let draftNight, case let draft = makeDraft(draftNight), draft.phase != .nothing {
                presentDebrief(draft, tapped: true)
                return
            }
        case .none:
            // Logged already, or the debrief already asked: nothing more to ask.
            return
        case .logFlow:
            break
        }
        guard !showAddFlow, !showDebrief else { return }
        if isNewYearsEve, let nightDate {
            openNewYearsEve(nightDate)
            letGoOfNewYearsEveIfItCouldNotOpen()
            return
        }
        auth.prefillNightDate = nightDate
        addFlowIsNewYearsEve = false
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

    /// Your nights are in, or have had `seconds` to be (offline, they may not come).
    @MainActor
    private func waitForLibrary(seconds: TimeInterval = 5) async {
        let until = Date().addingTimeInterval(seconds)
        while !model.serverLibraryApplied, Date() < until, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// The ambassador's welcome goes after everything else, What's New included.
    private var isCalmForWelcome: Bool {
        UIApplication.shared.applicationState == .active && auth.isLoggedIn && Onboarding.isDone && firstRunOver
            && !anythingPresented && !anythingInTheWay && !activityOverFeed && newYearsEveToOpen == nil
            && !WhatsNewEvaluator.live.hasPending(userId: SupabaseAPI.shared.userId)
    }

    /// Something is up, or on its way up, that the debrief can't go over. Asked for anyway, it never
    /// showed, and the day's one morning prompt was spent.
    private var anythingInTheWay: Bool {
        somethingOnScreen || addFlowOnScreen || openNight != nil || whatsNewOnScreen != nil
            || addedNight.shown != nil || auth.pendingNightId != nil || pendingPersonId != nil
            || JanFirstPackPresenter.shared.open != nil || JanFirstPackPresenter.shared.onScreen
    }

    /// Explore and Activity: full-bleed, no header.
    @ViewBuilder private var fullBleedTab: some View {
        switch tab {
        case .explore:
            ExploreView(model: model, explore: explore)
                .signedPhotoReload(id: 0) { await ExplorePhotoIndex.shared.resignPhotos(week: .shared) }
        case .activity: ActivityView(model: model, activity: activity)
        // Profile v2's Lists tab (ListsHomeView.swift): a stand-in until its final layout.
        case .lists:
            ListsHomeView(model: model, onLogLastNight: openAddFlowForLastNight)
                .overlay(alignment: .bottom) {
                    OfflineLine(model: model, floats: true)
                        .padding(.bottom, CGFloat(OrbitNav.heightAboveSafeArea) - 8)
                }
        case .feed, .profile: EmptyView()
        }
    }

    /// The page under the nav scrolled (`OrbitScrollProbe`): fold or open it.
    private func navScrolled(_ offset: Double) {
        guard TabBarView.collapsesOnScroll else { return }
        if navCollapse.state.scrolled(to: offset) { showNav(collapsed: navCollapse.state.isCollapsed) }
    }

    /// Opens the nav now (the folded planet, a tab change).
    private func setNav(expanded: Bool) {
        guard expanded, navCollapse.state.expand() || navCollapsed else { return }
        showNav(collapsed: false)
    }

    /// Folds or opens the nav: a spring, a fade with Reduce Motion. No haptic: scrolling does this too,
    /// and a tab played its own. A tap on the folded planet taps in `onExpand`.
    private func showNav(collapsed: Bool) {
        guard navCollapsed != collapsed else { return }
        let animation: Animation
        switch OrbitCollapse.motion(reduceMotion: navReduceMotion) {
        case .spring(let response, let damping): animation = .spring(response: response, dampingFraction: damping)
        case .fade(let duration): animation = .easeInOut(duration: duration)
        }
        withAnimation(animation) { navCollapsed = collapsed }
    }

    private func tapTab(_ tapped: AppTab) {
        apply(TabNavigation.afterTabTap(tapped, from: navigation, nav: mainNav))
    }

    private var navigation: TabNavigation {
        TabNavigation(tab: tab, profileTab: profileTab, activityOpen: activityOpen)
    }

    /// Profile v2: Activity (from Feed's bell) is on screen, over Feed.
    private var activityOverFeed: Bool {
        mainNav.hasActivityBell && activityOpen && tab == .feed
    }

    private func apply(_ nav: TabNavigation) {
        // A tab this bar doesn't have (Activity with Profile v2) lands on one it does.
        let next = mainNav.resolve(nav.tab)
        // Coming back to a tab that stayed built refreshes its data where it is (it used to be
        // rebuilt, scrolled to the top, on every switch).
        if next != tab {
            switch next {
            case .feed: feedVisits += 1
            case .profile: profileVisits += 1
            // Full-bleed, outside TabScrollPages: they load on their own.
            case .explore, .activity, .lists: break
            }
        }
        tab = next
        activityOpen = nav.activityOpen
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
        // The same night "+" opens on (last night, the morning after, until it's logged): a
        // prefill skips AddFlow's own default, so this one dated a 1:30 AM log a day late.
        flow.date = defaultLogNightDate(loggedNightDates: LastNightReminderScheduler.loggedNightDates(
            model.db.evenings.values, calendar: .current))
        addPrefill = flow
        showAddFlow = true
    }

    /// What's New (after a big update) comes up at a calm moment: after a second's wait, so a
    /// closing sheet has gone and anything that opens next goes first.
    private func scheduleWhatsNew() {
        guard WhatsNewEvaluator.live.hasPending(userId: SupabaseAPI.shared.userId) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            presentWhatsNewIfCalm()
        }
    }

    /// Apple's rating prompt, after you log a night: a couple of seconds on, so the night has landed,
    /// and only with nothing else up. Missed, it waits for the next night you log.
    private func scheduleRatingAsk() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard scenePhase == .active, auth.isLoggedIn, Onboarding.isDone, !anythingPresented,
                  RatingAskHost.isDue(ownNights: model.db.evenings.count,
                                      somethingElseDue: WhatsNewEvaluator.live.hasPending(userId: SupabaseAPI.shared.userId))
            else { return }
            RatingAskHost.ask()
        }
    }

    /// Anything RootView knows is up, plus any sheet opened from deeper in the app.
    private var anythingPresented: Bool {
        showOnboarding || showPastNights || showDebrief || showAddFlow || addFlowOnScreen
            || compareSource != nil || addToMine != nil || debriefEditId != nil || openNight != nil
            || whatsNew != nil || whatsNewOnScreen != nil || auth.passwordRecoveryPending || ambassador.isPresenting
            || Self.windowIsPresenting()
    }

    /// What's New (LoreCore's `whatsNewDecision`; docs/whats-new.md): the newest big release since
    /// this account last opened Lore, once. Only signed in, past onboarding, with Lore in front and
    /// nothing else up; otherwise it stays due for the next calm moment.
    private func presentWhatsNewIfCalm() {
        guard whatsNew == nil, whatsNewOnScreen == nil else { return }
        let gate = WhatsNewGate(signedIn: auth.isLoggedIn, onboardingDone: Onboarding.isDone,
                                appActive: scenePhase == .active, somethingPresented: anythingPresented,
                                updateRequired: UpdateGate.isUpdateRequired)
        guard let shown = WhatsNewEvaluator.live.check(userId: SupabaseAPI.shared.userId, gate: gate) else { return }
        whatsNew = shown
        // If SwiftUI couldn't present it, let go (nothing is saved) so a later calm moment retries.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if whatsNewOnScreen == nil { whatsNew = nil }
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

    /// Onboarding, the debrief, the add flow or any other sheet is up: a night link or "Noah added
    /// you to a night" waits for it to close.
    private var somethingOnScreen: Bool {
        showOnboarding || showPastNights || showDebrief || showAddFlow
            || compareSource != nil || addToMine != nil || debriefEditId != nil || sideEdit != nil || whatsNew != nil || ambassador.isPresenting
            || Self.windowIsPresenting()
    }

    /// Opens the night a link asked for (`AuthModel.pendingNightId`). SwiftUI can't present it over
    /// another sheet, and closing one could lose what's in it, so the link waits until onboarding,
    /// the debrief, a half-logged night or any other sheet is gone. A second night link replaces
    /// the night that's open.
    @MainActor
    private func openPendingNight() async {
        while let id = auth.pendingNightId {
            // First, so that what opens with the app (onboarding, the debrief) is up already.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            if nightGoesFirst, addedNight.shown?.nightId.lowercased() == id.lowercased() {
                // The same night, already up as "Noah added you to a night".
                auth.pendingNightId = nil
                return
            }
            guard canOpenPendingNight else { continue }
            if nightGoesFirst {
                // Claimed first, so it opens as someone on it. One that couldn't be looked up waits for the
                // steps to end.
                guard !auth.claimingNight, !addedNight.isOpening, firstNightLook == nil else { continue }
                let look = await FirstRunNightLook.at(id)
                guard !Task.isCancelled else { return }
                // The steps started meanwhile: they go first.
                guard nightGoesFirst else { continue }
                switch look {
                case .there(let date):
                    guard canOpenPendingNight else { continue }
                    FirstRunBegan().begin(night: date)
                case .gone:
                    firstNightLook = .gone
                    auth.pendingNightId = nil
                    return
                case .couldNotAsk:
                    firstNightLook = .couldNotAsk
                    continue
                }
            }
            if pushedNight == id, model.db.ownNightId(id) == nil {
                let gone = await PushedNight.isGone(id)
                guard !Task.isCancelled else { return }
                if gone {
                    pushedNight = nil
                    auth.pendingNightId = nil
                    showFeedToast(PushedNight.goneLine)
                    UIAccessibility.post(notification: .announcement, argument: PushedNight.goneLine)
                    return
                }
                // Something may have come up while it was asked.
                guard canOpenPendingNight else { continue }
            }
            if await addedNight.openSaid(id) {
                auth.pendingNightId = nil
                return
            }
            guard !Task.isCancelled, canOpenPendingNight else { continue }
            pushedNight = nil
            openNight = IdentifiableStr(value: id)
            auth.pendingNightId = nil
            return
        }
    }

    private var canOpenPendingNight: Bool {
        openNight != nil || (!somethingOnScreen && UIApplication.shared.applicationState == .active)
    }

    /// Opens the person a follow notification asked for. Same wait as a night
    /// link: a sheet can't come up over the add flow or a night that's open.
    @MainActor
    private func openPendingPerson() async {
        while let id = pendingPersonId {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            guard canOpenPendingPerson else { continue }
            pendingPersonId = nil
            pushedPerson = FriendRef(id: id)
            return
        }
    }

    private var canOpenPendingPerson: Bool {
        PushPersonOpen.canOpen(
            personAlreadyOpen: pushedPerson != nil,
            somethingOnScreen: somethingOnScreen,
            nightOpen: openNight != nil || pushedNight != nil,
            nightWaiting: auth.pendingNightId != nil,
            appActive: UIApplication.shared.applicationState == .active)
    }

    /// First run's steps 4 to 6, from what iOS says now about each permission.
    private func permissionSteps(onBack: @escaping () -> Void) -> some View {
        let flow = PermissionStepsFlow(
            contacts: PermissionStepsModel.answer(ContactSync.permissionStatus()),
            location: FirstRunLocationAsk.answer(LocationManager.shared.visits.authorizationStatus),
            notifications: PermissionStepsModel.answer(notifications: PushManager.shared.status))
        let steps = PermissionStepsModel(flow: flow)
        // As `firstRunFinished` goes: on a friend's night, New Year's Eve or nights to rank, it isn't the profile.
        steps.endsOnProfile = firstRunEnding == .profile
        return PermissionStepsView(model: steps, myName: auth.currentUsername,
                                   onBack: onBack,
                                   onFinish: {
                                       Onboarding.markDone()
                                       PermissionNudgeStore().finishOnboarding()
                                       showOnboarding = false
                                   })
    }

    /// "Log last night", from anywhere: the add flow dated last night, which fills itself in from what
    /// the phone has (`LogNightView.fillFromPhotos`).
    private func openAddFlowForLastNight() {
        if let night = unloggedNewYearsEve { return openNewYearsEve(night) }
        auth.prefillNightDate = yesterdayNightDate()
        showAddFlow = true
    }

    /// "+": always the log, as your finger lands, on the night you mean (`defaultLogNightDate`), with
    /// nothing before it (Noah, Dec 24). It fills itself in from what the phone has.
    ///
    /// On January 1 that night is New Year's Eve, on the same screen as the card's: named for it, and
    /// filled in from its photos.
    private func openAddFlowFromPlus() {
        if let night = unloggedNewYearsEve,
           night == defaultLogNightDate(now: NewYearsClock.now(), calendar: .current, loggedNightDates: loggedNightDates) {
            prepareNewYearsEve(night)
        }
        // The sheet doesn't slide up: the sun flies out of the nav instead. Reduce Motion
        // keeps the usual sheet.
        addFlowSunFolded = navCollapsed
        var opening = Transaction()
        opening.disablesAnimations = !UIAccessibility.isReduceMotionEnabled
        withTransaction(opening) { showAddFlow = true }
    }

    // MARK: The feed's "Out last night?" (the rule is LoreCore's `LogNightCard`)

    private var logNightCard: LogNightCard? {
        // Read so that closing the card draws the feed again.
        _ = logCardSkips
        let kept = LogNightCardStore()
        var skipped = Set(NightDraftDismissalStore.shared.all.byNight.keys)
        if let night = kept.skippedNight { skipped.insert(night) }
        return LogNightCard.card(now: NewYearsClock.now(), calendar: .current,
                                 libraryLoaded: model.serverLibraryApplied, nightCount: model.db.evenings.count,
                                 loggedNightDates: loggedNightDates, skipped: skipped,
                                 invitationClosedOn: kept.invitationClosedOn)
    }

    private func openLogCard(_ card: LogNightCard) {
        switch card {
        case .lastNight: openAddFlowForLastNight()
        case .firstNight: showAddFlow = true
        }
    }

    /// The X. Last night: it wasn't a night out, so the draft and the reminder leave it alone too.
    private func closeLogCard(_ card: LogNightCard) {
        let today = morningPromptDay(now: Date(), calendar: .current)
        switch card {
        case .lastNight(let night):
            LogNightCardStore().skip(night)
            MorningPromptLog.answered(nightDate: night, today: today)
            Task { @MainActor in
                await NightDraftDismissalStore.shared.dismissFromFeed(nightDate: night,
                                                                      sources: DeviceNightDraftSources.shared)
            }
        case .firstNight:
            LogNightCardStore().closeInvitation(on: today)
        }
        withAnimation(Facelift.Motion.quick) { logCardSkips += 1 }
    }

    /// The morning draft for `night`, on the phone's own sources. Its guesses prefer your logged
    /// places and remember the ones you pick instead (`PlaceCorrectionStore`).
    @MainActor
    private func makeDraft(_ night: String) -> AutoDraftModel {
        if let leftDraft, leftDraft.nightDate == night { return leftDraft }
        return .onThisPhone(night, model: model, feedback: .shared)
    }

    // MARK: New Year's Eve (the rules are in LoreCore's NewYearsEve.swift)

    /// Last night, when it was New Year's Eve and it isn't logged. January 1 only.
    private var unloggedNewYearsEve: String? {
        let now = NewYearsClock.now()
        guard newYearsEveOwnsTheMorning(now: now, calendar: .current, loggedNightDates: loggedNightDates)
        else { return nil }
        return newYearsEveLastNight(now: now, calendar: .current)
    }

    /// The night Lore should open on now, or nil: January 1 from 7 AM, once (`newYearsEveToOpenOn`).
    private var newYearsEveToOpen: String? {
        let now = NewYearsClock.now()
        // Every other day, nothing below is read.
        guard newYearsEveLastNight(now: now, calendar: .current) != nil else { return nil }
        let store = NewYearsEvePromptStore(), me = SupabaseAPI.shared.userId
        return newYearsEveToOpenOn(now: now, calendar: .current, libraryLoaded: model.libraryLoaded,
                                   loggedNightDates: loggedNightDates,
                                   dismissedNight: dismissedNewYearsEve ?? store.dismissedNight(userId: me),
                                   openedNight: store.openedNight(userId: me),
                                   draftNight: LogDraftStore.shared.savedNight())
    }

    /// New night out on that New Year's Eve: named for it, and filled in from its photos and places
    /// (`LogNightView.fillFromPhotos`). The card, January 1 and first run all open this one screen.
    private func openNewYearsEve(_ night: String) {
        prepareNewYearsEve(night)
        showAddFlow = true
    }

    private func prepareNewYearsEve(_ night: String) {
        if nightIsOver(night, now: NewYearsClock.now(), calendar: .current) {
            NewYearsEvePromptStore().markOpened(night: night, userId: SupabaseAPI.shared.userId)
            newYearsEveAsked(night)
        }
        auth.prefillNightDate = night
        addFlowIsNewYearsEve = true
    }

    /// Nothing else is up, and no friend's night is on its way.
    private var canOpenNewYearsEve: Bool {
        Onboarding.isDone && !somethingOnScreen && !addFlowOnScreen
            && openNight == nil && auth.pendingNightId == nil && addedNight.shown == nil
            && JanFirstPackPresenter.shared.open == nil && !JanFirstPackPresenter.shared.onScreen
            && UIApplication.shared.applicationState != .background
    }

    /// On January 1 Lore opens on New Year's Eve: a friend's, when one already built it with you on it
    /// (`openFriendsLastNight`), else yours to build. Not over anything else.
    private func openNewYearsEveIfDue() {
        guard canOpenNewYearsEve else { return }
        let account = SupabaseAPI.shared.userId
        debriefCheck = Task { @MainActor in
            if await openFriendsLastNight() { return }
            // Read again: something may have come up, or been logged, meanwhile.
            guard !Task.isCancelled, isStillSignedIn(as: account), canOpenNewYearsEve,
                  let night = newYearsEveToOpen else { return }
            openNewYearsEve(night)
            letGoOfNewYearsEveIfItCouldNotOpen()
        }
    }

    private func letGoOfNewYearsEveIfItCouldNotOpen() {
        // As for the reminder: if SwiftUI couldn't present it, let go, so the next moment tries again.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard showAddFlow, !addFlowOnScreen else { return }
            NewYearsEvePromptStore().forgetOpened(userId: SupabaseAPI.shared.userId)
            auth.prefillNightDate = nil
            addFlowIsNewYearsEve = false
            showAddFlow = false
        }
    }

    /// The night the card asks about now, or nil for no card.
    private var newYearsEvePromptDate: String? {
        newYearsEvePromptNight(
            now: NewYearsClock.now(), calendar: .current, libraryLoaded: model.libraryLoaded,
            loggedNightDates: loggedNightDates,
            dismissedNight: dismissedNewYearsEve
                ?? NewYearsEvePromptStore().dismissedNight(userId: SupabaseAPI.shared.userId))
    }

    /// At the top of the feed January 1 to 7, until that night is logged or the card is closed.
    @ViewBuilder private var newYearsEvePrompt: some View {
        if let night = newYearsEvePromptDate, firstNight.nightId == nil {
            NewYearsEvePromptCard(
                onLog: { openNewYearsEve(night) },
                onRegularNight: { showAddFlow = true },
                onDismiss: {
                    NewYearsEvePromptStore().dismiss(night: night, userId: SupabaseAPI.shared.userId)
                    dismissedNewYearsEve = night
                    // Closed at any hour is an answer: nothing asks about that night again.
                    newYearsEveAsked(night)
                })
                .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM)
                .onAppear { newYearsEvePromptSeen() }
        }
    }

    /// One morning prompt a day: once the card has been on screen on the morning of January 1,
    /// the morning debrief counts as shown and the "Out last night?" reminder for that night is
    /// dropped. Not before 7 AM, while the night is still going: then the reminder stays set.
    private func newYearsEvePromptSeen() {
        guard let night = newYearsEvePromptDate, tab == .feed, !showOnboarding, firstNight.nightId == nil,
              nightIsOver(night, now: NewYearsClock.now(), calendar: .current) else { return }
        newYearsEveAsked(night)
    }

    /// Only on January 1: later in the week the morning is about last night, not this one.
    private func newYearsEveAsked(_ night: String) {
        guard newYearsEveLastNight(now: NewYearsClock.now(), calendar: .current) == night else { return }
        markMorningDebriefShown()
        LastNightReminderScheduler.debriefAsked(nightDate: night)
    }

    /// Per-user key. A shared key would hide the debrief for everyone else on this phone.
    private var morningDebriefKey: String? {
        // Shared with "Were you out?" (`MorningPromptLog`): one morning prompt a day.
        MorningPromptLog.debriefKey(userId: SupabaseAPI.shared.userId)
    }

    private var morningDebriefShownToday: Bool {
        guard let key = morningDebriefKey else { return false }
        return UserDefaults.standard.string(forKey: key) == morningPromptDay(now: Date(), calendar: .current)
    }

    /// At most once per user per day, never over onboarding or the add flow, and only when
    /// there is something to debrief. Never on a January 1 with New Year's Eve still to log: that
    /// prompt is the day's one. Not over the Jan 1 pack either: one full-screen moment at a time.
    ///
    /// Whether there is something to debrief takes the calendar and the photo library, read off the
    /// main thread (they used to hold up every launch and return to Lore). So the screen is checked
    /// twice: before the read, and again after it, when something else may have come up.
    private func presentMorningDebriefIfNeeded() {
        debriefCheck?.cancel()
        debriefCheck = nil
        if newYearsEveToOpen != nil {
            openNewYearsEveIfDue()
            return
        }
        guard canPresentDebrief else { return }
        let account = SupabaseAPI.shared.userId
        debriefCheck = Task { @MainActor in
            if await openFriendsLastNight() { return }
            let draft = await readyDraft()
            guard !Task.isCancelled, isStillSignedIn(as: account), canPresentDebrief,
                  morningDebriefHasReason(now: Date(), calendar: .current,
                                          hasDraftNight: draft != nil,
                                          hasRecentNight: hasRecentNight) else { return }
            presentDebrief(draft)
        }
    }

    /// A friend already built last night with you on it: the day's one morning prompt opens theirs, and
    /// nothing asks you to build a second one, the feed's card included. ("+" still logs your own.)
    @MainActor
    private func openFriendsLastNight(evenIfSeen: Bool = false) async -> Bool {
        let now = NewYearsClock.now()
        guard model.serverLibraryApplied, let night = MorningRecap.lastNight(now: now, calendar: .current)
        else { return false }
        return await addedNight.openLastNight(night, loggedNightDates: loggedNightDates, evenIfSeen: evenIfSeen) {
            markMorningDebriefShown()
            LastNightReminderScheduler.debriefAsked(nightDate: night)
            LogNightCardStore().skip(night)
            logCardSkips += 1
            // New Year's Eve has had its turn: your own is the feed's card from here.
            if newYearsEveLastNight(now: now, calendar: .current) == night {
                NewYearsEvePromptStore().markOpened(night: night, userId: SupabaseAPI.shared.userId)
            }
        }
    }

    /// It's morning-prompt time (never at night), nothing else is up, and the day's one morning
    /// prompt hasn't been used.
    private var canPresentDebrief: Bool {
        isMorningPromptTime(now: Date(), calendar: .current) && !anythingInTheWay
            && !morningDebriefShownToday && unloggedNewYearsEve == nil
    }

    /// Shows the debrief: last night's draft, or the recap of one that's logged. The draft's night is
    /// recorded as asked with its "Out last night?" reminder dropped (pending or delivered): one
    /// morning prompt, and neither the reminder nor this cover comes back for that night.
    /// `tapped`: the reminder brought it.
    private func presentDebrief(_ draft: AutoDraftModel?, tapped: Bool = false) {
        if let draft { LastNightReminderScheduler.debriefAsked(nightDate: draft.nightDate) }
        debriefDraft = draft
        debriefWasTapped = tapped
        showDebrief = true
    }

    /// Last night's draft, once there is one to show. Worked out before anything comes up, so Lore
    /// never opens on a page with nothing on it; the feed's card asks instead. One that takes longer
    /// than this goes on being made, and comes up the next time Lore does.
    @MainActor
    private func readyDraft() async -> AutoDraftModel? {
        guard let night = await autoDraftNight() else { return nil }
        let draft = makeDraft(night)
        leftDraft = draft
        guard await draft.isReady(within: 8), nightToPrompt == night else { return nil }
        return draft
    }

    /// The night the morning debrief can draft ("the night writes itself"), or nil: last night,
    /// over and not logged, not already asked about (`NightDraftRules.promptNight`), with
    /// something on the phone to draft it from: a long enough visit, or photos taken at one
    /// place (`AutoDraftModel.hasMaterial`). Without location or photos it's nil, and the plain
    /// "Out last night?" reminder asks instead. Only once your nights have loaded: before that
    /// a night you already logged would look unlogged and get drafted again.
    @MainActor
    private func autoDraftNight() async -> String? {
        guard let night = nightToPrompt,
              // You planned that one: the feed's card opens your log filled in from the plan.
              AddFlowView.lastNightsPlan(for: night) == nil,
              await AutoDraftModel.hasMaterialAsync(nightDate: night, sources: DeviceNightDraftSources.shared),
              // Logged, or asked about, while that was read: nothing to draft any more.
              nightToPrompt == night else { return nil }
        return night
    }

    private var nightToPrompt: String? {
        guard model.serverLibraryApplied else { return nil }
        return NightDraftRules.promptNight(
            now: Date(), calendar: .current, loggedNightDates: loggedNightDates,
            debriefShownNight: LastNightReminderScheduler.debriefShownNight(),
            // "+", the feed's card and the reminder all open the one half typed.
            typedNight: LogDraftStore.shared.savedNight())
    }

    /// Your recent nights for the evening photo nudge (`usualNightInputs`), once they've loaded
    /// from the server; nil before, so the copy kept on the phone is used instead.
    private var eveningNudgeNights: [String: Int?]? {
        guard model.serverLibraryApplied else { return nil }
        return usualNightInputs(model.db.evenings.values, items: model.db.items, now: Date(), calendar: .current)
    }

    /// The nights (evenings) already logged, for the reminder.
    private var loggedNightDates: Set<String> {
        let calendar = Calendar.current
        return lastLoggedDates.value(for: .init(revision: model.dbRevision, calendar: calendar)) {
            LastNightReminderScheduler.loggedNightDates(model.db.evenings.values, calendar: calendar)
        }
    }

    /// Those, and until your nights have loaded the ones kept on the phone, or a reminder would ask
    /// about a night that's logged.
    private var knownLoggedNightDates: Set<String> {
        model.serverLibraryApplied
            ? loggedNightDates : loggedNightDates.union(EveningNudgeScheduler.loadNights().keys)
    }

    /// "I was there" on a night you're on: if you already ranked it (another device, a reinstall), compare
    /// instead of making a second copy. With a night of your own that date, its stops go on yours
    /// (`AddToMyNightView`). Otherwise your photos, then rank it as your own night, linked to theirs.
    /// `asOwn`: the server couldn't add the stops, so it's ranked as its own.
    /// If compare_night fails, the copy on this phone (filled from the server when your nights
    /// load) decides; with none, it says it couldn't check rather than risk a duplicate copy.
    @MainActor
    private func openRankToo(_ post: FeedPost, asOwn: Bool = false) async {
        guard let source = post.nightId else { return }
        openingRankToo = true
        defer { openingRankToo = false }
        // Looking for your photos of it meanwhile.
        let photos = NightAddFinder.shared.start(post)
        let me = SupabaseAPI.shared.userId?.lowercased()
        let friendStops = OverlapUI.joinStops(post.stops)
        let knownCopy = RankedCopies.copy(of: source)
        if !asOwn, let repair = OverlapUI.brokenJoin(copyId: knownCopy, post: post, in: model.db) {
            OverlapUI.saveRepair(model: model, copyId: repair.copyId, ownNightId: repair.ownNightId)
            sideEdit = SideEdit(copyId: repair.ownNightId, post: post)
            return
        }
        let route = asOwn ? .rank : OverlapUI.wasThereRoute(nightDate: post.nightDate, in: model.db,
                                                            friendStops: friendStops, excluding: knownCopy)
        // Which of its stops you were at, meanwhile.
        let shared = Task { @MainActor in route == .rank ? await Self.sharedNight(source, me: me) : nil }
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
        // Asked for from a night's page, which is closing.
        for _ in 0..<20 where Self.windowIsPresenting() {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if !asOwn, let repair = OverlapUI.brokenJoin(copyId: RankedCopies.copy(of: source), post: post, in: model.db) {
            OverlapUI.saveRepair(model: model, copyId: repair.copyId, ownNightId: repair.ownNightId)
            sideEdit = SideEdit(copyId: repair.ownNightId, post: post)
            return
        }
        switch rankTooAction(lookup: lookup, knownCopy: RankedCopies.copy(of: source)) {
        case .compare:
            // Your side is on your nights, not ranked yet: its page has Rank it.
            if YourSide.isRanked(copy: RankedCopies.copy(of: source), in: model.db) { compareSource = post } else { addToMine = post }
        case .rank where route == .addToMyNight:
            addToMine = post
        case .rank:
            var post = post
            post.stops = OverlapUI.stopsIWasAt(post.stops, in: await shared.value)
            let mine = OverlapUI.ownStops(on: post.nightDate, in: model.db, friendStops: friendStops)
            var flow = mine.isEmpty ? FlowState(rankingTaggedNight: post)
                                    : FlowState(rankingTaggedNight: post, merging: mine)
            if await NightAddFinder.shared.asks(source, photos) { flow.phase = "photos" }
            addPrefill = flow
            showAddFlow = true
        case .cantCheck:
            model.report([rankTooCantCheckMessage])
        }
    }

    private static func sharedNight(_ id: String, me: String?) async -> SharedNightDisplay? {
        guard LaunchFlags.overlappingNights, let me else { return nil }
        return try? await OverlapServices.live.fetchSharedNight(nightId: id)?.display(for: me)
    }

    private func markMorningDebriefShown() {
        guard let key = morningDebriefKey else { return }
        UserDefaults.standard.set(morningPromptDay(now: Date(), calendar: .current), forKey: key)
    }

    /// Last night is logged, and it isn't evening. The morning debrief only comes up for this, or for
    /// a last night to draft (`autoDraftNight`), so it never becomes a daily full-screen nag on
    /// quiet days.
    private var hasRecentNight: Bool {
        MorningRecap.comesUp(now: Date(), calendar: .current, nightDates: model.db.evenings.values.map(\.date))
    }
}

/// The two tabs' roots, each in its own ScrollView. A tab is built the first time it's shown and
/// then kept while the other one is on screen, so each keeps its own scroll position: Profile
/// no longer opens as far down as the feed was scrolled (one ScrollView used to hold both). The
/// tab not shown is invisible, takes no taps and is hidden from VoiceOver.
// MARK: - The nav folds as a page scrolls (#370)

/// Watches the shown page's scroll offset (`OrbitScrollOffsetKey`) and tab changes for the nav's
/// fold. Its own modifier, so RootView's body stays simple for the type checker.
struct OrbitFoldWatcher: ViewModifier {
    let tab: AppTab
    let onOffset: (Double) -> Void
    let onTab: () -> Void

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(OrbitScrollOffsetKey.self) { (offsets: [AppTab: Double]) in
                if let offset = offsets[tab] { onOffset(offset) }
            }
            // Another tab: the nav opens (each page starts counting afresh).
            .onChange(of: tab) { (_: AppTab, _: AppTab) in onTab() }
    }
}

/// RootView's fold state, kept out of SwiftUI's change tracking (it moves with every point scrolled).
final class OrbitCollapseBox {
    var state = OrbitCollapse()
}

/// Each shown page's scroll offset, by tab: points scrolled down from its top.
struct OrbitScrollOffsetKey: PreferenceKey {
    static var defaultValue: [AppTab: Double] = [:]
    static func reduce(value: inout [AppTab: Double], nextValue: () -> [AppTab: Double]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct OrbitScrollTabKey: EnvironmentKey {
    static let defaultValue: AppTab? = nil
}

private struct TabPageHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The tab whose page this is, while it's the one shown (TabScrollPages); nil elsewhere, so
    /// a probe outside the main tabs (a sheet, a screenshot) reports nothing.
    var orbitScrollTab: AppTab? {
        get { self[OrbitScrollTabKey.self] }
        set { self[OrbitScrollTabKey.self] = newValue }
    }

    /// True on the tab page that's built but not the one shown (TabScrollPages): its live
    /// animations rest. False everywhere else.
    var tabPageHidden: Bool {
        get { self[TabPageHiddenKey.self] }
        set { self[TabPageHiddenKey.self] = newValue }
    }
}

/// Put behind the top of a page's scroll content: reports how far it has scrolled.
struct OrbitScrollProbe: View {
    static let space = "orbitScrollPages"
    @Environment(\.orbitScrollTab) private var tab

    private func offsets(_ g: GeometryProxy) -> [AppTab: Double] {
        guard let tab else { return [:] }
        let top: CGFloat = g.frame(in: .named(Self.space)).minY
        return [tab: Double(-top)]
    }

    var body: some View {
        GeometryReader { g in
            Color.clear.preference(key: OrbitScrollOffsetKey.self, value: offsets(g))
        }
        .frame(height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Feed and Profile, and over them Explore, Lists or Activity, which come and go. What's under stays
/// built, unseen, so it is where you left it.
struct KeptUnderFullBleed<Under: View, Over: View>: View {
    let tab: AppTab
    @ViewBuilder let under: () -> Under
    @ViewBuilder let over: () -> Over

    var body: some View {
        ZStack {
            under()
                .opacity(tab.isFullBleed ? 0 : 1)
                .allowsHitTesting(!tab.isFullBleed)
                .accessibilityHidden(tab.isFullBleed)
            if tab.isFullBleed { over() }
        }
    }
}

struct TabScrollPages<Feed: View, Profile: View>: View {
    let tab: AppTab
    @ViewBuilder let feed: () -> Feed
    @ViewBuilder let profile: () -> Profile
    /// True when `profile` is a ScrollView already (the redesigned Profile scrolls itself, so its
    /// tab bar can pin under the header). Then it isn't put in a second one.
    var profileScrollsItself: Bool = false
    /// Tabs shown at least once, so built.
    @State private var opened: Set<AppTab> = []

    var body: some View {
        let built = opened.union([tab])
        ZStack {
            if built.contains(.feed) { page(.feed, scrolls: false, feed()) }
            if built.contains(.profile) { page(.profile, scrolls: profileScrollsItself, profile()) }
        }
        // Where each page's top is measured from, for the nav's fold (`OrbitScrollProbe`).
        .coordinateSpace(name: OrbitScrollProbe.space)
        .onAppear { opened.insert(tab) }
        .onChange(of: tab) { _, t in opened.insert(t) }
    }

    @ViewBuilder private func scrolling<Content: View>(_ scrollsItself: Bool, _ content: Content) -> some View {
        if scrollsItself { content } else { ScrollView { content.background(alignment: .top) { OrbitScrollProbe() } } }
    }

    private func page<Content: View>(_ t: AppTab, scrolls: Bool, _ content: Content) -> some View {
        let shown = t == tab
        return scrolling(scrolls, content)
            .environment(\.orbitScrollTab, shown ? t : nil)
            .environment(\.tabPageHidden, !shown)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .zIndex(shown ? 1 : 0)
    }
}

struct HeaderView: View {
    let tab: AppTab
    /// Profile's one header button: Settings (gear). Want to try moves to the feed card's •••
    /// ("Try this night", not built yet).
    var onProfileSheet: (ProfileHeaderSheet) -> Void = { _ in }
    /// Follow requests waiting: a dot on the gear while there are any.
    var followRequests: Int = 0
    /// Profile v2: the Activity bell at the top right of Feed, with Activity's unread dot.
    var activityBell = false
    var activityDot = false
    var onActivity: () -> Void = {}
    /// The week's kicker's moment: now, or a fixed one on PR screenshots.
    var kickerNow: Date? = nil
    /// December 31 and January 1: the date line names the day (`NewYearsLook`).
    @Environment(\.newYears) private var newYears

    /// The empty space between a header glyph and the edge of its 44 pt tap area. The button moves
    /// this far into the margin so the glyph, not the tap area, lines up with the page's edge.
    static let glyphInset: CGFloat = 11
    /// The wordmark's size on `tab`: Feed's title, or the header's mark.
    static func wordmarkSize(for tab: AppTab) -> LoreWordmark.Size { tab == .feed ? .feedTitle : .header }
    /// Profile v2's gradient tile has the one Settings gear (#356's mockup), so the top bar shows
    /// none on Profile. Profile v1 keeps the top bar's gear.
    static var showsProfileGear: Bool { !LaunchFlags.profileV2 }

    /// Your profile has no app name over it (Ben, Dec 22 2026): only a strip of page, which keeps
    /// the banner off the status bar. (Profile v1 still needs the bar for its gear.)
    static func showsBar(on tab: AppTab) -> Bool { tab != .profile || showsProfileGear }

    @ViewBuilder var body: some View {
        if Self.showsBar(on: tab) {
            bar
        } else {
            Theme.background.frame(maxWidth: .infinity).frame(height: CGFloat(ProfileBannerSpec.topStrip))
                .accessibilityHidden(true)
        }
    }

    private var bar: some View {
        // The wordmark and, on Profile, the gear. No subtitle and no hairline (round 3).
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            // The app icon's wordmark (main's #187). On Feed it is the page's title, drawn big
            // (the facelift's "lore." in place of the word "Feed"). Elsewhere the padding gives it
            // about the line height the "Lore" title had, so the header keeps its height.
            VStack(alignment: .leading, spacing: CGFloat(FeedHeaderSpec.kickerGap)) {
                LoreWordmark(isHeader: true, size: HeaderView.wordmarkSize(for: tab))
                    // As Lore opens, the period glows once.
                    .overlay { if tab == .feed { LaunchGlow() } }
                    .padding(.vertical, tab == .feed ? 0 : 7)
                // The week's rhythm: "monday · dec 14" under the wordmark on Feed.
                if tab == .feed && LaunchFlags.weekRhythm {
                    WeekKicker(text: newYears?.kicker ?? WeekRhythm.kicker(at: kickerNow ?? Date(), calendar: .current),
                               spoken: newYears?.spokenKicker)
                        .zIndex(-1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if tab == .feed && activityBell {
                // 44 pt tap area; the glyph stops growing at XL so it isn't clipped.
                // The Orbit mockup's bell (FeedBellButton, OrbitNavBar.swift).
                FeedBellButton(label: MainNav.activityBellLabel(hasUnread: activityDot),
                               dot: activityDot, action: onActivity)
            }
            if tab == .profile && Self.showsProfileGear {
                HeaderCircleButton(symbol: "gearshape", label: settingsButtonLabel(followRequests: followRequests),
                                   dot: showsFollowRequestDot(followRequests)) { onProfileSheet(.settings) }
                    .padding(.trailing, -Self.glyphInset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 44)
        .padding(HeaderView.edges(for: tab))
        .tabPageGround(Theme.background)
    }

    /// The header's padding. On Feed the wordmark is 20 pt from the left and the bell 16 pt from the
    /// right, as in the Orbit mockup; top and bottom are `FeedHeaderSpec`'s, about 30% shorter in
    /// all (Ben, Dec 22 2026). The feed adds `Theme.spaceSM` of its own under it.
    static func edges(for tab: AppTab) -> EdgeInsets {
        if tab == .feed {
            return EdgeInsets(top: CGFloat(FeedHeaderSpec.top), leading: 20, bottom: CGFloat(FeedHeaderSpec.bottom), trailing: 16)
        }
        return EdgeInsets(top: Theme.spaceLG, leading: Theme.pageEdge, bottom: Theme.spaceSM, trailing: Theme.pageEdge)
    }
}

/// Blush, wine-colored row under the header for sync problems. Dismissible. With `onRetry` it has
/// a Try again button.
/// A queued edit held because its night changed on another device.
struct HeldNightEdit: Equatable, Identifiable {
    let nightId: String
    let title: String
    var id: String { nightId }
}

/// Asks which version of a night to keep. It stays until one is chosen: there is no dismiss, so a
/// held edit can't be forgotten.
struct EditConflictBanner: View {
    let title: String
    let onChoose: (EditConflictChoice) -> Void

    static func message(_ title: String) -> String {
        "\"\(title)\" was also changed on another device. Your offline edit hasn't been sent. Which should we keep?"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(Self.message(title))
                .font(Theme.caption).foregroundColor(Theme.accent)
                .tabSkyScrim()
                .fixedSize(horizontal: false, vertical: true)
            choice("Keep my offline edit", .keepMine)
            choice("Keep the newer version", .keepNewer)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func choice(_ label: String, _ value: EditConflictChoice) -> some View {
        Button { onChoose(value) } label: {
            Text(label)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                .background(Theme.accent).clipShape(Capsule())
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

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

/// Room at the end of a tab's scrolling content, so the last row clears the raised + button.
enum TabBarClearance {
    static let bottom: CGFloat = 90
}

/// The bottom nav: Orbit (LoreApp/Facelift/OrbitNavBar.swift). The tabs are planets on one arc
/// and Log a night is the sun in the middle. Which tabs it has is LoreCore's MainNav, as before.
struct TabBarView: View {
    let tab: AppTab
    /// Called with the tapped tab; RootView pops to that tab's root and selects it.
    var onTab: (AppTab) -> Void
    var onAdd: () -> Void
    /// Something new in Activity (Explore v1).
    var activityDot = false
    /// Explore v1: Feed · Explore · + · Activity · Profile. Off: Feed · + · Profile.
    var fiveSlots = LaunchFlags.exploreTab
    /// Profile v2: Feed · Explore · + · Lists · Profile; Activity is Feed's bell.
    var profileV2 = LaunchFlags.profileV2
    /// Your initial, on Profile's planet. Empty shows a person symbol.
    var initial: String = ""
    /// Follow requests waiting: a dot on your planet, as on the gear.
    var followRequests: Int = 0
    /// Folded while the page scrolls down (#370, `OrbitCollapse`).
    var collapsed: Bool = false
    var onExpand: () -> Void = {}

    /// The nav folds on scroll, except in the simulator journeys (LORE_SIM_OUT), which tap tabs
    /// by name after scrolling and test the nav's own fold in LoreAppTests instead.
    static let collapsesOnScroll = ProcessInfo.processInfo.environment["LORE_SIM_OUT"] == nil
    /// The slots for these flags (LoreCore's MainNav).
    var nav: MainNav { MainNav(exploreTab: fiveSlots, profileV2: profileV2) }

    /// The planets, left to right.
    var planets: [OrbitPlanet] {
        OrbitNav.planets(for: nav, activityUnread: activityDot, followRequests: followRequests)
    }
    /// The planet that's filled in for `tab`.
    var selectedIndex: Int? { OrbitNav.selectedIndex(for: tab, in: nav) }

    var body: some View {
        OrbitNavBar(planets: planets, selected: selectedIndex, initial: initial,
                    onTab: onTab, onSun: onAdd, collapsed: collapsed, onExpand: onExpand)
    }
}

struct IdentifiableStr: Identifiable {
    let value: String
    var id: String { value }
}
