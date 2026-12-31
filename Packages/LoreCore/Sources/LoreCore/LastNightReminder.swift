import Foundation

// The "Out last night?" reminder: one local notification the morning after the app goes to
// the background during a night out (11:00, or 13:00 after a late one). The app schedules
// and cancels it (PushNotifications.swift); these functions decide when, so they can be
// tested without UserNotifications.

/// The night window starts at this hour (6 PM)...
public let lastNightReminderNightStartHour = 18
/// ...and ends when the night does (7 AM): the shared after-midnight rule,
/// `nightAfterMidnightEndHour`, not a separate hour.
public let lastNightReminderNightEndHour = nightAfterMidnightEndHour
/// The reminder fires at this hour, on the morning after the night.
public let lastNightReminderHour = 11
/// Leaving the app at or after this hour (4 AM), before the night ends, is a late one...
public let lastNightReminderLateNightHour = 4
/// ...so the reminder waits until this hour (1 PM) instead of pinging someone who just got to bed.
public let lastNightReminderLateHour = 13

/// What the reminder says. First run shows the same words before iOS asks.
public enum LastNightReminderCopy {
    public static let title = "Out last night?"
    public static let body = "Add it while it's fresh."
}

/// When to remind someone who leaves the app at `now` to log last night, or nil when
/// `now` isn't during a night out.
///
/// - 6 PM to midnight: 11:00 the next morning.
/// - Midnight to 4 AM: 11:00 that same morning.
/// - 4 AM to 7 AM (a late one): 13:00 that same day.
/// - 7 AM to 6 PM: nil.
///
/// Built from the start of the target day in `calendar`, so a daylight-saving change
/// overnight still gives 11:00 (or 13:00) on the clock.
public func lastNightReminderDate(now: Date, calendar: Calendar) -> Date? {
    let hour = calendar.component(.hour, from: now)
    let today = calendar.startOfDay(for: now)
    let day: Date
    var fireHour = lastNightReminderHour
    if hour >= lastNightReminderNightStartHour {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        day = tomorrow
    } else if hour < lastNightReminderNightEndHour {
        day = today
        if hour >= lastNightReminderLateNightHour { fireHour = lastNightReminderLateHour }
    } else {
        return nil
    }
    return calendar.date(bySettingHour: fireHour, minute: 0, second: 0, of: day)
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
/// night logged before 7 AM on its own date is the night before: the same after-midnight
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

// MARK: - Sharing a night with the morning debrief

/// What asks about a night out (option (b) in #123): the "Out last night?" reminder is set
/// for every night that isn't logged, and tapping it opens the morning debrief when visit
/// detection found a place for that night, otherwise the add flow. The debrief asks about a
/// night at most once (from the tap or from opening Lore); once it has, the reminder for that
/// night is dropped and the debrief cover doesn't come up for it again.
public enum LastNightPrompt: Equatable {
    /// Nothing asks: the night is already logged, or the debrief already asked about it.
    case none
    /// A fresh detected visit belongs to the night and location is allowed: the reminder is
    /// set, tapping it opens the morning debrief ("Looks like you were at …"), and opening
    /// Lore that morning shows the debrief (once).
    case morningDebrief
    /// No visit for the night (or no location permission): the reminder is set, tapping it
    /// opens the add flow dated to that night, and no debrief cover asks about it.
    case logFlow

    /// The reminder for the night is set, or kept if already set.
    public var setsReminder: Bool { self != .none }
    /// The morning debrief may ask about the night's detected visit (on open or on tap).
    public var opensDebrief: Bool { self == .morningDebrief }
}

/// The rule for night `nightDate` (yyyy-MM-dd, the evening):
/// 1. Logged already: `.none`.
/// 2. The debrief already asked about that night (`debriefShown`, from tapping the reminder
///    or opening Lore that morning): `.none`. Never two asks for one night.
/// 3. Location allowed and a fresh detected visit belongs to that night (`visitNightDate`):
///    `.morningDebrief`.
/// 4. Otherwise: `.logFlow`.
///
/// The reminder is set whenever the result isn't `.none` (`setsReminder`): the debrief
/// having the night no longer stops it; the reminder just opens the debrief instead.
public func lastNightPrompt(nightDate: String, nightLogged: Bool, debriefShown: Bool,
                            locationAuthorized: Bool, visitNightDate: String?) -> LastNightPrompt {
    if nightLogged || debriefShown { return .none }
    if locationAuthorized, visitNightDate == nightDate { return .morningDebrief }
    return .logFlow
}

/// The start of the day whose night `date` is part of, in `calendar`: that day, or the day
/// before until 7 AM (`nightAfterMidnightEndHour`). For week and year math on "now" (week
/// streaks, Year in Review), so 3 AM on a Monday or on January 1 is still the night before.
public func nightDay(of date: Date, calendar: Calendar) -> Date {
    let day = calendar.startOfDay(for: date)
    guard calendar.component(.hour, from: date) < nightAfterMidnightEndHour,
          let dayBefore = calendar.date(byAdding: .day, value: -1, to: day) else { return day }
    return dayBefore
}

/// Whether a detected visit may be saved over the one already kept, by their arrival times. One
/// with an unknown arrival (nil, or Core Location's `distantPast`) never takes the place of one
/// whose arrival is known: it has no night to be asked about.
public func visitMayReplace(savedArrival: Date?, with arrival: Date?) -> Bool {
    func known(_ date: Date?) -> Bool { date != nil && date != Date.distantPast }
    return known(arrival) || !known(savedArrival)
}

/// The night (yyyy-MM-dd, the evening) a detected visit belongs to. A visit that began
/// before 7 AM is part of the night before (`nightAfterMidnightEndHour`, the timeline rule);
/// otherwise it's the day it began.
public func visitNightDate(arrivedAt: Date, calendar: Calendar) -> String {
    lastNightReminderDayString(nightDay(of: arrivedAt, calendar: calendar), calendar: calendar)
}

/// The night (yyyy-MM-dd, the evening) it is at `now`: today, or the day before until 7 AM
/// (`nightAfterMidnightEndHour`). The same rule as `visitNightDate` and `nightOfDate`, so at
/// 1 AM it's still last night.
public func currentNightDate(now: Date, calendar: Calendar) -> String {
    visitNightDate(arrivedAt: now, calendar: calendar)
}

/// True once night `nightDate` (yyyy-MM-dd) is over at `now`: it's an earlier night than the
/// one it is now (`currentNightDate`). The morning debrief only asks about a detected visit
/// then. A visit from earlier today (an afternoon at the office) belongs to tonight, so
/// opening Lore that evening must not ask "Looks like you were at …" or use up tonight's one
/// ask (`debriefAsked`), which would also drop tonight's "Out last night?" reminder.
public func nightIsOver(_ nightDate: String, now: Date, calendar: Calendar) -> Bool {
    nightDate < currentNightDate(now: now, calendar: calendar)
}

/// The morning debrief's recap of a night already logged: "Good morning. Here's last night."
public enum MorningRecap {
    /// The night it is about: last night, once it's over. Never one logged for tonight, or one
    /// still going after midnight. Nil before 7 AM.
    public static func lastNight(now: Date, calendar: Calendar) -> String? {
        let night = yesterdayNightDate(now: now, calendar: calendar)
        return nightIsOver(night, now: now, calendar: calendar) ? night : nil
    }

    /// From 5 PM (`logLastNightUntilHour`), when Lore is about tonight, until the night is over at 7 AM.
    /// The debrief says "Good evening" then, and a recap doesn't come up.
    public static func isEvening(now: Date, calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return hour >= logLastNightUntilHour || hour < nightAfterMidnightEndHour
    }

    /// Whether the debrief comes up for a night already logged. A night still to draft has its own
    /// rule (`NightDraftRules.promptNight`).
    public static func comesUp(now: Date, calendar: Calendar, nightDates: some Sequence<String>) -> Bool {
        guard !isEvening(now: now, calendar: calendar),
              let night = lastNight(now: now, calendar: calendar) else { return false }
        return nightDates.contains(night)
    }
}
