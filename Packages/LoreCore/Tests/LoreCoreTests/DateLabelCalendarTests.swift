import XCTest
@testable import LoreCore

/// BB-26: `formatDateLabelLong` built the stored (Gregorian) date with the phone's calendar and
/// then printed it with a Gregorian formatter, so a Thai (Buddhist) phone showed "Dec 11, 1483"
/// for 2026-12-11 in the date pill, the reveal header and the compare card. The share card's
/// date had the same mix-up. Both now read and show the stored day in the Gregorian calendar.
final class DateLabelCalendarTests: XCTestCase {

    private func calendar(_ id: Calendar.Identifier, _ zone: String) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private var phoneCalendars: [Calendar] {
        [calendar(.buddhist, "Asia/Bangkok"), calendar(.japanese, "Asia/Tokyo"),
         calendar(.islamicUmmAlQura, "Asia/Riyadh"), calendar(.gregorian, "America/New_York")]
    }

    func testOldCodeShowedTheWrongYearOnABuddhistOrJapanesePhone() {
        // What the old code did: build the date with the phone's calendar, print it in Gregorian.
        for phone in [calendar(.buddhist, "Asia/Bangkok"), calendar(.japanese, "Asia/Tokyo")] {
            let date = phone.date(from: DateComponents(year: 2026, month: 12, day: 11))!
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = phone.timeZone
            f.dateFormat = "MMM d, yyyy"
            XCTAssertNotEqual(f.string(from: date), "Dec 11, 2026", "\(phone.identifier)")
        }
    }

    func testLongLabelIsTheStoredDayWhateverThePhoneCalendar() {
        for phone in phoneCalendars {
            XCTAssertEqual(formatDateLabelLong("2026-12-11", phoneCalendar: phone), "Dec 11, 2026",
                           "\(phone.identifier)")
            XCTAssertEqual(formatDateLabelLong("2026-01-31", phoneCalendar: phone), "Jan 31, 2026",
                           "\(phone.identifier)")
            XCTAssertEqual(formatDateLabelLong("2025-02-28", phoneCalendar: phone), "Feb 28, 2025",
                           "\(phone.identifier)")
        }
    }

    func testLongLabelLeavesOtherTextAlone() {
        let buddhist = calendar(.buddhist, "Asia/Bangkok")
        XCTAssertEqual(formatDateLabelLong("May 3", phoneCalendar: buddhist), "May 3")
        XCTAssertEqual(formatDateLabelLong("", phoneCalendar: buddhist), "")
    }

    func testShareCardDateIsTheStoredDayWhateverThePhoneCalendar() {
        // A locale carries the phone's calendar, which a plain DateFormatter follows.
        for id in ["en_US@calendar=buddhist", "en_US@calendar=japanese",
                   "en_US@calendar=islamic-umalqura", "en_US"] {
            XCTAssertEqual(formatShareCardDate("2026-12-06", locale: Locale(identifier: id)), "Dec 6, 2026", id)
            XCTAssertEqual(formatShareCardDate("2025-01-31", locale: Locale(identifier: id)), "Jan 31, 2025", id)
        }
        XCTAssertEqual(formatShareCardDate("Dec 6", locale: Locale(identifier: "en_US@calendar=buddhist")), "Dec 6")
    }
}
