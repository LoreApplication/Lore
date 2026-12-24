import Foundation

// MARK: - "This is Riley's lore. What's yours?"
//
// The first time someone new opens You, the page is already full: a made-up person's six months of
// nights. It lets go a few pieces at a time and leaves their own page (Noah, Dec 23 2026). The feed
// does the same once, shorter, if there's nothing in it. No steps, tips or buttons of its own: what
// comes next is the page's own button.
//
// This file: when it plays, what is on screen when, and everything in it. It's all made up here,
// never read from or sent to the server. The views are in `LoreIntroViews`, what's kept on the
// phone in `LoreIntroStore`.

/// The two pages that open full once.
public enum LoreIntroPlace: String, CaseIterable, Sendable {
    case you, feed
}

/// What You settles into.
public enum YouIntroEnding: Equatable, Sendable {
    /// No nights yet: the stars on People, and "Log a night".
    case empty
    /// The nights they already added.
    case nights

    public init(nightCount: Int) { self = nightCount > 0 ? .nights : .empty }

    /// The tab their own page is on when it shows.
    public var tab: ProfileV2Tab { self == .nights ? .nights : .people }
}

/// What's still on the full You page, from everything down to five empty stars.
public enum YouIntroStage: Equatable, Sendable {
    case full
    /// The #1 is gone, and Lately has moved up.
    case lately
    /// Lately is gone: the top nights and the calendar.
    case ranked
    /// The nights are gone. This many of the five faces are left; the rest are stars.
    case faces(Int)

    public var showsTop: Bool { self == .full }
    public var showsLately: Bool { self == .full || self == .lately }
    public var facesLeft: Int? {
        if case .faces(let left) = self { return left }
        return nil
    }
}

/// The feed's: two nights, then one.
public enum FeedIntroStage: Int, Equatable, Sendable {
    case one = 1, two
}

/// A stage and how long it stays.
public struct LoreIntroStep<Stage: Equatable & Sendable>: Equatable, Sendable {
    public let stage: Stage
    public let seconds: Double

    public init(_ stage: Stage, _ seconds: Double) {
        self.stage = stage
        self.seconds = seconds
    }
}

public enum LoreIntro {
    /// Someone with this many nights knows what a full page looks like.
    public static let nightsToSkip = FirstSteps.nightsToRetire
    /// How long a card takes to go, how long a face takes to turn into a star, and the last fade
    /// into the real page. All slow and soft.
    public static let cardFade = 1.0
    public static let faceFade = 0.6
    public static let settle = 0.7

    /// You, left alone: about 7.5 seconds, or 7 into nights of their own (those have no faces to
    /// turn into stars). Reduce Motion: the full page, then one fade.
    public static func you(_ ending: YouIntroEnding, reduceMotion: Bool) -> [LoreIntroStep<YouIntroStage>] {
        if reduceMotion { return [.init(.full, 3)] }
        switch ending {
        case .nights:
            return [.init(.full, 3.2), .init(.lately, 1.5), .init(.ranked, 1.5)]
        case .empty:
            return [.init(.full, 2.4), .init(.lately, 1.1), .init(.ranked, 1.1), .init(.faces(5), 0.9),
                    .init(.faces(4), 0.22), .init(.faces(3), 0.22), .init(.faces(2), 0.22),
                    .init(.faces(1), 0.22), .init(.faces(0), 0.5)]
        }
    }

    /// The feed, left alone: about 3 seconds.
    public static func feed(reduceMotion: Bool) -> [LoreIntroStep<FeedIntroStage>] {
        reduceMotion ? [.init(.two, 2.2)] : [.init(.two, 1.7), .init(.one, 0.6)]
    }

    /// Where the pages still to play are kept, per account. Nothing there: nothing plays.
    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.fullPages.\(id.lowercased())"
    }
}

// MARK: - Whose page it is

/// The made-up person on the full page.
public struct LoreIntroPerson: Equatable, Sendable {
    public let name: String
    public let username: String

    public var firstName: String { name.components(separatedBy: " ").first ?? name }
    public var initial: String { String(name.prefix(1)) }

    public static let riley = LoreIntroPerson(name: "Riley Park", username: "rileypark")
    static let maya = LoreIntroPerson(name: "Maya Chen", username: "mayachen")

    /// Riley, unless that's the new person's own name.
    public static func pick(ownName: String) -> LoreIntroPerson {
        let own = ownName.trimmingCharacters(in: .whitespaces).lowercased().components(separatedBy: " ").first
        return own == riley.firstName.lowercased() ? maya : riley
    }
}

public enum LoreIntroCopy {
    public static func theirs(_ person: LoreIntroPerson) -> String { "This is \(person.firstName)'s lore." }
    public static let yours = "What's yours?"
    public static func feed(_ person: LoreIntroPerson) -> String { "This is \(person.firstName)'s feed." }

    /// VoiceOver hears one sentence, and goes straight to the real page.
    public static func spoken(_ place: LoreIntroPlace) -> String {
        switch place {
        case .you: return "Your people, your photos and your top nights fill this page as you log."
        case .feed: return "Nights from you and your friends show up here."
        }
    }
}

// MARK: - What's on it

/// One made-up night.
public struct LoreIntroNight: Equatable, Identifiable, Sendable {
    public struct Stop: Equatable, Sendable {
        public let name: String
        public let minutes: Int
    }

    public let id: String
    public let title: String
    /// Whose it is, on the feed. Empty on the full profile.
    public let who: String
    /// "Sam and Jess".
    public let person: String
    /// Stored "yyyy-MM-dd".
    public let day: String
    public let stops: [Stop]
    /// Which of the eight pictures (`intro-1` to `intro-8`), cover first.
    public let photos: [Int]
    /// "9.7".
    public let score: String
}

/// Everything on the full pages, dated from today so it always looks recent. Real New York places,
/// as in `FirstRunExamples`.
public struct LoreIntroExamples: Equatable, Sendable {
    public static let photoCount = 8
    public static let nightTotal = 24
    public static let weeksInARow = 5
    /// The five around them on People: the same number as the empty stars.
    public static let people = ["Sam", "Jess", "Theo", "Nia", "Kemi"]
    public static let area = "West Village"

    public let top: LoreIntroNight
    public let lately: [LoreIntroNight]
    public let second: LoreIntroNight
    public let feed: [LoreIntroNight]
    /// The calendar's days, newest first.
    public let calendarDays: [String]

    public init(now: Date = Date(), timeZone: TimeZone = .current) {
        let calendar = storedDayCalendar(timeZone: timeZone)
        // The last Saturday before today.
        let weekday = calendar.component(.weekday, from: now) % 7
        let sinceSaturday = weekday == 0 ? 7 : weekday
        func day(_ before: Int) -> String {
            let date = calendar.date(byAdding: .day, value: -(sinceSaturday + before), to: now) ?? now
            return storedDayString(date, timeZone: timeZone)
        }
        func night(_ n: Int, _ title: String, who: String = "", with person: String, on day: String,
                   _ stops: [(String, Int)], photos: [Int], score: String) -> LoreIntroNight {
            LoreIntroNight(id: "lore-intro-\(n)", title: title, who: who, person: person, day: day,
                           stops: stops.map { .init(name: $0.0, minutes: $0.1) }, photos: photos, score: score)
        }
        // The holiday crawl was in December, whatever month it is now.
        let year = calendar.component(.year, from: now)
        let thisYears = String(format: "%04d-12-12", year)
        let crawl = thisYears < storedDayString(now, timeZone: timeZone) ? thisYears : String(format: "%04d-12-12", year - 1)

        top = night(1, "WV Holiday Bar Crawl", with: "Sam and Jess", on: crawl,
                    [("Dante", 20 * 60), ("Bar Pisellino", 21 * 60 + 30), ("Employees Only", 23 * 60)],
                    photos: [1, 2], score: "9.8")
        lately = [
            night(2, "Late set at Smalls", with: "Theo", on: day(0), [("Dante", 20 * 60), ("Smalls", 22 * 60)],
                  photos: [3], score: "9.1"),
            night(3, "One drink at Bar Pisellino", with: "Nia", on: day(8),
                  [("Bar Pisellino", 19 * 60), ("Employees Only", 22 * 60)], photos: [4], score: "8.4"),
            night(4, "Dante, then Dante again", with: "Kemi", on: day(15), [("Dante", 19 * 60)], photos: [5], score: "8.2"),
        ]
        second = night(5, "Theo's birthday", with: "Theo and Jess", on: day(35),
                       [("Employees Only", 21 * 60), ("Smalls", 23 * 60 + 30)], photos: [6, 7], score: "9.6")
        feed = [
            night(6, "Last call at Employees Only", who: "Sam", with: "Jess", on: day(0),
                  [("Dante", 20 * 60), ("Employees Only", 23 * 60)], photos: [8, 2], score: "9.3"),
            night(7, "Jazz at Smalls", who: "Nia", with: "Theo", on: day(1),
                  [("Bar Pisellino", 19 * 60 + 30), ("Smalls", 21 * 60)], photos: [3, 6], score: "8.9"),
        ]
        let more = [1, 7, 21, 22, 28].map(day)
        calendarDays = Set([crawl, second.day] + lately.map(\.day) + more).sorted(by: >)
    }

    /// Every made-up night.
    public var nights: [LoreIntroNight] { [top] + lately + [second] + feed }
}
