import Foundation

// The weekly recap: last Monday-to-Sunday week in nights, built from the local database.
// Days are handled as "yyyy-MM-dd" strings on a GMT Gregorian calendar, so time zones and
// daylight-saving days can't move a night into the wrong week.

private let recapDay: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "GMT")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

/// Monday-first weeks, whatever the phone's region: a US phone's `Calendar.current` starts weeks on
/// Sunday, which split the recap's Monday-to-Sunday week in two (BB-37).
private var recapCalendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "GMT")!
    c.firstWeekday = 2
    return c
}

/// The last full Monday-to-Sunday week before `today` ("yyyy-MM-dd"). Nil for a bad date.
public func lastFullWeek(before today: String) -> (start: String, end: String)? {
    guard let d = recapDay.date(from: String(today.prefix(10))) else { return nil }
    let cal = recapCalendar
    let weekday = cal.component(.weekday, from: d)          // 1 = Sunday ... 7 = Saturday
    let sinceMonday = (weekday + 5) % 7
    guard let thisMonday = cal.date(byAdding: .day, value: -sinceMonday, to: d),
          let start = cal.date(byAdding: .day, value: -7, to: thisMonday),
          let end = cal.date(byAdding: .day, value: -1, to: thisMonday) else { return nil }
    return (recapDay.string(from: start), recapDay.string(from: end))
}

public struct RecapBest: Equatable {
    public let title: String
    /// 1-based place in all the user's ranked nights.
    public let position: Int
    public let total: Int

    public init(title: String, position: Int, total: Int) {
        self.title = title
        self.position = position
        self.total = total
    }
}

public struct WeeklyRecap: Equatable {
    public let weekStart: String
    public let weekEnd: String
    public let nights: Int
    public let stops: Int
    /// The week's highest-ranked night. Nil when none of the week's nights is ranked.
    public let best: RecapBest?
    /// Places logged for the first time this week, in the order they were visited.
    public let newSpots: [String]
    /// People named on the week's nights or tagged on them, first seen first, no repeats.
    public let people: [String]

    public init(weekStart: String, weekEnd: String, nights: Int, stops: Int, best: RecapBest?,
                newSpots: [String], people: [String]) {
        self.weekStart = weekStart
        self.weekEnd = weekEnd
        self.nights = nights
        self.stops = stops
        self.best = best
        self.newSpots = newSpots
        self.people = people
    }

    /// "3 nights out, 7 stops"
    public var headline: String {
        let n = nights == 1 ? "1 night out" : "\(nights) nights out"
        let s = stops == 1 ? "1 stop" : "\(stops) stops"
        return "\(n), \(s)"
    }

    /// "Nov 30 to Dec 6"
    public var weekLabel: String { "\(formatDateLabel(weekStart)) to \(formatDateLabel(weekEnd))" }
}

/// Builds the recap for the last full week before `today`. Nil when that week has no nights.
/// `extraPeople` adds names per night id (tagged friends), after the typed person.
public func weeklyRecap(db: AppDatabase, today: String, extraPeople: [String: [String]] = [:]) -> WeeklyRecap? {
    guard let week = lastFullWeek(before: today) else { return nil }
    let day = { (ev: Evening) in String(ev.date.prefix(10)) }
    let inWeek = db.evenings.values
        .filter { day($0) >= week.start && day($0) <= week.end }
        .sorted { (day($0), $0.id) < (day($1), $1.id) }
    guard !inWeek.isEmpty else { return nil }

    // Venues in timeline order inside each night.
    func venues(_ ev: Evening) -> [Venue] {
        ev.stopIds.compactMap { db.items[$0] }
            .sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }
    func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    var seen = Set<String>()
    for ev in db.evenings.values where day(ev).count == 10 && day(ev) < week.start {
        for v in venues(ev) { seen.insert(key(v.name)) }
    }
    var newSpots: [String] = []
    var stops = 0
    for ev in inWeek {
        for v in venues(ev) {
            stops += 1
            let k = key(v.name)
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            newSpots.append(v.name)
        }
    }

    var people: [String] = []
    var seenPeople = Set<String>()
    for ev in inWeek {
        for name in [ev.person] + (extraPeople[ev.id] ?? []) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenPeople.insert(key(trimmed)).inserted else { continue }
            people.append(trimmed)
        }
    }

    let ids = Set(inWeek.map(\.id))
    let best = db.eveningRank.firstIndex(where: { ids.contains($0) }).map { i in
        RecapBest(title: db.evenings[db.eveningRank[i]]?.title ?? "", position: i + 1, total: db.eveningRank.count)
    }

    return WeeklyRecap(weekStart: week.start, weekEnd: week.end, nights: inWeek.count, stops: stops,
                       best: best, newSpots: newSpots, people: people)
}

/// The streak the recap shows: weeks in a row with a night, ending with the recap's own week (the
/// Monday-to-Sunday week that holds `weekEnd`, "yyyy-MM-dd"). Uses the recap's weeks, not the
/// phone's, and stops at `weekEnd`: nights after it, in the week that's still going, don't count.
/// `nightDates` are stored night dates; only ones that start with a full yyyy-MM-dd count.
/// `nightsInDates` are nights marked "Stayed in": a week with one and no night out keeps the streak
/// going but doesn't add to it (the moon in the streak strip). 0 when the recap's week has neither
/// a night nor a night in, or `weekEnd` isn't a date.
public func recapWeekStreak(nightDates: [String], nightsInDates: [String] = [], weekEnd: String) -> Int {
    let cal = recapCalendar
    guard let end = recapStreakDay(weekEnd), let recapWeek = cal.dateInterval(of: .weekOfYear, for: end)?.start
    else { return 0 }
    let outWeeks = recapStreakWeeks(nightDates, through: end)
    let inWeeks = recapStreakWeeks(nightsInDates, through: end)

    var streak = 0
    var cursor: Date? = recapWeek
    while let week = cursor, outWeeks.contains(week) || inWeeks.contains(week) {
        if outWeeks.contains(week) { streak += 1 }
        cursor = cal.date(byAdding: .weekOfYear, value: -1, to: week)
    }
    return streak
}

/// A stored date's day, or nil unless it starts with a full yyyy-MM-dd.
private func recapStreakDay(_ s: String) -> Date? {
    let head = String(s.prefix(10))
    guard head.count == 10, head.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    else { return nil }
    return recapDay.date(from: head)
}

/// The Monday-first weeks (their starts) that hold one of `dates`, up to `end`.
private func recapStreakWeeks(_ dates: [String], through end: Date) -> Set<Date> {
    let cal = recapCalendar
    return Set(dates.compactMap(recapStreakDay).filter { $0 <= end }
        .compactMap { cal.dateInterval(of: .weekOfYear, for: $0)?.start })
}

/// What a week in the streak strip shows.
public enum StreakWeekMark: Equatable, Sendable {
    /// A night out: a filled flame.
    case out
    /// Only a night in: a moon. It keeps the streak without adding to it.
    case stayedIn
    /// Neither.
    case none
}

/// One week in the strip: its Monday ("yyyy-MM-dd") and its mark.
public struct StreakWeek: Equatable, Sendable {
    public let start: String
    public let mark: StreakWeekMark
    public init(start: String, mark: StreakWeekMark) {
        self.start = start
        self.mark = mark
    }
}

/// The last `count` Monday-to-Sunday weeks up to the one holding `through`, oldest first, for the
/// Stayed-in confirmation's strip. Same weeks and cut-off as `recapWeekStreak`.
public func streakWeeks(nightDates: [String], nightsInDates: [String], through: String,
                        count: Int = 6) -> [StreakWeek] {
    let cal = recapCalendar
    guard count > 0, let end = recapStreakDay(through),
          let last = cal.dateInterval(of: .weekOfYear, for: end)?.start else { return [] }
    let outWeeks = recapStreakWeeks(nightDates, through: end)
    let inWeeks = recapStreakWeeks(nightsInDates, through: end)
    return (0..<count).reversed().compactMap { back in
        guard let week = cal.date(byAdding: .weekOfYear, value: -back, to: last) else { return nil }
        let mark: StreakWeekMark = outWeeks.contains(week) ? .out : inWeeks.contains(week) ? .stayedIn : .none
        return StreakWeek(start: recapDay.string(from: week), mark: mark)
    }
}

/// "Sam, Priya and 2 more" for the recap's "Out with" line.
public func recapPeopleLine(_ people: [String], shown: Int = 3) -> String {
    switch people.count {
    case 0: return ""
    case 1: return people[0]
    case 2: return "\(people[0]) and \(people[1])"
    case ...shown: return people.dropLast().joined(separator: ", ") + " and \(people[people.count - 1])"
    default: return people.prefix(shown).joined(separator: ", ") + " and \(people.count - shown) more"
    }
}
