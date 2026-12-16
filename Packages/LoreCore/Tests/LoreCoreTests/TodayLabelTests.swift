import XCTest
@testable import LoreCore

/// `todayLabel()` takes no arguments and reads the clock, locale and time zone itself,
/// so these tests check it against "today" worked out independently around the call.
final class TodayLabelTests: XCTestCase {

    /// yyyy-MM-dd for `date` in the current time zone, Gregorian, ASCII digits.
    private func isoDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func testLabelIsAnISODay() {
        let label = todayLabel()
        XCTAssertNotNil(label.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression),
                        "got \(label)")
    }

    func testLabelIsTodayInTheCurrentTimeZone() {
        // Bracket the call so a run that crosses midnight still passes.
        let before = isoDay(Date())
        let label = todayLabel()
        let after = isoDay(Date())
        XCTAssertTrue([before, after].contains(label), "got \(label), expected \(before) or \(after)")
    }

    func testLabelReadsBackAsToday() throws {
        // A new night is saved with `todayLabel()`; the stats and date labels must read it back.
        let label = todayLabel()
        let day = try XCTUnwrap(statDay(label))
        let cal = Calendar.current
        let now = Date()
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        // Today, or yesterday if midnight passed since the call.
        XCTAssertTrue(cal.isDate(day, inSameDayAs: now) || cal.isDate(day, inSameDayAs: yesterday))
        XCTAssertNotEqual(formatDateLabel(label), label, "formatDateLabel should recognize the label as a date")
    }

    func testLabelGivesTodayARecencyFactorOfOne() throws {
        var c = RankingConfig.standard
        c.recencyFadeDays = 10
        let label = todayLabel()
        // Start of today, so the factor is a full 1 (age 0).
        let startOfToday = try XCTUnwrap(statDay(label), "got \(label)")
        XCTAssertEqual(RankingEngine.recencyFactor(for: label, now: startOfToday, config: c), 1)
    }
}
