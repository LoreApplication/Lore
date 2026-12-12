import XCTest
@testable import LoreCore

/// A night runs past midnight: stops before 7 AM sort after the evening ones.
final class NightTimelineKeyTests: XCTestCase {

    func testAfterMidnightMovesToTheEndOfTheNight() {
        XCTAssertEqual(nightTimelineKey(30), 1470)                 // 12:30 AM
        XCTAssertEqual(nightTimelineKey(4 * 60 + 59), 24 * 60 + 299) // 4:59 AM
        XCTAssertEqual(nightTimelineKey(6 * 60 + 59), 24 * 60 + 419) // 6:59 AM
    }

    /// The night ends at 7 AM now (it was 5 AM), so 7:00 is the first unchanged time.
    func testFromSevenAMOnIsUnchanged() {
        XCTAssertEqual(nightTimelineKey(7 * 60), 420)   // 7:00 AM
        XCTAssertEqual(nightTimelineKey(23 * 60), 1380) // 11:00 PM
    }

    func testOneAMSortsAfterElevenPM() {
        let elevenPM = 23 * 60, oneAM = 60, eightPM = 20 * 60
        let sorted = [oneAM, elevenPM, eightPM].sorted { nightTimelineKey($0) < nightTimelineKey($1) }
        XCTAssertEqual(sorted, [eightPM, elevenPM, oneAM])
    }
}
