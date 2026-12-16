import XCTest
import LoreCore
@testable import LoreApp

/// Library load: `buildLibraryDatabase` turns server rows (`SBNight`, in SupabaseAPI.swift)
/// into the local database. Moved here from RankingEngineTests when the ranking engine
/// moved to the LoreCore package (its tests are in Packages/LoreCore/Tests/LoreCoreTests).
final class LibraryLoadTests: XCTestCase {

    // MARK: Library load

    func testBuildLibraryHandlesNullStopIdAndSortsByRank() throws {
        let json = """
        [
          {"id":"n2","user_id":"u","title":"Second","person":"P","date":"2026-12-02","score":5.0,
           "created_at":"2026-12-02T00:00:00Z","bucket":"fine","rank_index":1,
           "stops":[{"id":null,"name":"Nameless","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"fine","category_rank":1}]},
          {"id":"n1","user_id":"u","title":"First","person":"P","date":"2026-12-01","score":9.0,
           "created_at":"2026-12-01T00:00:00Z","bucket":"loved","rank_index":0,
           "stops":[{"id":"s1","name":"Top","category":"Dinner","highlight":true,"sort_order":0,
                     "bucket":"loved","category_rank":0}]},
          {"id":"n3","user_id":"u","title":"Legacy","person":"P","date":"2026-11-01","score":4.2,
           "created_at":"2026-11-01T00:00:00Z","stops":[]}
        ]
        """
        let nights = try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
        let db = buildLibraryDatabase(nights)
        XCTAssertEqual(db.eveningRank, ["n1", "n2", "n3"])
        XCTAssertEqual(db.eveningBucket["n1"], .loved)
        XCTAssertNil(db.eveningBucket["n3"])
        XCTAssertEqual(db.evenings["n3"]?.serverScore, 4.2)
        XCTAssertNil(db.evenings["n1"]?.serverScore)
        let dinner = db.catRanks[.dinner] ?? []
        XCTAssertEqual(dinner.count, 2)
        XCTAssertEqual(dinner.first, "s1")
        XCTAssertFalse(dinner[1].isEmpty)
        XCTAssertEqual(eveningScoresFor(db)["n3"], 4.2)
    }

    /// Regression: load used to regroup by bucket, pushing a Fine night saved
    /// between two Loved nights below both of them. The saved rank order wins.
    func testBuildLibraryKeepsSavedRankOrderAcrossBuckets() throws {
        let json = """
        [
          {"id":"l2","user_id":"u","title":"L2","person":"P","date":"2026-12-03","score":7.0,
           "created_at":"2026-12-03T00:00:00Z","bucket":"loved","rank_index":2,
           "stops":[{"id":"s_l2","name":"C","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"loved","category_rank":2}]},
          {"id":"legacy","user_id":"u","title":"Old","person":"P","date":"2026-10-01","score":5.0,
           "created_at":"2026-10-01T00:00:00Z","stops":[]},
          {"id":"f1","user_id":"u","title":"F1","person":"P","date":"2026-12-02","score":6.0,
           "created_at":"2026-12-02T00:00:00Z","bucket":"fine","rank_index":1,
           "stops":[{"id":"s_f1","name":"B","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"fine","category_rank":1}]},
          {"id":"l1","user_id":"u","title":"L1","person":"P","date":"2026-12-01","score":9.0,
           "created_at":"2026-12-01T00:00:00Z","bucket":"loved","rank_index":0,
           "stops":[{"id":"s_l1","name":"A","category":"Dinner","highlight":false,"sort_order":0,
                     "bucket":"loved","category_rank":0}]}
        ]
        """
        let nights = try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
        let db = buildLibraryDatabase(nights)
        XCTAssertEqual(db.eveningRank, ["l1", "f1", "l2", "legacy"])
        XCTAssertEqual(db.catRanks[.dinner], ["s_l1", "s_f1", "s_l2"])
        XCTAssertEqual(db.eveningBucket["f1"], .fine)
    }

    // MARK: A load that finishes after its account signed out (BB-12)

    private let accountA = "11111111-1111-4111-8111-111111111111"
    private let accountB = "22222222-2222-4222-8222-222222222222"

    /// Signs in as `uid` (stored session only, no network) and returns what puts the phone back.
    private func signIn(as uid: String) -> () -> Void {
        let keys = ["sb.access", "sb.uid", "lore.rankedCopies"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        UserDefaults.standard.set("access-a", forKey: "sb.access")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        RankedCopies.removeAll()
        return {
            for (k, v) in zip(keys, saved) {
                if let v { UserDefaults.standard.set(v, forKey: k) }
                else { UserDefaults.standard.removeObject(forKey: k) }
            }
        }
    }

    /// Account A's library: one night, its ranking of a night a friend tagged it in.
    private func libraryWithRankedCopy() -> MyLibrary {
        var db = emptyDatabase()
        db.evenings["copy-1"] = Evening(id: "copy-1", title: "Tagged", person: "P", date: "2026-12-01", stopIds: [])
        db.eveningRank = ["copy-1"]
        db.eveningBucket = ["copy-1": .loved]
        return MyLibrary(db: db, rankingColumnsAvailable: true,
                         copyLinks: [RankedCopyLink(nightId: "copy-1", taggedFromNightId: "source-1")])
    }

    /// The control: a load for the account still signed in fills the cache.
    @MainActor
    func testFinishLoadForTheSignedInAccountRefreshesRankedCopies() {
        let restore = signIn(as: accountA)
        defer { restore() }
        let model = AppModel()

        model.finishLoad(libraryWithRankedCopy(), editsAtStart: 0, startedFor: accountA)

        XCTAssertEqual(RankedCopies.copy(of: "source-1"), "copy-1")
        XCTAssertTrue(model.libraryLoaded)
    }

    /// Regression: A's load finished after A logged out and B signed in. It refilled
    /// `RankedCopies` (cleared at log out) with A's copies, and put A's nights in `db`.
    @MainActor
    func testFinishLoadAfterTheUserIdChangedLeavesRankedCopiesEmpty() {
        let restore = signIn(as: accountA)
        defer { restore() }
        let model = AppModel()
        UserDefaults.standard.set(accountB, forKey: "sb.uid")

        model.finishLoad(libraryWithRankedCopy(), editsAtStart: 0, startedFor: accountA)

        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertTrue(model.db.evenings.isEmpty)
        XCTAssertFalse(model.libraryLoaded)
    }

    /// The same through `loadFromServer`: the account changes while the fetch is out.
    @MainActor
    func testLoadFromServerThatOutlivesItsAccountChangesNothing() async {
        let restore = signIn(as: accountA)
        defer { restore() }
        let model = AppModel()
        let library = libraryWithRankedCopy()
        let nextAccount = accountB
        model.fetchLibrary = {
            // A logs out (which clears the cache) and B signs in before the reply comes back.
            RankedCopies.removeAll()
            UserDefaults.standard.set(nextAccount, forKey: "sb.uid")
            return library
        }

        model.loadFromServer()
        await model.libraryLoadTask?.value

        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertTrue(model.db.evenings.isEmpty)
        XCTAssertFalse(model.libraryLoaded)
    }

    /// A load held while a ranking screen was open, applied after the account changed.
    @MainActor
    func testHeldLoadAppliedAfterTheUserIdChangedChangesNothing() {
        let restore = signIn(as: accountA)
        defer { restore() }
        let model = AppModel()
        model.rankingSessionStarted()
        model.finishLoad(libraryWithRankedCopy(), editsAtStart: 0, startedFor: accountA)
        UserDefaults.standard.set(accountB, forKey: "sb.uid")

        model.rankingSessionEnded()

        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertTrue(model.db.evenings.isEmpty)
        XCTAssertFalse(model.libraryLoaded)
    }
}
