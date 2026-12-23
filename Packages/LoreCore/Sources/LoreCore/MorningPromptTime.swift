import Foundation

// When Lore may ask about last night on its own: the morning debrief cover ("Good morning") and
// the feed's "Were you out?" card. Never in the middle of the night, when the night is still going.

/// Morning prompts start when the night ends (7 AM, `nightAfterMidnightEndHour`)...
public let morningPromptStartHour = nightAfterMidnightEndHour
/// ...and stop when the morning draft stops being offered (7 PM, `NightDraftRules.offerFor`).
public let morningPromptEndHour = morningPromptStartHour + Int(NightDraftRules.offerFor / 3_600)

/// True from 7 AM up to 7 PM on the clock in `calendar`'s time zone (the user's).
public func isMorningPromptTime(now: Date, calendar: Calendar) -> Bool {
    let hour = calendar.component(.hour, from: now)
    return hour >= morningPromptStartHour && hour < morningPromptEndHour
}

/// The day (yyyy-MM-dd) a morning prompt shown or answered at `now` counts for, for "one a day".
/// It turns over at 7 AM, not at midnight (`currentNightDate`).
public func morningPromptDay(now: Date, calendar: Calendar) -> String {
    currentNightDate(now: now, calendar: calendar)
}

/// Whether the morning debrief has a reason to come up at `now`: it's morning-prompt time, and
/// there's a last night to draft or a night logged today or yesterday to recap.
public func morningDebriefHasReason(now: Date, calendar: Calendar, hasDraftNight: Bool,
                                    hasRecentNight: Bool) -> Bool {
    isMorningPromptTime(now: now, calendar: calendar) && (hasDraftNight || hasRecentNight)
}
