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

    func testNewStopIsInsertedAndKeepsItsPlaceOnTheTimeline() {
        let ordered = [
            stop(kept, name: "Ippudo", minutes: 19 * 60),
            stop("not-a-uuid", name: "On this phone", minutes: 20 * 60),
            stop(added, name: "Tartine", minutes: 21 * 60)
        ]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [kept, removed])

        XCTAssertEqual(plan.insert.map { $0.stop.id }, [added])
        XCTAssertEqual(plan.insert.map { $0.sortOrder }, [2], "the phone-only stop still takes a slot")
        XCTAssertEqual(plan.update.map { $0.stop.id }, [kept])
        XCTAssertEqual(plan.update.map { $0.sortOrder }, [0])
        XCTAssertEqual(plan.deleteIds, [removed])
    }

    func testFailedInsertIsRetriedInsteadOfPatched() {
        let ordered = [stop(added, name: "Tartine", minutes: 21 * 60)]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [])
        XCTAssertEqual(plan.insert.map { $0.stop.id }, [added])
        XCTAssertTrue(plan.update.isEmpty)
        XCTAssertTrue(plan.deleteIds.isEmpty)
    }

    /// "Remove this stop" on the rank sheet after Save saves the night again without that
    /// stop. Save already inserted its row, so the second save deletes it and inserts nothing.
    func testRemovingAnAddedStopAfterSaveDeletesTheRowSaveInserted() {
        let ordered = [stop(kept, name: "Ippudo", minutes: 19 * 60, bucket: .loved)]
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [kept, added])
        XCTAssertTrue(plan.insert.isEmpty)
        XCTAssertEqual(plan.update.map { $0.stop.id }, [kept])
        XCTAssertEqual(plan.deleteIds, [added])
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
