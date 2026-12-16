import XCTest
@testable import LoreCore

/// Stops added in Edit Night (`newStopIds`, `EditNightNewStops`). Before, Save inserted a new
/// stop with no bucket and ranked it afterwards, so closing the app, losing the network or
/// backing out in between left it unranked on the server. Now a new stop is held on the phone
/// until it is ranked, and only then saved, with its rank, in one call.
final class EditNightNewStopsTests: XCTestCase {

    private let night = "11111111-1111-1111-1111-111111111111"

    /// A night with a ranked dinner ("a") and a ranked bar ("b"), plus a ranked dinner on
    /// another night ("x"), as the app's database has it when Edit Night opens.
    private func openedDB() -> AppDatabase {
        var db = emptyDatabase()
        db.items["a"] = Venue(id: "a", name: "Tacos", category: .dinner, eveningId: night,
                              bucket: .loved, timeMinutes: 19 * 60)
        db.items["b"] = Venue(id: "b", name: "Dive bar", category: .drinks, eveningId: night,
                              bucket: .fine, timeMinutes: 22 * 60)
        db.items["x"] = Venue(id: "x", name: "Ramen", category: .dinner, eveningId: "other",
                              bucket: .fine)
        db.catRanks[.dinner] = ["a", "x"]
        db.catRanks[.drinks] = ["b"]
        db.evenings[night] = Evening(id: night, title: "Tacos night", person: "Sam",
                                     date: "2026-12-01", stopIds: ["a", "b"])
        db.evenings["other"] = Evening(id: "other", title: "Other", person: "Jo",
                                       date: "2026-11-01", stopIds: ["x"])
        db.eveningRank = [night, "other"]
        db.eveningBucket = [night: .loved, "other": .fine]
        return db
    }

    private func coffee(_ id: String = "c") -> UnsavedStop {
        UnsavedStop(id: id, name: "Blue Bottle", category: .coffee, subtype: "Cafe",
                    area: "Mission", price: 2, highlight: true, timeMinutes: 23 * 60,
                    latitude: 37.76, longitude: -122.42)
    }

    private func dinner(_ id: String) -> UnsavedStop {
        UnsavedStop(id: id, name: "Dinner \(id)", category: .dinner, timeMinutes: 18 * 60)
    }

    /// What the rank sheet hands back when the user puts `id` in `bucket` at `place` in its
    /// category list (the comparisons themselves are `RankSession`, in the app).
    private func ranked(_ work: AppDatabase, _ id: String, _ bucket: Bucket, at place: Int) -> AppDatabase {
        var out = work
        let category = out.items[id]!.category
        var list = (out.catRanks[category] ?? []).filter { $0 != id }
        list.insert(id, at: min(place, list.count))
        out.catRanks[category] = list
        out.items[id]?.bucket = bucket
        return out
    }

    // MARK: Which stops are new

    func testNoNewStops() {
        XCTAssertEqual(newStopIds(current: ["a", "b"], opened: ["a", "b"]), [])
    }

    func testOneNewStop() {
        XCTAssertEqual(newStopIds(current: ["a", "c", "b"], opened: ["a", "b"]), ["c"])
    }

    func testSeveralNewStopsKeepTheirOrderAndExistingStopsAreNeverNew() {
        let out = newStopIds(current: ["d", "a", "c", "b", "e"], opened: ["a", "b"])
        XCTAssertEqual(out, ["d", "c", "e"])
        XCTAssertFalse(out.contains("a"))
        XCTAssertFalse(out.contains("b"))
    }

    func testRemovedExistingStopIsNotNew() {
        XCTAssertEqual(newStopIds(current: ["a"], opened: ["a", "b"]), [])
    }

    // MARK: Waiting stops

    func testStopsWaitInTimelineOrder() {
        let q = EditNightNewStops(nightId: night, timeline: ["d", "a", "c", "b"],
                                  stops: [coffee("c"), dinner("d")])
        XCTAssertEqual(q.waiting.map { $0.id }, ["d", "c"])
        XCTAssertFalse(q.isDone)
    }

    /// Only stops this Edit Night added get the new-stop rank sheet. They stay "new" after
    /// being ranked or removed, so a closing sheet keeps its setup (no close button flicker).
    func testIsNewOnlyForStopsThisSheetAdded() {
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        XCTAssertTrue(q.isNew("c"))
        XCTAssertFalse(q.isNew("a"))
        XCTAssertFalse(q.isNew("b"))
        q.remove("c")
        XCTAssertTrue(q.isNew("c"))
    }

    func testNoNewStopsIsDoneAtOnce() {
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b"], stops: [])
        XCTAssertTrue(q.isDone)
        XCTAssertNil(q.nextToRank(in: openedDB()))
    }

    // MARK: The rank sheet's database

    func testRankingDatabaseAddsTheStopUnrankedWithoutTouchingTheAppsDatabase() {
        let db = openedDB()
        let q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        let work = q.rankingDatabase(for: "c", from: db)!
        XCTAssertNil(work.items["c"]?.bucket, "not ranked yet")
        XCTAssertEqual(work.items["c"]?.eveningId, night)
        XCTAssertEqual(work.catRanks[.coffee], ["c"])
        XCTAssertEqual(work.evenings[night]?.stopIds, ["a", "b", "c"])
        XCTAssertTrue(work.highlights.contains("c"))
        // The app's database never sees the unranked stop.
        XCTAssertNil(db.items["c"])
        XCTAssertEqual(db.evenings[night]?.stopIds, ["a", "b"])
    }

    func testRankingDatabaseIsNilForAStopThatIsNotWaiting() {
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        XCTAssertNil(q.rankingDatabase(for: "zzz", from: openedDB()))
        q.remove("c")
        XCTAssertNil(q.rankingDatabase(for: "c", from: openedDB()))
    }

    // MARK: Ranked → the save-together payload

    func testRankedStopBuildsTheSaveTogetherPayload() {
        let db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        let work = q.rankingDatabase(for: "c", from: db)!
        let result = q.finishRanking("c", ranked: ranked(work, "c", .loved, at: 0), into: db)

        let p = try! XCTUnwrap(result?.params)
        XCTAssertEqual(p, AddStopWithRankParams(
            nightId: night, stopId: "c", name: "Blue Bottle", category: .coffee,
            subtype: "Cafe", area: "Mission", highlight: true, sortOrder: 2,
            timeMinutes: 23 * 60, latitude: 37.76, longitude: -122.42,
            bucket: .loved, categoryRank: 0))
        XCTAssertTrue(q.isDone)

        // The database the app takes on has the stop with its rank, never without.
        let next = result!.db
        XCTAssertEqual(next.items["c"]?.bucket, .loved)
        XCTAssertEqual(next.catRanks[.coffee], ["c"])
        XCTAssertEqual(next.evenings[night]?.stopIds, ["a", "b", "c"])
        XCTAssertTrue(next.highlights.contains("c"))
    }

    func testCategoryRankAndSortOrderCountTheStopsAlreadyThere() {
        let db = openedDB()
        // Saved timeline: d (18:00), a (19:00), b (22:00). d is a new dinner.
        var q = EditNightNewStops(nightId: night, timeline: ["d", "a", "b"], stops: [dinner("d")])
        let work = q.rankingDatabase(for: "d", from: db)!
        XCTAssertEqual(work.catRanks[.dinner], ["a", "x", "d"], "appended while unranked")
        // Ranked between "a" (Loved) and "x" (Fine).
        let result = q.finishRanking("d", ranked: ranked(work, "d", .loved, at: 1), into: db)!
        XCTAssertEqual(result.params.categoryRank, 1)
        XCTAssertEqual(result.params.sortOrder, 0)
        XCTAssertEqual(result.params.bucket, .loved)
        XCTAssertEqual(result.db.catRanks[.dinner], ["a", "d", "x"])
        XCTAssertEqual(result.db.evenings[night]?.stopIds, ["d", "a", "b"])
        // Stops that were there keep their rows and ranks.
        XCTAssertEqual(result.db.items["a"]?.bucket, .loved)
        XCTAssertEqual(result.db.items["x"]?.bucket, .fine)
        XCTAssertEqual(result.db.catRanks[.drinks], ["b"])
    }

    func testRankedStopIsPlacedBetweenStopsAlreadySaved() {
        let db = openedDB()
        // c is at 20:00, between a (19:00) and b (22:00).
        var q = EditNightNewStops(nightId: night, timeline: ["a", "c", "b"], stops: [coffee()])
        let work = q.rankingDatabase(for: "c", from: db)!
        XCTAssertEqual(work.evenings[night]?.stopIds, ["a", "c", "b"])
        let result = q.finishRanking("c", ranked: ranked(work, "c", .meh, at: 0), into: db)!
        XCTAssertEqual(result.db.evenings[night]?.stopIds, ["a", "c", "b"])
        XCTAssertEqual(result.params.sortOrder, 1)
    }

    // MARK: Never sent without a rank

    func testStopWithNoRankIsNeverReadyToSend() {
        let db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        // The sheet closed before a bucket was picked: its copy still has no bucket.
        let work = q.rankingDatabase(for: "c", from: db)!
        XCTAssertNil(q.finishRanking("c", ranked: work, into: db))
        // A bucket but no place in its category is no rank either.
        var noPlace = work
        noPlace.items["c"]?.bucket = .fine
        noPlace.catRanks[.coffee] = []
        XCTAssertNil(q.finishRanking("c", ranked: noPlace, into: db))
        // Still waiting, so Edit Night offers it again instead of finishing.
        XCTAssertFalse(q.isDone)
        XCTAssertEqual(q.nextToRank(in: db)?.id, "c")
    }

    func testRemovedStopIsNeverSent() {
        let db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        let work = q.rankingDatabase(for: "c", from: db)!
        q.remove("c")
        XCTAssertTrue(q.isDone)
        XCTAssertNil(q.nextToRank(in: db))
        // Even a finished ranking that arrives afterwards sends nothing.
        XCTAssertNil(q.finishRanking("c", ranked: ranked(work, "c", .loved, at: 0), into: db))
    }

    func testAStopIsHandedOffOnlyOnce() {
        let db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c"], stops: [coffee()])
        let done = ranked(q.rankingDatabase(for: "c", from: db)!, "c", .fine, at: 0)
        XCTAssertNotNil(q.finishRanking("c", ranked: done, into: db))
        XCTAssertNil(q.finishRanking("c", ranked: done, into: db))
    }

    func testNightGoneDropsEveryWaitingStopUnsaved() {
        var db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["a", "b", "c", "d"],
                                  stops: [coffee(), dinner("d")])
        let work = q.rankingDatabase(for: "c", from: db)!
        db.evenings.removeValue(forKey: night)
        XCTAssertNil(q.rankingDatabase(for: "c", from: db))
        XCTAssertNil(q.finishRanking("c", ranked: ranked(work, "c", .loved, at: 0), into: db))
        XCTAssertNil(q.nextToRank(in: db))
        XCTAssertTrue(q.isDone)
    }

    /// Ranking one, removing the other: Edit Night is done, and only the ranked one was handed
    /// off to be saved.
    func testRankOneRemoveOneThenDone() {
        var db = openedDB()
        var q = EditNightNewStops(nightId: night, timeline: ["d", "a", "b", "c"],
                                  stops: [coffee(), dinner("d")])
        var sent: [AddStopWithRankParams] = []

        XCTAssertEqual(q.nextToRank(in: db)?.id, "d")
        let work = q.rankingDatabase(for: "d", from: db)!
        let r = q.finishRanking("d", ranked: ranked(work, "d", .fine, at: 2), into: db)!
        db = r.db
        sent.append(r.params)

        XCTAssertEqual(q.nextToRank(in: db)?.id, "c")
        q.remove("c")
        XCTAssertNil(q.nextToRank(in: db))
        XCTAssertTrue(q.isDone)

        XCTAssertEqual(sent.map { $0.stopId }, ["d"])
        XCTAssertEqual(sent.map { $0.bucket }, [.fine])
        XCTAssertNotNil(db.items["d"]?.bucket)
        XCTAssertNil(db.items["c"], "the removed stop was never added")
        XCTAssertEqual(db.evenings[night]?.stopIds, ["d", "a", "b"])
    }
}
