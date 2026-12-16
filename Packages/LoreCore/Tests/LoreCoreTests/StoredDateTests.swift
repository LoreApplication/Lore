import XCTest
@testable import LoreCore

/// Stored night dates ("yyyy-MM-dd") are Gregorian on every phone. A plain `DateFormatter`
/// follows the phone's calendar, so a Thai (Buddhist) phone wrote "2569-12-09".
final class StoredDateTests: XCTestCase {

    private let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-09 12:00 UTC.
    private let dec9Noon = Date(timeIntervalSince1970: 1_796_817_600)
    /// 2026-12-09 00:00 UTC.
    private let dec9Midnight = Date(timeIntervalSince1970: 1_796_774_400)

    func testStoredFormatterIsPinnedToGregorianAndPOSIX() {
        let f = storedDayFormatter(timeZone: utc)
        XCTAssertEqual(f.calendar.identifier, .gregorian)
        XCTAssertEqual(f.locale.identifier, "en_US_POSIX")
        XCTAssertEqual(f.dateFormat, "yyyy-MM-dd")
        XCTAssertEqual(f.timeZone, utc)
        XCTAssertEqual(storedDayCalendar(timeZone: utc).identifier, .gregorian)
    }

    func testWritesTheGregorianYearWhereAPhoneCalendarWouldNot() {
        // What the old code (a plain DateFormatter) wrote on a phone set to these calendars.
        let phoneCalendars: [(Calendar.Identifier, String)] = [(.buddhist, "2569"), (.japanese, "0008")]
        for (id, wrong) in phoneCalendars {
            let phone = DateFormatter()
            phone.calendar = Calendar(identifier: id)
            phone.timeZone = utc
            phone.dateFormat = "yyyy-MM-dd"
            XCTAssertEqual(String(phone.string(from: dec9Noon).prefix(4)), wrong, "\(id)")
        }
        XCTAssertEqual(storedDayString(dec9Noon, timeZone: utc), "2026-12-09")
        XCTAssertEqual(todayLabel(now: dec9Noon, timeZone: utc), "2026-12-09")
    }

    func testReadsAStoredDateAsTheGregorianDay() {
        XCTAssertEqual(storedDayDate("2026-12-09", timeZone: utc), dec9Midnight)
        // The same instant is 2569 in the Buddhist calendar: the stored year is never re-read as one.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = utc
        XCTAssertEqual(buddhist.component(.year, from: storedDayDate("2026-12-09", timeZone: utc)!), 2569)
        XCTAssertNil(storedDayDate("May 3", timeZone: utc))
        XCTAssertNil(storedDayDate("", timeZone: utc))
    }

    func testRoundTripsThroughTheStoredFormat() {
        let s = storedDayString(dec9Noon, timeZone: utc)
        XCTAssertEqual(storedDayString(storedDayDate(s, timeZone: utc)!, timeZone: utc), s)
    }

    func testStatDayIsTheGregorianDay() {
        let d = statDay("2026-12-09")
        XCTAssertNotNil(d)
        let c = storedDayCalendar().dateComponents([.year, .month, .day], from: d!)
        XCTAssertEqual([c.year, c.month, c.day], [2026, 12, 9])
    }

    func testDateLabelShowsTheStoredDayWhateverTheUsersCalendar() {
        // The user's locale picks the language. The month and day stay the stored ones,
        // including on a Hijri calendar, where month 12 day 9 is a different day.
        for id in ["en_US@calendar=buddhist", "en_US@calendar=japanese",
                   "en_US@calendar=islamic-umalqura", "en_US"] {
            XCTAssertEqual(formatDateLabel("2026-12-09", locale: Locale(identifier: id)), "Dec 9", id)
        }
        // Still localized: French month names.
        XCTAssertTrue(formatDateLabel("2026-12-09", locale: Locale(identifier: "fr_FR")).hasPrefix("déc"))
    }
}
