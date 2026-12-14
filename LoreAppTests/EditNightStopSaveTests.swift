import XCTest
import LoreCore
@testable import LoreApp

final class EditNightStopSaveTests: XCTestCase {

    private let kept = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private let added = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    private let removed = "cccccccc-cccc-cccc-cccc-cccccccccccc"

    private func stop(_ id: String, name: String, minutes: Int, bucket: Bucket? = nil) -> SyncStop {
        SyncStop(id: id, name: name, category: .dinner, subtype: "Ramen", area: "Mission",
                 highlight: true, bucket: bucket, categoryRank: bucket == nil ? nil : 0,
                 timeMinutes: minutes, latitude: nil, longitude: nil)
    }

    /// A ranked stop with no row yet (say its insert failed last time) is inserted, rank and all.
    /// Until this PR the stop here had no bucket and was still inserted; a stop is now never
    /// inserted without its rank (see the next test), so this one is ranked.
    func testRankedStopWithNoRowIsInsertedAndKeepsItsPlaceOnTheTimeline() {
        let ordered = [
            stop(kept, name: "Ippudo", minutes: 19 * 60),
            stop("not-a-uuid", name: "On this phone", minutes: 20 * 60),
            stop(added, name: "Tartine", minutes: 21 * 60, bucket: .loved)
        ]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [kept, removed])

        XCTAssertEqual(plan.insert.map { $0.stop.id }, [added])
        XCTAssertEqual(plan.insert.map { $0.sortOrder }, [2], "the phone-only stop still takes a slot")
        XCTAssertEqual(plan.update.map { $0.stop.id }, [kept])
        XCTAssertEqual(plan.update.map { $0.sortOrder }, [0])
        XCTAssertEqual(plan.deleteIds, [removed])
    }

    /// The regression: Save used to insert a stop just added in Edit Night with no bucket and
    /// rank it afterwards, so it could be left unranked on the server. Now such a stop is never
    /// inserted by Save; it keeps its slot, so the others' sort_order leaves room for it, and it
    /// is saved later, with its rank, through `saveRankedNewStop`.
    func testStopWithNoRankIsNeverInsertedButKeepsItsSlot() {
        let ordered = [
            stop(kept, name: "Ippudo", minutes: 19 * 60, bucket: .loved),
            stop(added, name: "Tartine", minutes: 20 * 60),
            stop(removed, name: "Bar", minutes: 22 * 60, bucket: .fine)
        ]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [kept, removed])
        XCTAssertTrue(plan.insert.isEmpty, "no stop without a rank is ever inserted")
        XCTAssertEqual(plan.update.map { $0.stop.id }, [kept, removed])
        XCTAssertEqual(plan.update.map { $0.sortOrder }, [0, 2], "the new stop's slot is kept")
        XCTAssertTrue(plan.deleteIds.isEmpty)
    }

    func testFailedInsertIsRetriedInsteadOfPatched() {
        let ordered = [stop(added, name: "Tartine", minutes: 21 * 60, bucket: .fine)]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [])
        XCTAssertEqual(plan.insert.map { $0.stop.id }, [added])
        XCTAssertTrue(plan.update.isEmpty)
        XCTAssertTrue(plan.deleteIds.isEmpty)
    }

    // MARK: Saving a ranked new stop before add_stop_with_rank is on the server

    private func params(stopId: String? = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
                        sortOrder: Int? = 1) -> AddStopWithRankParams {
        AddStopWithRankParams(nightId: "dddddddd-dddd-dddd-dddd-dddddddddddd", stopId: stopId,
                              name: "Tartine", category: .coffee, subtype: "Bakery", area: "Mission",
                              highlight: false, sortOrder: sortOrder, timeMinutes: 9 * 60,
                              latitude: 37.76, longitude: -122.42, bucket: .meh, categoryRank: 3)
    }

    /// The fallback insert is one row that carries the rank, never a row without it.
    func testFallbackRowCarriesTheRankInTheSameRow() throws {
        let row = try XCTUnwrap(rankedStopRow(params()))
        XCTAssertEqual(row["id"] as? String, added)
        XCTAssertEqual(row["night_id"] as? String, "dddddddd-dddd-dddd-dddd-dddddddddddd")
        XCTAssertEqual(row["bucket"] as? String, "meh")
        XCTAssertEqual(row["category_rank"] as? Int, 3)
        XCTAssertEqual(row["sort_order"] as? Int, 1)
        XCTAssertEqual(row["name"] as? String, "Tartine")
        XCTAssertEqual(row["category"] as? String, "Coffee")
        XCTAssertEqual(row["time_minutes"] as? Int, 9 * 60)
        XCTAssertEqual(row["latitude"] as? Double, 37.76)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(row))
    }

    func testFallbackRowWithoutASortOrderLetsTheServerDecide() throws {
        let row = try XCTUnwrap(rankedStopRow(params(sortOrder: nil)))
        XCTAssertNil(row["sort_order"])
        XCTAssertEqual(row["bucket"] as? String, "meh")
    }

    func testFallbackNeedsTheStopId() {
        XCTAssertNil(rankedStopRow(params(stopId: nil)))
    }

    // testAfterMidnightSortsAfterTheEvening (nightTimelineKey) moved to LoreCore:
    // Packages/LoreCore/Tests/LoreCoreTests/EditNightStopTimelineTests.swift.

    func testInsertedRowUsesTheSameColumnsAsANewNight() {
        let row = stopRowBody(stop(added, name: "Tartine", minutes: 21 * 60, bucket: .loved),
                              nightId: "dddddddd-dddd-dddd-dddd-dddddddddddd",
                              sortOrder: 2, includeRanking: true)
        XCTAssertEqual(row["id"] as? String, added)
        XCTAssertEqual(row["night_id"] as? String, "dddddddd-dddd-dddd-dddd-dddddddddddd")
        XCTAssertEqual(row["name"] as? String, "Tartine")
        XCTAssertEqual(row["category"] as? String, "Dinner")
        XCTAssertEqual(row["highlight"] as? Bool, true)
        XCTAssertEqual(row["sort_order"] as? Int, 2)
        XCTAssertEqual(row["subtype"] as? String, "Ramen")
        XCTAssertEqual(row["area"] as? String, "Mission")
        XCTAssertEqual(row["time_minutes"] as? Int, 21 * 60)
        XCTAssertEqual(row["bucket"] as? String, "loved")
        XCTAssertEqual(row["category_rank"] as? Int, 0)
    }

    func testDetailPatchKeepsTheRowIdAndDoesNotTouchRank() {
        let row = stopDetailPatch(stop(kept, name: "Ippudo", minutes: 19 * 60, bucket: .loved), sortOrder: 1)
        XCTAssertNil(row["id"])
        XCTAssertNil(row["night_id"])
        XCTAssertNil(row["bucket"])
        XCTAssertNil(row["category_rank"])
        XCTAssertEqual(row["name"] as? String, "Ippudo")
        XCTAssertEqual(row["sort_order"] as? Int, 1)
        XCTAssertEqual(row["highlight"] as? Bool, true)
        XCTAssertEqual(row["time_minutes"] as? Int, 19 * 60)
    }
}
