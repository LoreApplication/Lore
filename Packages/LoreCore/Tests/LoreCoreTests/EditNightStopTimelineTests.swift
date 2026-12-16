import XCTest
@testable import LoreCore

/// Timeline order when a night is edited. Moved from EditNightStopSaveTests (LoreAppTests);
/// the save plan for edited stops (`planEditedStopSync`, `stopRowBody`) stays in the app.
final class EditNightStopTimelineTests: XCTestCase {

    func testAfterMidnightSortsAfterTheEvening() {
        XCTAssertLessThan(nightTimelineKey(20 * 60), nightTimelineKey(1 * 60))
        XCTAssertEqual(nightTimelineKey(1 * 60), 25 * 60)
    }
}
