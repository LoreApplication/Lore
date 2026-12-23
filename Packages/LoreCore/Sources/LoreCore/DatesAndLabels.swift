import Foundation

// MARK: Stored night dates

/// The calendar stored night dates are in: Gregorian, whatever calendar the phone is set to
/// (Buddhist in Thailand, Japanese, Hijri). Use it to build or split a stored date.
public func storedDayCalendar(timeZone: TimeZone = .current) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = timeZone
    return c
}

/// `calendar` as a Gregorian one, with its time zone, language and first day of the week. Years and
/// months people read ("Your 2026") come from this: on a phone set to the Japanese or Buddhist
/// calendar, `Calendar.current` would say "Your 8" or "Your 2569", with nights stored in 2026.
public func gregorianCalendar(like calendar: Calendar = .current) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = calendar.timeZone
    c.locale = calendar.locale
    c.firstWeekday = calendar.firstWeekday
    c.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
    return c
}

/// Which week `date` is in, counted from a fixed one, in `calendar`'s time zone and starting on its
/// first weekday. Weeks next to each other differ by 1. Whole days are counted, not moments: where
/// the clocks change at midnight a week can start at 1 AM, and never equals "a week later" exactly.
public func weekIndex(of date: Date, calendar: Calendar) -> Int {
    let c = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month, .day, .weekday], from: date)
    let midnight = storedDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        .date(from: DateComponents(year: c.year, month: c.month, day: c.day)) ?? date
    let day = Int((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
    let intoWeek = ((c.weekday ?? 1) - calendar.firstWeekday + 7) % 7
    return Int((Double(day - intoWeek) / 7).rounded(.down))
}

/// Streaks of weeks with a night, by `weekIndex`. The current one is still alive when it reached last
/// week: this week isn't over. Nil with no weeks.
public func weekStreaks(weeks: Set<Int>, thisWeek: Int) -> (current: Int, longest: Int)? {
    guard !weeks.isEmpty else { return nil }
    var longest = 0
    for start in weeks where !weeks.contains(start - 1) {
        var end = start
        while weeks.contains(end + 1) { end += 1 }
        longest = max(longest, end - start + 1)
    }
    var current = 0
    var week = weeks.contains(thisWeek) ? thisWeek : thisWeek - 1
    while weeks.contains(week) {
        current += 1
        week -= 1
    }
    return (current, longest)
}

/// The one formatter for the stored night date ("yyyy-MM-dd"), for reading and writing it.
/// Pinned to the Gregorian calendar and en_US_POSIX: a plain `DateFormatter` follows the phone's
/// calendar, so a Thai phone wrote "2569-12-09" and a Japanese-calendar phone wrote "0008-12-09".
public func storedDayFormatter(timeZone: TimeZone = .current) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")   // set before `calendar`: a new locale resets it
    f.calendar = storedDayCalendar(timeZone: timeZone)
    f.timeZone = timeZone
    f.dateFormat = "yyyy-MM-dd"
    return f
}

/// `date`'s day as stored ("yyyy-MM-dd", Gregorian) in `timeZone`.
///
/// Worked out from the calendar, not with `storedDayFormatter`: making a formatter is slow, and
/// Explore asks for a month of these several times in one screen update.
public func storedDayString(_ date: Date, timeZone: TimeZone = .current) -> String {
    let c = storedDayCalendar(timeZone: timeZone).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// A stored "yyyy-MM-dd" as the start of that day in `timeZone`, or nil if it isn't one.
///
/// A day whose clocks go forward at midnight (Santiago, Cairo, Havana) starts at 1:00. A strict
/// formatter returns nil for that day, which left its night with no date.
public func storedDayDate(_ s: String, timeZone: TimeZone = .current) -> Date? {
    guard let parts = storedDayParts(s) else { return storedDayFormatter(timeZone: timeZone).date(from: s) }
    let calendar = storedDayCalendar(timeZone: timeZone)
    guard let date = calendar.date(from: parts) else { return nil }
    // "2026-02-30" is no day; the calendar would roll it on to March 2.
    let back = calendar.dateComponents([.year, .month, .day], from: date)
    return back.year == parts.year && back.month == parts.month && back.day == parts.day ? date : nil
}

/// The year, month and day of a string that is exactly "yyyy-MM-dd", or nil. Only the shape is
/// checked, not whether the day exists.
func storedDayParts(_ s: String) -> DateComponents? {
    let bytes = Array(s.utf8)
    guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-") else { return nil }
    func number(_ range: Range<Int>) -> Int? {
        var n = 0
        for b in bytes[range] {
            guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else { return nil }
            n = n * 10 + Int(b - UInt8(ascii: "0"))
        }
        return n
    }
    guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return nil }
    return DateComponents(year: year, month: month, day: day)
}

/// The formatters behind the date labels, kept once made. Rows ask for their labels each time they
/// are drawn, and making a `DateFormatter` costs far more than using one.
final class DateLabelFormatters: @unchecked Sendable {
    static let shared = DateLabelFormatters()
    private let lock = NSLock()
    private var kept: [String: DateFormatter] = [:]

    /// `date` in `format` (or, with `template`, in the locale's own order for those fields).
    func string(_ date: Date, _ format: String, template: Bool = false, locale: Locale, calendar: Calendar) -> String {
        let key = [format, template ? "template" : "format", locale.identifier, "\(calendar.identifier)",
                   calendar.timeZone.identifier].joined(separator: "|")
        return lock.withLock {
            if let f = kept[key] { return f.string(from: date) }
            let f = DateFormatter()
            f.locale = locale   // set before `calendar`: a new locale resets it
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            if template { f.setLocalizedDateFormatFromTemplate(format) } else { f.dateFormat = format }
            kept[key] = f
            return f.string(from: date)
        }
    }
}

/// A stored "yyyy-MM-dd" for display ("Dec 9"), in `locale`'s language. Anything else is
/// returned unchanged. The day is read and shown in the Gregorian calendar, so it matches
/// the stored date on any phone.
public func formatDateLabel(_ s: String, locale: Locale = .current) -> String {
    let calendar = storedDayCalendar()
    guard let parts = storedDayParts(s), let date = calendar.date(from: parts) else { return s }
    return DateLabelFormatters.shared.string(date, "MMM d", locale: locale, calendar: calendar)
}

/// The share card's date: "Dec 6, 2026", with the year (Ben's call, Dec 9), in `locale`'s
/// language. Anything that isn't yyyy-MM-dd comes back unchanged. Read and shown in the
/// Gregorian calendar, like `formatDateLabel`: the phone's calendar (a Hijri locale, say) gave
/// that calendar's month names and could move the day.
public func formatShareCardDate(_ s: String, locale: Locale = .current) -> String {
    let calendar = storedDayCalendar()
    guard let parts = storedDayParts(s), let date = calendar.date(from: parts) else { return s }
    return DateLabelFormatters.shared.string(date, "MMM d, yyyy", locale: locale, calendar: calendar)
}

/// A stored night date for your own nights: "Dec 9" this year, "Dec 9, 2025" for any other year.
/// Past nights can be a year old, and in January "Dec 28" alone reads like a date still to come.
/// Anything that isn't yyyy-MM-dd comes back unchanged.
public func formatNightDate(_ s: String, now: Date = Date(), locale: Locale = .current) -> String {
    let isThisYear = s.prefix(4) == todayLabel(now: now).prefix(4)
    return isThisYear ? formatDateLabel(s, locale: locale) : formatShareCardDate(s, locale: locale)
}

public func priceStr(_ p: Int?) -> String {
    guard let p = p, p > 0 else { return "" }
    return String(repeating: "$", count: max(1, min(4, p)))
}

/// Today as a stored night date ("yyyy-MM-dd", Gregorian).
public func todayLabel(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    storedDayString(now, timeZone: timeZone)
}

/// Hours before this (7 AM) belong to the night before: the after-midnight rule. The one end
/// of a night for everything that asks "is this still last night?": stop and visit night dates
/// (`visitNightDate`, `nightOfDate`, `currentNightDate`), timeline order (`nightTimelineKey`),
/// the "Out last night?" reminder's window, the weekly recap's week and week streaks.
/// It was 5 AM (4 AM for the reminder); nights out run later than that.
public let nightAfterMidnightEndHour = 7

/// Where a time falls in a night's order. After-midnight times (before 7:00) sort after
/// the rest of the night, so 1:00 AM and 6:10 AM come after 11:00 PM. Every timeline sort
/// uses this.
public func nightTimelineKey(_ minutes: Int) -> Int {
    minutes < nightAfterMidnightEndHour * 60 ? minutes + 24 * 60 : minutes
}

/// The time a new stop starts at, given how many the night already has: 7 PM, 8:30, 10, 11:30,
/// 1 AM, 2:30, 4, 5:30, then 5 minutes apart up to 6:59 AM, the last minute that still sorts
/// as tonight (`nightTimelineKey`). Always a time of day (0..<1440) and never earlier in the
/// night than the stop before. (90 minutes apart all the way put the 9th stop of a big night at
/// 7:00 AM, which sorts before 7 PM: stops 9 and on jumped to the top of the route, labelled
/// with morning times, and were ranked and saved as the first stops of the night.)
public func defaultStopTime(_ existingCount: Int) -> Int {
    let base = 19 * 60                                         // 7:00 PM
    let day = 24 * 60
    let lastOfNight = day + nightAfterMidnightEndHour * 60 - 1 // 6:59 AM, as a timeline key
    let wideSteps = 7                                          // 7 PM + 7 × 90 min = 5:30 AM
    let n = max(0, existingCount)
    let key = n <= wideSteps ? base + n * 90 : min(base + wideSteps * 90 + (n - wideSteps) * 5, lastOfNight)
    return key % day
}

/// The time a stop added to a night starts at: `defaultStopTime`, or half an hour after the night's
/// last stop when that's later (6:59 AM at most). A new stop goes last, wherever the times of the
/// others came from: beside stops from photos at 11 PM and 12:30 AM, the third stop's usual 10 PM put
/// it first on the route.
public func newStopTime(after times: [Int]) -> Int {
    let usual = defaultStopTime(times.count)
    guard let last = times.map(nightTimelineKey).max(), nightTimelineKey(usual) <= last else { return usual }
    let day = 24 * 60
    return min(last + 30, day + nightAfterMidnightEndHour * 60 - 1) % day
}

// Read in GMT, where every day has a midnight. `statDay(_:)` moves the day to local time.
private let statDayFormatter = storedDayFormatter(timeZone: .gmt)

/// Parses the leading yyyy-MM-dd of a stored night date. Anything else ("May 3") is nil.
///
/// Returns the start of that day in the current time zone. The day is read in GMT and rebuilt
/// locally because a strict formatter returns nil for a day that has no local midnight (clocks
/// go forward at 00:00 in Santiago, Cairo, Havana), which would leave that night undated.
public func statDay(_ s: String) -> Date? {
    let head = s.prefix(10)
    guard head.count == 10, let gmtDay = statDayFormatter.date(from: String(head)) else { return nil }
    let local = storedDayCalendar()
    let gmt = storedDayCalendar(timeZone: .gmt)
    let parts = gmt.dateComponents([.era, .year, .month, .day], from: gmtDay)
    return local.date(from: DateComponents(era: parts.era, year: parts.year, month: parts.month, day: parts.day))
}

/// "Dec 6, 2026" for a yyyy-MM-dd date: the one format the date pill uses everywhere, whatever
/// the device's short-date style. Anything else comes back unchanged.
///
/// The stored date is Gregorian, so it is built and shown in the Gregorian calendar. Building it
/// with the phone's calendar read the year as a Buddhist or Japanese one: a Thai phone showed
/// "Dec 11, 1483" for 2026-12-11. `phoneCalendar` is the phone's calendar; only its time zone
/// is used. Tests pass other calendars to check the label doesn't follow them.
public func formatDateLabelLong(_ s: String, phoneCalendar: Calendar = .current) -> String {
    let calendar = storedDayCalendar(timeZone: phoneCalendar.timeZone)
    guard let parts = storedDayParts(s), let date = calendar.date(from: parts) else { return s }
    return DateLabelFormatters.shared.string(date, "MMM d, yyyy", locale: Locale(identifier: "en_US_POSIX"), calendar: calendar)
}

/// The day before `now` as a stored night date (yyyy-MM-dd), in `calendar`'s time zone.
/// "Log last night" (onboarding, the morning debrief) prefills the add flow with it.
/// The string is always Gregorian with ASCII digits, whatever calendar the phone uses.
public func yesterdayNightDate(now: Date = Date(), calendar: Calendar = .current) -> String {
    let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    let c = gregorian.dateComponents([.year, .month, .day], from: yesterday)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// Until this hour (5 PM), New night out opens on last night while last night isn't logged:
/// the morning and afternoon after are when people log the night before.
public let logLastNightUntilHour = 17

/// The night New night out opens on at `now` (yyyy-MM-dd, Gregorian, in `calendar`'s time zone):
/// the night you most likely mean, not just today's date.
/// - Before 7 AM (`nightAfterMidnightEndHour`): last night, which is still going.
/// - 7 AM to 5 PM (`logLastNightUntilHour`): last night, if it isn't in `loggedNightDates` yet;
///   otherwise today.
/// - From 5 PM: today (tonight).
/// A date a prompt or a draft brings (`AuthModel.prefillNightDate`) still wins over this.
public func defaultLogNightDate(now: Date = Date(), calendar: Calendar = .current,
                                loggedNightDates: Set<String>) -> String {
    let today = todayLabel(now: now, timeZone: calendar.timeZone)
    let night = currentNightDate(now: now, calendar: calendar)
    // Before 7 AM the night it is now is last night.
    guard night == today else { return night }
    let lastNight = yesterdayNightDate(now: now, calendar: calendar)
    let morningAfter = calendar.component(.hour, from: now) < logLastNightUntilHour
    return morningAfter && !loggedNightDates.contains(lastNight) ? lastNight : today
}
