import XCTest
@testable import LoreCore

/// Which stops Edit Night sends to the stop re-rank after Save (`addedStopsToRank`).
/// Before the fix, a stop added in Edit Night saved with no bucket and was never ranked.
final class EditNightAddedStopsTests: XCTestCase {

    /// A night with one ranked dinner ("a") and one ranked bar ("b"), as Edit Night opens it.
    private func openedNight() -> AppDatabase {
        var db = AppDatabase()
        db.items["a"] = Venue(id: "a", name: "Tacos", category: .dinner, eveningId: "n1", bucket: .loved)
        db.items["b"] = Venue(id: "b", name: "Dive bar", category: .drinks, eveningId: "n1", bucket: .fine)
        db.catRanks[.dinner] = ["a"]
        db.catRanks[.drinks] = ["b"]
        db.evenings["n1"] = Evening(id: "n1", title: "Night", person: "Sam", date: "2026-12-01",
                                    stopIds: ["a", "b"])
        return db
    }

    /// What `updateNight` does for a stop added in the sheet: a new item with no bucket,
    /// at the end of its category list, placed on the night's timeline.
    private func addStop(_ id: String, _ category: LoreCore.Category, to db: inout AppDatabase, at index: Int? = nil) {
        db.items[id] = Venue(id: id, name: id, category: category, eveningId: "n1", bucket: nil)
        db.catRanks[category, default: []].append(id)
        var ids = db.evenings["n1"]?.stopIds ?? []
        ids.insert(id, at: index ?? ids.count)
        db.evenings["n1"]?.stopIds = ids
    }

    func testNoAddedStopsRanksNothing() {
        let db = openedNight()
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), [])
    }

    func testOneAddedStopIsRanked() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["c"])
    }

    func testSeveralAddedStopsAreRankedInTimelineOrder() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        addStop("d", .dinner, to: &db, at: 0)
        addStop("e", .drinks, to: &db, at: 2)
        // Saved order: d, a, e, b, c
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["d", "e", "c"])
    }

    func testStopsThatWereAlreadyOnTheNightAreNeverReranked() {
        var db = openedNight()
        // An older stop with no bucket (saved before this fix) is left alone too:
        // only stops added in this sheet are ranked.
        db.items["old"] = Venue(id: "old", name: "Old stop", category: .dinner, eveningId: "n1", bucket: nil)
        db.evenings["n1"]?.stopIds.append("old")
        addStop("c", .coffee, to: &db)
        let out = addedStopsToRank(eveningId: "n1", opened: ["a", "b", "old"], db: db)
        XCTAssertEqual(out, ["c"])
        XCTAssertFalse(out.contains("a"))
        XCTAssertFalse(out.contains("b"))
        XCTAssertFalse(out.contains("old"))
    }

    func testAddedStopThatAlreadyHasABucketIsSkipped() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        addStop("d", .dinner, to: &db)
        db.items["c"]?.bucket = .fine
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["d"])
    }

    func testRemovedStopsAndMissingItemsAreSkipped() {
        var db = openedNight()
        // "b" was removed in the sheet; "ghost" is on the night but has no item.
        db.items.removeValue(forKey: "b")
        db.evenings["n1"]?.stopIds = ["a", "ghost"]
        addStop("c", .coffee, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["c"])
    }

    // MARK: Asked again after each rank sheet closes (every added stop must be ranked)

    /// What `updateNight` does when the rank sheet's "Remove this stop" saves the night again
    /// without that stop.
    private func removeStop(_ id: String, from db: inout AppDatabase) {
        if let v = db.items[id] { db.catRanks[v.category]?.removeAll { $0 == id } }
        db.items.removeValue(forKey: id)
        db.evenings["n1"]?.stopIds.removeAll { $0 == id }
    }

    func testRankedStopDropsOutAndTheNextOneIsOffered() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        addStop("d", .dinner, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db).first, "c")
        db.items["c"]?.bucket = .loved
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["d"])
        db.items["d"]?.bucket = .meh
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), [],
                       "all added stops ranked, so Edit Night closes")
    }

    func testRemovedStopDropsOutAndTheNextOneIsOffered() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        addStop("d", .dinner, to: &db)
        removeStop("c", from: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), ["d"])
        removeStop("d", from: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db), [])
        XCTAssertEqual(db.evenings["n1"]?.stopIds, ["a", "b"], "the stops that were there stay")
    }

    /// Before, Edit Night worked down a list it built at Save, so a rank sheet that closed
    /// without ranking moved on and left that stop unranked. Asking again offers it again.
    func testStopClosedWithoutRankingIsOfferedAgain() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        addStop("d", .dinner, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db).first, "c")
        // The sheet for "c" closed and nothing changed.
        XCTAssertEqual(addedStopsToRank(eveningId: "n1", opened: ["a", "b"], db: db).first, "c")
    }

    func testUnknownNightRanksNothing() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "missing", opened: [], db: db), [])
    }
}
