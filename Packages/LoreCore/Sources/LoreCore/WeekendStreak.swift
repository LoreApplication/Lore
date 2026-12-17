import Foundation

// Profile v2 (behind `LaunchFlags.profileV2`): "You and Ben · 3 weekends in a row" on a friend's
// profile. A weekend is Friday, Saturday and Sunday; it counts when the two of you share at least
// one posted night dated in it. The streak runs back from the latest weekend. A weekend that is
// still going on doesn't break it yet, and a miss resets it silently (there is no copy for that).

public enum WeekendStreak {
    /// The Friday of the weekend `date` falls in, as a day key (yyyymmdd), or nil Monday to
    /// Thursday. `calendar` decides the day (its time zone) and the weekday.
    public static func weekendKey(of date: Date, calendar: Calendar) -> Int? {
        let weekday = calendar.component(.weekday, from: date)   // 1 Sunday ... 7 Saturday
        let back: Int
        switch weekday {
        case 6: back = 0
        case 7: back = 1
        case 1: back = 2
        default: return nil
        }
        return dayKey(shifting: date, byDays: -back, calendar: calendar)
    }

    /// Consecutive weekends with a shared night, counted back from the latest weekend: the one
    /// under way when `now` is Friday to Sunday (or the one before, if this one has none yet),
    /// else last weekend. 0 when that weekend had none.
    public static func count(nightDates: [Date], now: Date, calendar: Calendar) -> Int {
        let weekends = Set(nightDates.compactMap { weekendKey(of: $0, calendar: calendar) })
        guard !weekends.isEmpty else { return 0 }
        let weekday = calendar.component(.weekday, from: now)
        // The Friday of the weekend to start from, as days back from today.
        var back: Int
        switch weekday {
        case 6: back = 0
        case 7: back = 1
        case 1: back = 2
        default: back = weekday + 1   // Monday (2) is 3 days after Friday ... Thursday (5) is 6
        }
        let inWeekend = weekday == 6 || weekday == 7 || weekday == 1
        if inWeekend, let key = dayKey(shifting: now, byDays: -back, calendar: calendar), !weekends.contains(key) {
            back += 7
        }
        var streak = 0
        while let key = dayKey(shifting: now, byDays: -back, calendar: calendar), weekends.contains(key) {
            streak += 1
            back += 7
        }
        return streak
    }

    /// The same, from stored night dates ("yyyy-MM-dd"). Anything else is skipped.
    public static func count(nightDays: [String], now: Date, calendar: Calendar) -> Int {
        count(nightDates: nightDays.compactMap { date(ofStoredDay: $0, calendar: calendar) }, now: now,
              calendar: calendar)
    }

    /// Noon on a stored "yyyy-MM-dd" day in `calendar`'s time zone (noon, so no clock change
    /// moves it to another day).
    public static func date(ofStoredDay s: String, calendar: Calendar) -> Date? {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard s.count >= 10, parts.count == 3 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        guard let d = calendar.date(from: c),
              calendar.component(.day, from: d) == parts[2] else { return nil }
        return d
    }

    /// yyyymmdd of the day `days` from `date`'s day.
    static func dayKey(shifting date: Date, byDays days: Int, calendar: Calendar) -> Int? {
        var noon = calendar.dateComponents([.year, .month, .day], from: date)
        noon.hour = 12
        guard let base = calendar.date(from: noon),
              let shifted = calendar.date(byAdding: .day, value: days, to: base) else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: shifted)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return y * 10_000 + m * 100 + d
    }
}
