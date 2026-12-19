import XCTest
@testable import LoreCore

/// The profile calendar's month header. Setting the locale after the calendar threw the Gregorian
/// calendar away, so a phone on the Buddhist calendar read "December 2569" over a 2026 grid.
final class CalendarMonthTitleTests: XCTestCase {
    func testEnglish() {
        XCTAssertEqual(CalendarMonth(year: 2026, month: 12).title(locale: Locale(identifier: "en_US")),
                       "December 2026")
    }

    func testABuddhistCalendarPhoneStillGetsTheGregorianYear() {
        let title = CalendarMonth(year: 2026, month: 12).title(locale: Locale(identifier: "th_TH@calendar=buddhist"))
        XCTAssertTrue(title.contains("2026"), title)
        XCTAssertFalse(title.contains("2569"), title)
    }

    func testAJapaneseCalendarPhoneHasNoEra() {
        let title = CalendarMonth(year: 2026, month: 12).title(locale: Locale(identifier: "en_US@calendar=japanese"))
        XCTAssertEqual(title, "December 2026")
    }
}
