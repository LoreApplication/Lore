import Foundation

// Profile v2 (behind `LaunchFlags.profileV2`): the month calendar on a profile's Nights tab, a
// dot on each day with a night out. Built from stored night dates ("yyyy-MM-dd") in the
// Gregorian calendar, so it reads the same on any phone, whatever its calendar or time zone.

/// One month of one year.
public struct CalendarMonth: Hashable, Comparable, Sendable {
    public let year: Int
    /// 1 ... 12.
    public let month: Int

    /// "December 2026", in the phone's language, for this Gregorian month. The locale is set
    /// before the calendar: setting a locale resets the formatter's calendar to the locale's, so
    /// the other order printed "December 2569" on a phone set to the Buddhist calendar, over a
    /// Gregorian day grid.
    public func title(locale: Locale = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "GMT") ?? .current
        let formatter = DateFormatter()
        // The phone's language and region, on the Gregorian calendar: a locale that names its own
        // calendar ("@calendar=japanese") otherwise adds an era to the pattern ("December AD 2026").
        var parts = Locale.components(fromIdentifier: locale.identifier)
        parts["calendar"] = "gregorian"
        formatter.locale = Locale(identifier: Locale.identifier(fromComponents: parts))
        formatter.calendar = gregorian
        formatter.timeZone = gregorian.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        guard let date = gregorian.date(from: DateComponents(year: year, month: month, day: 1)) else {
            return "\(month)/\(year)"
        }
        return formatter.string(from: date)
    }

    public init(year: Int, month: Int) {
        // Normalised, so month 13 is next January and month 0 last December.
        let zeroBased = year * 12 + (month - 1)
        let y = Int((Double(zeroBased) / 12).rounded(.down))
        self.year = y
        self.month = zeroBased - y * 12 + 1
    }

    /// The month a stored "yyyy-MM-dd" is in, or nil if it isn't one.
    public init?(storedDay s: String) {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard s.count >= 10, parts.count == 3, (1...12).contains(parts[1]) else { return nil }
        self.init(year: parts[0], month: parts[1])
    }

    public var next: CalendarMonth { CalendarMonth(year: year, month: month + 1) }
    public var previous: CalendarMonth { CalendarMonth(year: year, month: month - 1) }

    public static func < (a: CalendarMonth, b: CalendarMonth) -> Bool {
        (a.year, a.month) < (b.year, b.month)
    }

    /// "yyyy-MM-dd" for a day of this month.
    public func storedDay(_ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// How many days it has.
    public var dayCount: Int {
        let calendar = MonthGrid.gregorian(firstWeekday: 1)
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: first) else { return 30 }
        return range.count
    }
}

/// One cell of the grid.
public struct MonthGridDay: Hashable, Sendable {
    /// The stored date ("yyyy-MM-dd"), for matching nights.
    public let day: String
    public let dayOfMonth: Int
    /// False for the days of the months before and after that fill the first and last weeks.
    public let inMonth: Bool
}

/// A month as weeks of seven days, starting on `firstWeekday` (1 Sunday ... 7 Saturday, as
/// `Calendar.firstWeekday`). Only as many weeks as the month needs (4 to 6).
public struct MonthGrid: Equatable, Sendable {
    public let month: CalendarMonth
    public let firstWeekday: Int
    public let weeks: [[MonthGridDay]]

    public init(month: CalendarMonth, firstWeekday: Int = 1) {
        let first = min(max(firstWeekday, 1), 7)
        self.month = month
        self.firstWeekday = first
        let calendar = MonthGrid.gregorian(firstWeekday: first)
        let start = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)) ?? Date()
        let weekdayOfFirst = calendar.component(.weekday, from: start)
        let leading = (weekdayOfFirst - first + 7) % 7
        let days = month.dayCount
        let total = Int((Double(leading + days) / 7).rounded(.up)) * 7
        let before = month.previous, after = month.next
        let beforeCount = before.dayCount
        var cells: [MonthGridDay] = []
        for i in 0..<total {
            let n = i - leading + 1
            if n < 1 {
                let d = beforeCount + n
                cells.append(MonthGridDay(day: before.storedDay(d), dayOfMonth: d, inMonth: false))
            } else if n > days {
                let d = n - days
                cells.append(MonthGridDay(day: after.storedDay(d), dayOfMonth: d, inMonth: false))
            } else {
                cells.append(MonthGridDay(day: month.storedDay(n), dayOfMonth: n, inMonth: true))
            }
        }
        weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }

    /// The weekday numbers (1 Sunday ... 7 Saturday) of the grid's columns, in order. Index
    /// `Calendar.veryShortStandaloneWeekdaySymbols` with `n - 1` for the header.
    public static func columnWeekdays(firstWeekday: Int) -> [Int] {
        let first = min(max(firstWeekday, 1), 7)
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    static func gregorian(firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "GMT") ?? .current
        c.firstWeekday = firstWeekday
        return c
    }
}

/// Night ids by stored day, in the order given (newest first in, newest first out).
public func nightIdsByDay(_ nights: [(id: String, day: String)]) -> [String: [String]] {
    var out: [String: [String]] = [:]
    for night in nights {
        let day = String(night.day.prefix(10))
        if out[day]?.contains(night.id) == true { continue }
        out[day, default: []].append(night.id)
    }
    return out
}

/// The months the calendar can show: from the month of the oldest night to the month of the
/// newest. Empty with no dated nights.
public func calendarMonthsRange(storedDays: [String]) -> ClosedRange<CalendarMonth>? {
    let months = storedDays.compactMap(CalendarMonth.init(storedDay:))
    guard let low = months.min(), let high = months.max() else { return nil }
    return low...high
}
