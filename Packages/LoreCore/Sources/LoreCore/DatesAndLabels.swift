import Foundation

public func formatDateLabel(_ s: String) -> String {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return s }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return s }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    guard let date = Calendar.current.date(from: comps) else { return s }
    let f = DateFormatter()
    f.dateFormat = "MMM d"
    return f.string(from: date)
}

/// The share card's date: "Dec 6, 2026", with the year (Ben's call, Dec 9). Anything
/// that isn't yyyy-MM-dd comes back unchanged.
public func formatShareCardDate(_ s: String) -> String {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return s }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return s }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    guard let date = Calendar.current.date(from: comps) else { return s }
    let f = DateFormatter()
    f.dateFormat = "MMM d, yyyy"
    return f.string(from: date)
}

public func priceStr(_ p: Int?) -> String {
    guard let p = p, p > 0 else { return "" }
    return String(repeating: "$", count: max(1, min(4, p)))
}

public func todayLabel() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: Date())
}

/// Where a time falls in a night's order. After-midnight times (before 5:00) sort after
/// the rest of the night, so 1:00 AM comes after 11:00 PM. Every timeline sort uses this.
public func nightTimelineKey(_ minutes: Int) -> Int {
    minutes < 5 * 60 ? minutes + 24 * 60 : minutes
}

private let statDayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"   // same format `isoString(_:)` writes
    // Read in GMT, where every day has a midnight. `statDay(_:)` moves the day to local time.
    f.timeZone = TimeZone.gmt
    return f
}()

/// Parses the leading yyyy-MM-dd of a stored night date. Anything else ("May 3") is nil.
///
/// Returns the start of that day in the current time zone. The day is read in GMT and rebuilt
/// locally because a strict formatter returns nil for a day that has no local midnight (clocks
/// go forward at 00:00 in Santiago, Cairo, Havana), which would leave that night undated.
public func statDay(_ s: String) -> Date? {
    let head = s.prefix(10)
    guard head.count == 10, let gmtDay = statDayFormatter.date(from: String(head)) else { return nil }
    let local = Calendar.current
    var gmt = local
    gmt.timeZone = TimeZone.gmt
    let parts = gmt.dateComponents([.era, .year, .month, .day], from: gmtDay)
    return local.date(from: DateComponents(era: parts.era, year: parts.year, month: parts.month, day: parts.day))
}

/// "Dec 6, 2026" for a yyyy-MM-dd date: the one format the date pill uses everywhere, whatever
/// the device's short-date style. Anything else comes back unchanged.
public func formatDateLabelLong(_ s: String) -> String {
    if s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { return s }
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return s }
    var comps = DateComponents()
    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
    guard let date = Calendar.current.date(from: comps) else { return s }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "MMM d, yyyy"
    return f.string(from: date)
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
