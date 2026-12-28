import Foundation

// MARK: - First steps: the guide on the feed, and the unlit pieces
//
// A new account has three empty spots: a first night (Feed), a first person (People) and a first
// place (Explore). The night and the person look unlit until they're filled, then light and never go
// dark again; the place only ends the guide's plan question.
// The guide is one card on the feed that asks about one thing at a time and moves on with the
// answer. Both read the same record here, so they always agree on what comes next.
//
// No checklist, counts or progress (Noah, Dec 22 2026). The views are in `FirstStepsViews`.

/// An empty spot that lights up once.
public enum FirstPiece: String, CaseIterable, Codable, Sendable {
    case night, person, place
}

/// What the phone knows about the account now.
public struct FirstStepsFacts: Equatable, Sendable {
    /// The nights logged, "yyyy-MM-dd" (`nightOfDate`).
    public var loggedNights: Set<String>
    /// How many nights are logged (two can share a date).
    public var nightCount: Int
    /// Follows someone, or named someone on a night. Nil while that isn't known.
    public var hasPerson: Bool?
    /// Has saved a place. Nil while that isn't known.
    public var hasPlace: Bool?
    /// First run's photo scan left nights that still need a take (`FoundNights`).
    public var hasFoundNights: Bool
    /// The night a morning prompt last asked about (the draft, "Were you out?", New Year's Eve).
    public var askedNight: String?
    /// Who sign-up was told they went out with last weekend, until that night is built.
    public var weekendPicks: WeekendPicks?

    public init(loggedNights: Set<String> = [], nightCount: Int = 0, hasPerson: Bool? = nil,
                hasPlace: Bool? = nil, hasFoundNights: Bool = false, askedNight: String? = nil,
                weekendPicks: WeekendPicks? = nil) {
        self.loggedNights = loggedNights
        self.nightCount = nightCount
        self.hasPerson = hasPerson
        self.hasPlace = hasPlace
        self.hasFoundNights = hasFoundNights
        self.askedNight = askedNight
        self.weekendPicks = weekendPicks
    }

    public func has(_ piece: FirstPiece) -> Bool? {
        switch piece {
        case .night: return nightCount > 0
        case .person: return hasPerson
        case .place: return hasPlace
        }
    }
}

/// When the plan the guide offers would be for.
public enum GuidePlanTime: Equatable, Sendable {
    case tonight, weekend, nextWeekend
}

/// The one thing the guide asks now.
public enum GuideQuestion: Equatable, Sendable {
    /// The night to build with the people sign-up was told about: "Sam and Ava", and the weekend's
    /// nights not logged yet.
    case build(with: String, nights: [String])
    /// Nights the photo scan found, waiting for a take.
    case foundNights
    /// Last night, "yyyy-MM-dd".
    case lastNight(String)
    /// Last weekend's nights, Friday first.
    case weekend([String])
    case plan(GuidePlanTime)
    case people

    /// The empty spot this fills: the one that breathes while the guide asks.
    public var piece: FirstPiece {
        switch self {
        case .build, .foundNights, .lastNight, .weekend: return .night
        case .plan: return .place
        case .people: return .person
        }
    }

    /// The nights it asks about.
    public var nights: [String] {
        switch self {
        case .lastNight(let night): return [night]
        case .weekend(let nights): return nights
        case .build(_, let nights): return nights
        case .foundNights, .plan, .people: return []
        }
    }

    /// The night a yes opens the log on: the weekend's Saturday, a tap away from the others there.
    public var nightToLog: String? {
        if case .build(_, let open) = self { return WeekendPicks.nightToBuild(open, photos: [:]) }
        return nights.count == 3 ? nights[1] : nights.first
    }

    /// What an answer is remembered under. Last night and the weekend are one question.
    var key: String {
        switch self {
        case .build: return "build"
        case .foundNights: return "found"
        case .lastNight, .weekend: return "out"
        case .plan: return "plan"
        case .people: return "people"
        }
    }
}

/// What's kept on the phone per account: which pieces are lit, what was answered and when.
public struct FirstStepsRecord: Codable, Equatable, Sendable {
    /// The day this account first had the guide.
    public private(set) var startedOn: String?
    public private(set) var lit: Set<FirstPiece> = []
    /// Known to have been empty once, so filling it is worth a glow.
    private var seenUnlit: Set<FirstPiece> = []
    /// Question key to the day it was last answered.
    private var answered: [String: String] = [:]
    /// Nights already asked about, oldest first.
    private var askedNights: [String] = []
    /// Up and running: the guide and the unlit pieces are gone for good.
    public private(set) var retired = false

    public init() {}

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.firstSteps.\(id.lowercased())"
    }

    /// Takes in what's known now. Returns the pieces that just lit; one that was already filled
    /// when Lore first looked (an older account, a new phone) lights without a word.
    public mutating func update(_ facts: FirstStepsFacts, now: Date, calendar: Calendar) -> Set<FirstPiece> {
        guard !retired else { return [] }
        let today = morningPromptDay(now: now, calendar: calendar)
        if startedOn == nil { startedOn = today }
        var fresh: Set<FirstPiece> = []
        for piece in FirstPiece.allCases {
            guard let filled = facts.has(piece) else { continue }
            if filled {
                if lit.insert(piece).inserted, seenUnlit.contains(piece) { fresh.insert(piece) }
            } else if !lit.contains(piece) {
                seenUnlit.insert(piece)
            }
        }
        if FirstSteps.isUpAndRunning(nightCount: facts.nightCount, hasPerson: lit.contains(.person),
                                     startedOn: startedOn, today: today) {
            retired = true
        }
        return fresh
    }

    /// Still empty, and drawn unlit.
    public func isUnlit(_ piece: FirstPiece) -> Bool {
        !retired && seenUnlit.contains(piece) && !lit.contains(piece)
    }

    /// Yes or no, it isn't asked again today.
    public mutating func answer(_ question: GuideQuestion, now: Date, calendar: Calendar) {
        answered[question.key] = morningPromptDay(now: now, calendar: calendar)
        for night in question.nights where !askedNights.contains(night) { askedNights.append(night) }
        askedNights = Array(askedNights.suffix(FirstSteps.askedNightsKept))
    }

    func hasAsked(_ night: String) -> Bool { askedNights.contains(night) }

    /// "Did you go out…" was answered that day.
    func wasAskedAboutGoingOut(on day: String) -> Bool { answered["out"] == day }

    /// Answered recently enough to leave alone. Going out is a new question every day; the others
    /// wait a few days.
    func isResting(_ question: GuideQuestion, today: String) -> Bool {
        guard let day = answered[question.key] else { return false }
        if day == today { return true }
        if question.key == "out" { return false }
        return FirstSteps.days(from: day, to: today).map { $0 < FirstSteps.restDays } ?? false
    }
}

/// The one rule behind the guide and the unlit pieces.
public enum FirstSteps {
    /// Three nights is when a ranking starts to say something.
    public static let nightsToRetire = 3
    /// Nobody is guided for longer than a month.
    public static let daysToRetire = 30
    /// A plan, people or the found nights turned down aren't offered again for this many days.
    public static let restDays = 3
    static let askedNightsKept = 21

    /// Up and running: a few nights and someone to share them with. Or a month has gone by, so
    /// someone who likes Lore on their own isn't asked forever.
    public static func isUpAndRunning(nightCount: Int, hasPerson: Bool, startedOn: String?, today: String) -> Bool {
        if nightCount >= nightsToRetire && hasPerson { return true }
        return startedOn.flatMap { days(from: $0, to: today) }.map { $0 >= daysToRetire } ?? false
    }

    static func days(from: String, to: String) -> Int? {
        let utc = TimeZone(identifier: "UTC") ?? .current
        guard let a = storedDayDate(from, timeZone: utc), let b = storedDayDate(to, timeZone: utc) else { return nil }
        return storedDayCalendar(timeZone: utc).dateComponents([.day], from: a, to: b).day
    }

    /// What the guide asks now, or nil when there's nothing useful to say.
    ///
    /// The weekend sign-up was told about comes first: you just said who was there. Then the photo
    /// scan's nights until one night is logged, since first run just found them. Then going out, then who with, then a plan: the order a night happens in.
    public static func question(_ record: FirstStepsRecord, facts: FirstStepsFacts, now: Date,
                                calendar: Calendar) -> GuideQuestion? {
        guard !record.retired else { return nil }
        var asks: [GuideQuestion] = []
        let hasNight = record.lit.contains(.night)
        if let picks = facts.weekendPicks, picks.isCurrent(now: now, calendar: calendar) {
            let open = picks.openNights(logged: facts.loggedNights)
            if !open.isEmpty { asks.append(.build(with: picks.firstNames, nights: open)) }
        }
        if facts.hasFoundNights && !hasNight { asks.append(.foundNights) }
        if let out = outQuestion(record, facts: facts, now: now, calendar: calendar) { asks.append(out) }
        if facts.hasFoundNights && hasNight { asks.append(.foundNights) }
        if facts.hasPerson == false && !record.lit.contains(.person) { asks.append(.people) }
        if !record.lit.contains(.place), let time = planTime(now: now, calendar: calendar) { asks.append(.plan(time)) }
        let today = morningPromptDay(now: now, calendar: calendar)
        return asks.first { !record.isResting($0, today: today) }
    }

    /// The unlit piece that breathes: the guide's own while it's asking, else the first one still
    /// unlit. Nil when the guide asks about something already lit, so the two never disagree.
    public static func breathing(_ record: FirstStepsRecord, asking question: GuideQuestion?) -> FirstPiece? {
        if let question { return record.isUnlit(question.piece) ? question.piece : nil }
        return FirstPiece.allCases.first { record.isUnlit($0) }
    }

    /// Monday to Wednesday, last weekend, until midnight. Thursday to Sunday, last night, at the
    /// hours any morning prompt may ask (`isMorningPromptTime`). Never a night that's logged or
    /// was asked about already, by the guide or by a morning prompt.
    static func outQuestion(_ record: FirstStepsRecord, facts: FirstStepsFacts, now: Date,
                            calendar: Calendar) -> GuideQuestion? {
        guard calendar.component(.hour, from: now) >= morningPromptStartHour else { return nil }
        let gregorian = storedDayCalendar(timeZone: calendar.timeZone)
        let weekday = gregorian.component(.weekday, from: now)
        func isDone(_ night: String) -> Bool {
            facts.loggedNights.contains(night) || facts.askedNight == night || record.hasAsked(night)
        }
        if (2...4).contains(weekday) {
            let nights = [weekday + 1, weekday, weekday - 1].compactMap { back in
                gregorian.date(byAdding: .day, value: -back, to: now)
                    .map { WeekRhythm.format("yyyy-MM-dd", $0, calendar) }
            }
            return nights.contains(where: isDone) ? nil : .weekend(nights)
        }
        guard isMorningPromptTime(now: now, calendar: calendar) else { return nil }
        let night = yesterdayNightDate(now: now, calendar: calendar)
        return isDone(night) ? nil : .lastNight(night)
    }

    /// Nil from midnight to 7 AM: the night is still going.
    static func planTime(now: Date, calendar: Calendar) -> GuidePlanTime? {
        guard calendar.component(.hour, from: now) >= morningPromptStartHour else { return nil }
        let day = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.month, .day, .weekday], from: now)
        if day.month == 12, day.day == 31 { return .tonight }
        switch day.weekday ?? 0 {
        case 6, 7: return .tonight
        case 1: return .nextWeekend
        default: return .weekend
        }
    }
}

// MARK: - One card at a time

/// The cards that ask for something at the top of the feed, most pressing first. Only the first
/// one that's waiting shows.
public enum FeedTopCard: CaseIterable, Sendable {
    /// January 1's "Log your New Year's Eve".
    case newYears
    /// "Is this the Theo from your other 2 nights?"
    case joined
    /// "Were you out?" and the friends-went-out card.
    case lastNight
    /// "Out last night?", or the invitation to log a first night (`LogNightCard`).
    case logNight
    case guide

    public static func pick(_ waiting: Set<FeedTopCard>) -> FeedTopCard? {
        allCases.first { waiting.contains($0) }
    }
}

// MARK: - Words

public enum FirstStepsCopy {
    public static func title(_ question: GuideQuestion) -> String {
        switch question {
        case .build(let names, _): return "Build your night with \(names)"
        case .foundNights: return "Your photos found some nights. Want to rank one?"
        case .lastNight: return "Did you go out last night?"
        case .weekend: return "Did you go out over the weekend?"
        case .plan(.tonight): return "Want an idea for tonight?"
        case .plan(.weekend): return "Want to plan something for the weekend?"
        case .plan(.nextWeekend): return "Want to plan something for next weekend?"
        case .people: return "Who do you go out with?"
        }
    }

    /// A line under the question, where it helps to know what happens next.
    public static func detail(_ question: GuideQuestion) -> String? {
        guard case .build = question else { return nil }
        return "Add where you went last weekend, then check who was there."
    }

    public static func yes(_ question: GuideQuestion) -> String {
        switch question {
        case .build: return "Build it"
        case .foundNights, .plan: return "Show me"
        case .lastNight, .weekend: return "Yes"
        case .people: return "Find friends"
        }
    }

    public static func no(_ question: GuideQuestion) -> String {
        switch question {
        case .lastNight, .weekend: return "No"
        case .build, .foundNights, .plan, .people: return "Not now"
        }
    }

    /// The short line back after a yes, while what they asked for opens.
    public static func replyToYes(_ question: GuideQuestion) -> String {
        switch question {
        case .foundNights: return "Start with a good one."
        case .build, .lastNight, .weekend: return "Let's get it down."
        case .plan: return "Save anything you like the look of."
        case .people: return "Let's see who's here."
        }
    }

    /// The short line back after a no, over the next question.
    public static func replyToNo(_ question: GuideQuestion) -> String {
        switch question {
        case .build: return "No rush."
        case .foundNights: return "They'll keep."
        case .lastNight, .weekend: return "Fair enough."
        case .plan: return "No rush."
        case .people: return "All good."
        }
    }

    /// The last line, when a no leaves nothing else to ask.
    public static let closing = "All good. It's here when you want it."

    public static func faces(_ count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "A familiar face is already on Lore."
        default: return "Some familiar faces are already on Lore."
        }
    }

    // The unlit pieces.
    public static let nightTitle = "Your first night goes here"
    public static let nightDetail = "Add one from your photos"
    /// Photos are off for Lore, so it opens the log.
    public static let nightDetailWithoutPhotos = "Add one from memory"
    public static let nightLit = "Your first night's in."
    /// Over the stars: what goes there, and the one button. Your first night comes first, with who
    /// was there (Noah, Dec 23 2026); then, with nobody yet, finding friends.
    public static func person(hasNight: Bool, hasSomeone: Bool) -> (line: String, action: String) {
        findsFriends(hasNight: hasNight, hasSomeone: hasSomeone)
            ? ("The people you go out with show up here.", yes(.people))
            : ("Log a night and add who was there.", EmptyStateAction.logNight.buttonTitle)
    }

    /// Whether that button finds friends. If not, it logs a night, and a star finds friends.
    public static func findsFriends(hasNight: Bool, hasSomeone: Bool) -> Bool { hasNight && !hasSomeone }
}
