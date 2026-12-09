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

    func testUnknownNightRanksNothing() {
        var db = openedNight()
        addStop("c", .coffee, to: &db)
        XCTAssertEqual(addedStopsToRank(eveningId: "missing", opened: [], db: db), [])
    }
}
