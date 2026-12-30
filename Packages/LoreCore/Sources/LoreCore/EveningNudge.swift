import Foundation

// Photo nudges: one gentle local notification on an evening you're likely out, 7 PM to
// midnight, that points you to your phone's own Camera. Lore pulls those photos in the morning
// after, through the morning draft ("the night writes itself"), which already reads the photo
// library. Lore's own camera isn't the point.
//
// Decided by Noah and Ben (Dec 2026 decisions page, "Photo nudges"):
// - The evening nudge is the day's one push ("One push that night").
// - The location nudge keeps the place generic: "Out somewhere good?", never the venue.
// - No push-to-start Live Activity at launch (nothing here starts one).
//
// Everything is worked out on the phone from what Lore already has there: your own logged
// nights, today's calendar plans (only when calendar access was already given) and, with
// Always location, the visit you're at. Nothing new leaves the device.
//
// The rules live here so they can be tested without UserNotifications; the app schedules the
// notification (`EveningNudgeScheduler` in PushNotifications.swift).

// MARK: - The window

/// The nudge never comes before 7 PM...
public let eveningNudgeStartHour = 19
/// ...and never at or after midnight: so never in the morning, and the 7 AM to 7 PM quiet
/// stretch (and "nothing before 9 AM") stays untouched.
public let eveningNudgeEndHour = 24

/// True when `date` is between 7 PM and midnight in `calendar`.
public func isInEveningNudgeWindow(_ date: Date, calendar: Calendar) -> Bool {
    let hour = calendar.component(.hour, from: date)
    return hour >= eveningNudgeStartHour && hour < eveningNudgeEndHour
}

// MARK: - Why tonight

/// What says you're likely out tonight. Each one is a real signal; without one, no nudge.
public enum EveningNudgeTrigger: String, CaseIterable, Codable {
    /// A timed plan at a place on today's calendar, starting 5 to 11 PM.
    case calendarPlan = "calendar"
    /// Tonight's weekday is one of your usual nights: 3 of the last 4 have a logged night.
    case usualNight = "usual"
    /// With Always location: you've settled in somewhere after 9 PM.
    case settledIn = "location"
}

/// One reason to nudge tonight, and when. It carries no place: no nudge can name one.
public struct EveningNudgeCandidate: Equatable {
    public let trigger: EveningNudgeTrigger
    public let fireDate: Date

    public init(trigger: EveningNudgeTrigger, fireDate: Date) {
        self.trigger = trigger
        self.fireDate = fireDate
    }
}

// MARK: - Copy

/// The nudge's words. Short, fun, an invitation: it never guilts, never says what you'd miss,
/// never mentions streaks or other people, and never names a place (decision "placename":
/// keep it generic). It only asks for a picture. That Lore finds the photos in the morning, so
/// nobody needs Lore open on the night, is under the switch in Settings.
public struct EveningNudgeCopy: Equatable {
    public let title: String
    public let body: String

    /// The action that turns photo nudges off, right on the notification (guardrails: one-tap
    /// mute on every kind of push, from the notification itself and from Settings).
    public static let turnOffAction = "Turn off photo nudges"
    /// The Settings switch.
    public static let settingsTitle = "Photo nudges"
    public static let settingsFooter = "On a night you're likely out, one gentle reminder to snap a few photos on your camera, never after midnight. Lore finds them in the morning. Worked out on your phone."

    /// Noah's words (Dec 30, 2026): that is all it says. Settings explains the rest.
    static let line = "Take a picture!"

    /// The words for `trigger`. `weekday` is tonight's (1 = Sunday … 7 = Saturday, Gregorian),
    /// for the usual-night title.
    public static func forTrigger(_ trigger: EveningNudgeTrigger, weekday: Int) -> EveningNudgeCopy {
        switch trigger {
        case .calendarPlan:
            return EveningNudgeCopy(title: "Enjoy your plans tonight", body: line)
        case .usualNight:
            return EveningNudgeCopy(title: "\(weekdayName(weekday)) night out?",
                                    body: line)
        case .settledIn:
            return EveningNudgeCopy(title: "Out somewhere good?", body: line)
        }
    }

    static func weekdayName(_ weekday: Int) -> String {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return names[(max(1, min(7, weekday))) - 1]
    }
}

// MARK: - The triggers

/// The usual-night nudge's earliest and latest time: 7 PM and 11:30 PM.
public let usualNightNudgeEarliestMinutes = 19 * 60
public let usualNightNudgeLatestMinutes = 23 * 60 + 30
/// It comes this long after your usual first stop.
public let usualNightNudgeLeadMinutes = 60
/// With no stop times to go on, it comes at 9 PM.
public let usualNightNudgeDefaultMinutes = 21 * 60

/// When tonight (`today`'s evening) is one of your usual nights: 3 of the 4 same weekdays
/// before it have a logged night. `nights` are your logged nights, by night (yyyy-MM-dd, the
/// evening, as `nightOfDate` gives it) with the first stop's time in minutes (nil when unknown).
/// Returns the nudge time: an hour after the median first stop of those nights, kept between
/// 7 PM and 11:30 PM (9 PM with no times), or nil when tonight isn't a usual night. Read from
/// the phone's own copy of your nights; nothing is uploaded.
public func usualNightNudgeDate(today: Date, nights: [String: Int?], calendar: Calendar) -> Date? {
    let day = calendar.startOfDay(for: today)
    var matched: [Int?] = []
    for weeksBack in 1...4 {
        guard let earlier = calendar.date(byAdding: .day, value: -7 * weeksBack, to: day) else { continue }
        let key = lastNightReminderDayString(earlier, calendar: calendar)
        if let time = nights[key] { matched.append(time) }
    }
    guard matched.count >= 3 else { return nil }
    // Times after midnight sort after the evening (`nightTimelineKey`).
    let times = matched.compactMap { $0 }.map(nightTimelineKey).sorted()
    let minutes: Int
    if times.isEmpty {
        minutes = usualNightNudgeDefaultMinutes
    } else {
        let median = times.count % 2 == 1 ? times[times.count / 2]
            : (times[times.count / 2 - 1] + times[times.count / 2]) / 2
        minutes = min(max(median + usualNightNudgeLeadMinutes, usualNightNudgeEarliestMinutes),
                      usualNightNudgeLatestMinutes)
    }
    return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
}

/// A calendar event, as the calendar nudge sees it: when it starts, whether it's all-day, and
/// whether it's at a place. Its title and place are never read into the nudge.
public struct EveningNudgePlan: Equatable {
    public let start: Date
    public let isAllDay: Bool
    public let hasPlace: Bool

    public init(start: Date, isAllDay: Bool, hasPlace: Bool) {
        self.start = start
        self.isAllDay = isAllDay
        self.hasPlace = hasPlace
    }
}

/// Plans that start from 5 PM...
public let calendarNudgePlanEarliestHour = 17
/// ...until 11 PM count.
public let calendarNudgePlanLatestHour = 23
/// The nudge comes this long into the plan.
public let calendarNudgeLeadMinutes = 90

/// The calendar nudge's time for `today`: 90 minutes into the first timed plan at a place that
/// starts today between 5 and 11 PM, no earlier than 7 PM. Nil with no such plan, or when that
/// time would be midnight or later.
public func calendarPlanNudgeDate(plans: [EveningNudgePlan], today: Date, calendar: Calendar) -> Date? {
    let day = calendar.startOfDay(for: today)
    let first = plans
        .filter { !$0.isAllDay && $0.hasPlace && calendar.startOfDay(for: $0.start) == day }
        .filter {
            let hour = calendar.component(.hour, from: $0.start)
            return hour >= calendarNudgePlanEarliestHour && hour < calendarNudgePlanLatestHour
        }
        .map(\.start)
        .min()
    guard let first, let fire = calendar.date(byAdding: .minute, value: calendarNudgeLeadMinutes, to: first),
          let sevenPM = calendar.date(bySettingHour: eveningNudgeStartHour, minute: 0, second: 0, of: day)
    else { return nil }
    let at = max(fire, sevenPM)
    return isInEveningNudgeWindow(at, calendar: calendar) && calendar.startOfDay(for: at) == day ? at : nil
}

/// An arrival counts from 9 PM.
public let settledInEarliestHour = 21
/// The nudge comes this long after you arrive...
public let settledInDelay: TimeInterval = 20 * 60
/// ...and iOS can report a visit late: one that began more than an hour ago is too old to nudge.
public let settledInMaxAge: TimeInterval = 60 * 60

/// The settled-in nudge's time for a visit that began at `arrival` (you haven't left yet), at
/// `now`: 20 minutes after you arrive, or in a minute if iOS told Lore late. Nil when the visit
/// began before 9 PM, more than an hour ago, or the time would be midnight or later.
public func settledInNudgeDate(arrival: Date, now: Date, calendar: Calendar) -> Date? {
    let hour = calendar.component(.hour, from: arrival)
    guard hour >= settledInEarliestHour, hour < eveningNudgeEndHour,
          now.timeIntervalSince(arrival) <= settledInMaxAge else { return nil }
    let fire = max(arrival.addingTimeInterval(settledInDelay), now.addingTimeInterval(60))
    guard isInEveningNudgeWindow(fire, calendar: calendar),
          calendar.startOfDay(for: fire) == calendar.startOfDay(for: arrival) else { return nil }
    return fire
}

// MARK: - At most one push a day

/// The kinds of notification Lore puts on a phone.
public enum LorePushKind: String, Codable {
    /// This file's photo nudge (local).
    case eveningNudge
    /// "Out last night?" (local, `LastNightReminderScheduler`).
    case lastNightReminder
    /// Anything the server sent: a friend's night, a tag, a nudge, the digest.
    case server
    /// "A year ago tonight" (local, `OnThisDay`): a year after a Hall of Fame night.
    case onThisDay
}

/// A Lore notification that went off (it's in Notification Center) or is set to.
public struct LorePush: Equatable {
    public let kind: LorePushKind
    public let fireDate: Date
    /// The night (yyyy-MM-dd, the evening) it's about, when it's about one.
    public let nightDate: String?

    public init(kind: LorePushKind, fireDate: Date, nightDate: String? = nil) {
        self.kind = kind
        self.fireDate = fireDate
        self.nightDate = nightDate
    }
}

/// docs/emotion-guardrails.md, "At most 1 push a day", with the evening nudge as the day's one
/// push (Noah and Ben). Two rules, and a push goes out only when both hold:
/// 1. **One a calendar day.** No two Lore notifications on the same local calendar day.
/// 2. **One a night.** A night gets the evening nudge or the next morning's "Out last night?",
///    never both. The nudge was that night's push, so the morning after doesn't push again: the
///    morning draft still pulls the night's photos in when Lore is opened.
public enum OnePushADay {
    /// True when `candidate` may go out alongside `others` (everything else delivered today or
    /// set to go off; not an earlier copy of the same notification, which it replaces).
    public static func allows(_ candidate: LorePush, alongside others: [LorePush], calendar: Calendar) -> Bool {
        let day = calendar.startOfDay(for: candidate.fireDate)
        if others.contains(where: { calendar.startOfDay(for: $0.fireDate) == day }) { return false }
        // New Year's Eve gets both (Noah, Dec 30, 2026): a picture that night, the night on January 1.
        if let night = candidate.nightDate, !isNewYearsEve(night),
           others.contains(where: { $0.nightDate == night && sameNightPair(candidate.kind, $0.kind) }) {
            return false
        }
        return true
    }

    /// The evening nudge and the morning reminder share a night's one push.
    static func sameNightPair(_ a: LorePushKind, _ b: LorePushKind) -> Bool {
        Set([a, b]) == [.eveningNudge, .lastNightReminder] || (a == .eveningNudge && b == .eveningNudge)
    }

    /// The morning "Out last night?" for night `nightDate`, firing at `fireDate`: false when the
    /// evening nudge went off (or is set) for that night or on that day.
    public static func allowsLastNightReminder(fireDate: Date, nightDate: String,
                                               eveningNudges: [LorePush], calendar: Calendar) -> Bool {
        allows(LorePush(kind: .lastNightReminder, fireDate: fireDate, nightDate: nightDate),
               alongside: eveningNudges.filter { $0.kind == .eveningNudge }, calendar: calendar)
    }
}

// MARK: - The rule

/// Everything the evening nudge's rule reads, at `now`.
public struct EveningNudgeState {
    /// The Photo nudges switch in Settings (on unless turned off).
    public var enabled: Bool
    public var now: Date
    /// Tonight's signals (any number; the earliest one that fits wins).
    public var candidates: [EveningNudgeCandidate]
    /// The nights (evenings, yyyy-MM-dd) already logged.
    public var loggedNightDates: Set<String>
    /// The nights marked "Stayed in".
    public var stayedInNightDates: Set<String>
    /// Every other Lore notification delivered (still in Notification Center) or set to go off:
    /// the "Out last night?" reminder, server pushes, and an evening nudge already delivered.
    /// Not this nudge's own pending copy, which a new one replaces.
    public var otherPushes: [LorePush]

    public init(enabled: Bool, now: Date, candidates: [EveningNudgeCandidate],
                loggedNightDates: Set<String> = [], stayedInNightDates: Set<String> = [],
                otherPushes: [LorePush] = []) {
        self.enabled = enabled
        self.now = now
        self.candidates = candidates
        self.loggedNightDates = loggedNightDates
        self.stayedInNightDates = stayedInNightDates
        self.otherPushes = otherPushes
    }
}

/// What to do with tonight's nudge.
public enum EveningNudgeDecision: Equatable {
    /// No nudge tonight (and drop any that's set).
    case none
    /// Set the nudge for `fireDate`. `dropsLastNightReminder`: a pending "Out last night?" for
    /// the same night is taken out, since the nudge is that night's one push.
    case schedule(trigger: EveningNudgeTrigger, fireDate: Date, nightDate: String, dropsLastNightReminder: Bool)
}

/// The evening nudge's rule. It's set only when all of these hold:
/// 1. Photo nudges are on, and a signal says you're likely out tonight.
/// 2. Its time is still to come, between 7 PM and midnight, today.
/// 3. That night isn't logged or marked Stayed in.
/// 4. It's the night's only push, and the day's (`OnePushADay`): nothing else from Lore went off
///    or is set to go off today, and no nudge went off for that night already. A pending
///    "Out last night?" for the same night (it would come tomorrow morning) gives way. New Year's
///    Eve gets both: this, and its January 1 reminder (`NewYearsReminder`).
public func eveningNudgeDecision(_ state: EveningNudgeState, calendar: Calendar) -> EveningNudgeDecision {
    guard state.enabled else { return .none }
    let today = calendar.startOfDay(for: state.now)
    let fitting = state.candidates
        .filter {
            $0.fireDate > state.now
                && isInEveningNudgeWindow($0.fireDate, calendar: calendar)
                && calendar.startOfDay(for: $0.fireDate) == today
        }
        .sorted { $0.fireDate < $1.fireDate }
    guard let pick = fitting.first else { return .none }
    let night = lastNightReminderDayString(pick.fireDate, calendar: calendar)
    guard !state.loggedNightDates.contains(night), !state.stayedInNightDates.contains(night) else { return .none }

    // The same night's morning reminder (tomorrow, still pending) gives way instead of blocking.
    let givesWay: (LorePush) -> Bool = {
        $0.kind == .lastNightReminder && $0.nightDate == night && $0.fireDate > state.now && !isNewYearsEve(night)
    }
    let others = state.otherPushes.filter { !givesWay($0) }
    let candidate = LorePush(kind: .eveningNudge, fireDate: pick.fireDate, nightDate: night)
    guard OnePushADay.allows(candidate, alongside: others, calendar: calendar) else { return .none }
    return .schedule(trigger: pick.trigger, fireDate: pick.fireDate, nightDate: night,
                     dropsLastNightReminder: state.otherPushes.contains(where: givesWay))
}

// MARK: - Inputs from your nights

/// Your logged nights as the usual-night nudge reads them: each night (the evening,
/// `nightOfDate`) with its first stop's time in minutes since midnight, after-midnight stops
/// counting as later (`nightTimelineKey`), or nil when no stop has a time. Only nights from the
/// last `days` days before `now`. Built on the phone from the nights it already has.
public func usualNightInputs<C: Collection>(_ evenings: C, items: [String: Venue], now: Date,
                                             calendar: Calendar, days: Int = 35) -> [String: Int?]
where C.Element == Evening {
    let cutoffDate = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
    let cutoff = lastNightReminderDayString(cutoffDate, calendar: calendar)
    var out: [String: Int?] = [:]
    for evening in evenings {
        let night = nightOfDate(evening.date, loggedAt: evening.loggedAt, calendar: calendar)
        guard night >= cutoff else { continue }
        let first = evening.stopIds.compactMap { items[$0]?.timeMinutes }
            .min { nightTimelineKey($0) < nightTimelineKey($1) }
        // Two nights on one date: keep the earlier first stop.
        if let existing = out[night], let e = existing, let f = first, nightTimelineKey(e) <= nightTimelineKey(f) {
            continue
        }
        if out[night] != nil, first == nil { continue }
        out[night] = .some(first)
    }
    return out
}
