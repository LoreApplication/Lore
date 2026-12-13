import XCTest
import LoreCore
@testable import LoreApp

/// BB-6: the add flow's rank step used to build its `RankSession` from whatever `AppModel.db`
/// held, which is empty until the launch load finishes (or for good, if it failed). The new
/// night was ranked "#1 of 1", saved at rank_index 0 and its stops at category_rank 0, on top of
/// the real #1. Now a new night's session is only made once the library has loaded.
/// Offline: the library is applied with `finishLoad`, never fetched.
final class RankBeforeLoadTests: XCTestCase {

    /// Two Loved nights, each with one Loved dinner stop: the "real" library.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        for (n, s, name) in [("n1", "d1", "Top Spot"), ("n2", "d2", "Second Spot")] {
            db.evenings[n] = Evening(id: n, title: n, person: "P", date: "2026-12-01", stopIds: [s])
            db.items[s] = Venue(id: s, name: name, category: .dinner, eveningId: n, bucket: .loved)
            db.eveningBucket[n] = .loved
        }
        db.eveningRank = ["n1", "n2"]
        db.catRanks[.dinner] = ["d1", "d2"]
        return db
    }

    private func newNight() -> FlowState {
        var flow = FlowState()
        flow.title = "Tacos"
        flow.phase = "rank"
        flow.stops = [StopDraft(tmpId: "t1", name: "HB Studio", category: .dinner)]
        return flow
    }

    @MainActor
    func testNoRankSessionBeforeTheLibraryLoads() {
        let model = AppModel()
        XCTAssertFalse(model.libraryLoaded)
        XCTAssertNotEqual(model.rankGate, .rank)
        XCTAssertNil(model.newNightRankSession(newNight()),
                     "a new night must not be ranked against the empty pre-load list")
        // Nothing reached the model's database, so nothing can be committed.
        XCTAssertTrue(model.db.evenings.isEmpty)
        XCTAssertTrue(model.db.eveningRank.isEmpty)
    }

    /// Even with nights already on the phone (e.g. set before the load lands), ranking still
    /// waits for the load: only the loaded library is the full list.
    @MainActor
    func testLocalNightsAloneDoNotOpenRanking() {
        let model = AppModel()
        model.db = library()
        XCTAssertNil(model.newNightRankSession(newNight()))
    }

    @MainActor
    func testOnceLoadedTheNewNightRanksAgainstTheRealList() throws {
        let model = AppModel()
        model.finishLoad(MyLibrary(db: library(), rankingColumnsAvailable: true), editsAtStart: 0)
        XCTAssertTrue(model.libraryLoaded)
        XCTAssertEqual(model.rankGate, .rank)

        let s = try XCTUnwrap(model.newNightRankSession(newNight()))
        // The night: "Not great" with no other Not great night places it under both real nights.
        // The stop isn't ranked: it goes last in Dinner with no bucket.
        s.beginSearch(.meh)
        XCTAssertTrue(s.finished)

        let newStop = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds.first)
        XCTAssertEqual(s.work.eveningRank, ["n1", "n2", s.eveningId])
        XCTAssertEqual(s.work.catRanks[.dinner], ["d1", "d2", newStop])
        XCTAssertNil(s.work.items[newStop]?.bucket)
        XCTAssertEqual(s.result?.position, 3)
        XCTAssertEqual(s.result?.total, 3, "ranked against the real list, not \"#1 of 1\"")
    }

    /// A Loved night is compared with the real nights, not placed at #1 of an empty list.
    @MainActor
    func testOnceLoadedALovedNightIsComparedWithTheRealNights() throws {
        let model = AppModel()
        model.finishLoad(MyLibrary(db: library(), rankingColumnsAvailable: true), editsAtStart: 0)
        let s = try XCTUnwrap(model.newNightRankSession(newNight()))
        s.beginSearch(.loved)
        XCTAssertEqual(s.mode, "compare")
        let opponent = try XCTUnwrap(s.compareCards()?.oppCard.title)
        XCTAssertTrue(["n1", "n2"].contains(opponent), "compared with a real night, not a stop")
    }

    // MARK: A load that finished without applying the library (#154's `.keepLocal`)

    /// Edit Night's server writes go nowhere.
    private final class FakeServer: EditNightServer {
        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { [] }
        /// Runs when Edit Night's write reaches the server: a test can sign out there.
        var onUpdateNight: () -> Void = {}
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            onUpdateNight()
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private struct Offline: Error {}

    /// A model whose launch load came back after a local change (an Edit Night save of "n9"), so
    /// `finishLoad` kept the local database (`.keepLocal`). `server` is what the server has.
    @MainActor
    private func modelWithKeptLocalLoad(server: AppDatabase,
                                        editServer: FakeServer = FakeServer()) -> AppModel {
        let model = AppModel()
        model.isSignedIn = { false }
        model.editNightServer = editServer
        var local = emptyDatabase()
        local.evenings["n9"] = Evening(id: "n9", title: "Tacos", person: "P", date: "2026-12-02", stopIds: [])
        model.db = local
        model.updateNight(eveningId: "n9", title: "Tacos and a walk", person: "P", date: "2026-12-02", stops: [])
        model.finishLoad(MyLibrary(db: server, rankingColumnsAvailable: true), editsAtStart: 0)
        return model
    }

    /// With #154, `.keepLocal` leaves `libraryLoaded` false while the launch load counts as
    /// started, and the rank step said "Loading your nights…" for good, with no Try again.
    /// Before #154, `.keepLocal` set `libraryLoaded`, and a night was ranked against `db`, which
    /// held only this session's edits. Either way the step now offers Try again.
    @MainActor
    func testKeptLocalLoadOffersTryAgainNotLoading() {
        let model = modelWithKeptLocalLoad(server: library())
        XCTAssertEqual(model.db.evenings["n9"]?.title, "Tacos and a walk", "the local change is kept")
        XCTAssertFalse(model.serverLibraryApplied)
        XCTAssertNotEqual(model.rankGate, .loading, "a finished load must not read as loading")
        XCTAssertEqual(model.rankGate, .failed)
        XCTAssertNil(model.newNightRankSession(newNight()), "never ranked against this session's edits alone")
    }

    /// Try again after a kept-out load reloads, and with no change during the reload it applies:
    /// the step ranks against the whole library.
    @MainActor
    func testTryAgainAfterKeptLocalLoadAppliesTheLibrary() async throws {
        var server = library()
        server.evenings["n9"] = Evening(id: "n9", title: "Tacos and a walk", person: "P",
                                        date: "2026-12-02", stopIds: [])
        let saved = server
        let model = modelWithKeptLocalLoad(server: library())
        model.isSignedIn = { true }
        model.fetchLibrary = { MyLibrary(db: saved, rankingColumnsAvailable: true) }

        model.loadLibraryForRanking()
        XCTAssertEqual(model.rankGate, .loading)
        await model.libraryLoadTask?.value
        XCTAssertTrue(model.serverLibraryApplied)
        XCTAssertEqual(model.rankGate, .rank)
        XCTAssertEqual(Set(model.db.evenings.keys), ["n1", "n2", "n9"])
        let s = try XCTUnwrap(model.newNightRankSession(newNight()))
        s.beginSearch(.meh)
        s.beginSearch(.meh)
        XCTAssertEqual(s.result?.total, 3, "ranked against the whole library")
    }

    /// A failed load offers Try again, and a retry that succeeds opens ranking.
    @MainActor
    func testFailedLoadThenTryAgainRanks() async {
        let model = AppModel()
        model.isSignedIn = { true }
        var offline = true
        let lib = library()
        model.fetchLibrary = {
            if offline { throw Offline() }
            return MyLibrary(db: lib, rankingColumnsAvailable: true)
        }
        model.loadLibraryForRanking()
        XCTAssertEqual(model.rankGate, .loading)
        await model.libraryLoadTask?.value
        XCTAssertEqual(model.rankGate, .failed)

        offline = false
        model.loadLibraryForRanking()
        XCTAssertEqual(model.rankGate, .loading)
        await model.libraryLoadTask?.value
        XCTAssertEqual(model.rankGate, .rank)
    }

    // MARK: The account changes while Try again's load runs (BB-12, from #162)

    private let accountA = "11111111-1111-4111-8111-111111111111"
    private let accountB = "22222222-2222-4222-8222-222222222222"

    /// Signs in as `uid` (stored session only, no network) and returns what puts the phone back.
    private func signIn(as uid: String) -> () -> Void {
        let keys = ["sb.access", "sb.uid"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        UserDefaults.standard.set("access-a", forKey: "sb.access")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        return {
            for (k, v) in zip(keys, saved) {
                if let v { UserDefaults.standard.set(v, forKey: k) }
                else { UserDefaults.standard.removeObject(forKey: k) }
            }
        }
    }

    /// Regression: Try again's reload is account A's. A logs out and B signs in while the fetch
    /// is out, so the reply is A's library. It must not land: `finishLoad` has to be told which
    /// account the load started for, or it checks against B, who is signed in now.
    @MainActor
    func testTryAgainLoadThatOutlivesItsAccountChangesNothing() async {
        let restore = signIn(as: accountA)
        defer { restore() }
        let model = modelWithKeptLocalLoad(server: library())
        model.isSignedIn = { true }
        let aLibrary = library()
        let nextAccount = accountB
        model.fetchLibrary = {
            UserDefaults.standard.set(nextAccount, forKey: "sb.uid")
            return MyLibrary(db: aLibrary, rankingColumnsAvailable: true)
        }

        model.loadLibraryForRanking()
        await model.libraryLoadTask?.value

        XCTAssertFalse(model.serverLibraryApplied)
        XCTAssertEqual(Set(model.db.evenings.keys), ["n9"], "account A's library never lands")
        XCTAssertNil(model.newNightRankSession(newNight()))
    }

    /// Try again waits for queued writes before it fetches. If A signs out while they run, it
    /// doesn't fetch at all: the fetch would go out under B's session.
    @MainActor
    func testTryAgainDoesNotFetchWhenTheAccountChangedDuringQueuedWrites() async {
        let restore = signIn(as: accountA)
        defer { restore() }
        let editServer = FakeServer()
        let nextAccount = accountB
        editServer.onUpdateNight = { UserDefaults.standard.set(nextAccount, forKey: "sb.uid") }
        let model = modelWithKeptLocalLoad(server: library(), editServer: editServer)
        model.isSignedIn = { true }
        var fetches = 0
        let aLibrary = library()
        model.fetchLibrary = {
            fetches += 1
            return MyLibrary(db: aLibrary, rankingColumnsAvailable: true)
        }

        model.loadLibraryForRanking()
        await model.libraryLoadTask?.value

        XCTAssertEqual(fetches, 0, "no fetch after the account changed")
        XCTAssertFalse(model.serverLibraryApplied)
        XCTAssertEqual(Set(model.db.evenings.keys), ["n9"])
    }
}
