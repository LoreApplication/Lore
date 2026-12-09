import Foundation

// The "Out last night?" reminder: one local notification at 11:00 the morning after
// the app goes to the background during a night out. The app schedules and cancels it
// (PushNotifications.swift); these functions decide when, so they can be tested without
// UserNotifications.

/// The night window starts at this hour (6 PM)...
public let lastNightReminderNightStartHour = 18
/// ...and ends at this hour (4 AM).
public let lastNightReminderNightEndHour = 4
/// The reminder fires at this hour, on the morning after the night.
public let lastNightReminderHour = 11

/// When to remind someone who leaves the app at `now` to log last night, or nil when
/// `now` isn't during a night out.
///
/// - 6 PM to midnight: 11:00 the next morning.
/// - Midnight to 4 AM: 11:00 that same morning.
/// - 4 AM to 6 PM: nil.
///
/// Built from the start of the target day in `calendar`, so a daylight-saving change
/// overnight still gives 11:00 on the clock.
public func lastNightReminderDate(now: Date, calendar: Calendar) -> Date? {
    let hour = calendar.component(.hour, from: now)
    let today = calendar.startOfDay(for: now)
    let day: Date
    if hour >= lastNightReminderNightStartHour {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        day = tomorrow
    } else if hour < lastNightReminderNightEndHour {
        day = today
    } else {
        return nil
    }
    return calendar.date(bySettingHour: lastNightReminderHour, minute: 0, second: 0, of: day)
}

/// The night (yyyy-MM-dd, the evening) a reminder firing at `fireDate` asks about: the
/// evening before it.
public func lastNightReminderNightDate(fireDate: Date, calendar: Calendar) -> String {
    let fireDay = calendar.startOfDay(for: fireDate)
    let evening = calendar.date(byAdding: .day, value: -1, to: fireDay) ?? fireDay
    return lastNightReminderDayString(evening, calendar: calendar)
}

/// The night (yyyy-MM-dd, the evening) a logged night is about, to match against a
/// reminder's night. The add flow dates a night logged after midnight to that day, so a
/// night logged before 5 AM on its own date is the night before: the same after-midnight
/// rule as timelines (`nightAfterMidnightEndHour`). Otherwise, and when `loggedAt` is
/// unknown, it's `date`.
public func nightOfDate(_ date: String, loggedAt: Date?, calendar: Calendar) -> String {
    guard let loggedAt,
          calendar.component(.hour, from: loggedAt) < nightAfterMidnightEndHour,
          lastNightReminderDayString(loggedAt, calendar: calendar) == date,
          let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: loggedAt))
    else { return date }
    return lastNightReminderDayString(dayBefore, calendar: calendar)
}

/// True when opening the app should cancel a reminder set for `fireDate`: the night it
/// asks about is already logged, or its time has passed. Just opening the app the
/// morning after keeps it: someone home at 4:30 who glances at the feed still gets it.
public func lastNightReminderShouldCancelOnOpen(now: Date, fireDate: Date, nightLogged: Bool) -> Bool {
    nightLogged || now >= fireDate
}

/// yyyy-MM-dd of `date` in `calendar`'s time zone, without a DateFormatter. Always the
/// Gregorian year, month and day, as nights are stored: on a phone set to the Buddhist or
/// Japanese calendar, `calendar`'s own year (2569, or 8) would never match a logged night,
/// and tapping the reminder would date the new night to that year.
func lastNightReminderDayString(_ date: Date, calendar: Calendar) -> String {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    let c = gregorian.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}
