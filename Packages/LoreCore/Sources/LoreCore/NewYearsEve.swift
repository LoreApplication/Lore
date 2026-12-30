import Foundation

// New Year's Eve: when Lore asks about it (the feed's card for a week, the add flow Lore opens on
// January 1, and the end of first run), and what the "Our NYE, ranked" card says.

// MARK: - When it asks

/// True for a stored night date ("yyyy-MM-dd") that is a December 31.
public func isNewYearsEve(_ date: String) -> Bool {
    date.range(of: #"^\d{4}-12-31$"#, options: .regularExpression) != nil
}

/// The card asks for a week: January 1 to 7.
public let newYearsEveAsksThroughDay = 7

/// The year when `now` is in January, up to `lastDay`, on the clock in `calendar`'s time zone.
/// Always the Gregorian January, as nights are stored, whatever calendar the phone is set to.
private func earlyJanuaryYear(now: Date, calendar: Calendar, through lastDay: Int) -> Int? {
    let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month, .day], from: now)
    guard let year = parts.year, parts.month == 1, let day = parts.day, day <= lastDay else { return nil }
    return year
}

/// The New Year's Eve ("yyyy-12-31") to ask about at `now`: the one just gone, from January 1
/// through January 7. Nil every other day.
public func newYearsEveToAskAbout(now: Date, calendar: Calendar) -> String? {
    earlyJanuaryYear(now: now, calendar: calendar, through: newYearsEveAsksThroughDay)
        .map { String(format: "%04d-12-31", $0 - 1) }
}

/// Last night, all of January 1. Nil every other day, so nothing that hangs on it (holding back the
/// morning draft, opening Lore on that night) outlasts the day.
public func newYearsEveLastNight(now: Date, calendar: Calendar) -> String? {
    earlyJanuaryYear(now: now, calendar: calendar, through: 1).map { String(format: "%04d-12-31", $0 - 1) }
}

/// Whether January 1's one morning prompt belongs to New Year's Eve: it's January 1 and that
/// night isn't in `loggedNightDates` (evenings, from `nightOfDate`). Then the morning debrief
/// stays away for the day, even before your nights load or after the prompt is dismissed. From
/// January 2 the mornings are the draft's again, card or no card.
public func newYearsEveOwnsTheMorning(now: Date, calendar: Calendar, loggedNightDates: Set<String>) -> Bool {
    newYearsEveLastNight(now: now, calendar: calendar).map { !loggedNightDates.contains($0) } ?? false
}

/// The night the feed's card asks about at `now`, or nil for no card. It shows January 1 to 7,
/// once your nights have loaded (before that, a logged night would look unlogged), while that
/// night isn't logged and the card for it wasn't closed.
public func newYearsEvePromptNight(now: Date, calendar: Calendar, libraryLoaded: Bool,
                                   loggedNightDates: Set<String>, dismissedNight: String?) -> String? {
    guard libraryLoaded, let night = newYearsEveToAskAbout(now: now, calendar: calendar),
          !loggedNightDates.contains(night), dismissedNight != night else { return nil }
    return night
}

/// The night Lore opens on by itself, or nil: on January 1 once the night is over (7 AM), the first
/// time only (`openedNight`), and only while the card would ask about it too. `draftNight` is the
/// night of a half-logged draft kept on this phone: New night out would put that back, so another
/// night's draft keeps Lore from opening.
public func newYearsEveToOpenOn(now: Date, calendar: Calendar, libraryLoaded: Bool, loggedNightDates: Set<String>,
                                dismissedNight: String?, openedNight: String?, draftNight: String?) -> String? {
    guard let night = newYearsEveLastNight(now: now, calendar: calendar),
          nightIsOver(night, now: now, calendar: calendar), openedNight != night,
          draftNight == nil || draftNight == night else { return nil }
    return newYearsEvePromptNight(now: now, calendar: calendar, libraryLoaded: libraryLoaded,
                                  loggedNightDates: loggedNightDates, dismissedNight: dismissedNight)
}

/// The card's words. January 1 it's last night; later in the week it's a question about it.
public enum NewYearsEvePromptCopy {
    public static let overline = "DEC 31"
    public static let title = "Log your New Year's Eve"
    public static let laterTitle = "What did you do on New Year's?"
    /// What waits: the badge (`NewYearsBadge`, for the one night that has it), and the group's pack.
    public static func message(now: Date, calendar: Calendar) -> String {
        let badge = newYearsEveToAskAbout(now: now, calendar: calendar) == NewYearsBadge.night
        return badge
            ? "Add the night and your photos. You get the \(NewYearsBadge.name) badge, and once the friends you tag rank it too, you all get a pack to open."
            : "Add the night and your photos. Once the friends you tag rank it too, you all get a pack to open."
    }
    public static let logAction = "Log it"
    public static let regularAction = "Log a regular night instead"

    public static func title(now: Date, calendar: Calendar) -> String {
        newYearsEveLastNight(now: now, calendar: calendar) == nil ? laterTitle : title
    }
}

// MARK: - The badge

/// The New Year's Eve 2026 badge, for logging that night. Worked out on the phone from your own
/// nights; the server doesn't know it, so it isn't a `BadgeKind`.
public enum NewYearsBadge {
    public static let night = "2026-12-31"
    public static let name = "New Year's Eve 2026"
    /// Under its medal in the row, where there's room for a word or two.
    public static let shortName = "NYE 2026"
    public static let line = "You logged New Year's Eve 2026"

    /// `nightDates`: your logged nights, as evenings (`nightOfDate`), so one logged at 1 AM counts.
    public static func isEarned(nightDates: Set<String>) -> Bool { nightDates.contains(night) }

    /// Whether a stored date could be that night: its own, or January 1's when it was logged after midnight.
    public static func mayBe(_ date: String) -> Bool { date == night || date == "2027-01-01" }
}

// MARK: - The January 1 reminder

/// "Out last night?" for New Year's Eve: set whenever Lore is open in December, or on January 1
/// before it's due, not only during the night. It is that night's one reminder: the ordinary one
/// (`lastNightReminderDate`) leaves the night to it.
public enum NewYearsReminder {
    public static let title = "Out last night?"
    /// What waits is the badge, which everyone who logs that night gets (`NewYearsBadge`). A year
    /// without one promises nothing.
    public static func body(night: String) -> String {
        night == NewYearsBadge.night ? "Add your New Year's Eve. Something special is waiting."
            : "Add your New Year's Eve and its photos."
    }

    /// January 1 at 11 AM, or 1 PM when Lore is open between 4 and 7 AM that morning, as after any
    /// late night. Nil once that has passed, and before December.
    public static func fireDate(now: Date, calendar: Calendar) -> Date? {
        // Gregorian, as nights are stored, whatever calendar the phone is set to.
        let gregorian = storedDayCalendar(timeZone: calendar.timeZone)
        let parts = gregorian.dateComponents([.year, .month, .day, .hour], from: now)
        guard let year = parts.year, let hour = parts.hour else { return nil }
        let isNewYearsDay = parts.month == 1 && parts.day == 1
        guard isNewYearsDay || parts.month == 12 else { return nil }
        let late = isNewYearsDay && hour >= lastNightReminderLateNightHour && hour < lastNightReminderNightEndHour
        let fire = gregorian.date(from: DateComponents(
            year: isNewYearsDay ? year : year + 1, month: 1, day: 1,
            hour: late ? lastNightReminderLateHour : lastNightReminderHour))
        return fire.flatMap { $0 > now ? $0 : nil }
    }

    public enum Decision: Equatable {
        /// Nothing to change.
        case leave
        case remove
        case set(Date)
    }

    /// - Parameter doneNights: nights with nothing left to ask: logged, asked about already, or
    ///   given their one push by the evening photo nudge.
    /// - Parameter pending: when the one already set goes off. A later hour is kept.
    public static func decide(now: Date, calendar: Calendar, allowed: Bool, doneNights: Set<String>,
                              pending: Date?) -> Decision {
        guard let fire = fireDate(now: now, calendar: calendar) else { return .leave }
        if doneNights.contains(lastNightReminderNightDate(fireDate: fire, calendar: calendar)) { return .remove }
        guard allowed else { return .leave }
        if let pending, pending >= fire { return .leave }
        return .set(fire)
    }
}

// MARK: - "Our NYE, ranked"

public let ourNYETitle = "Our NYE, ranked"

/// The verdict line only mentions places this high. Which places the rows show is `SharedRank`'s
/// rule, the same one the shared night uses.
private let ourNYETopPlaces = 5
/// Shown for someone who ranked the night at a place the card keeps to itself.
public let ourNYEHiddenRank = "Ranked"

/// The word under a rank: Ben's ratings, Great night / Good night / Meh.
public func nightRatingLabel(_ bucket: Bucket) -> String {
    switch bucket {
    case .loved: return "Great night"
    case .fine: return "Good night"
    case .meh: return "Meh"
    }
}

/// "2026 → 2027" for a New Year's Eve, nil for any other date.
public func ourNYEYears(_ nightDate: String) -> String? {
    guard isNewYearsEve(nightDate), let year = Int(nightDate.prefix(4)) else { return nil }
    return "\(year) → \(year + 1)"
}

/// Whether a comparison shows as "Our NYE, ranked": the night is a New Year's Eve, and there is
/// a result to show (your side, and at least one friend who ranked it).
public func showsOurNYE(nightDate: String?, sides: [CompareSide]) -> Bool {
    nightDate.map(isNewYearsEve) == true && compareCanShare(sides)
}

/// One person on the card.
public struct OurNYERow: Equatable {
    public let name: String
    /// The big text: "#2", or "Ranked" for a place that isn't shown. Nil when there's no rank.
    public let rank: String?
    /// The small text: the rating under a shown place, or why there's no rank.
    public let detail: String?
    public let isMe: Bool
    public let isAnonymous: Bool

    public init(name: String, rank: String?, detail: String?, isMe: Bool, isAnonymous: Bool) {
        self.name = name
        self.rank = rank
        self.detail = detail
        self.isMe = isMe
        self.isAnonymous = isAnonymous
    }
}

/// The place the card may show for `side` (`SharedRank`): always yours, a friend's only in their
/// top 10 (`FriendRank.showMax`), so nobody finds out that a friend put the night at #23. `compare_night` sends every
/// place, so the rule is applied here.
private func shownPosition(_ side: CompareSide) -> Int? {
    guard !side.isAnonymous,
          case .position(let place) = SharedRank(rankIndex: side.position.map { $0 - 1 }, isMe: side.isMe)
    else { return nil }
    return place
}

/// The card's rows, in the order of `sides` (you first). On the shared image (`forSharing`) only
/// people with a name and a rank appear: nobody is shown up as not having ranked it, and a
/// private copy isn't mentioned outside the app.
public func ourNYERows(_ sides: [CompareSide], forSharing: Bool = false) -> [OurNYERow] {
    sides.filter { !forSharing || $0.hasRanked }.map { side in
        if side.isAnonymous {
            return OurNYERow(name: compareAnonymousName, rank: nil, detail: compareAnonymousCaption,
                             isMe: false, isAnonymous: true)
        }
        let name = side.isMe ? "You" : side.name
        guard side.hasRanked else {
            return OurNYERow(name: name, rank: nil, detail: compareNotRankedCaption(isMe: side.isMe),
                             isMe: side.isMe, isAnonymous: false)
        }
        guard let place = shownPosition(side) else {
            // No rating either: "Meh" would give away what hiding the place is for.
            return OurNYERow(name: name, rank: ourNYEHiddenRank,
                             detail: side.isMe ? side.bucket.map(nightRatingLabel) : nil,
                             isMe: side.isMe, isAnonymous: false)
        }
        return OurNYERow(name: name, rank: comparePositionLabel(place), detail: side.bucket.map(nightRatingLabel),
                         isMe: side.isMe, isAnonymous: false)
    }
}

/// The line under the rows. Only says good things, and only about places the card shows:
/// - everyone who was there put it at #1, or in their top 3 or 5: "All 3 of you put it in your
///   top 3." Someone private or yet to rank means it can't say "all", so it doesn't.
/// - otherwise up to three top-5 places: "Your #2. Sam's #1."
/// - none of those: nil, no line.
public func ourNYEVerdict(_ sides: [CompareSide]) -> String? {
    let places = sides.compactMap { side in shownPosition(side).map { (side: side, place: $0) } }
    let best = places.filter { $0.place <= ourNYETopPlaces }
    if sides.count >= 2, best.count == sides.count, let worst = best.map(\.place).max() {
        let both = sides.count == 2
        if worst == 1 { return both ? "#1 for both of you." : "#1 for all \(sides.count) of you." }
        let who = both ? "Both of you" : "All \(sides.count) of you"
        return "\(who) put it in your top \(worst <= 3 ? 3 : ourNYETopPlaces)."
    }
    guard !best.isEmpty else { return nil }
    return best.prefix(3).map { entry in
        let name = entry.side.name
        let whose = entry.side.isMe ? "Your" : (name.hasSuffix("s") ? "\(name)'" : "\(name)'s")
        return "\(whose) #\(entry.place)."
    }.joined(separator: " ")
}

// MARK: - First run

/// First run around New Year's. The photos step says a little about the night, and from January 1
/// at 7 AM to January 7 first run ends on logging it (dated December 31, named "New Year's Eve", as the
/// card does) instead of on your profile. On December 31, and after midnight until the night is over,
/// first run ends as usual and Lore opens on the night in the morning (`newYearsEveToOpenOn`):
/// someone who joins at the party isn't asked to log it from there. No step is added.
public enum NewYearsEveOnboarding {
    /// The night first run ends on at `now`, or nil for the usual ending: also nil when that night is
    /// already in `loggedNightDates` (an account that had Lore on another phone).
    public static func night(now: Date, calendar: Calendar, loggedNightDates: Set<String> = []) -> String? {
        newYearsEveToAskAbout(now: now, calendar: calendar).flatMap {
            nightIsOver($0, now: now, calendar: calendar) && !loggedNightDates.contains($0) ? $0 : nil
        }
    }

    /// What the photos step says while it asks. The line about photos staying on the phone is under
    /// it, as always.
    public struct Words: Equatable, Sendable {
        public let overline: String
        public let title: String
        /// Nil: only the usual line, about photos.
        public let line: String?
    }

    /// December 31 to January 7. Nil the rest of the year.
    public static func photosStep(now: Date, calendar: Calendar) -> Words? {
        let eve = Words(overline: overline, title: FirstRunCopy.nightsTitle, line: eveLine)
        if NewYearsLook.at(now, calendar: calendar)?.moment == .eve { return eve }
        guard let night = newYearsEveToAskAbout(now: now, calendar: calendar) else { return nil }
        // After midnight, with the night still going.
        guard nightIsOver(night, now: now, calendar: calendar) else { return eve }
        return Words(overline: overline, title: headline, line: nil)
    }

    public static let overline = "NEW YEAR'S EVE"
    public static let headline = "Start with New Year's Eve"
    public static let eveLine = "Tonight can wait until morning."
    /// The night's name on the photos step's list, in place of "Thursday night".
    public static let nightName = "New Year's Eve"
}
