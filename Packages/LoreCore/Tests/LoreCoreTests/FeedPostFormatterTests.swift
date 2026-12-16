import XCTest
@testable import LoreCore

/// The date and timeline formatters a feed card uses. Moved from FeedPostTests (LoreAppTests);
/// the feed card itself (`SBNight.toFeedPost`, `FeedPost`) stays in the app and is tested there.
final class FeedPostFormatterTests: XCTestCase {

    // MARK: Formatters

    func testNightTimelineKeyPutsSmallHoursLast() {
        // 1:00 AM and 6:59 AM belong to the night before, so they sort after 11:00 PM.
        XCTAssertLessThan(nightTimelineKey(23 * 60), nightTimelineKey(60))
        XCTAssertLessThan(nightTimelineKey(23 * 60), nightTimelineKey(6 * 60 + 59))
        // From 7:00 AM on it's a new day and sorts before the evening (5:00 AM until the night
        // was extended to 7).
        XCTAssertLessThan(nightTimelineKey(7 * 60), nightTimelineKey(21 * 60))
        XCTAssertEqual(nightTimelineKey(7 * 60), 7 * 60)
        XCTAssertEqual(nightTimelineKey(0), 24 * 60)
    }

    func testFormatDateLabelLeavesNonISODatesAlone() {
        XCTAssertEqual(formatDateLabel("May 3"), "May 3")
        XCTAssertEqual(formatDateLabel("2026-12"), "2026-12")
        XCTAssertEqual(formatDateLabel(""), "")
        // An ISO day is reformatted (locale decides the exact text).
        XCTAssertNotEqual(formatDateLabel("2026-12-05"), "2026-12-05")
    }
}

final class DatePillFormatTests: XCTestCase {
    func testLongDateLabelIsOneFormat() {
        XCTAssertEqual(formatDateLabelLong("2026-12-06"), "Dec 6, 2026")
        XCTAssertEqual(formatDateLabelLong("2026-01-31"), "Jan 31, 2026")
        XCTAssertNotEqual(formatDateLabelLong("2026-12-06"), "12/6/26")
        XCTAssertEqual(formatDateLabelLong("May 3"), "May 3")
        XCTAssertEqual(formatDateLabelLong(""), "")
    }
}
