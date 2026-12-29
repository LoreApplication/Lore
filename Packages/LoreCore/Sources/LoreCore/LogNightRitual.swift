import Foundation

// Log a night, v2 (the approved "Log a night, made fun" mockup, Dec 19). The pure parts of the
// new flow: the night's ribbon, the name chips, the best guess that never blocks, the reveal
// scaled to the night, the quiet suggestions on "Who was there?" and the end page's web moment.
// No UI, no network.

// MARK: - The ribbon: the night so far, 9 PM to 1 AM

/// One stop on the ribbon: where it sits in the night and, after its gut take, its face.
public struct NightRibbonStop: Equatable {
    public let name: String
    /// Minutes after midnight (a timeline time, 0..<1440).
    public let minutes: Int
    public let band: Bucket?

    public init(name: String, minutes: Int, band: Bucket? = nil) {
        self.name = name
        self.minutes = minutes
        self.band = band
    }
}

/// Where the ribbon's ticks and dots go. The range comes from the night's real times: from the
/// hour of the first stop to the hour of the last ("9 PM to 1 AM" for 9:10 PM, 11:05 PM and
/// 1:20 AM). It only ever shows what happened: there are no empty slots and no "2 of 3".
public struct NightRibbonLayout: Equatable {
    public struct Tick: Equatable {
        /// A night key (`nightTimelineKey`): 1500 is 1 AM.
        public let key: Int
        public let label: String
        public let fraction: Double
    }

    /// The first stop's hour, as a night key (1260 for 9 PM).
    public let firstHour: Int
    /// The last stop's hour, as a night key (1500 for 1 AM).
    public let lastHour: Int
    /// The drawn line runs a little past both ends, so a 1:20 AM dot sits inside it.
    public let spanStart: Int
    public let spanEnd: Int

    /// Minutes before the first hour and after the last that the line still covers.
    public static let leadIn = 30
    public static let leadOut = 60

    /// Nil for a night with no stops yet: the ribbon has nothing to show.
    public init?(stopMinutes: [Int]) {
        let keys = stopMinutes.map(nightTimelineKey)
        guard let lo = keys.min(), let hi = keys.max() else { return nil }
        firstHour = lo / 60 * 60
        lastHour = hi / 60 * 60
        spanStart = firstHour - Self.leadIn
        spanEnd = lastHour + Self.leadOut
    }

    /// 0 at the line's left end, 1 at its right end.
    public func fraction(_ minutes: Int) -> Double {
        let key = nightTimelineKey(minutes)
        let span = Double(max(1, spanEnd - spanStart))
        return min(1, max(0, Double(key - spanStart) / span))
    }

    /// One tick an hour from the first stop's hour to the last's: "9 PM", "10", "11", "12", "1 AM".
    public var ticks: [Tick] {
        stride(from: firstHour, through: lastHour, by: 60).map { key in
            let isEnd = key == firstHour || key == lastHour
            return Tick(key: key, label: Self.hourLabel(key, withPeriod: isEnd),
                        fraction: Double(key - spanStart) / Double(max(1, spanEnd - spanStart)))
        }
    }

    /// "9 PM to 1 AM", or "9 PM" for a night in one hour.
    public var rangeLabel: String {
        let a = Self.hourLabel(firstHour, withPeriod: true)
        return firstHour == lastHour ? a : "\(a) to \(Self.hourLabel(lastHour, withPeriod: true))"
    }

    /// "9 PM", "12 AM", or the bare "10" between the ends.
    public static func hourLabel(_ key: Int, withPeriod: Bool) -> String {
        let h24 = (key / 60) % 24
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return withPeriod ? "\(h12) \(h24 < 12 ? "AM" : "PM")" : "\(h12)"
    }
}

public enum NightRibbonText {
    /// What VoiceOver reads for the ribbon: the night so far, never what's left.
    /// "The night so far: Bar Pisellino, 9:10 PM, Loved it; Employees Only, 11:05 PM".
    public static func spoken(_ stops: [NightRibbonStop]) -> String {
        guard !stops.isEmpty else { return "The night" }
        let ordered = stops.sorted { nightTimelineKey($0.minutes) < nightTimelineKey($1.minutes) }
        let parts = ordered.map { s -> String in
            var p = "\(s.name), \(fullClockLabel(s.minutes))"
            if let band = s.band { p += ", \(RankFunCopy.spotBand(band))" }
            return p
        }
        return "The night so far: " + parts.joined(separator: "; ")
    }

    /// The small line over the rank screens: "gut take · 9:10 pm".
    public static func gutKicker(_ minutes: Int) -> String {
        "gut take · \(clockLabelLower(minutes))"
    }

    /// "9:10 pm", "1 am": the mono kickers' lowercase clock.
    public static func clockLabelLower(_ minutes: Int) -> String {
        let m = steppedTime(minutes, by: 0)
        let h24 = m / 60, mm = m % 60
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        let ampm = h24 < 12 ? "am" : "pm"
        return mm == 0 ? "\(h12) \(ampm)" : String(format: "%d:%02d %@", h12, mm, ampm)
    }
}

// MARK: - The name: chips, with the auto name as the default

public enum NightNameChips {
    /// The chips under the night's name. The auto name ("Noah's Saturday night") comes first and
    /// is the default, so nothing needs typing. Then a calendar event's title, then names from the
    /// date, the neighborhood and the stops: December + West Village + 2 or more bars is
    /// "WV Holiday Bar Crawl" and "West Village crawl".
    public static func suggestions(autoName: String, date: String, areas: [String?], categories: [Category],
                                   eventTitle: String? = nil, limit: Int = 4) -> [String] {
        var out: [String] = [autoName]
        if let t = eventTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { out.append(t) }
        let area = mainArea(areas)
        let bars = categories.filter { $0 == .drinks || $0 == .club }.count
        let season = Self.season(date)
        if bars >= 2 {
            let crawl = [area.map(shortArea), season, "Bar Crawl"].compactMap { $0 }.joined(separator: " ")
            if area != nil || season != nil { out.append(crawl) }
            if let area { out.append("\(area) crawl") }
        } else if let area {
            out.append("\(area) night")
        }
        if categories.contains(.dinner), categories.contains(where: { $0 == .drinks || $0 == .club }) {
            out.append("Dinner and drinks")
        }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.lowercased()).inserted }.prefix(limit))
    }

    /// The neighborhood most of the stops are in (the first one on a tie), or nil.
    public static func mainArea(_ areas: [String?]) -> String? {
        let named = areas.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var counts: [String: Int] = [:]
        for a in named { counts[a, default: 0] += 1 }
        return named.first { counts[$0] == counts.values.max() }
    }

    /// "West Village" is "WV", "Lower East Side" is "LES"; a one-word neighborhood stays whole.
    public static func shortArea(_ area: String) -> String {
        let words = area.split(separator: " ")
        guard words.count > 1 else { return area }
        return words.compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }

    /// A word for the night's date: "Holiday" in December, "Halloween" on Oct 31.
    public static func season(_ date: String) -> String? {
        let parts = date.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        if parts[1] == 12 { return "Holiday" }
        if parts[1] == 10 && parts[2] == 31 { return "Halloween" }
        return nil
    }
}

// MARK: - A best guess never blocks

/// One stop on the stops screen, as the Rank button sees it.
public struct LogStopState: Equatable {
    /// Still looking up its place (a typed name, just added).
    public let lookingUp: Bool
    /// The photos' best guess at the place ("Smalls?"): basements and rooftops.
    public let bestGuess: Bool

    public init(lookingUp: Bool, bestGuess: Bool) {
        self.lookingUp = lookingUp
        self.bestGuess = bestGuess
    }
}

public enum BestGuess {
    /// "Smalls?" on the stop's row.
    public static func label(_ name: String) -> String { "\(name)?" }
    /// On every stop's gut card, for a wrong place. Short: the caption is beside it, and a long name in
    /// it ("Not Le Pavillon?") broke over two lines.
    public static let change = "Change"
    /// The optional button on a best guess's row.
    public static let check = "Check"
    public static let sheetTitle = "Where were you?"
    public static let bestGuessTag = "best guess"
    public static let somewhereElse = "Somewhere else"
    public static let notAStop = "Not a stop"

    /// Rank is on once there's a stop and nothing is still being looked up. A best guess never
    /// blocks it: the Check is optional, and rating the stop confirms it.
    public static func canRank(_ stops: [LogStopState], photosLoading: Bool) -> Bool {
        !stops.isEmpty && !photosLoading && !stops.contains { $0.lookingUp }
    }

    /// The places "Where were you?" offers on a gut card: the ones of the guess's own kind first, then
    /// the rest (a bar Lore took for a restaurant), three at most.
    public static func offered<P>(_ places: [P], kind: Category, of category: (P) -> Category) -> [P] {
        Array((places.filter { category($0) == kind } + places.filter { category($0) != kind }).prefix(3))
    }

    /// The guesses still standing once these stops have a gut take: rating a stop confirms it.
    public static func standing(_ guesses: Set<String>, rated: Set<String>) -> Set<String> {
        guesses.subtracting(rated)
    }
}

// MARK: - The reveal scales with the night

public enum RevealHaptic: Equatable {
    case success
    case heavy(intensity: Double)
    case medium
    case light
    case soft
}

public enum RevealTier: Equatable {
    case great, good, meh

    /// The night's band: Great night is great, Meh is meh, anything else is good.
    public static func of(bucket: Bucket?) -> RevealTier {
        switch bucket {
        case .loved: return .great
        case .meh: return .meh
        default: return .good
        }
    }

    /// The night tops your others: a new #1 (not the first and only night).
    public static func isNewNumberOne(position: Int, total: Int) -> Bool { position == 1 && total > 1 }

    /// The big number's size in points: 94 for a great night, 82 for a good one, none for meh,
    /// which leads with the night instead.
    public var numberPoints: Double? {
        switch self {
        case .great: return 94
        case .good: return 82
        case .meh: return nil
        }
    }

    public var showsNumber: Bool { numberPoints != nil }

    /// Confetti only for a great night that's a new #1 (or the very first log).
    public func confetti(isNewNumberOne: Bool, isFirstLog: Bool) -> Bool {
        self == .great && (isNewNumberOne || isFirstLog)
    }

    /// Great: success, then three heavies, rising. Good: medium, then light. Meh: one soft tap.
    public var haptics: [RevealHaptic] {
        switch self {
        case .great: return [.success, .heavy(intensity: 0.55), .heavy(intensity: 0.8), .heavy(intensity: 1)]
        case .good: return [.medium, .light]
        case .meh: return [.soft]
        }
    }

    /// The pause between the pattern's taps.
    public static let hapticGap = 0.12

    /// A meh night: no number, the night first, and still a story.
    public static let mehTitle = "Meh night"
    public static let mehLine = "Still a story, and it's in your lore now."

    /// The pill under a new #1: "New #1 night".
    public static let newNumberOnePill = "New #1 night"

    /// The button on the reveal when "Who was there?" comes next.
    public static let next = "Who was there?\u{00A0}→"
}

// MARK: - Who was there: one tap each

/// "Jake was at Smalls too": someone whose own logged night has a stop of yours.
public struct WhoAlsoThere: Equatable {
    public let personId: String
    public let name: String
    public let avatarUrl: String?
    public let placeName: String
    public let timeMinutes: Int?

    public init(personId: String, name: String, avatarUrl: String? = nil, placeName: String, timeMinutes: Int? = nil) {
        self.personId = personId
        self.name = name
        self.avatarUrl = avatarUrl
        self.placeName = placeName
        self.timeMinutes = timeMinutes
    }

    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}

public enum WhoQuick {
    public static let title = "Who was there?"
    public static let sub = "optional · they can add their side of it"
    public static let someoneElse = "Someone else?"
    public static let someoneElseSub = "search, or pick from contacts"
    public static let share = "Share the night\u{00A0}→"
    public static let shareHint = "anyone there can add themselves from the share"

    /// "Sam again?", "Sam and Ava again?", "Sam, Ava and Jake again?".
    public static func again(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return "\(andList(names)) again?"
    }

    /// "Add", "Add both", "Add all".
    public static func addAll(_ count: Int) -> String {
        count <= 1 ? "Add" : (count == 2 ? "Add both" : "Add all")
    }

    /// "your last 3 nights out" under "Sam and Ava again?".
    public static func againSub(nights: Int) -> String {
        nights == 1 ? "your last night out" : "your last \(nights) nights out"
    }

    /// "Jake was at Smalls too".
    public static func alsoThere(_ s: WhoAlsoThere) -> String { "\(s.firstName) was at \(s.placeName) too" }

    /// "logged Smalls · about 1 AM".
    public static func alsoThereSub(_ s: WhoAlsoThere) -> String {
        guard let t = s.timeMinutes else { return "logged \(s.placeName)" }
        return "logged \(s.placeName) · about \(NightRibbonLayout.hourLabel(nightTimelineKey(t) / 60 * 60, withPeriod: true))"
    }

    /// "with Sam, Ava and Jake" over the button once anyone is added.
    public static func withLine(_ names: [String]) -> String? {
        names.isEmpty ? nil : "with \(andList(names))"
    }

    /// The people you go out with most who aren't on the night yet, at most two, each on at least
    /// two of your nights: "again" means again.
    public static func usual(_ past: [WhoPastPerson], onNight: WhoPeople, limit: Int = 2) -> [WhoPastPerson] {
        Array(whoFrequentFaces(past, onNight: onNight, limit: 50).filter { $0.nights >= 2 }.prefix(limit))
    }

    /// From your saved night as the server links it with friends' nights: the first person (not
    /// you, not already on the night, not a private copy) who logged one of your stops.
    public static func alsoThere(_ night: OverlapNight, meId: String, onNightIds: Set<String>,
                                 myStopNames: [String]) -> WhoAlsoThere? {
        let me = meId.lowercased()
        let mine = Set(myStopNames.map { $0.lowercased() })
        let onNight = Set(onNightIds.map { $0.lowercased() })
        let display = night.display(for: me)
        for stop in display.stops where mine.contains(stop.name.lowercased()) {
            for id in stop.peopleIds where id.lowercased() != me && !onNight.contains(id.lowercased()) {
                guard let p = display.person(id), !p.isMe, !p.isPrivateCopy, p.hasOwnNight else { continue }
                return WhoAlsoThere(personId: p.id, name: p.name, avatarUrl: p.avatarUrl,
                                    placeName: stop.name, timeMinutes: stop.timeMinutes)
            }
        }
        return nil
    }

    /// "Sam", "Sam and Ava", "Sam, Ava and Jake".
    public static func andList(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

// MARK: - The end: one page, one Done

public enum LogEnd {
    public static let done = "Done"

    /// "You're up to 5 nights with Ava": the end page's and Activity's line for someone moving closer.
    public static func nightsWith(_ name: String, _ nights: Int) -> String {
        "You're up to \(PeopleListCopy.nights(nights)) with \(name)"
    }

    /// "You're up to 5 nights with Ava": whoever tonight moved a ring in on your people web
    /// (`PeopleWeb.rings`), by nights together before and after tonight. Nil when nobody moved.
    public static func webMoment(before: [WhoPastPerson], after: [WhoPastPerson]) -> (title: String, sub: String)? {
        let old = Dictionary(before.map { ($0.id, $0.nights) }, uniquingKeysWith: max)
        let was = PeopleWeb.rings(old)
        let now = PeopleWeb.rings(Dictionary(after.map { ($0.id, $0.nights) }, uniquingKeysWith: max))
        let moved = after.filter { p in
            guard p.nights > old[p.id] ?? 0, let a = was[p.id], let b = now[p.id] else { return false }
            return b < a
        }
        guard let first = moved.first else { return nil }
        let names = moved.prefix(2).map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }
        // The end page has no web on it to be closer on, so it says it in nights.
        let title = moved.count == 1 ? nightsWith(names[0], first.nights) : "Another one with \(WhoQuick.andList(names))"
        let sub = moved.count == 1
            ? "you and \(names[0]) · \(first.nights) nights · on your web"
            : "on your web"
        return (title, sub)
    }

    /// The badges whose tier went up tonight: "Night owl · silver". Only kinds shown at launch with
    /// display names the guardrails allow (`shownKinds`).
    public static func rewards(before: [BadgeProgress], after: [BadgeProgress]) -> [BadgeProgress] {
        let old = Dictionary(before.map { ($0.kind, $0.tier) }, uniquingKeysWith: { a, _ in a })
        return after.filter { p in
            guard shownKinds.contains(p.kind), let tier = p.tier else { return false }
            guard let was = old[p.kind] ?? nil else { return true }
            return was < tier
        }
    }

    /// The kinds the end page may name.
    public static let shownKinds: [BadgeKind] = [.regular, .critic, .explorer, .onARoll, .nightOwl, .bigNight, .storyteller]

    /// "Night owl · silver".
    public static func rewardTitle(_ p: BadgeProgress, name: String) -> String {
        guard let tier = p.tier else { return name }
        return "\(name) · \(tier.displayName.lowercased())"
    }
}

// MARK: - The tap count

/// The taps of a typical night outside ranking, as the flow is built: the sun, a name chip (or
/// none), Rank this night, the reveal's "Who was there?", the people added, Share the night, and
/// the end page's Done (plus Add to your story). Ranking's own taps come from `LogRanker`.
public struct LogFlowTaps: Equatable {
    public var start = 1
    public var stops = 0
    public var nameChip = 1
    public var rankButton = 1
    public var revealNext = 1
    public var whoAdds = 2
    public var shareNext = 1
    public var end = 2

    public init() {}

    public var outsideRanking: Int { start + stops + nameChip + rankButton + revealNext + whoAdds + shareNext + end }

    /// The whole night: these plus ranking's taps.
    public func total(rankingTaps: Int) -> Int { outsideRanking + rankingTaps }

    /// The design's budget for a 3-stop night.
    public static let budget = 18
}
