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
}
