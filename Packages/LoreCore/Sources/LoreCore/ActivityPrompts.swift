import Foundation

// Rows on Activity that Lore works out from what you can already see (Noah, Dec 23 2026): a close
// friend added a night, and were you there? A friend's take on your night; a year ago tonight;
// someone moved closer on your people web; friends went somewhere you saved; a night of yours with
// nobody on it. They sit in the inbox's own Today / This week / Earlier, beside its other rows.
// Here: which of them show, where, and their words.
//
// Guardrails (docs/emotion-guardrails.md, Activity): never a push, and never the bell's dot.
// Private nights and private places are left out before they get here. One row per thing, an
// answer is remembered, and a quiet week shows nothing. Names, not counts. "Went to" is only ever
// said of nights friends posted: Lore has no crowd data, so nothing here says a place is busy.

// MARK: - What they are built from

/// Someone from your people, or someone you follow.
public struct PromptPerson: Equatable, Sendable, Identifiable {
    /// The account id, lowercased.
    public let id: String
    public let username: String
    public let name: String
    public let avatarURL: String?
    /// Nights together, as the people web counts them.
    public let nights: Int
    /// "yyyy-MM-dd" of the latest night together.
    public let lastDate: String?
    public let follows: Bool

    public init(id: String, username: String = "", name: String, avatarURL: String? = nil, nights: Int = 0,
                lastDate: String? = nil, follows: Bool = true) {
        self.id = id.lowercased()
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
        self.nights = max(0, nights)
        self.lastDate = lastDate.map { String($0.prefix(10)) }
        self.follows = follows
    }

    /// "Sam" for "Sam Okafor".
    public var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
}

/// A public place on a night, or one you saved. Someone's place never becomes one.
public struct PromptPlace: Equatable, Sendable {
    public let name: String
    public let latitude: Double?
    public let longitude: Double?
    /// Minutes since midnight.
    public let timeMinutes: Int?

    public init(name: String, latitude: Double? = nil, longitude: Double? = nil, timeMinutes: Int? = nil) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.timeMinutes = timeMinutes
    }
}

/// A night a friend posted, that you can already read.
public struct PromptFriendNight: Equatable, Sendable {
    public let id: String
    public let ownerId: String
    public let title: String
    /// "yyyy-MM-dd".
    public let date: String
    public let createdAt: Date
    public let places: [PromptPlace]
    /// The accounts tagged on it, lowercased.
    public let taggedIds: Set<String>

    public init(id: String, ownerId: String, title: String, date: String, createdAt: Date,
                places: [PromptPlace] = [], taggedIds: Set<String> = []) {
        self.id = id.lowercased()
        self.ownerId = ownerId.lowercased()
        self.title = title
        self.date = String(date.prefix(10))
        self.createdAt = createdAt
        self.places = places
        self.taggedIds = Set(taggedIds.map { $0.lowercased() })
    }
}

/// One of your own nights.
public struct PromptOwnNight: Equatable {
    /// As your library spells it: it opens the night.
    public let id: String
    public let title: String
    public let date: String
    public let loggedAt: Date?
    public let places: [PromptPlace]
    /// The accounts on it, lowercased.
    public let peopleIds: Set<String>
    /// Someone is on it: an account or a typed name.
    public let hasPeople: Bool
    /// Its tags have been asked for, so nobody on it means nobody.
    public let tagsKnown: Bool
    /// Your copy of a friend's night.
    public let isCopy: Bool
    public let bucket: Bucket?

    public init(id: String, title: String, date: String, loggedAt: Date? = nil, places: [PromptPlace] = [],
                peopleIds: Set<String> = [], hasPeople: Bool = false, tagsKnown: Bool = true,
                isCopy: Bool = false, bucket: Bucket? = nil) {
        self.id = id
        self.title = title
        self.date = String(date.prefix(10))
        self.loggedAt = loggedAt
        self.places = places
        self.peopleIds = Set(peopleIds.map { $0.lowercased() })
        self.hasPeople = hasPeople || !peopleIds.isEmpty
        self.tagsKnown = tagsKnown
        self.isCopy = isCopy
        self.bucket = bucket
    }
}

/// A friend's own copy of one of your nights: their take, next to yours.
public struct PromptTake: Equatable, Sendable {
    public let copyId: String
    /// Your night.
    public let nightId: String
    public let personId: String
    public let createdAt: Date

    public init(copyId: String, nightId: String, personId: String, createdAt: Date) {
        self.copyId = copyId.lowercased()
        self.nightId = nightId.lowercased()
        self.personId = personId.lowercased()
        self.createdAt = createdAt
    }
}

public struct ActivityPromptInput: Equatable {
    public var me: String
    public var people: [PromptPerson]
    /// Everyone with a night together, on Lore or not: how big your web is.
    public var webCount: Int
    public var friendNights: [PromptFriendNight]
    public var ownNights: [PromptOwnNight]
    public var takes: [PromptTake]
    public var savedPlaces: [PromptPlace]
    /// Friends' nights the server says you may ask to be added to. Empty until it can say.
    public var askable: Set<String>
    /// Friends' nights you already have your own copy of.
    public var copied: Set<String>
    /// Questions you've answered (`ActivityPrompt.id`).
    public var answered: Set<String>
    /// When a question was first on screen.
    public var firstShown: [String: Date]

    public init(me: String, people: [PromptPerson] = [], webCount: Int = 0, friendNights: [PromptFriendNight] = [],
                ownNights: [PromptOwnNight] = [], takes: [PromptTake] = [], savedPlaces: [PromptPlace] = [],
                askable: Set<String> = [], copied: Set<String> = [], answered: Set<String> = [],
                firstShown: [String: Date] = [:]) {
        self.me = me.lowercased()
        self.people = people
        self.webCount = webCount
        self.friendNights = friendNights
        self.ownNights = ownNights
        self.takes = takes
        self.savedPlaces = savedPlaces
        self.askable = Set(askable.map { $0.lowercased() })
        self.copied = Set(copied.map { $0.lowercased() })
        self.answered = answered
        self.firstShown = firstShown
    }
}

// MARK: - One row

public struct ActivityPrompt: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// "Sam added Dante. Were you there?": yes asks Sam.
        case wereYouThere
        /// "Sam added you to Dante": you're tagged, so your side of it is yours at once.
        case addYourSide
        /// A friend put their take next to yours.
        case take
        /// A close friend added a night, or a few.
        case added
        /// Your night a year ago tonight.
        case yearAgo
        /// Someone moved to a closer ring of your people web.
        case movedCloser
        /// A friend posted a night at a place you saved.
        case savedPlace
        /// A night of yours with nobody on it.
        case anyoneElse
    }

    public struct Night: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public let id: String
    public let kind: Kind
    /// Where it sits in the inbox.
    public let date: Date
    /// The first is the face on the row. Empty: it's about your own night.
    public let people: [PromptPerson]
    /// What a tap opens, newest first. More than one only for `.added`.
    public let nights: [Night]
    /// The row's words around its bold middle.
    public let lead: String
    public let title: String?
    public let tail: String

    public init(id: String, kind: Kind, date: Date, people: [PromptPerson] = [], nights: [Night] = [],
                lead: String, title: String? = nil, tail: String = "") {
        self.id = id
        self.kind = kind
        self.date = date
        self.people = people
        self.nights = nights
        self.lead = lead
        self.title = title
        self.tail = tail
    }

    public var text: String { lead + (title ?? "") + tail }

    /// Rows about your own nights come after people's, and carry no "2h": nothing just happened.
    public var isOwnNight: Bool { kind == .yearAgo || kind == .anyoneElse }
}

/// One row of the inbox: something that happened (`my_activity`), or one of these.
public enum ActivityEntry: Equatable, Identifiable {
    case row(ActivityRow)
    case prompt(ActivityPrompt)

    public var id: String {
        switch self {
        case .row(let r): return "row:" + r.id
        case .prompt(let p): return "prompt:" + p.id
        }
    }

    public var date: Date {
        switch self {
        case .row(let r): return r.createdAt
        case .prompt(let p): return p.date
        }
    }

    var comesLast: Bool {
        if case .prompt(let p) = self { return p.isOwnNight }
        return false
    }
}

// MARK: - Which ones show

public enum ActivityPrompts {
    // MARK: Config

    /// A friend's new night is news for this long.
    public static let addedDays = 7
    /// A friend's take on yours, and someone moving closer.
    public static let recentDays = 14
    /// "Anyone else?" waits this long after logging: the add flow has only just asked.
    public static let anyoneElseWait: TimeInterval = 12 * 3600
    /// And goes by itself this long after it was first on screen.
    public static let anyoneElseStays: TimeInterval = 24 * 3600
    /// The close circle is filled up to this many people.
    public static let closeFill = 5
    /// People you follow with no nights together count as close only while you follow this few.
    public static let fewFollows = 8
    /// Out together this often: worth asking even with no night of your own that date.
    public static let oftenTogether = 3
    /// Of these rows at once, so they never crowd out what people did with you.
    public static let maxShown = 6
    static let maxQuestions = 2
    static let maxTakes = 2
    static let maxAdded = 3
    static let maxNightsPerRow = 3

    // MARK: Who is close

    /// Your close circle, closest first: everyone you follow with 2 or more nights
    /// together. When that's fewer than `closeFill`, people with one night, then, for
    /// someone who follows only a few people (a new account with one friend), people you follow.
    public static func closeCircle(_ people: [PromptPerson]) -> [PromptPerson] {
        var seen = Set<String>()
        let followed = people.filter { $0.follows && seen.insert($0.id).inserted }.sorted { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            let la = a.lastDate ?? "", lb = b.lastDate ?? ""
            if la != lb { return la > lb }
            let na = a.name.lowercased(), nb = b.name.lowercased()
            return na != nb ? na < nb : a.id < b.id
        }
        let near = followed.filter { $0.nights >= 2 }
        guard near.count < closeFill else { return near }
        let once = followed.filter { $0.nights == 1 }
        let new = followed.count <= fewFollows ? followed.filter { $0.nights == 0 } : []
        return near + Array((once + new).prefix(closeFill - near.count))
    }

    // MARK: Were you there?

    /// Whether to ask. Your own night that date shares a place with theirs, or was close by at
    /// about the same time; or you're often out together and have no night of your own that date
    /// (one somewhere else says you weren't). Not when they're already on your night: you both know.
    public static func plausiblyThere(_ night: PromptFriendNight, own: [PromptOwnNight], nightsTogether: Int) -> Bool {
        let sameDate = own.filter { $0.date == night.date }
        guard !sameDate.contains(where: { $0.peopleIds.contains(night.ownerId) }) else { return false }
        if sameDate.isEmpty { return nightsTogether >= oftenTogether }
        return sameDate.contains { mine in
            mine.places.contains { a in
                night.places.contains { b in samePlace(a, b) || closeInPlaceAndTime(a, b) }
            }
        }
    }

    /// The same name, and not two branches of it across town.
    static func samePlace(_ a: PromptPlace, _ b: PromptPlace) -> Bool {
        let key = placeKey(a.name)
        guard !key.isEmpty, key == placeKey(b.name) else { return false }
        guard let apart = meters(a, b) else { return true }
        return apart <= 300
    }

    /// Within 250 m and 90 minutes of each other. After midnight counts as late that night.
    static func closeInPlaceAndTime(_ a: PromptPlace, _ b: PromptPlace) -> Bool {
        guard let apart = meters(a, b), apart <= 250, let ta = a.timeMinutes, let tb = b.timeMinutes else { return false }
        func late(_ t: Int) -> Int { t < WeekRhythm.dayStartHour * 60 ? t + 24 * 60 : t }
        return abs(late(ta) - late(tb)) <= 90
    }

    private static func meters(_ a: PromptPlace, _ b: PromptPlace) -> Double? {
        guard let la = a.latitude, let oa = a.longitude, let lb = b.latitude, let ob = b.longitude else { return nil }
        return distanceMeters(la, oa, lb, ob)
    }

    /// Lowercased letters and digits, without a leading "the".
    static func placeKey(_ name: String) -> String {
        var key = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("the ") { key.removeFirst(4) }
        return key.filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Days

    /// The weekend the saved-place row talks about, and how it is said: "this weekend" from Friday
    /// to Sunday, "last weekend" from Monday to Wednesday, nothing on Thursday.
    public static func weekend(now: Date, calendar: Calendar) -> (window: WeekendWindow, words: String)? {
        let weekday = calendar.component(.weekday, from: WeekRhythm.lensDay(now, calendar: calendar))
        switch weekday {
        case 2, 3, 4:
            return (WeekRhythm.lastWeekend(before: now, calendar: calendar), "last weekend")
        case 6, 7, 1:
            let back = weekday == 1 ? 2 : weekday - 6
            return (WeekendWindow(friday: WeekRhythm.dayString(now, offset: -back, calendar: calendar),
                                  sunday: WeekRhythm.dayString(now, offset: 2 - back, calendar: calendar), label: ""),
                    "this weekend")
        default:
            return nil
        }
    }

    /// "2025-12-23" at 9 PM on December 23 2026, and still at 2 AM after it.
    public static func yearAgoTonight(now: Date, calendar: Calendar) -> String? {
        let today = WeekRhythm.dayString(now, calendar: calendar)
        guard let year = Int(today.prefix(4)) else { return nil }
        return "\(year - 1)" + String(today.dropFirst(4))
    }

    // MARK: Building

    /// The rows, at most `maxShown`, the ones about people first. A night is never on two of them.
    public static func build(_ input: ActivityPromptInput, now: Date, calendar: Calendar) -> [ActivityPrompt] {
        let byId = Dictionary(input.people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shownTakes = takes(input, people: byId, now: now)
        let copies = Set(input.takes.map(\.copyId))
        let split = friendNights(input, people: byId, leavingOut: copies, now: now, calendar: calendar)
        var plain = split.plain
        let saved = savedPlace(input, nights: plain, people: byId, now: now, calendar: calendar)
        // It has the night's name to tell already: once is enough.
        if let id = saved?.nights.first?.id { plain.removeAll { $0.id == id } }
        let closer = movedCloser(input, now: now, calendar: calendar)
        let anniversary = yearAgo(input, now: now, calendar: calendar)

        var rows: [ActivityPrompt] = split.questions + shownTakes + added(plain, people: byId)
        if let closer { rows.append(closer) }
        if let saved { rows.append(saved) }
        // A year ago is only tonight, so it keeps its place. "Anyone else?" is the first to give way.
        rows = Array(rows.prefix(anniversary == nil ? maxShown : maxShown - 1))
        if let anniversary { rows.append(anniversary) }
        if rows.count < maxShown, let anyone = anyoneElse(input, now: now, calendar: calendar) { rows.append(anyone) }
        return rows
    }

    private static func takes(_ input: ActivityPromptInput, people: [String: PromptPerson], now: Date) -> [ActivityPrompt] {
        let own = Dictionary(input.ownNights.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let newest = input.takes.sorted { a, b in
            a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.copyId < b.copyId
        }
        var out: [ActivityPrompt] = []
        for take in newest where out.count < maxTakes {
            // Only next to a take of your own: there has to be something to compare.
            guard now.timeIntervalSince(take.createdAt) < Double(recentDays) * 86_400,
                  let night = own[take.nightId], night.bucket != nil, let person = people[take.personId] else { continue }
            out.append(ActivityPrompt(id: "take:" + take.copyId, kind: .take, date: take.createdAt, people: [person],
                                      nights: [ActivityPrompt.Night(id: night.id, title: night.title)],
                                      lead: "\(person.firstName) added their side of ",
                                      title: ActivityPromptCopy.title(night.title, else: "your night"),
                                      tail: ". " + ActivityPromptCopy.compare))
        }
        return out
    }

    /// Close friends' new nights: the ones to ask about, and the rest, newest first. An older night
    /// added now (someone filling in their past) isn't news, and one you have your side of is done.
    private static func friendNights(_ input: ActivityPromptInput, people: [String: PromptPerson],
                                     leavingOut copies: Set<String>, now: Date, calendar: Calendar)
        -> (questions: [ActivityPrompt], plain: [PromptFriendNight]) {
        let close = Set(closeCircle(input.people).map(\.id))
        let today = WeekRhythm.dayString(now, calendar: calendar)
        let firstDay = WeekRhythm.dayString(now, offset: -(addedDays + 1), calendar: calendar)
        var seen = copies.union(input.copied)
        let fresh = input.friendNights.sorted { a, b in
            a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id < b.id
        }
        var questions: [ActivityPrompt] = []
        var plain: [PromptFriendNight] = []
        for night in fresh {
            guard close.contains(night.ownerId), night.ownerId != input.me, let person = people[night.ownerId],
                  now.timeIntervalSince(night.createdAt) < Double(addedDays) * 86_400,
                  night.date >= firstDay, night.date <= today, seen.insert(night.id).inserted else { continue }
            let title = ActivityPromptCopy.title(night.title, else: "a night")
            let id = "were:" + night.id
            let asks = questions.count < maxQuestions && !input.answered.contains(id)
            func question(_ kind: ActivityPrompt.Kind, _ lead: String, _ tail: String) -> ActivityPrompt {
                ActivityPrompt(id: id, kind: kind, date: night.createdAt, people: [person],
                               nights: [ActivityPrompt.Night(id: night.id, title: title)],
                               lead: lead, title: title, tail: tail)
            }
            if night.taggedIds.contains(input.me) {
                // Otherwise the inbox's own "Sam added you to Dante" says it.
                if asks { questions.append(question(.addYourSide, "\(person.firstName) added you to ", "")) }
            } else if asks, input.askable.contains(night.id),
                      plausiblyThere(night, own: input.ownNights, nightsTogether: person.nights) {
                questions.append(question(.wereYouThere, "\(person.firstName) added ", ". " + ActivityPromptCopy.wereYouThere))
            } else {
                plain.append(night)
            }
        }
        return (questions, plain)
    }

    /// One row a person, each of their nights a tap away.
    private static func added(_ nights: [PromptFriendNight], people: [String: PromptPerson]) -> [ActivityPrompt] {
        var owners: [String] = []
        for night in nights where !owners.contains(night.ownerId) { owners.append(night.ownerId) }
        return owners.prefix(maxAdded).compactMap { owner -> ActivityPrompt? in
            let theirs = Array(nights.filter { $0.ownerId == owner }.prefix(maxNightsPerRow))
            guard let person = people[owner], let newest = theirs.first else { return nil }
            let rows = theirs.map {
                ActivityPrompt.Night(id: $0.id, title: ActivityPromptCopy.title($0.title, else: "a night"))
            }
            let several = rows.count > 1
            return ActivityPrompt(id: "added:" + owner, kind: .added, date: newest.createdAt, people: [person], nights: rows,
                                  lead: "\(person.firstName) added " + (several ? "new nights" : ""),
                                  title: several ? nil : rows[0].title)
        }
    }

    /// Somewhere you saved, on a night a close friend posted from the weekend.
    private static func savedPlace(_ input: ActivityPromptInput, nights: [PromptFriendNight],
                                   people: [String: PromptPerson], now: Date, calendar: Calendar) -> ActivityPrompt? {
        guard let (window, words) = weekend(now: now, calendar: calendar) else { return nil }
        for place in input.savedPlaces {
            let there = nights.filter { night in
                window.contains(nightDate: night.date) && night.places.contains { samePlace($0, place) }
            }
            guard let newest = there.first else { continue }
            var seen = Set<String>()
            let who = there.compactMap { people[$0.ownerId] }.filter { seen.insert($0.id).inserted }
            return ActivityPrompt(id: "saved:" + placeKey(place.name) + ":" + window.friday, kind: .savedPlace,
                                  date: newest.createdAt, people: who,
                                  nights: [ActivityPrompt.Night(id: newest.id, title: newest.title)],
                                  lead: WebMomentCopy.names(who.map(\.firstName)) + " went to ", title: place.name,
                                  tail: " \(words). " + ActivityPromptCopy.onYourList)
        }
        return nil
    }

    /// The night that took someone to a closer ring: one night fewer and they'd be further out.
    /// Only once the web draws rings (your orbit and up), as the page after logging does.
    private static func movedCloser(_ input: ActivityPromptInput, now: Date, calendar: Calendar) -> ActivityPrompt? {
        guard WebTierThresholds.standard.tier(count: input.webCount) >= .orbit else { return nil }
        let today = WeekRhythm.dayString(now, calendar: calendar)
        let first = WeekRhythm.dayString(now, offset: -recentDays, calendar: calendar)
        let nights = Dictionary(input.people.map { ($0.id, $0.nights) }, uniquingKeysWith: max)
        let rings = PeopleWeb.rings(nights)
        let moved = input.people.filter { p in
            guard let last = p.lastDate, last >= first, last <= today, p.nights >= 2 else { return false }
            guard let ring = rings[p.id],
                  let before = PeopleWeb.rings(nights.merging([p.id: p.nights - 1]) { $1 })[p.id] else { return false }
            return ring < before
        }
        guard let p = moved.max(by: { a, b in a.nights != b.nights ? a.nights < b.nights : a.id > b.id }) else { return nil }
        let date = min(now, p.lastDate.flatMap(WeekRhythm.parse) ?? now)
        return ActivityPrompt(id: "closer:\(p.id):\(p.nights)", kind: .movedCloser, date: date, people: [p],
                              lead: LogEnd.nightsWith(p.firstName, p.nights))
    }

    /// Not one you ranked "Not great". One you loved first.
    private static func yearAgo(_ input: ActivityPromptInput, now: Date, calendar: Calendar) -> ActivityPrompt? {
        guard let day = yearAgoTonight(now: now, calendar: calendar) else { return nil }
        let nights = input.ownNights.filter { $0.date == day && $0.bucket != .meh }.sorted { $0.id < $1.id }
        guard let night = nights.first(where: { $0.bucket == .loved }) ?? nights.first else { return nil }
        return ActivityPrompt(id: "year:" + night.id, kind: .yearAgo, date: now,
                              nights: [ActivityPrompt.Night(id: night.id, title: night.title)],
                              lead: OnThisDay.title + ": ", title: ActivityPromptCopy.title(night.title, else: "a night out"))
    }

    /// Your newest night with nobody on it. It may well have been a night of your own.
    private static func anyoneElse(_ input: ActivityPromptInput, now: Date, calendar: Calendar) -> ActivityPrompt? {
        let today = WeekRhythm.dayString(now, calendar: calendar)
        let firstDay = WeekRhythm.dayString(now, offset: -(addedDays + 1), calendar: calendar)
        let open = input.ownNights.filter { night in
            let id = "anyone:" + night.id
            guard night.tagsKnown, !night.hasPeople, !night.isCopy, !input.answered.contains(id),
                  night.date >= firstDay, night.date <= today, let logged = night.loggedAt else { return false }
            let age = now.timeIntervalSince(logged)
            guard age >= anyoneElseWait, age < Double(addedDays) * 86_400 else { return false }
            guard let shown = input.firstShown[id] else { return true }
            return now.timeIntervalSince(shown) < anyoneElseStays
        }
        guard let night = open.max(by: { a, b in a.date != b.date ? a.date < b.date : a.id < b.id }) else { return nil }
        return ActivityPrompt(id: "anyone:" + night.id, kind: .anyoneElse, date: night.loggedAt ?? now,
                              nights: [ActivityPrompt.Night(id: night.id, title: night.title)],
                              lead: "", title: ActivityPromptCopy.title(night.title, else: "Your night"),
                              tail: ". " + ActivityPromptCopy.anyoneElse)
    }

    // MARK: In the inbox

    /// The inbox with these rows in it: Today, This week, Earlier, newest first, the rows about
    /// your own nights at the end of their section. An "added you" row gives way while its
    /// question is up.
    public static func sections(rows: [ActivityRow], prompts: [ActivityPrompt], now: Date, calendar: Calendar = .current)
        -> [(section: ActivityInbox.Section, entries: [ActivityEntry])] {
        let asked = Set(prompts.filter { $0.kind == .addYourSide }.flatMap { $0.nights.map { $0.id.lowercased() } })
        let kept = rows.filter { row in !(row.kind == .tag && asked.contains((row.nightId ?? "").lowercased())) }
        let all = kept.map { ActivityEntry.row($0) } + prompts.map { ActivityEntry.prompt($0) }
        let sorted = all.enumerated().sorted { a, b in
            if a.element.comesLast != b.element.comesLast { return b.element.comesLast }
            if a.element.date != b.element.date { return a.element.date > b.element.date }
            return a.offset < b.offset
        }.map(\.element)
        var out: [(section: ActivityInbox.Section, entries: [ActivityEntry])] = []
        for section in ActivityInbox.Section.allCases {
            let entries = sorted.filter { ActivityInbox.section(for: $0.date, now: now, calendar: calendar) == section }
            if !entries.isEmpty { out.append((section: section, entries: entries)) }
        }
        return out
    }
}

// MARK: - Words

public enum ActivityPromptCopy {
    public static let wereYouThere = "Were you there?"
    public static let compare = "See how it compares with yours."
    public static let onYourList = "It\u{2019}s on your list."
    public static let anyoneElse = "Anyone else?"

    /// Said in the row's place once you have your own side, or people are on the night.
    public static let onYourNights = "It\u{2019}s on your nights."
    public static let peopleAdded = "Added."
    public static let alreadyOn = "You\u{2019}re on it already."
    public static let askFailed = "Couldn\u{2019}t ask just now. Try again."
    /// The night went private, or can't be asked about any more. Never says why.
    public static let askClosed = "That night can\u{2019}t be joined."

    static func title(_ raw: String, else fallback: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    /// The buttons under a question: yes, then the way out. Nil for a row you just tap.
    public static func buttons(_ kind: ActivityPrompt.Kind) -> (yes: String, no: String)? {
        switch kind {
        case .wereYouThere: return (NightAskRules.wasThere, "Not me")
        case .addYourSide: return (NightAskRules.wasThere, "Not now")
        case .anyoneElse: return (UntaggedNight.action, "Just me")
        case .take, .added, .yearAgo, .movedCloser, .savedPlace: return nil
        }
    }
}
