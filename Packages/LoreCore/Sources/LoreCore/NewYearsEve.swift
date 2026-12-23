import Foundation

// New Year's Eve: when the Jan 1 prompt shows, and what the "Our NYE, ranked" card says.

// MARK: - The Jan 1 prompt

/// True for a stored night date ("yyyy-MM-dd") that is a December 31.
public func isNewYearsEve(_ date: String) -> Bool {
    date.range(of: #"^\d{4}-12-31$"#, options: .regularExpression) != nil
}

/// The New Year's Eve (yyyy-MM-dd) to ask about at `now`: the day before, all of January 1 on
/// the clock in `calendar`'s time zone, and nil on every other day. Always the Gregorian
/// January 1, as nights are stored, whatever calendar the phone is set to.
public func newYearsEveToAskAbout(now: Date, calendar: Calendar) -> String? {
    let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month, .day], from: now)
    guard let year = parts.year, parts.month == 1, parts.day == 1 else { return nil }
    return String(format: "%04d-12-31", year - 1)
}

/// Whether January 1's one morning prompt belongs to New Year's Eve: it's January 1 and that
/// night isn't in `loggedNightDates` (evenings, from `nightOfDate`). Then the morning debrief
/// stays away for the day, even before your nights load or after the prompt is dismissed.
public func newYearsEveOwnsTheMorning(now: Date, calendar: Calendar, loggedNightDates: Set<String>) -> Bool {
    newYearsEveToAskAbout(now: now, calendar: calendar).map { !loggedNightDates.contains($0) } ?? false
}

/// The night the "Log your New Year's Eve" prompt asks about at `now`, or nil for no prompt.
/// It shows on January 1 only, once your nights have loaded (before that, a logged night would
/// look unlogged), while that night isn't logged and the prompt for it wasn't dismissed.
public func newYearsEvePromptNight(now: Date, calendar: Calendar, libraryLoaded: Bool,
                                   loggedNightDates: Set<String>, dismissedNight: String?) -> String? {
    guard libraryLoaded, let night = newYearsEveToAskAbout(now: now, calendar: calendar),
          !loggedNightDates.contains(night), dismissedNight != night else { return nil }
    return night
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

// MARK: - New Year's Eve onboarding

/// A first run on New Year's Eve or New Year's Day leads with that night: the welcome names it and
/// its first step logs it (dated Dec 31, named "New Year's Eve", as the Jan 1 prompt does), then
/// the usual Add past nights and permission steps follow. Every other day, onboarding is as it was.
public enum NewYearsEveOnboarding {
    public static let overline = "NEW YEAR'S EVE"
    public static let headline = "Start with New Year's Eve"
    public static let subhead = "Big night or a quiet one, it's a story. Log it, then rank the nights that come after."
    /// The first step, in the onboarding's arrow style ("Log last night →").
    public static let primaryAction = "Log your New Year's Eve →"

    /// The New Year's Eve ("yyyy-12-31") a first run at `now` leads with: tonight on December 31,
    /// last night all of January 1, on the clock in `calendar`'s time zone. Nil on every other
    /// day, and nil when that night is already in `loggedNightDates` (an account that had Lore on
    /// another phone), so onboarding stays as it is. Always the Gregorian date, as nights are stored.
    public static func night(now: Date, calendar: Calendar, loggedNightDates: Set<String> = []) -> String? {
        let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month, .day], from: now)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        let night: String
        switch (month, day) {
        case (12, 31): night = String(format: "%04d-12-31", year)
        case (1, 1): night = String(format: "%04d-12-31", year - 1)
        default: return nil
        }
        return loggedNightDates.contains(night) ? nil : night
    }

    /// Whether first run ends on logging `night`, which opens by itself. Not once it's logged, and
    /// not on December 31 before 6 PM, when there's no night to log yet.
    public static func opensLog(_ night: String, now: Date, calendar: Calendar,
                                loggedNightDates: Set<String>) -> Bool {
        guard !loggedNightDates.contains(night) else { return false }
        let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.month, .hour], from: now)
        return parts.month != 12 || (parts.hour ?? 0) >= 18
    }
}
