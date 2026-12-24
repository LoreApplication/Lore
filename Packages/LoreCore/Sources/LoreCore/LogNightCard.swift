import Foundation

/// The feed's one card for a night that isn't logged yet (Noah, Dec 24 2026: "+" goes straight to the
/// log, and the feed is what asks). It sits in `FeedTopCard`, so it never shows with another card that
/// asks for something.
public enum LogNightCard: Equatable, Sendable {
    /// "Out last night?", with the night ("yyyy-MM-dd").
    case lastNight(String)
    /// No night yet: an invitation to log a first one, at any hour.
    case firstNight

    /// The card to show now, or nil.
    ///
    /// Last night, from 7 AM to 5 PM (`NightDraftRules.lastNightToLog`), unless it's logged or
    /// `skipped`: closed here, "Not a night out", or a friend already built it with you on it. New
    /// Year's Eve has its own card, and closing that one is an answer too. Without your nights
    /// (`libraryLoaded`), one you've logged would look unlogged.
    ///
    /// The invitation rests a few days once it's closed (`invitationClosedOn`, a `morningPromptDay`).
    public static func card(now: Date, calendar: Calendar, libraryLoaded: Bool, nightCount: Int,
                            loggedNightDates: Set<String>, skipped: Set<String>,
                            invitationClosedOn: String?) -> LogNightCard? {
        guard libraryLoaded else { return nil }
        if nightCount == 0 {
            let today = morningPromptDay(now: now, calendar: calendar)
            let since = invitationClosedOn.flatMap { FirstSteps.days(from: $0, to: today) }
            return since.map { $0 < FirstSteps.restDays } ?? false ? nil : .firstNight
        }
        guard let night = NightDraftRules.lastNightToLog(now: now, calendar: calendar,
                                                         loggedNightDates: loggedNightDates),
              !skipped.contains(night), !isNewYearsEve(night) else { return nil }
        return .lastNight(night)
    }

    /// Whether the guide leaves this to it. Not while the guide asks about a night itself, once it has
    /// asked about this one, or while the first night's outline is on the feed (`outlineShown`): each
    /// says the same thing.
    public func shows(besideGuide question: GuideQuestion?, record: FirstStepsRecord, outlineShown: Bool,
                      now: Date, calendar: Calendar) -> Bool {
        if question?.piece == .night { return false }
        switch self {
        case .lastNight(let night):
            return !record.hasAsked(night)
        case .firstNight:
            return !outlineShown && !record.wasAskedAboutGoingOut(on: morningPromptDay(now: now, calendar: calendar))
        }
    }

    public var title: String {
        switch self {
        case .lastNight: return "Out last night?"
        case .firstNight: return "Been out lately?"
        }
    }

    public var detail: String? {
        switch self {
        case .lastNight: return nil
        case .firstNight: return "Your first night starts your rankings."
        }
    }

    public var action: String {
        switch self {
        case .lastNight: return "Log it"
        case .firstNight: return "Log a night"
        }
    }

    /// The X, for VoiceOver.
    public var closeLabel: String {
        switch self {
        case .lastNight: return "Not last night"
        case .firstNight: return "Not now"
        }
    }
}
