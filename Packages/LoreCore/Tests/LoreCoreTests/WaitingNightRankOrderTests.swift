import XCTest
@testable import LoreCore

/// Nights and stops logged offline go back into the library at the places they had. After Lore was
/// closed and opened again they came back in another order, and that order was then saved.
final class WaitingNightRankOrderTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"

    /// Three Loved nights, and two Loved bars.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        for id in ["a", "b", "c"] {
            db.evenings[id] = Evening(id: id, title: id, person: "", date: "2026-12-01", stopIds: [])
            db.eveningBucket[id] = .loved
        }
        db.eveningRank = ["a", "b", "c"]
        db.evenings["a"]?.stopIds = ["x", "y"]
        for id in ["x", "y"] {
            db.items[id] = Venue(id: id, name: id, category: .drinks, eveningId: "a", bucket: .loved)
        }
        db.catRanks[.drinks] = ["x", "y"]
        return db
    }

    private func log(_ id: String, stops: [String], order: [String], bars: [String], into db: inout AppDatabase) {
        db.evenings[id] = Evening(id: id, title: id, person: "", date: "2026-12-12", stopIds: stops)
        db.eveningBucket[id] = .loved
        for s in stops { db.items[s] = Venue(id: s, name: s, category: .drinks, eveningId: id, bucket: .loved) }
        db.eveningRank = order
        db.catRanks[.drinks] = bars
    }

    private func record(_ id: String, at seconds: TimeInterval, in db: AppDatabase) throws -> OutboxNight {
        try XCTUnwrap(OutboxNight(nightId: id, in: db, ownerId: me, createdAt: Date(timeIntervalSince1970: seconds)))
    }

    /// Two bars on one night, the later one the better: #1 and #2 of the list.
    func testOneNightsStopsKeepTheirPlaces() throws {
        var db = library()
        log("n1", stops: ["first", "second"], order: ["n1", "a", "b", "c"], bars: ["second", "first", "x", "y"], into: &db)
        var fresh = library()
        try record("n1", at: 1, in: db).insert(into: &fresh)
        XCTAssertEqual(fresh.catRanks[.drinks], ["second", "first", "x", "y"])
    }

    /// The second night was better than the first, and both waited for a connection.
    func testNightsThatWaitedTogetherKeepTheirPlaces() throws {
        var db = library()
        log("n1", stops: ["s1"], order: ["n1", "a", "b", "c"], bars: ["s1", "x", "y"], into: &db)
        log("n2", stops: ["s2"], order: ["n2", "n1", "a", "b", "c"], bars: ["s2", "s1", "x", "y"], into: &db)
        // Both records as they stand now, which is how the app keeps them.
        let kept = [try record("n1", at: 1, in: db), try record("n2", at: 2, in: db)]
        var fresh = library()
        for night in kept { night.insert(into: &fresh) }
        OutboxNight.settleRanks(of: kept, in: &fresh)
        XCTAssertEqual(fresh.eveningRank, ["n2", "n1", "a", "b", "c"])
        XCTAssertEqual(fresh.catRanks[.drinks], ["s2", "s1", "x", "y"])
    }

    /// Never a Good night above a Loved one, even when the library changed meanwhile.
    func testABandIsNeverSplit() throws {
        var db = library()
        log("n1", stops: [], order: ["a", "n1", "b", "c"], bars: ["x", "y"], into: &db)
        log("n2", stops: [], order: ["a", "n1", "b", "c", "n2"], bars: ["x", "y"], into: &db)
        db.eveningBucket["n2"] = .fine
        let kept = [try record("n1", at: 1, in: db), try record("n2", at: 2, in: db)]
        var fresh = library()
        fresh.eveningBucket["c"] = .meh
        for night in kept { night.insert(into: &fresh) }
        OutboxNight.settleRanks(of: kept, in: &fresh)
        XCTAssertEqual(fresh.eveningRank, ["a", "n1", "b", "n2", "c"])
    }
}
