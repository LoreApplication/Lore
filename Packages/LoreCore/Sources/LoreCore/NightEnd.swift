import Foundation

/// When a night's last place ended. Every other stop ends as the next one starts, so only the last has
/// a time of its own ("Left around 1:30 AM"). Minutes since midnight, as a stop's start (`stops.left_minutes`).
public enum NightEnd {
    /// A stay shorter than this says nothing about leaving: one photo, or a few in a row.
    static let leastStay: TimeInterval = 15 * 60
    /// The longest a last stop can be. Past it, the time was before the stop started, not a day later.
    static let longestStay = 18 * 60
    /// Before noon is still the morning after, when the stop started the evening before.
    private static let morningEnds = 12 * 60

    public static let add = "Add when you left"
    public static let tooEarly = "That's before you got there."

    /// Where `left` falls on the night's timeline (`nightTimelineKey`), after a stop that started at
    /// `start`. Past 7 AM it goes on into the morning. Nil when it isn't after the start.
    public static func key(_ left: Int, after start: Int) -> Int? {
        let began = nightTimelineKey(steppedTime(start, by: 0))
        let clock = steppedTime(left, by: 0)
        var key = nightTimelineKey(clock)
        if key <= began, clock < morningEnds { key += 24 * 60 }
        return key > began && key - began <= longestStay ? key : nil
    }

    /// The end to keep and show: nil when there's none, the stop has no time, or it isn't after the start.
    public static func kept(_ left: Int?, after start: Int?) -> Int? {
        guard let left, let start, key(left, after: start) != nil else { return nil }
        return steppedTime(left, by: 0)
    }

    /// The end that the last sign of being there (a photo, the visit, the plan's end) points to, to the
    /// nearest quarter hour. Nil when it's about when the stop started: that isn't an end.
    public static func moment(lastSeen: Date?, arrived: Date) -> Date? {
        guard let lastSeen, lastSeen.timeIntervalSince(arrived) >= leastStay else { return nil }
        let quarter: TimeInterval = 15 * 60
        return Date(timeIntervalSinceReferenceDate: (lastSeen.timeIntervalSinceReferenceDate / quarter).rounded() * quarter)
    }

    /// The same as a time of day, for a stop saved as starting at `start`.
    public static func minutes(lastSeen: Date?, arrived: Date, start: Int, calendar: Calendar) -> Int? {
        moment(lastSeen: lastSeen, arrived: arrived).flatMap { kept(clock($0, calendar), after: start) }
    }

    static func clock(_ date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// "Left around 1:30 AM".
    public static func line(_ left: Int) -> String { "Left around \(routeStartTime(left))" }

    /// "11:15 PM to 1:30 AM", or just the start.
    public static func range(_ start: Int, _ left: Int?) -> String {
        kept(left, after: start).map { "\(routeStartTime(start)) to \(routeStartTime($0))" } ?? routeStartTime(start)
    }
}

extension MatchedStop {
    /// `leftAt` on the stop's own clock. Nil for a stop from the morning after: its place on the night
    /// isn't its real time (`timeMinutes`), so there's nothing to count an end from.
    public func leftMinutes() -> Int? {
        guard !isNextDay, let leftAt else { return nil }
        return NightEnd.kept(NightEnd.clock(leftAt, storedDayCalendar(timeZone: timeZone)), after: clockMinutes())
    }

    /// The person said when they left, or took it off (nil).
    public mutating func setLeft(_ minutes: Int?) {
        guard let minutes else { leftAt = nil; return }
        guard let kept = NightEnd.kept(minutes, after: clockMinutes()) else { return }
        leftAt = storedDayCalendar(timeZone: timeZone)
            .nextDate(after: arrivedAt, matching: DateComponents(hour: kept / 60, minute: kept % 60),
                      matchingPolicy: .nextTime)
    }
}
