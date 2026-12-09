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

/// Night dates (yyyy-MM-dd, as nights store them) that mean the night a reminder firing
/// at `fireDate` asks about is already logged: the evening before it, and the reminder's
/// own day, because a night logged after midnight keeps the add flow's default of today.
public func lastNightReminderNightDates(fireDate: Date, calendar: Calendar) -> [String] {
    let fireDay = calendar.startOfDay(for: fireDate)
    guard let evening = calendar.date(byAdding: .day, value: -1, to: fireDay) else {
        return [lastNightReminderDayString(fireDay, calendar: calendar)]
    }
    return [lastNightReminderDayString(evening, calendar: calendar),
            lastNightReminderDayString(fireDay, calendar: calendar)]
}

/// True when opening the app at `now` should cancel a reminder set for `fireDate`: it is
/// the reminder's morning (after 4 AM) and the reminder hasn't fired yet. Opening the app
/// during the night keeps it; leaving the app again replaces it anyway.
public func lastNightReminderShouldCancelOnOpen(now: Date, fireDate: Date, calendar: Calendar) -> Bool {
    guard now < fireDate, calendar.isDate(now, inSameDayAs: fireDate) else { return false }
    return calendar.component(.hour, from: now) >= lastNightReminderNightEndHour
}

/// yyyy-MM-dd of `date` in `calendar`'s time zone, without a DateFormatter.
func lastNightReminderDayString(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}
