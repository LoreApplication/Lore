import Foundation

// MARK: - Sign-up ends on one night
//
// Mockup: simpler-start (Noah, Dec 30 2026), behind `LaunchFlags.simpleSignUp`. Name and account, your
// photos, the one best night, how it was, its card, then the feed with it on top. With no photo night it
// asks about last night: yes adds one place, no goes to finding friends. Contacts, location and
// notifications are asked for when they're first useful. Everything here is pure; the views are
// `SimpleStartView` in the app.

public enum SimpleStart {
    /// The pages after the account is made.
    public enum Page: String, Equatable, Sendable {
        /// "Start with a night you've had".
        case photos
        /// "Want to add this one?"
        case found
        /// "Did you go out last night?"
        case last
        /// "Where did you go?"
        case place
        /// "How was the night?"
        case rank
        /// The night, saved.
        case card
        /// Finding people, from contacts.
        case friends
        /// The feed.
        case done
    }

    public enum Event: Equatable, Sendable {
        /// iOS said yes to photos: Lore looks for a night.
        case looks
        /// Not now, or a no to photos.
        case noPhotos
        /// Nothing found, or the last one offered was passed on. `askedLastNight`: one of those was last
        /// night, so asking whether they went out would ask twice.
        case noNight(askedLastNight: Bool)
        case add
        case wentOut(Bool)
        case ranked
        case back
        case finish
    }

    /// How many nights are offered, one at a time, before it asks about last night.
    public static let offers = 3
    /// The dots: your name, your photos, one night.
    public static let steps = 3

    /// The page after `page` when `event` happens there. Anything that doesn't belong to it changes nothing.
    public static func next(after page: Page, _ event: Event) -> Page {
        switch (page, event) {
        case (.photos, .looks): return .found
        case (.photos, .noPhotos): return .last
        case (.photos, .noNight(let asked)), (.found, .noNight(let asked)): return asked ? .friends : .last
        case (.found, .add), (.place, .add): return .rank
        case (.last, .wentOut(let yes)): return yes ? .place : .friends
        case (.place, .back): return .last
        case (.rank, .ranked): return .card
        case (.card, .finish), (.friends, .finish): return .done
        default: return page
        }
    }

    /// Where someone goes on after Lore was closed partway. `saved`: this sign-up's page. `oldStage`: the
    /// step of the one before it ("style", "nights", "follow" or "permissions"), for an account that was
    /// halfway through it when Lore updated: past the photos there, only finding people is left.
    /// What was typed or found isn't kept, so those pages start again. A saved night is the end of it.
    public static func start(saved: String?, oldStage: String?) -> Page {
        if let page = saved.flatMap(Page.init(rawValue:)) {
            switch page {
            case .photos, .found, .rank: return .photos
            case .last, .place: return .last
            case .friends: return .friends
            case .card, .done: return .done
            }
        }
        return oldStage == "follow" || oldStage == "permissions" ? .friends : .photos
    }

    /// The night "Did you go out last night?" is about: the last one that's over. At 1 AM tonight still
    /// isn't, so it's the one before.
    public static func lastNight(now: Date, calendar: Calendar) -> String {
        let tonight = currentNightDate(now: now, calendar: calendar)
        let gregorian = storedDayCalendar(timeZone: calendar.timeZone)
        guard let day = storedDayDate(tonight, timeZone: calendar.timeZone),
              let before = gregorian.date(byAdding: .day, value: -1, to: day) else {
            return yesterdayNightDate(now: now, calendar: calendar)
        }
        return storedDayString(before, timeZone: calendar.timeZone)
    }

    /// The best nights first (Noah, Dec 30 2026): most places, then most photos, then most recent.
    public static func bestFirst(_ nights: [SuggestedNight]) -> [SuggestedNight] {
        func photos(_ night: SuggestedNight) -> Int { night.stops.reduce(0) { $0 + $1.photoCount } }
        return nights.sorted { a, b in
            if a.stops.count != b.stops.count { return a.stops.count > b.stops.count }
            let (inA, inB) = (photos(a), photos(b))
            return inA != inB ? inA > inB : a.date > b.date
        }
    }

    /// Up to three photos for the night's card: one from each stop first, then whatever else there is.
    public static func cardPhotos(_ stops: [[String]], limit: Int = 3) -> [String] {
        var picked: [String] = []
        for id in stops.compactMap(\.first) + stops.flatMap({ $0.dropFirst() })
        where picked.count < limit && !picked.contains(id) { picked.append(id) }
        return picked
    }
}

/// When Lore asks to send notifications: the first time it's opened on a night out, once per account.
/// The hours are the morning reminder's own (`lastNightReminderDate`), which is what the ask is for.
public enum NightOutAsk {
    public static func asks(notAsked: Bool, askedBefore: Bool, now: Date, calendar: Calendar) -> Bool {
        notAsked && !askedBefore && lastNightReminderDate(now: now, calendar: calendar) != nil
    }
}

public enum SimpleStartCopy {
    // Name and account
    public static let email = "Use email instead"
    public static let logIn = "Log in"
    /// Markdown, for its links. The Terms say there's no tolerance for objectionable content.
    public static let terms = "By continuing you agree to the [Terms](https://loreapplication.github.io/Lore/terms.html) and [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html)."

    // Your photos
    public static let photosTitle = "Start with a night you've had"
    /// Strictly true: the look runs on the phone, and only a spot goes out, to Apple Maps, to name it.
    public static let photosLine = "Lore looks at when and where your photos were taken. They stay on your phone unless you add them. " + noIsFine
    /// On both pages before one of iOS's prompts, in place of a way past it.
    public static let noIsFine = "Saying no is fine."
    /// Right before iOS's prompt, so it says Continue (docs/emotion-guardrails.md).
    public static let photosAction = "Continue"
    public static let notNow = "Not now"
    public static let looking = "Looking for a night…"

    // One night
    public static let foundTitle = "Want to add this one?"
    public static let add = "Add a night"
    public static let pass = "Not this one"
    public static let change = "Change"
    /// "People you approve" only once the server says so.
    public static func whoSees(_ rule: FollowRule) -> String {
        switch rule {
        case .anyone: return "People who follow you will see it."
        case .approved: return "Only people you approve will see it."
        }
    }
    public static let placesFailed = "Couldn't look up where you were. Check your connection and try again."
    /// "sat, dec 19".
    public static func day(_ date: String) -> String {
        formatDateLabelWeekday(date, locale: Locale(identifier: "en_US")).lowercased()
    }

    // No photo night
    public static let lastTitle = "Did you go out last night?"
    public static let yes = "Yes"
    public static let no = "No"
    public static let placeTitle = "Where did you go?"
    public static let anywhereElse = "Anywhere else?"

    // How it was
    public static let rankTitle = "How was the night?"
    public static let rankHint = "one tap"
    public static let saving = "Saving…"
    public static let notSaved = "Couldn't save it yet. Check your connection and try again."
    public static func saved(_ date: String) -> String { "saved · \(day(date))" }
    public static let done = "Done"

    // Friends
    public static let friendsAction = "Continue"
    public static let openLore = "Open Lore"
    public static let nobodyTitle = "None of your contacts are on Lore yet"
    public static let nobodyLine = "Invite someone you go out with."
    public static let invite = "Invite friends"
}
