import XCTest
import LoreCore
@testable import LoreApp

/// Bug 1: a night logged before the history loads must not be ranked against an empty list,
/// and the history arriving later must not wipe anything.
/// Bug 2: a night that fails to save must survive a relaunch and be sent again, once.
///
/// Everything runs against `FakeNightSyncServer`: no network. Waits between retries go through a
/// fake `sleep` that records the delay and either returns at once or waits until a kick
/// (reconnect) cuts it short, so no test depends on a real clock.
@MainActor
final class OfflineSyncAppTests: XCTestCase {
    private var dir: URL!
    private let owner = "11111111-1111-1111-1111-111111111111"
    private let offline = URLError(.notConnectedToInternet)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineSyncAppTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: Bug 1: history not loaded yet

    func testNightLoggedBeforeHistoryLoadsIsHeldThenRankedAgainstTheFullHistory() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)

        // Offline at launch: the load fails and waits to retry.
        model.loadFromServer()
        await waitUntil { model.historyState == .failed(attempts: 1) }
        XCTAssertTrue(model.db.eveningRank.isEmpty)

        // The user logs a night anyway. It is held, not ranked against the empty list.
        let id = model.holdNight(newNightFlow(), tags: TagDraft())
        XCTAssertEqual(model.heldNights.map { $0.id }, [id])
        XCTAssertTrue(model.db.eveningRank.isEmpty, "nothing ranked yet")
        XCTAssertTrue(model.pendingStore.nights.isEmpty, "nothing queued for the server yet")
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).held.map { $0.id }, [id],
                       "held on disk, so it survives the app closing")

        // Holding the night tried the load again at once; coming back online does too. The
        // history arrives.
        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(model.historyState, .loaded)
        XCTAssertEqual(model.db.eveningRank, ["a", "b"])

        // The held night opens at the ranking step and is ranked against the full list.
        let start = model.addFlowStart(for: try XCTUnwrap(model.heldNights.first))
        XCTAssertEqual(start.flow.phase, "rank")
        let session = RankSession(flow: start.flow, db: model.db)
        XCTAssertEqual(session.eveningId, id)
        rankAll(session)
        model.commit(session.work, addedId: session.eveningId)

        XCTAssertEqual(model.db.eveningRank, ["a", id, "b"], "placed among the earlier nights, not #1 of 1")
        XCTAssertEqual(model.db.eveningBucket["a"], .loved)
        XCTAssertEqual(model.db.eveningBucket["b"], .fine)
        XCTAssertEqual(model.db.evenings.count, 3)
        XCTAssertTrue(model.heldNights.isEmpty)

        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.map { $0.id }, [id])
        XCTAssertEqual(server.saveCalls.first?.rankIndex, 1)
        XCTAssertEqual(server.saveCalls.first?.stops.first?.categoryRank, 1, "after Alpha, before Beta")
        let ranks = try XCTUnwrap(server.rankSyncs.last)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: ranks.nights.map { ($0.id, $0.rankIndex) }),
                       ["a": 0, id: 1, "b": 2], "earlier nights keep their places on the server")
        XCTAssertTrue(model.pendingStore.nights.isEmpty)
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).held.isEmpty)
    }

    func testFailedHistoryLoadRetriesWithGrowingWaitsUntilItWorks() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline, offline, offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.immediately)

        model.loadFromServer()
        await model.syncIdle()

        XCTAssertEqual(server.fetchCount, 4)
        XCTAssertEqual(sleeps.delays, [2, 4, 8])
        XCTAssertEqual(model.historyState, .loaded)
        XCTAssertEqual(model.db.eveningRank, ["a", "b"])
        XCTAssertNil(model.syncMessage, "the 'couldn't load' line goes once the nights are in")
    }

    func testReconnectRetriesTheHistoryWithoutWaitingOutTheBackoff() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)

        model.connectivityChanged(online: true)   // online at launch: not a reconnect
        XCTAssertEqual(server.fetchCount, 0)
        model.loadFromServer()
        await waitUntil { sleeps.delays.count == 1 }
        XCTAssertEqual(model.historyState, .failed(attempts: 1))
        XCTAssertEqual(model.syncMessage?.hasPrefix("Couldn't load your nights"), true)

        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(server.fetchCount, 2)
        XCTAssertEqual(model.historyState, .loaded)
    }

    /// A night ranked in an earlier run that never reached the server is put back into the
    /// history when it loads, at its rank, alongside every earlier night.
    func testHistoryLoadMergesThePendingNightInsteadOfReplacing() async throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(try pendingNight(rankedBetweenAAndB: "n-new"))
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let model = makeModel(server, store: store, sleep: SleepLog().untilKicked)

        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        XCTAssertEqual(model.db.eveningRank, ["a", "n-new", "b"])
        XCTAssertEqual(model.db.catRanks[.dinner], ["s-a", "n-new-s", "s-b"])
        XCTAssertEqual(model.db.evenings.count, 3)
    }

    func testPendingNightIsNotSentWhileTheHistoryHasNotLoaded() async throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(try pendingNight(rankedBetweenAAndB: "n-new"))
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = Array(repeating: offline, count: 10)   // stays offline
        let sleeps = SleepLog()
        let model = makeModel(server, store: store, sleep: sleeps.untilKicked)

        model.loadFromServer()
        await waitUntil { sleeps.delays.count == 1 }
        // Anything that asks for a save before the history is in (here a commit, which the add
        // flow never allows that early) still sends nothing.
        var early = emptyDatabase()
        early.evenings["early"] = Evening(id: "early", title: "E", person: "P", date: "2026-12-08", stopIds: [])
        early.eveningRank = ["early"]
        early.eveningBucket["early"] = .fine
        model.commit(early, addedId: "early")
        model.retryNow()
        // Long enough for a send to start if one were going to.
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertGreaterThanOrEqual(server.fetchCount, 2, "retryNow did try the history again")
        XCTAssertFalse(model.historyState.isLoaded)
        XCTAssertTrue(server.saveCalls.isEmpty)
        XCTAssertTrue(server.rankSyncs.isEmpty, "no rank positions sent against a missing history")
        XCTAssertEqual(store.nights.map { $0.id }, ["n-new", "early"], "both kept for later")
    }

    // MARK: Bug 2: a failed save

    func testFailedSaveSurvivesARelaunchAndIsSentAgainThenRemoved() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState.isLoaded }

        let id = commitNewNight(first)
        await waitUntil { server.saveCalls.count == 1 && first.pendingStore.pendingNight(id: id)?.attempts == 1 }
        XCTAssertEqual(first.syncMessage?.hasPrefix("Couldn't save your night to the server yet"), true)

        // Relaunch: a new store reads the same file.
        let relaunchedStore = PendingWriteStore(directory: dir, ownerId: owner)
        let kept = try XCTUnwrap(relaunchedStore.pendingNight(id: id))
        XCTAssertEqual(kept.attempts, 1)
        XCTAssertEqual(kept.rankIndex, 1)
        XCTAssertEqual(kept.stops.count, 1)

        let second = makeModel(server, store: relaunchedStore, sleep: SleepLog().untilKicked)
        second.loadFromServer()
        await waitUntil { second.historyState.isLoaded }
        XCTAssertEqual(second.db.eveningRank, ["a", id, "b"], "shown in the history before it's even sent")
        await second.syncIdle()

        XCTAssertEqual(server.saveCalls.map { $0.id }, [id, id])
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertTrue(relaunchedStore.nights.isEmpty)
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).nights.isEmpty,
                      "removed from disk only after the server confirmed it")
    }

    /// The request reached the server but the reply was lost. The retry sends the same night and
    /// stop ids, so the server (inserting with ON CONFLICT DO NOTHING) keeps one copy.
    func testRetryAfterALostReplyDoesNotMakeASecondNight() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.savedButReplyLost]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.immediately)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        let id = commitNewNight(model)
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.count, 2)
        XCTAssertEqual(server.saveCalls[0].id, server.saveCalls[1].id)
        XCTAssertEqual(server.saveCalls[0].stops.map { $0.id }, server.saveCalls[1].stops.map { $0.id })
        XCTAssertEqual(server.saveCalls[0].sendStarted, false)
        XCTAssertEqual(server.saveCalls[1].sendStarted, true, "sent as a repeat, so tags already there are skipped")
        XCTAssertEqual(server.detailUpdates.map { $0.id }, [id], "and the landed copy is brought up to date")
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertEqual(sleeps.delays, [2])
        XCTAssertTrue(model.pendingStore.nights.isEmpty)

        // Nothing left to send: another reconnect sends nothing.
        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.count, 2)
    }

    func testRepeatedKicksNeverSendTheSameNightTwiceAtOnce() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().immediately)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        let id = commitNewNight(model)
        model.retryNow()
        model.retryNow()
        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.map { $0.id }, [id])
        XCTAssertEqual(server.maxConcurrentSaves, 1)
        XCTAssertTrue(server.detailUpdates.isEmpty, "a clean first save needs no follow-up writes")
    }

    /// Edit night on a night the server hasn't confirmed: the edit goes with the night's own
    /// save. Here the first send landed but its reply was lost, so the retry's insert changes
    /// nothing; the follow-up update carries the new title and stops.
    func testEditingAPendingNightReachesTheServerEvenIfAnEarlierSendLanded() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.savedButReplyLost]
        let model = makeModel(server, sleep: SleepLog().untilKicked)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        let id = commitNewNight(model)
        await waitUntil { model.pendingStore.pendingNight(id: id)?.attempts == 1 }

        let ev = try XCTUnwrap(model.db.evenings[id])
        let drafts = ev.stopIds.compactMap { sid -> StopDraft? in
            guard let v = model.db.items[sid] else { return nil }
            return StopDraft(tmpId: sid, name: v.name, category: v.category, timeMinutes: v.timeMinutes ?? 0)
        }
        model.updateNight(eveningId: id, title: "Renamed", person: ev.person, date: ev.date, stops: drafts)
        XCTAssertEqual(model.pendingStore.pendingNight(id: id)?.title, "Renamed", "kept on disk at once")
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.map { $0.title }, ["New", "Renamed"])
        XCTAssertEqual(server.detailUpdates.map { $0.title }, ["Renamed"])
        XCTAssertEqual(server.stopEdits.map { $0.stopIds }, [ev.stopIds])
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertTrue(model.pendingStore.nights.isEmpty)
    }

    /// Same as above, but the app closes before the retry. On relaunch the server's (older) copy
    /// comes back with the history; the phone's edit must win, or the retry re-reads the old
    /// copy from the database and the edit is gone.
    func testAnEditMadeAfterASendLandedSurvivesARelaunch() async throws {
        var night = try pendingNight(rankedBetweenAAndB: "n-new")
        // What the server got before the reply was lost.
        var landed = history()
        landed.evenings["n-new"] = Evening(id: "n-new", title: night.title, person: night.person,
                                           date: night.date, stopIds: ["n-new-s"])
        landed.items["n-new-s"] = Venue(id: "n-new-s", name: "Gamma", category: .dinner, eveningId: "n-new", bucket: .loved)
        landed.catRanks[.dinner] = ["s-a", "n-new-s", "s-b"]
        landed.eveningRank = ["a", "n-new", "b"]
        landed.eveningBucket["n-new"] = .loved
        // Renamed on the phone afterwards; that only went to disk.
        night.title = "Renamed"
        night.sendStarted = true
        night.attempts = 1
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(night)

        let server = FakeNightSyncServer(owner: owner, library: landed)
        let model = makeModel(server, store: store, sleep: SleepLog().untilKicked)
        model.loadFromServer()
        await model.syncIdle()

        XCTAssertEqual(model.db.evenings["n-new"]?.title, "Renamed")
        XCTAssertEqual(server.saveCalls.map { $0.title }, ["Renamed"])
        XCTAssertEqual(server.detailUpdates.map { $0.title }, ["Renamed"], "the landed copy is brought up to date")
        XCTAssertEqual(model.db.eveningRank, ["a", "n-new", "b"])
        XCTAssertTrue(store.nights.isEmpty)
    }

    /// A stop tag is kept by stop id, so it still points at the right stop after an edit
    /// reorders the night before it's sent.
    func testStopTagsAreKeptByStopIdAtCommit() throws {
        let model = makeModel(FakeNightSyncServer(owner: owner, library: history()), sleep: SleepLog().untilKicked)
        let session = RankSession(flow: newNightFlow(), db: emptyDatabase())
        rankAll(session)
        let stopId = try XCTUnwrap(session.work.evenings[session.eveningId]?.stopIds.first)
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: "f1", stopIndex: nil),
                                    PendingNightTag(taggedUserId: "f2", stopIndex: 0),
                                    PendingNightTag(taggedUserId: "f3", stopIndex: 7)],
                                   nightId: session.eveningId)
        model.commit(session.work, addedId: session.eveningId)
        XCTAssertEqual(model.pendingStore.pendingNight(id: session.eveningId)?.tags,
                       [PendingTag(taggedUserId: "f1", stopId: nil), PendingTag(taggedUserId: "f2", stopId: stopId)])
    }

    func testNewNightsInsertOnceOnTheServer() {
        XCTAssertTrue(SupabaseAPI.insertOncePrefer.contains("resolution=ignore-duplicates"))
        XCTAssertTrue(SupabaseAPI.insertOncePrefer.contains("return=minimal"))
        XCTAssertEqual(SupabaseAPI.insertOnceParams, ["on_conflict": "id"])
    }

    // MARK: Helpers

    private func makeModel(_ server: FakeNightSyncServer, store: PendingWriteStore? = nil,
                           sleep: @escaping RetryLoop.Sleep) -> AppModel {
        AppModel(server: server, store: store ?? PendingWriteStore(directory: dir, ownerId: owner),
                 backoff: RetryBackoff(base: 2, cap: 300), sleep: sleep,
                 now: { Date(timeIntervalSince1970: 1_796_000_000) })
    }

    /// Two nights already on the server: a (Loved, Alpha), b (Fine, Beta).
    private func history() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["a"] = Evening(id: "a", title: "A", person: "P", date: "2026-11-01", stopIds: ["s-a"])
        db.evenings["b"] = Evening(id: "b", title: "B", person: "P", date: "2026-11-02", stopIds: ["s-b"])
        db.items["s-a"] = Venue(id: "s-a", name: "Alpha", category: .dinner, eveningId: "a", bucket: .loved)
        db.items["s-b"] = Venue(id: "s-b", name: "Beta", category: .dinner, eveningId: "b", bucket: .fine)
        db.catRanks[.dinner] = ["s-a", "s-b"]
        db.eveningRank = ["a", "b"]
        db.eveningBucket = ["a": .loved, "b": .fine]
        return db
    }

    private func newNightFlow() -> FlowState {
        var flow = FlowState()
        flow.title = "New"
        flow.person = "Q"
        flow.date = "2026-12-08"
        flow.stops = [StopDraft(tmpId: UUID().uuidString.lowercased(), name: "Gamma", category: .dinner,
                                timeMinutes: 20 * 60)]
        return flow
    }

    /// Loved every time, and the one it's compared with always wins: just below the other Loved ones.
    private func rankAll(_ session: RankSession) {
        for _ in 0..<50 where !session.finished {
            switch session.mode {
            case "compare": session.answerCompare(newIsBetter: false)
            default: session.beginSearch(.loved)
            }
        }
        XCTAssertTrue(session.finished)
    }

    @discardableResult
    private func commitNewNight(_ model: AppModel) -> String {
        let session = RankSession(flow: newNightFlow(), db: model.db)
        rankAll(session)
        model.commit(session.work, addedId: session.eveningId)
        return session.eveningId
    }

    private func pendingNight(rankedBetweenAAndB id: String) throws -> PendingNight {
        var phone = history()
        phone.evenings[id] = Evening(id: id, title: "New", person: "Q", date: "2026-12-08", stopIds: ["\(id)-s"])
        phone.items["\(id)-s"] = Venue(id: "\(id)-s", name: "Gamma", category: .dinner, eveningId: id, bucket: .loved)
        phone.catRanks[.dinner] = ["s-a", "\(id)-s", "s-b"]
        phone.eveningRank = ["a", id, "b"]
        phone.eveningBucket[id] = .loved
        return try XCTUnwrap(PendingNight(nightId: id, in: phone, ownerId: owner, tags: [],
                                          createdAt: Date(timeIntervalSince1970: 1_795_000_000)))
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("condition never became true", file: file, line: line)
    }
}

/// Records each wait the retry loops ask for.
private final class SleepLog {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []
    var delays: [TimeInterval] { lock.withLock { recorded } }

    private func record(_ d: TimeInterval) { lock.withLock { recorded.append(d) } }

    /// Doesn't wait at all.
    var immediately: RetryLoop.Sleep { { [self] d in record(d) } }
    /// Waits until a kick (reconnect, new work) cancels it. An hour otherwise, far past any test.
    var untilKicked: RetryLoop.Sleep {
        { [self] d in
            record(d)
            try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
        }
    }
}

/// Stands in for Supabase. The history comes from `library`; `savePendingNight` keeps one copy
/// per night id, as the real inserts do with ON CONFLICT DO NOTHING (the request shape that
/// does that is checked in `PendingNightRequestTests`). Main-actor isolated, like the tests that
/// read it, so nothing races.
@MainActor
private final class FakeNightSyncServer: NightSyncServer {
    enum SaveOutcome {
        case ok
        case fail(Error)
        /// The night lands but the reply never arrives.
        case savedButReplyLost
    }

    nonisolated let userId: String?
    var library: AppDatabase
    private(set) var detailUpdates: [(id: String, title: String)] = []
    private(set) var stopEdits: [(nightId: String, stopIds: [String])] = []
    /// Thrown by the next fetches, in order; after that the library comes back.
    var libraryErrors: [Error] = []
    /// What the next saves do, in order; after that they succeed.
    var saveOutcomes: [SaveOutcome] = []

    private(set) var fetchCount = 0
    private(set) var saveCalls: [PendingNight] = []
    private(set) var rankSyncs: [(nights: [NightRankRow], stops: [StopRankRow])] = []
    private(set) var nightsOnServer: [String] = []
    private(set) var maxConcurrentSaves = 0
    private var savesRunning = 0

    init(owner: String, library: AppDatabase) {
        userId = owner
        self.library = library
    }

    func fetchMyLibrary() async throws -> MyLibrary {
        fetchCount += 1
        if !libraryErrors.isEmpty { throw libraryErrors.removeFirst() }
        return MyLibrary(db: library, rankingColumnsAvailable: true)
    }

    func savePendingNight(_ night: PendingNight) async throws -> [String] {
        saveCalls.append(night)
        savesRunning += 1
        maxConcurrentSaves = max(maxConcurrentSaves, savesRunning)
        defer { savesRunning -= 1 }
        await Task.yield()
        let outcome = saveOutcomes.isEmpty ? .ok : saveOutcomes.removeFirst()
        switch outcome {
        case .fail(let error):
            throw error
        case .savedButReplyLost:
            insertOnce(night.id)
            throw URLError(.networkConnectionLost)
        case .ok:
            insertOnce(night.id)
            return []
        }
    }

    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
        rankSyncs.append((nights, stops))
    }

    func uploadNightPhotos(_ images: [Data], nightId: String) async -> [String] { [] }

    func updateNight(id: String, title: String, person: String, date: String) async throws {
        detailUpdates.append((id, title))
    }

    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
        stopEdits.append((nightId, ordered.map { $0.id }))
    }

    private func insertOnce(_ id: String) {
        if !nightsOnServer.contains(id) { nightsOnServer.append(id) }
    }
}

/// The requests the real `SupabaseAPI.savePendingNight` makes, answered offline by
/// `RecordingNetwork`: inserts that skip rows already there, friend tags not sent twice on a
/// repeat, and nothing sent for another account's night.
@MainActor
final class PendingNightRequestTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "44444444-4444-4444-8444-444444444444"
    private let stopId = "55555555-5555-4555-8555-555555555555"
    private let friendA = "66666666-6666-4666-8666-666666666666"
    private let friendB = "77777777-7777-4777-8777-777777777777"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        let (stop, friend) = (stopId, friendA)
        RecordingNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("GET", "/rest/v1/night_tags"):
                // friendA is already tagged on the whole night.
                return (200, #"[{"tagged_user_id":"\#(friend)","stop_id":null}]"#)
            case ("GET", "/rest/v1/stops"):
                return (200, #"[{"id":"\#(stop)","sort_order":0}]"#)
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
    }

    override func tearDown() async throws {
        RecordingNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func night(sendStarted: Bool, owner: String? = nil) -> PendingNight {
        PendingNight(id: nightId, ownerId: owner ?? uid, title: "T", person: "P", date: "2026-12-08",
                     score: 8, bucket: .loved, rankIndex: 0,
                     stops: [PendingStop(id: stopId, name: "Spot", category: .drinks, timeMinutes: 1260,
                                         bucket: .loved, categoryRank: 0)],
                     tags: [PendingTag(taggedUserId: friendA, stopId: nil),
                            PendingTag(taggedUserId: friendB, stopId: stopId)],
                     createdAt: Date(timeIntervalSince1970: 1_796_000_000), sendStarted: sendStarted)
    }

    func testNightAndStopInsertsSkipRowsThatAreAlreadyThere() async throws {
        _ = try await SupabaseAPI.shared.savePendingNight(night(sendStarted: false))

        for path in ["/rest/v1/nights", "/rest/v1/stops"] {
            let insert = try XCTUnwrap(RecordingNetwork.requests.first { $0.method == "POST" && $0.path == path })
            XCTAssertEqual(insert.query["on_conflict"], "id", path)
            XCTAssertTrue(insert.prefer?.contains("resolution=ignore-duplicates") == true, path)
        }
        let stopRow = try XCTUnwrap(RecordingNetwork.jsonRows(path: "/rest/v1/stops").first)
        XCTAssertEqual(stopRow["id"] as? String, stopId)
        XCTAssertEqual(stopRow["bucket"] as? String, "loved", "the stop goes with its rank")
        XCTAssertEqual(stopRow["category_rank"] as? Int, 0)
        XCTAssertFalse(RecordingNetwork.requests.contains { $0.method == "GET" && $0.path == "/rest/v1/night_tags" },
                       "a first send doesn't look for tags already there")
    }

    func testARepeatDoesNotSendTagsThatAlreadyLanded() async throws {
        _ = try await SupabaseAPI.shared.savePendingNight(night(sendStarted: true))

        XCTAssertTrue(RecordingNetwork.requests.contains { $0.method == "GET" && $0.path == "/rest/v1/night_tags" })
        let tagged = RecordingNetwork.jsonRows(path: "/rest/v1/night_tags").compactMap { $0["tagged_user_id"] as? String }
        XCTAssertEqual(tagged, [friendB], "friendA was already there")
    }

    /// An earlier send landed with the stops in another order, and the night was reordered on
    /// the phone since. The repeat's stop insert skips rows already there, so the server's
    /// sort_order is stale; a stop tag must still go to its own stop.
    func testARepeatTagsTheRightStopAfterAReorder() async throws {
        let other = "88888888-8888-4888-8888-888888888888"
        let (first, second) = (stopId, other)
        RecordingNetwork.start { rq in
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("GET", "/rest/v1/stops"):
                // The server's order from the earlier send: `stopId` first.
                return (200, #"[{"id":"\#(first)","sort_order":0},{"id":"\#(second)","sort_order":1}]"#)
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
        // The phone now has `other` first, and friendB is tagged on `stopId`.
        let reordered = PendingNight(
            id: nightId, ownerId: uid, title: "T", person: "P", date: "2026-12-08",
            score: 8, bucket: .loved, rankIndex: 0,
            stops: [PendingStop(id: other, name: "Other", category: .dinner, timeMinutes: 1140),
                    PendingStop(id: stopId, name: "Spot", category: .drinks, timeMinutes: 1260)],
            tags: [PendingTag(taggedUserId: friendB, stopId: stopId)],
            createdAt: Date(timeIntervalSince1970: 1_796_000_000), sendStarted: true)

        _ = try await SupabaseAPI.shared.savePendingNight(reordered)

        let rows = RecordingNetwork.jsonRows(path: "/rest/v1/night_tags")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["tagged_user_id"] as? String, friendB)
        XCTAssertEqual(rows.first?["stop_id"] as? String, stopId)
    }

    func testAnotherAccountsNightIsNotSent() async {
        do {
            _ = try await SupabaseAPI.shared.savePendingNight(
                night(sendStarted: false, owner: "99999999-9999-4999-8999-999999999999"))
            XCTFail("should refuse")
        } catch {}
        XCTAssertTrue(RecordingNetwork.requests.isEmpty)
    }
}

/// Answers every request offline and records method, path, query, `Prefer` and JSON body.
final class RecordingNetwork: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: [String: String]
        let prefer: String?
        let body: Data?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ handler: @escaping (URLRequest) -> (Int, String)) {
        lock.withLock { self.handler = handler; seen = [] }
        URLProtocol.registerClass(RecordingNetwork.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(RecordingNetwork.self)
        lock.withLock { handler = nil; seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    /// Every JSON row POSTed to `path`, across requests.
    static func jsonRows(path: String) -> [[String: Any]] {
        requests.filter { $0.method == "POST" && $0.path == path }.flatMap { r -> [[String: Any]] in
            guard let body = r.body, let json = try? JSONSerialization.jsonObject(with: body) else { return [] }
            if let rows = json as? [[String: Any]] { return rows }
            if let row = json as? [String: Any] { return [row] }
            return []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var query: [String: String] = [:]
        for item in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value
        }
        let seen = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "", query: query,
                        prefer: request.value(forHTTPHeaderField: "Prefer"), body: Self.bodyData(request))
        let reply = Self.lock.withLock { () -> (Int, String) in
            Self.seen.append(seen)
            return Self.handler?(request) ?? (500, "")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to a protocol as a stream, not `httpBody`.
    private static func bodyData(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
