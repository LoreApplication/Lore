import Foundation

// The week's rhythm (Dec 19 mockup, "week = yes"): the same tabs and layout every day, with the
// sections that lead changing with the week.
// - Monday to Wednesday, your week: the Feed leads with the one recap of last week (your night beside
//   your friends'), and Explore shows where you and your friends went, then what's trending.
// - Thursday and Friday, your saved places: "Build your night" starts from a place you saved.
// - Saturday and Sunday, tonight: one idea from a saved place, then Tonight.
// One rule, local time, switching at 5 AM. Nothing else moves: no new push, no badge, no streak.
//
// Pure logic only (Foundation): the lens, the dates, the recap, the feed's order and its paging,
// the plan, the saved-place dots and every line of copy. The app (LoreApp/Views/WeekRhythm*.swift)
// draws it, behind `LaunchFlags.weekRhythm`.

// MARK: - The lens

/// What leads this week.
public enum WeekLens: String, CaseIterable, Equatable, Sendable {
    /// Monday to Wednesday: last weekend.
    case yourWeekend
    /// Thursday and Friday: your saved places.
    case savedPlaces
    /// Saturday and Sunday: tonight.
    case tonight
}

public enum WeekRhythm {
    /// The day changes at 5 AM: a night out at 2 AM on Saturday still belongs to Friday.
    public static let dayStartHour = 5

    /// The day the lens reads: `now` moved back 5 hours.
    public static func lensDay(_ now: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .hour, value: -dayStartHour, to: now) ?? now
    }

    /// The lens for a weekday (1 is Sunday, 7 is Saturday, as `Calendar` counts).
    public static func lens(weekday: Int) -> WeekLens {
        switch weekday {
        case 2, 3, 4: return .yourWeekend
        case 5, 6: return .savedPlaces
        default: return .tonight
        }
    }

    /// The lens at `now`, in `calendar`'s time zone.
    public static func lens(at now: Date, calendar: Calendar) -> WeekLens {
        lens(weekday: calendar.component(.weekday, from: lensDay(now, calendar: calendar)))
    }

    /// The line under the Feed's wordmark: "monday · dec 14".
    public static func kicker(at now: Date, calendar: Calendar) -> String {
        let day = lensDay(now, calendar: calendar)
        return (format("EEEE", day, calendar) + " · " + format("MMM d", day, calendar)).lowercased()
    }

    /// The weekday's name ("Saturday") of the lens day.
    public static func weekdayName(at now: Date, calendar: Calendar) -> String {
        format("EEEE", lensDay(now, calendar: calendar), calendar)
    }

    /// The most recent Friday-to-Sunday before the lens day: on Monday, Tuesday or Wednesday,
    /// the weekend that just ended. Nights are dated by the night itself, so Friday 6 PM to
    /// Monday 6 AM is the nights dated Friday, Saturday and Sunday.
    public static func lastWeekend(before now: Date, calendar: Calendar) -> WeekendWindow {
        let day = calendar.startOfDay(for: lensDay(now, calendar: calendar))
        let weekday = calendar.component(.weekday, from: day)
        let back = weekday == 1 ? 7 : weekday - 1
        let sunday = calendar.date(byAdding: .day, value: -back, to: day) ?? day
        let friday = calendar.date(byAdding: .day, value: -2, to: sunday) ?? sunday
        let label = (format("EEE, MMM d", friday, calendar) + " \u{2013} " + format("EEE, MMM d", sunday, calendar))
            .lowercased()
        return WeekendWindow(friday: format("yyyy-MM-dd", friday, calendar),
                             sunday: format("yyyy-MM-dd", sunday, calendar), label: label)
    }

    /// The Monday to Sunday the recap looks back on: the last full week before the night it is now
    /// (`currentNightDate`, `lastFullWeek`), the same week its sheet counts. Until 7 AM on Monday,
    /// Sunday's night is still going, so this is the week before.
    public static func lastWeek(before now: Date, calendar: Calendar) -> WeekWindow? {
        guard let week = lastFullWeek(before: currentNightDate(now: now, calendar: calendar)),
              let from = parse(week.start), let to = parse(week.end) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        let label = (format("EEE, MMM d", from, utc) + " \u{2013} " + format("EEE, MMM d", to, utc)).lowercased()
        return WeekWindow(start: week.start, end: week.end, label: label)
    }

    /// The week to recap now: Monday to Wednesday, once Sunday's night is over.
    public static func recapWeek(at now: Date, calendar: Calendar) -> WeekWindow? {
        guard lens(at: now, calendar: calendar) == .yourWeekend, let week = lastWeek(before: now, calendar: calendar),
              week.end >= lastWeekend(before: now, calendar: calendar).sunday else { return nil }
        return week
    }

    /// "yyyy-MM-dd" of the lens day, `offset` days later (or earlier).
    public static func dayString(_ now: Date, offset: Int = 0, calendar: Calendar) -> String {
        let day = calendar.startOfDay(for: lensDay(now, calendar: calendar))
        return format("yyyy-MM-dd", calendar.date(byAdding: .day, value: offset, to: day) ?? day, calendar)
    }

    /// `date` in `pattern` ("EEE, MMM d"), in English, in `calendar`'s time zone.
    ///
    /// Always the Gregorian calendar, like every stored night date: callers pass the phone's own,
    /// and one set to the Buddhist or Japanese calendar gave years like 2569, which match no night.
    public static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        DateLabelFormatters.shared.string(date, pattern, locale: Locale(identifier: "en_US_POSIX"),
                                          calendar: storedDayCalendar(timeZone: calendar.timeZone))
    }

    /// A stored night date ("yyyy-MM-dd…") as a date at noon UTC, for weekday names.
    public static func parse(_ nightDate: String) -> Date? {
        storedDayDate(String(nightDate.prefix(10)), timeZone: TimeZone(identifier: "UTC") ?? .current)
            .map { $0.addingTimeInterval(12 * 3600) }
    }

    /// "Saturday" (or "Sat" when `short`) for a stored night date. Empty when it can't be read.
    public static func weekday(ofNightDate nightDate: String, short: Bool = false) -> String {
        guard let d = parse(nightDate) else { return "" }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        return format(short ? "EEE" : "EEEE", d, utc)
    }

    /// "in the West Village", "in Williamsburg".
    public static func inArea(_ area: String) -> String {
        "in " + withArticle(area)
    }

    /// "the West Village", "Williamsburg": neighbourhoods named after a village, a side or
    /// heights take "the".
    public static func withArticle(_ area: String) -> String {
        let last = area.split(separator: " ").last.map(String.init)?.lowercased() ?? ""
        let takesThe: Set<String> = ["village", "side", "heights", "district", "slope", "bowery", "loop", "mission"]
        return takesThe.contains(last) && !area.lowercased().hasPrefix("the ") ? "the " + area : area
    }
}

/// One weekend's nights: Friday to Sunday, by the night's own date.
public struct WeekendWindow: Equatable, Sendable {
    /// "yyyy-MM-dd".
    public let friday: String
    public let sunday: String
    /// "fri, dec 11 – sun, dec 13".
    public let label: String

    public init(friday: String, sunday: String, label: String) {
        self.friday = friday
        self.sunday = sunday
        self.label = label
    }

    public func contains(nightDate: String) -> Bool {
        let d = String(nightDate.prefix(10))
        return d >= friday && d <= sunday
    }
}

/// One week's nights, Monday to Sunday, by the night's own date.
public struct WeekWindow: Equatable, Sendable {
    /// "yyyy-MM-dd".
    public let start: String
    public let end: String
    /// "mon, dec 7 – sun, dec 13".
    public let label: String

    public init(start: String, end: String, label: String) {
        self.start = start
        self.end = end
        self.label = label
    }

    public func contains(nightDate: String) -> Bool {
        let d = String(nightDate.prefix(10))
        return d >= start && d <= end
    }
}

// MARK: - Copy

/// Every line the week's rhythm says. Copy invites: "an idea", "Add to my night", "Send the
/// plan", "Out last week? Add it". No pressure, no countdown, nothing about who stayed in.
public enum WeekCopy {
    public static let recapTitleYours = "Your week"
    public static let recapTitleQuiet = "Last week"
    public static let addRowTitle = "Out last week?"
    public static let addRowLine = "Add it and it joins your week."
    public static let addRowButton = "Add it"

    public static let labelLatest = "latest"
    public static let labelUnseen = "earlier \u{00B7} you haven't seen these"
    public static let labelPublic = "from public nights near your places"
    public static let labelPicks = "Lore picks in your neighborhoods"
    public static let pickLine = "Lore pick"

    public static let fromSaved = "from your saved places"
    public static let buildTitle = "Build your night"
    public static let ideaTitle = "An idea for tonight"
    public static let weekendTitle = "An idea for this weekend"
    /// "from Ava's night"
    public static func fromNight(_ name: String) -> String { "from \(name)\u{2019}s night" }

    public static let storyKicker = "your week"
    public static let storyTitleCrawl = "Your crawl, as a card"
    public static let storyTitleNight = "Your night, as a card"
    public static let storyLine = "Ready for your Story or the group chat"
    public static let highlightKicker = "weekend highlight"

    public static let onThisDayKicker = "on this day"

    public static let caughtUpTitle = "You're all caught up"
    public static let caughtUpLine = "That's every night from your friends this week."
    public static let browseExplore = "Browse nights and places in Explore"

    // Explore.
    public static let trendingLine = "Up this weekend"
    public static let saved = "saved"
    public static let oftenNext = "often next"
    public static let then = "then"
    public static let addToNight = "Add to my night"
    public static let addFine = "It becomes a draft night. Change anything."
    public static let openDraft = "Open your draft night"
    public static let addedFine = "Added. Only you can see it."
    public static let addedToast = "Added as a draft night"
    /// The plan wasn't added: a night you started logging is never replaced.
    public static let draftKeptToast = "You have a draft night already, so that one stays."
    public static let planFailedToast = "Couldn't add that plan. Try again."
    public static let mapLegend = "your saved places"

    // The draft night and Send the plan.
    public static let draftTag = "draft \u{00B7} only you can see it"
    /// The same, while your draft night is another one.
    public static let planTag = "only you can see it"
    public static let sendTitle = "Send the plan"
    public static let sendLine = "only friends you send it to can join"
    public static let sendButton = "Send"
    public static let sendSheetTitle = "send the plan"
    public static let sendInMessages = "Send in Messages"
    public static let sendMore = "More"
    public static let sendFine = "Only friends you send it to can join. You confirm who came when you log the night."
    public static let tapToJoin = "tap to join"
    public static let stopsLabel = "stops"
    public static let readyTitle = "Ready to log afterwards."
    public static let readyLine = " The stops are already in, so tomorrow it's a few taps: the gut take, a photo."

    /// "Sam's favorite".
    public static func favorite(_ name: String) -> String { "\(name)'s favorite" }

    /// "Saved Bar Pisellino to Want to try".
    public static func savedToast(_ place: String) -> String { "Saved \(place) to Want to try" }
    public static let removedToast = "Removed from Want to try"
    public static let saveFailedToast = "Couldn't save that place. Try again."
    /// A place with no spot known, tapped: the map can't go there.
    public static let noSpotToast = "That place isn't on the map yet."
    public static let removeFailedToast = "Couldn't remove that place. Try again."
}

// MARK: - Nights

/// A stop, as the week's rhythm reads it.
public struct WeekStop: Equatable, Hashable, Sendable {
    public let name: String
    public var area: String?
    public var highlight: Bool
    public var latitude: Double?
    public var longitude: Double?
    /// Someone's place: never suggested to anyone.
    public var isPrivate: Bool

    public init(name: String, area: String? = nil, highlight: Bool = false,
                latitude: Double? = nil, longitude: Double? = nil, isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        self.name = name
        self.area = area
        self.highlight = highlight
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The place's key: its name, lowercased, with spacing collapsed.
    public var key: String { WeekPlace.key(name) }
}

/// A posted night: yours, or one you can already read.
public struct WeekNight: Equatable, Identifiable, Sendable {
    public let id: String
    public let ownerId: String
    /// "Sam". "you" never goes here: `isMine` says so.
    public let ownerName: String
    public let isMine: Bool
    public let title: String
    /// "yyyy-MM-dd".
    public let nightDate: String
    /// Who was there, other than the owner.
    public var withNames: [String]
    public var stops: [WeekStop]
    /// Your own nights: the night's rank among your nights (1 is your best). Nil if unranked.
    public var ownRank: Int?
    /// The night's score out of 10, when known.
    public var score: Double?
    /// A friend's night you're tagged on and haven't ranked a copy of: its card asks for your
    /// take, so the feed keeps it even when it's also a recap tile.
    public var needsMyTake: Bool

    public init(id: String, ownerId: String, ownerName: String, isMine: Bool, title: String, nightDate: String,
                withNames: [String] = [], stops: [WeekStop] = [], ownRank: Int? = nil, score: Double? = nil,
                needsMyTake: Bool = false) {
        self.id = id
        self.ownerId = ownerId
        self.ownerName = ownerName
        self.isMine = isMine
        self.title = title
        self.nightDate = nightDate
        self.withNames = withNames
        self.stops = stops
        self.ownRank = ownRank
        self.score = score
        self.needsMyTake = needsMyTake
    }

    /// The area most of the night's stops were in. Nil when none says.
    public var area: String? {
        let areas = stops.compactMap { $0.area?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return WeekPlace.mostCommon(areas)
    }
}

// MARK: - Monday: the week's recap

/// The one recap of last week (Noah and Ben, Dec 28 2026): your night beside your friends', a curated
/// look, not a feed. Its sheet has your own numbers (`WeeklyRecap`) and Share. It took the place of two:
/// this one, of the weekend only, and a card on the Nights tab.
public struct WeekRecap: Equatable, Sendable {
    /// You logged a night last week: it leads, beside your friends' nights.
    public let hasYourNight: Bool
    /// "Your week" or "Last week".
    public let title: String
    /// "mon, dec 7 – sun, dec 13".
    public let dates: String
    /// "Your crawl with Sam and Ava made #2 of your nights. Your friends posted six more."
    public let line: String
    /// Up to three tiles; the first is the big one.
    public let tiles: [WeekNight]
    /// Friends' names for the faces in the footer, up to four.
    public let faces: [String]
    /// The footer's bold part ("Jake's" or "3 more") and the rest (" Sunday and 3 more" or
    /// " from Sam and Ben"). Both empty when every night is a tile.
    public let footLead: String
    public let footRest: String
    /// "All 7".
    public let allLabel: String
    /// Every night of the week, yours and your friends'.
    public let total: Int

    /// The one warm row over the recap when you logged nothing: "Out last week? Add it".
    public var showsAddRow: Bool { !hasYourNight }

    /// The tile's meta: "you · Sat" or "Ava · Fri".
    public static func tileMeta(_ night: WeekNight) -> String {
        (night.isMine ? "you" : night.ownerName) + " \u{00B7} " + WeekRhythm.weekday(ofNightDate: night.nightDate, short: true)
    }

    /// What VoiceOver reads for a tile: "Your night, WV Holiday Bar Crawl, Saturday, with Sam and Ava".
    public static func tileLabel(_ night: WeekNight) -> String {
        var parts = [(night.isMine ? "Your" : night.ownerName + "'s") + " night", night.title,
                     WeekRhythm.weekday(ofNightDate: night.nightDate)]
        if !night.withNames.isEmpty { parts.append("with " + joinedNames(night.withNames)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// A rank is only said when it flatters the night (docs/emotion-guardrails.md, Reveal).
    public static let rankShownUpTo = 5

    /// The recap for `window`, from your nights and the friends' nights you can read, in the
    /// order they came (the feed's own order). Nil when nobody posted a night that week.
    public static func make(nights: [WeekNight], window: WeekWindow) -> WeekRecap? {
        var seen = Set<String>()
        let inWindow = nights.filter { window.contains(nightDate: $0.nightDate) && seen.insert($0.id).inserted }
        guard !inWindow.isEmpty else { return nil }
        let mine = inWindow.filter(\.isMine)
        let friends = inWindow.filter { !$0.isMine }
        let best = mine.min { ($0.ownRank ?? Int.max) < ($1.ownRank ?? Int.max) }

        // The tiles: your best night first, then friends' nights, one per friend while there are
        // enough friends.
        var tiles: [WeekNight] = best.map { [$0] } ?? []
        var owners = Set<String>()
        for n in friends where tiles.count < 3 && owners.insert(n.ownerId.lowercased()).inserted { tiles.append(n) }
        for n in friends where tiles.count < 3 && !tiles.contains(where: { $0.id == n.id }) { tiles.append(n) }
        if best == nil, tiles.count < 3 {
            for n in mine where tiles.count < 3 { tiles.append(n) }
        }
        let tileIds = Set(tiles.map(\.id))
        let rest = inWindow.filter { !tileIds.contains($0.id) }

        var faceNames: [String] = []
        for n in friends where !faceNames.contains(n.ownerName) { faceNames.append(n.ownerName) }
        let faces = Array(faceNames.prefix(4))

        let line: String
        var footLead = ""
        var footRest = ""
        if let best {
            let noun = best.title.lowercased().contains("crawl") ? "crawl" : "night"
            let with = best.withNames.isEmpty ? "" : " with " + joinedNames(best.withNames)
            var first = "Your \(noun)\(with)"
            if let rank = best.ownRank, rank <= rankShownUpTo {
                first += " made #\(rank) of your nights."
            } else {
                let day = WeekRhythm.weekday(ofNightDate: best.nightDate)
                first += day.isEmpty ? "." : ", on \(day)."
            }
            // Only friends' nights: a second night of your own isn't one they posted.
            line = friends.isEmpty ? first : first + " Your friends posted \(numberWord(friends.count)) more."
            // The footer leads with the latest night that isn't a tile, the last given on a tie:
            // "Jake's Sunday and 3 more".
            if let lead = rest.reversed().max(by: { $0.nightDate < $1.nightDate }) {
                footLead = lead.isMine ? "Your" : lead.ownerName + "'s"
                footRest = " " + WeekRhythm.weekday(ofNightDate: lead.nightDate)
                if rest.count > 1 { footRest += " and \(rest.count - 1) more" }
            }
        } else {
            var names: [String] = []
            for n in inWindow where !names.contains(n.ownerName) { names.append(n.ownerName) }
            let who = names.count > 4
                ? names.prefix(4).joined(separator: ", ") + " and \(names.count - 4) more"
                : joinedNames(names)
            let n = inWindow.count
            var first = n == 1 ? "\(who) posted one night" : "\(who) posted \(numberWord(n)) nights"
            let areas = inWindow.compactMap(\.area)
            if n > 1, let top = WeekPlace.mostCommon(areas), areas.filter({ $0 == top }).count * 2 > n {
                first += ", most of them " + WeekRhythm.inArea(top)
            }
            line = first + "."
            if !rest.isEmpty {
                var restNames: [String] = []
                for r in rest where !restNames.contains(r.ownerName) { restNames.append(r.ownerName) }
                footLead = "\(rest.count) more"
                footRest = " from " + joinedNames(restNames)
            }
        }
        return WeekRecap(hasYourNight: best != nil, title: best != nil ? WeekCopy.recapTitleYours : WeekCopy.recapTitleQuiet,
                            dates: window.label, line: line, tiles: tiles, faces: faces,
                            footLead: footLead, footRest: footRest, allLabel: "All \(inWindow.count)",
                            total: inWindow.count)
    }
}

// MARK: - The feed below the lead

/// The feed's bands, in order. Each keeps the feed's own ranking inside it.
public enum WeekFeedBand: String, Hashable, Sendable {
    /// Friends' recent nights (on Monday, the weekend's nights that aren't tiles, and any tile
    /// that still needs your take).
    case recent
    /// Friends' older nights you haven't seen.
    case unseen
    /// Public nights on public accounts: friends of friends, and people who log your places.
    case publicNights
    /// Nights you've seen, once everything new has been shown (`SeenAgain`).
    case seenAgain
}

/// One row of the feed under the day's lead.
public enum WeekFeedItem: Hashable, Sendable {
    case label(String)
    case night(id: String, band: WeekFeedBand)
    /// The day's row, mixed in once (`WeekDayRow`).
    case dayRow
    /// "People you might know", a trending night and a Lore pick, mixed in (`FeedMix`).
    case people
    case trending
    case lorePick
    /// One "On this day" night of your own.
    case onThisDay
    /// The Lore picks shelf (its label comes with it).
    case picks
    /// "You're all caught up", and a row into Explore. Always last: never a dead end.
    case caughtUp
}

public enum WeekFeed {
    /// The day's row lands after this many posts.
    public static let dayRowAfter = 6

    /// Splits the friends' nights into the recent band and the older ones you haven't seen. The
    /// recent band is everything since the lens began: from last Friday on Monday to Wednesday
    /// (without the recap's tiles, unless one still needs your take), from Monday on Thursday and
    /// Friday, and from Thursday at the weekend. An older night you've already seen comes back
    /// after everything new (`SeenAgain`). The order inside each band is the order given.
    public static func bands(_ nights: [WeekNight], lens: WeekLens, now: Date, calendar: Calendar,
                             weekend: WeekendWindow?, tileIds: Set<String>, seen: Set<String>)
        -> (recent: [WeekNight], unseen: [WeekNight], seen: [WeekNight]) {
        let since: String
        let weekday = calendar.component(.weekday, from: WeekRhythm.lensDay(now, calendar: calendar))
        switch lens {
        case .yourWeekend:
            since = weekend?.friday ?? WeekRhythm.lastWeekend(before: now, calendar: calendar).friday
        case .savedPlaces:
            // Back to Monday (weekday 2).
            since = WeekRhythm.dayString(now, offset: -((weekday + 5) % 7), calendar: calendar)
        case .tonight:
            // Back to Thursday (weekday 5): Saturday is 2 days on, Sunday 3.
            since = WeekRhythm.dayString(now, offset: weekday == 1 ? -3 : -(weekday - 5), calendar: calendar)
        }
        var recent: [WeekNight] = []
        var unseen: [WeekNight] = []
        var before: [WeekNight] = []
        var ids = Set<String>()
        for n in nights where (n.needsMyTake || !tileIds.contains(n.id)) && ids.insert(n.id).inserted {
            if String(n.nightDate.prefix(10)) >= since {
                recent.append(n)
            } else if !seen.contains(n.id.lowercased()) {
                unseen.append(n)
            } else {
                before.append(n)
            }
        }
        return (recent, unseen, before)
    }

    /// The rows under the lead: each band under its label (the nights you've seen, `seenAgain`,
    /// always after everything new), the day's row after the 6th post, and once every
    /// source has run out, one "On this day", the picks and "You're all caught up".
    ///
    /// What's mixed in (`FeedMix`, the day's row) is never first, never two in a row, never between a
    /// label and its first night, and keeps `FeedMix.gap` nights apart.
    public static func items(recent: [String], unseen: [String], publicNights: [String], lens: WeekLens,
                             seenAgain: [String] = [], hasDayRow: Bool, hasPeople: Bool = false,
                             extra: WeekFeedItem? = nil, hasOnThisDay: Bool, hasPicks: Bool,
                             finished: Bool) -> [WeekFeedItem] {
        var out: [WeekFeedItem] = []
        var posts = 0
        var waiting: [(item: WeekFeedItem, after: Int)] = []
        if hasPeople { waiting.append((.people, FeedMix.peopleAfter)) }
        if let extra { waiting.append((extra, FeedMix.extraAfter)) }
        if hasDayRow { waiting.append((.dayRow, dayRowAfter)) }
        var lastMixed: Int?
        func mixIn() {
            guard let next = waiting.first, posts >= next.after, lastMixed.map({ posts - $0 >= FeedMix.gap }) ?? true
            else { return }
            out.append(next.item)
            waiting.removeFirst()
            lastMixed = posts
        }
        func add(_ ids: [String], band: WeekFeedBand, label: String) {
            guard !ids.isEmpty else { return }
            mixIn()
            out.append(.label(label))
            for (i, id) in ids.enumerated() {
                if i > 0 { mixIn() }
                out.append(.night(id: id, band: band))
                posts += 1
            }
        }
        add(recent, band: .recent, label: WeekCopy.labelLatest)
        add(unseen, band: .unseen, label: WeekCopy.labelUnseen)
        add(publicNights, band: .publicNights, label: WeekCopy.labelPublic)
        add(seenAgain, band: .seenAgain, label: SeenAgainCopy.label)
        guard finished else { return out }
        // A short feed still gets one of them after its last post (never right under the lead). The
        // trending night waits for a longer one.
        if posts > 0, lastMixed != posts, let short = waiting.first(where: { $0.item != extra }) { out.append(short.item) }
        if hasOnThisDay { out.append(.onThisDay) }
        if hasPicks { out.append(.picks) }
        out.append(.caughtUp)
        return out
    }

    /// Your own night from this day in an earlier year, the most recent year first. Nil if none.
    public static func onThisDay(_ mine: [WeekNight], now: Date, calendar: Calendar) -> WeekNight? {
        let today = WeekRhythm.dayString(now, calendar: calendar)
        let monthDay = String(today.dropFirst(5).prefix(5))
        return mine.filter { $0.isMine && String($0.nightDate.dropFirst(5).prefix(5)) == monthDay
                             && String($0.nightDate.prefix(10)) < today }
            .max { $0.nightDate < $1.nightDate }
    }

    /// "on this day · 2025".
    public static func onThisDayKicker(_ night: WeekNight) -> String {
        WeekCopy.onThisDayKicker + " \u{00B7} " + String(night.nightDate.prefix(4))
    }

    /// "#4 of your nights", only for a night in your top 10. Nil otherwise: a low rank never shows.
    public static func onThisDayRank(_ night: WeekNight) -> String? {
        guard let r = night.ownRank, r <= 10 else { return nil }
        return "#\(r) of your nights"
    }
}

/// Where the feed has got to: the friends' pages, then public nights, then the extras (one
/// "On this day" and the picks). Every source ends, and so does a failed one past the friends'
/// pages, so the feed always reaches "You're all caught up" and never stops on a dead end.
public struct WeekFeedPaging: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case friends, publicNights, extras
    }

    public private(set) var source: Source = .friends
    public private(set) var finished = false

    public init() {}

    /// What to load next, or nil once the feed has ended.
    public var next: Source? { finished ? nil : source }

    /// A page from `from` came back. `hasMore` false moves on to the next source.
    public mutating func received(from: Source, hasMore: Bool) {
        guard !finished, from == source else { return }
        if from == .extras || !hasMore { advance() }
    }

    /// A page from `from` failed. The friends' pages stay put (the feed offers a retry); the
    /// others are skipped, so a missing server read never blocks the end of the feed.
    public mutating func failed(from: Source) {
        guard !finished, from == source, from != .friends else { return }
        advance()
    }

    private mutating func advance() {
        switch source {
        case .friends: source = .publicNights
        case .publicNights: source = .extras
        case .extras: finished = true
        }
    }
}

/// A public night in the feed's third band, with its quiet source line.
public struct WeekPublicNight: Equatable, Sendable {
    public let night: WeekNight
    /// Why it's here: "from people who go to Smalls" or "a friend of Ava's".
    public let source: String

    public init(night: WeekNight, source: String) {
        self.night = night
        self.source = source
    }

    public static func viaPlace(_ place: String) -> String { "from people who go to \(place)" }
    public static func viaFriend(_ friend: String) -> String { "a friend of \(friend)'s" }

    /// Only public nights on public accounts, never yours or a friend's (they're in the bands
    /// above), each once, each at least 3 hours old.
    public static func eligible(_ nights: [(night: WeekPublicNight, isPublic: Bool, accountPublic: Bool, postedAt: Date)],
                                friendIds: Set<String>, myId: String, now: Date) -> [WeekPublicNight] {
        var seen = Set<String>()
        return nights.filter { row in
            row.isPublic && row.accountPublic
                && now.timeIntervalSince(row.postedAt) >= 3 * 3600
                && !friendIds.contains(row.night.night.ownerId.lowercased())
                && row.night.night.ownerId.lowercased() != myId.lowercased()
                && seen.insert(row.night.night.id).inserted
        }.map(\.night)
    }
}

// MARK: - Places, favorites and "often next"

/// A place the plan and the cards can name.
public struct WeekPlace: Equatable, Hashable, Sendable {
    public let name: String
    public var area: String?
    /// "wine bar", "live music".
    public var kind: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(name: String, area: String? = nil, kind: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name
        self.area = area
        self.kind = kind
        self.latitude = latitude
        self.longitude = longitude
    }

    public var key: String { Self.key(name) }

    /// Its spot on the map, when it has a real one.
    public var coordinate: ExploreCoordinate? {
        guard let latitude, let longitude else { return nil }
        let c = ExploreCoordinate(latitude: latitude, longitude: longitude)
        return c.isValid ? c : nil
    }

    /// A name's key: lowercased, trimmed, spacing collapsed, curly apostrophes made straight.
    public static func key(_ name: String) -> String {
        name.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The most common value, the first one seen winning a tie. Nil when empty.
    static func mostCommon(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        var best: String?
        for v in values where best == nil || counts[v, default: 0] > counts[best!, default: 0] { best = v }
        return best
    }
}

public enum WeekPlaces {
    /// Where people went right after each place: for every place key, the places that followed it,
    /// most people first. Each person counts once per pair, and a pair needs `minPeople`
    /// different people (`algo_params` on the server; 2 for friends' nights on the phone).
    public static func nextTable(_ nights: [WeekNight], minPeople: Int = 2) -> [String: [String]] {
        var people: [String: [String: Set<String>]] = [:]
        var firstSeen: [String: [String: Int]] = [:]
        var order = 0
        for n in nights {
            let keys = n.stops.map(\.key)
            guard keys.count >= 2 else { continue }
            for i in 0..<(keys.count - 1) where keys[i] != keys[i + 1] {
                people[keys[i], default: [:]][keys[i + 1], default: []].insert(n.ownerId.lowercased())
                if firstSeen[keys[i], default: [:]][keys[i + 1]] == nil {
                    firstSeen[keys[i], default: [:]][keys[i + 1]] = order
                    order += 1
                }
            }
        }
        var out: [String: [String]] = [:]
        for (from, tos) in people {
            let kept = tos.filter { $0.value.count >= minPeople }
            guard !kept.isEmpty else { continue }
            out[from] = kept.keys.sorted { a, b in
                let ca = kept[a]?.count ?? 0, cb = kept[b]?.count ?? 0
                if ca != cb { return ca > cb }
                return (firstSeen[from]?[a] ?? 0) < (firstSeen[from]?[b] ?? 0)
            }
        }
        return out
    }

    /// Friends' favorites: for each place, the friend whose favorite it is, from nights you can
    /// read. A favorite is a stop they starred, or a stop on a night they scored 8 or more; the
    /// friend who did that most often wins the place, the first seen on a tie. Never a score.
    public static func favorites(_ nights: [WeekNight]) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        var names: [String] = []
        for n in nights where !n.isMine {
            for s in n.stops where s.highlight || (n.score ?? 0) >= 8 {
                counts[s.key, default: [:]][n.ownerName, default: 0] += 1
                if !names.contains(n.ownerName) { names.append(n.ownerName) }
            }
        }
        var out: [String: String] = [:]
        for (place, byName) in counts {
            var best: String?
            for name in names where byName[name] != nil {
                if best == nil || byName[name, default: 0] > byName[best!, default: 0] { best = name }
            }
            if let best { out[place] = best }
        }
        return out
    }

    /// A place card's line: whose favorite it is, that you saved it, or what the crowd says.
    public static func why(_ place: String, favorites: [String: String], saved: Set<String>, crowd: String) -> String {
        let key = WeekPlace.key(place)
        if let f = favorites[key] { return WeekCopy.favorite(f) }
        if saved.contains(key) { return WeekCopy.saved }
        return crowd
    }

}

/// The nights that can start at one of your saved places: each start with where people went next
/// (`WeekPlaces.nextTable`). Empty when no saved place leads anywhere yet.
public struct SavedPlacePlans: Equatable, Sendable {
    /// The places to start from, as you saved them.
    public private(set) var starts: [WeekPlace] = []
    /// By the start's key.
    public private(set) var plans: [String: NightPlan] = [:]
    public private(set) var favorites: [String: String] = [:]

    public init() {}

    /// `nights` are yours and the friends' nights you can read; `places` the others Lore can name.
    public static func make(saved: [WeekPlace], nights: [WeekNight], places: [WeekPlace]) -> SavedPlacePlans {
        var made = SavedPlacePlans()
        guard !saved.isEmpty else { return made }
        let visited = nights.flatMap { night in
            night.stops.map { WeekPlace(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude) }
        }
        let known = Dictionary((visited + places).map { ($0.key, $0) }, uniquingKeysWith: { a, b in a.area == nil ? b : a })
        let table = WeekPlaces.nextTable(nights)
        made.favorites = WeekPlaces.favorites(nights)
        for place in saved where made.plans[place.key] == nil {
            let start = WeekPlace(name: place.name, area: place.area ?? known[place.key]?.area, kind: place.kind,
                                  latitude: place.latitude, longitude: place.longitude)
            guard let plan = NightPlan.make(start: start, next: table, places: known) else { continue }
            made.starts.append(start)
            made.plans[start.key] = plan
        }
        return made
    }

    /// The plan from the start you picked, else from the first.
    public func plan(from key: String?) -> NightPlan? {
        key.flatMap { plans[$0] } ?? starts.first.flatMap { plans[$0.key] }
    }
}

/// The one trending row: the neighbourhood that's up, its places, and one quiet bucket.
public struct WeekTrendRow: Equatable, Sendable {
    public let area: String
    public let places: [String]
    /// "10+", only when the server sends a bucket. Never an exact count.
    public let bucket: String?

    public init(area: String, places: [String], bucket: String? = nil) {
        self.area = area
        self.places = places
        self.bucket = bucket
    }

    /// "Up this weekend · Attaboy, Double Chicken Please".
    public var line: String {
        ([WeekCopy.trendingLine] + [places.joined(separator: ", ")].filter { !$0.isEmpty }).joined(separator: " \u{00B7} ")
    }

    /// Buckets are 3+, 10+ or 20+; anything else is dropped.
    public static func bucket(_ raw: String?) -> String? {
        guard let raw, ["3+", "10+", "20+"].contains(raw) else { return nil }
        return raw
    }
}

// MARK: - The plan

/// A night from a saved place: where to start, then where people often went next.
public struct NightPlan: Equatable, Sendable {
    public let start: WeekPlace
    /// Up to two more stops, or all the rest of a night someone is copying.
    public let next: [WeekPlace]
    /// Made from a night ("Try this night"): its stops aren't your saved places or where people
    /// often go next, so nothing says so.
    public private(set) var isCopy = false

    public init(start: WeekPlace, next: [WeekPlace]) {
        self.start = start
        self.next = next
    }

    public var stops: [WeekPlace] { [start] + next }

    /// Builds the plan from a start, the "often next" table and the places Lore can name. The
    /// second stop is where people most often went after the start; the third is where they went
    /// after that (or the start's second most common next). Nil with nowhere to go next: a plan
    /// is at least two stops.
    public static func make(start: WeekPlace, next table: [String: [String]], places: [String: WeekPlace],
                            maxStops: Int = 3) -> NightPlan? {
        var keys = [start.key]
        func pick(_ candidates: [String]) -> String? { candidates.first { !keys.contains($0) } }
        guard let a = pick(table[start.key] ?? []) else { return nil }
        keys.append(a)
        if maxStops >= 3, let b = pick(table[a] ?? []) ?? pick(table[start.key] ?? []) { keys.append(b) }
        let named = keys.dropFirst().map { places[$0] ?? WeekPlace(name: $0) }
        return NightPlan(start: start, next: Array(named))
    }

    /// "Try this night": a night's stops, in its order. Someone's place is never one of them, nor is
    /// a stop with no name; two in a row at one place are one stop. Nil with none left.
    public static func copy(of stops: [(place: WeekPlace, isPrivate: Bool)]) -> NightPlan? {
        var kept: [WeekPlace] = []
        for stop in stops where !stop.isPrivate {
            let key = stop.place.key
            if !key.isEmpty && key != kept.last?.key { kept.append(stop.place) }
        }
        // As many as a plan takes on the server.
        kept = Array(kept.prefix(PlanJoinRules.maxStops))
        guard let first = kept.first else { return nil }
        var plan = NightPlan(start: first, next: Array(kept.dropFirst()))
        plan.isCopy = true
        return plan
    }

    /// The same, from a night on Explore. Its stops with no spot on the map are in it too, by name.
    public static func copy(of route: ExploreRoute) -> NightPlan? {
        var placed = route.stops
        let names = route.stopNames.isEmpty ? route.stops.map(\.name) : route.stopNames
        let stops: [(place: WeekPlace, isPrivate: Bool)] = names.map { name in
            guard let i = placed.firstIndex(where: { $0.name == name }) else {
                return (WeekPlace(name: name), false)
            }
            let at = placed.remove(at: i).coordinate
            return (WeekPlace(name: name, area: at.nearestNeighborhood, latitude: at.latitude, longitude: at.longitude), false)
        }
        return copy(of: stops)
    }

    /// The Thursday lead row: "Joe's Pub, then Jake's favorite, Amor y Amargo".
    public func buildLine(favorites: [String: String]) -> String {
        guard let a = next.first else { return start.name }
        if let f = favorites[a.key] { return "\(start.name), then \(WeekCopy.favorite(f)), \(a.name)" }
        return "\(start.name), then \(a.name)"
    }

    /// The Saturday lead row: "Bar Pisellino, then Employees Only and Smalls".
    public var ideaLine: String {
        next.isEmpty ? start.name : "\(start.name), then " + joinedNames(next.map(\.name))
    }

    /// The day row's line: "then Ava's favorite, Smalls" or "then Union Pool and Baby's All Right".
    public func orStartLine(favorites: [String: String]) -> String {
        if next.count == 1 || next.first.map({ favorites[$0.key] != nil }) == true, let a = next.first {
            return "then " + (favorites[a.key].map { WeekCopy.favorite($0) + ", " } ?? "") + a.name
        }
        return "then " + joinedNames(next.map(\.name))
    }

    /// The plan's list lines: "saved · wine bar", "often next · Sam's favorite", "then".
    public func listMeta(_ index: Int, favorites: [String: String]) -> String {
        let place = stops[index]
        if index == 0 { return [WeekCopy.saved, place.kind].compactMap { $0 }.joined(separator: " \u{00B7} ") }
        let base = index == 1 ? WeekCopy.oftenNext : WeekCopy.then
        return favorites[place.key].map { base + " \u{00B7} " + WeekCopy.favorite($0) } ?? base
    }

    /// The draft night's stop lines: "saved", "Sam's favorite", "often next", "then".
    /// A copied night's say their neighborhood, or nothing.
    public func draftMeta(_ index: Int, favorites: [String: String]) -> String {
        if isCopy { return stops[index].area ?? "" }
        if index == 0 { return WeekCopy.saved }
        if let f = favorites[stops[index].key] { return WeekCopy.favorite(f) }
        return index == 1 ? WeekCopy.oftenNext : WeekCopy.then
    }

    /// When the night starts: 9 PM on a Friday or Saturday, 8 PM otherwise.
    public static func startHour(weekday: Int) -> Int { weekday == 6 || weekday == 7 ? 21 : 20 }

    /// "9 PM".
    public static func hourLabel(_ hour: Int) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "\(h) " + (hour < 12 ? "AM" : "PM")
    }

    /// The draft's title: "Saturday in the West Village", or "Saturday at Bar Pisellino" when
    /// the start's neighbourhood isn't known.
    public func title(weekday: String) -> String {
        if let area = start.area, !area.isEmpty { return weekday + " " + WeekRhythm.inArea(area) }
        return "\(weekday) at \(start.name)"
    }

    /// "Sat, Dec 19 · starts around 9 PM at Bar Pisellino".
    public func subtitle(dateLabel: String, hour: Int) -> String {
        "\(dateLabel) \u{00B7} starts around \(Self.hourLabel(hour)) at \(start.name)"
    }

    /// The plan card's kicker: "sat, dec 19 · from 9 pm".
    public static func cardKicker(dateLabel: String, hour: Int) -> String {
        "\(dateLabel) \u{00B7} from \(hourLabel(hour))".lowercased()
    }

    /// What goes to Messages with the card: the title, the time, the stops, and the join link
    /// when there is one. Places only: nobody's name.
    public func shareText(title: String, dateLabel: String, hour: Int, link: String?) -> String {
        Self.shareText(title: title, when: "\(dateLabel), from \(Self.hourLabel(hour))", stopNames: stops.map(\.name), link: link)
    }

    static func shareText(title: String, when: String?, stopNames: [String], link: String?) -> String {
        var lines = [title] + [when].compactMap { $0 }
        for (i, name) in stopNames.enumerated() { lines.append("\(i + 1). \(name)") }
        if let link { lines.append("Join on Lore: \(link)") }
        return lines.joined(separator: "\n")
    }

    /// The plan card, read as one image: "Plan card: Saturday in the West Village, Sat, Dec 19
    /// from 9 PM: Bar Pisellino, then Employees Only, then Smalls."
    public func cardLabel(title: String, dateLabel: String, hour: Int) -> String {
        "Plan card: \(title), \(dateLabel) from \(Self.hourLabel(hour)): " + stops.map(\.name).joined(separator: ", then ") + "."
    }
}

/// Who can join a plan from 1.0 or 1.0.1, the same rules as `join_plan` on the server
/// (supabase/migrations/20261220120100_plan_joins.sql): only someone its owner follows who holds the
/// link, never the owner, never across a block, never once it has expired. From 1.1 whoever holds a
/// plan's link can join (`PlanInvite`), so a join is only ever a suggestion: on "Who was there?" the
/// people you follow are pre-picked (`preselected`), anyone else is there to tap, and you confirm who
/// came. Nobody can add themselves to your night.
public enum PlanJoinRules {
    public static func canJoin(joinerId: String, ownerId: String, ownerFollowsJoiner: Bool,
                               blockedEitherWay: Bool, expiresAt: Date, now: Date) -> Bool {
        joinerId.lowercased() != ownerId.lowercased() && ownerFollowsJoiner && !blockedEitherWay && now < expiresAt
    }

    /// A plan link lasts this long (3 days), long enough for the night and the morning after.
    public static let lifetime: TimeInterval = 3 * 24 * 3600

    /// The people to pre-pick on "Who was there?": the ones who joined whom the plan's owner follows,
    /// each once, minus anyone already tagged. A link can be passed on, so a stranger is never picked.
    /// `followedIds` nil: it isn't known who the owner follows, so nobody is. Still just a suggestion
    /// until you save.
    public static func preselected(joinedIds: [String], followedIds: Set<String>?, alreadyTagged: Set<String>) -> [String] {
        let followed = Set((followedIds ?? []).map { $0.lowercased() })
        var seen = Set(alreadyTagged.map { $0.lowercased() })
        return joinedIds.filter { followed.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
    }

    /// A plan's title as `night_plans` takes it: 1 to 80 characters. Postgres counts code points, and
    /// one emoji on screen can be several, so whole characters come off until it fits.
    public static func title(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.unicodeScalars.count > 80 { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "A plan" : t
    }

    /// The most stops `night_plans` takes.
    public static let maxStops = 12

    /// A plan's stops as `night_plans` takes them: the first 12 names, without blank ones.
    public static func stopNames(_ raw: [String]) -> [String] {
        Array(raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(maxStops))
    }

    /// A share token is 32 lowercase hex characters (the server makes it).
    public static func isToken(_ s: String) -> Bool {
        s.count == 32 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}

// MARK: - The day's row

/// The row mixed in once below the lead, different each day.
public struct WeekDayRow: Equatable, Sendable {
    public let kicker: String
    public let title: String
    public let line: String

    public init(kicker: String, title: String, line: String) {
        self.kicker = kicker
        self.title = title
        self.line = line
    }

    /// Monday with your night: your night, as a card for your Story ("Your crawl, as a card").
    public static func story(_ yours: WeekNight) -> WeekDayRow {
        WeekDayRow(kicker: WeekCopy.storyKicker,
                   title: yours.title.lowercased().contains("crawl") ? WeekCopy.storyTitleCrawl : WeekCopy.storyTitleNight,
                   line: WeekCopy.storyLine)
    }

    /// Monday without one: the weekend's trending neighbourhood ("The Lower East Side was up").
    public static func highlight(_ trend: WeekTrendRow) -> WeekDayRow {
        let name = WeekRhythm.withArticle(trend.area)
        let title = String(name.prefix(1)).uppercased() + String(name.dropFirst()) + " was up"
        return WeekDayRow(kicker: WeekCopy.highlightKicker, title: title,
                          line: joinedNames(trend.places))
    }

    /// Thursday to Sunday: another saved place to start from ("Or start at Dante").
    public static func orStart(_ plan: NightPlan, favorites: [String: String]) -> WeekDayRow {
        WeekDayRow(kicker: WeekCopy.fromSaved, title: "Or start at \(plan.start.name)", line: plan.orStartLine(favorites: favorites))
    }
}

// MARK: - Saved places on the map

/// A saved place as a small dot on the map.
public struct SavedPlaceDot: Equatable, Hashable, Sendable {
    public let name: String
    public let latitude: Double
    public let longitude: Double

    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The most dots drawn at once.
    public static let limit = 60

    /// Your open Want to try places with a real location, each once (same name within ~50 m),
    /// newest first as given. Done ones and places with no coordinates (or 0, 0) are left out.
    public static func dots(_ rows: [(name: String, latitude: Double?, longitude: Double?, done: Bool)]) -> [SavedPlaceDot] {
        var out: [SavedPlaceDot] = []
        var seen = Set<String>()
        for r in rows where !r.done {
            guard let lat = r.latitude, let lng = r.longitude, lat.isFinite, lng.isFinite,
                  (-90...90).contains(lat), (-180...180).contains(lng), !(lat == 0 && lng == 0) else { continue }
            let key = WeekPlace.key(r.name) + "@" + String(Int((lat * 2000).rounded())) + "," + String(Int((lng * 2000).rounded()))
            guard seen.insert(key).inserted else { continue }
            out.append(SavedPlaceDot(name: r.name, latitude: lat, longitude: lng))
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - Somewhere to go, with no plan to make

/// Thursday to Sunday's lead when no plan can be built from your saved places (`NightPlan.make` needs two
/// people who went from one place to the next): a place you saved, else where a friend has just been,
/// else one of Lore's picks near where you go, a different one each day.
public enum WeekIdea {
    /// A friend's night this many days old is still an idea.
    public static let friendDays = 21

    public static func lead(lens: WeekLens, saved: [WeekPlace], friends: [WeekNight], mine: [WeekNight],
                            catalog: [WeekPlace], places: [String: WeekPlace], now: Date, calendar: Calendar) -> WeekLead? {
        let title = lens == .tonight ? WeekCopy.ideaTitle : WeekCopy.weekendTitle
        func lead(_ kicker: String, _ plan: NightPlan) -> WeekLead {
            let line = plan.next.isEmpty ? [plan.start.name, plan.start.area].compactMap { $0 }.joined(separator: ", ")
                : plan.ideaLine
            return WeekLead(kicker: kicker, title: title, line: line, photoKeys: [plan.start.key], plan: plan, showsStart: true)
        }
        let day = WeekRhythm.lensDay(now, calendar: calendar)
        if let first = saved.first {
            let place = WeekPlace(name: first.name, area: first.area ?? places[first.key]?.area, kind: first.kind,
                                  latitude: first.latitude ?? places[first.key]?.latitude,
                                  longitude: first.longitude ?? places[first.key]?.longitude)
            return lead(WeekCopy.fromSaved, NightPlan(start: place, next: []))
        }
        // Only around where you go or Lore knows: never a faraway friend's bar.
        var areas = Set(catalog.compactMap(\.area))
        for night in mine { areas.formUnion(night.stops.compactMap(\.area)) }
        let been = Set(mine.flatMap { $0.stops.map(\.key) })
        let oldest = WeekRhythm.format("yyyy-MM-dd", calendar.date(byAdding: .day, value: -friendDays, to: day) ?? day, calendar)
        for night in friends.sorted(by: { $0.nightDate > $1.nightDate })
        where String(night.nightDate.prefix(10)) >= oldest && !night.ownerName.isEmpty {
            let open = night.stops.filter { !$0.isPrivate && !$0.key.isEmpty && $0.area.map(areas.contains) ?? false }
            guard let at = open.firstIndex(where: { !been.contains($0.key) }) else { continue }
            let stops = open[at...].prefix(2).map {
                WeekPlace(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude)
            }
            let next = stops.dropFirst().filter { $0.key != stops[0].key }
            return lead(WeekCopy.fromNight(night.ownerName), NightPlan(start: stops[0], next: Array(next)))
        }
        let mineAreas = Set(mine.flatMap { $0.stops.compactMap(\.area) })
        let near = catalog.filter { !been.contains($0.key) && ($0.area.map(mineAreas.contains) ?? false) }
        let list = near.isEmpty ? catalog.filter { !been.contains($0.key) } : near
        guard !list.isEmpty, let number = calendar.ordinality(of: .day, in: .era, for: day) else { return nil }
        return lead(WeekCopy.pickLine, NightPlan(start: list[number % list.count], next: []))
    }
}

// MARK: - The whole feed, for one moment

/// A row in the lead's slot or the day's row: kicker, title, line and two thumbnails.
public struct WeekLead: Equatable, Sendable {
    public let kicker: String
    public let title: String
    public let line: String
    /// The thumbnails: night ids when `photosAreNights`, else place keys.
    public let photoKeys: [String]
    public let photosAreNights: Bool
    /// The plan behind it, for Thursday to Sunday.
    public let plan: NightPlan?
    /// One picture, of where the plan starts, in place of the two thumbnails.
    public let showsStart: Bool

    public init(kicker: String, title: String, line: String, photoKeys: [String], photosAreNights: Bool = false,
                plan: NightPlan? = nil, showsStart: Bool = false) {
        self.showsStart = showsStart
        self.kicker = kicker
        self.title = title
        self.line = line
        self.photoKeys = photoKeys
        self.photosAreNights = photosAreNights
        self.plan = plan
    }
}

/// What the Feed shows, top to bottom, at one moment: the day's lead, then the bands, the day's
/// row, On this day, the picks and the end.
public struct WeekFeedPlan: Equatable, Sendable {
    public let lens: WeekLens
    /// Monday to Wednesday: last week's recap (nil when nobody posted that week, or you closed it).
    public let recap: WeekRecap?
    /// Thursday to Sunday: the plan from a saved place ("Build your night", "An idea for tonight").
    public let lead: WeekLead?
    public let dayRow: WeekLead?
    public let items: [WeekFeedItem]
    public let onThisDay: WeekNight?
    public let picks: [WeekPlace]
    /// A pick's line by place key: a friend's favorite, "saved" or "Lore pick".
    public let pickWhy: [String: String]
    /// The quiet line over a night's card, by night id: a public night's source, what's new on a
    /// night you've seen, or "Popular with your friends".
    public let sources: [String: String]
    /// The older nights you've seen, in the feed's order: what `SeenAgain` makes the day's order from.
    public let seenBefore: [WeekNight]

    /// `nights`: the feed's loaded nights in its order (friends' and yours). `mine`: your own
    /// nights with their ranks, when loaded (else the feed's own are used). `saved`: your Want to
    /// try places, newest first. `publicNights`: the third band, when a source has some.
    /// `catalog`: the curated places. `trend`: the weekend's trending neighbourhood, if known.
    /// `finished`: every source has run out (`WeekFeedPaging.finished`). `seenAgain`: the day's order
    /// of nights you've seen (`SeenAgain.lineup`), once the friends' pages have ended, and
    /// `seenLines` the line over each. Only nights in `nights` that aren't already above show.
    /// `mix`: what's mixed in among the nights. `recapClosed`: you closed this week's recap, so its tiles
    /// are cards again.
    public static func make(nights: [WeekNight], mine: [WeekNight], saved: [WeekPlace], seen: Set<String>,
                            publicNights: [WeekPublicNight], catalog: [WeekPlace], trend: WeekTrendRow?,
                            seenAgain: [String] = [], seenLines: [String: String] = [:], mix: FeedMix = FeedMix(),
                            recapClosed: Bool = false, finished: Bool, now: Date, calendar: Calendar) -> WeekFeedPlan {
        let lens = WeekRhythm.lens(at: now, calendar: calendar)
        let weekend = WeekRhythm.lastWeekend(before: now, calendar: calendar)
        let allMine = mine.isEmpty ? nights.filter(\.isMine) : mine
        let friends = nights.filter { !$0.isMine }

        var recap: WeekRecap?
        if !recapClosed, let week = WeekRhythm.recapWeek(at: now, calendar: calendar) {
            recap = WeekRecap.make(nights: allMine.filter { week.contains(nightDate: $0.nightDate) } + friends, window: week)
        }
        let tileIds = Set(recap?.tiles.map(\.id) ?? [])
        let bands = WeekFeed.bands(nights, lens: lens, now: now, calendar: calendar, weekend: weekend,
                                   tileIds: tileIds, seen: seen)

        let favorites = WeekPlaces.favorites(friends)
        var known: [String: WeekPlace] = [:]
        for p in catalog where known[p.key] == nil { known[p.key] = p }
        for n in nights + allMine {
            for st in n.stops where known[st.key]?.area == nil {
                known[st.key] = WeekPlace(name: st.name, area: st.area, latitude: st.latitude, longitude: st.longitude)
            }
        }
        let table = WeekPlaces.nextTable(nights + allMine)
        let plans: [NightPlan] = saved.compactMap { s in
            let start = WeekPlace(name: s.name, area: s.area ?? known[s.key]?.area, kind: s.kind,
                                  latitude: s.latitude, longitude: s.longitude)
            return NightPlan.make(start: start, next: table, places: known)
        }

        var lead: WeekLead?
        var dayRow: WeekLead?
        func orStart(_ plan: NightPlan) -> WeekLead {
            let row = WeekDayRow.orStart(plan, favorites: favorites)
            return WeekLead(kicker: row.kicker, title: row.title, line: row.line,
                            photoKeys: plan.stops.prefix(2).map(\.key), plan: plan)
        }
        switch lens {
        case .yourWeekend:
            if let r = recap, r.hasYourNight, let yours = r.tiles.first {
                let row = WeekDayRow.story(yours)
                dayRow = WeekLead(kicker: row.kicker, title: row.title, line: row.line,
                                  photoKeys: r.tiles.prefix(2).map(\.id), photosAreNights: true)
            } else if let trend {
                let row = WeekDayRow.highlight(trend)
                dayRow = WeekLead(kicker: row.kicker, title: row.title, line: row.line,
                                  photoKeys: trend.places.prefix(2).map { WeekPlace.key($0) })
            }
        case .savedPlaces:
            if let p = plans.first {
                lead = WeekLead(kicker: WeekCopy.fromSaved, title: WeekCopy.buildTitle, line: p.buildLine(favorites: favorites),
                                photoKeys: p.stops.prefix(2).map(\.key), plan: p)
            }
            if plans.count > 1 { dayRow = orStart(plans[1]) }
        case .tonight:
            if let p = plans.first {
                lead = WeekLead(kicker: WeekCopy.fromSaved, title: WeekCopy.ideaTitle, line: p.ideaLine,
                                photoKeys: p.stops.prefix(2).map(\.key), plan: p)
            }
            if plans.count > 1 { dayRow = orStart(plans[1]) }
        }
        // Thursday to Sunday always opens on somewhere to go, saved places or not.
        if lead == nil, lens != .yourWeekend {
            lead = WeekIdea.lead(lens: lens, saved: saved, friends: friends, mine: allMine, catalog: catalog, places: known,
                                 now: now, calendar: calendar)
        }

        let otd = WeekFeed.onThisDay(allMine, now: now, calendar: calendar)
        // Lore picks in the neighbourhoods you go to (your nights and saved places), else the city's.
        var myAreas = Set<String>()
        for n in allMine { for st in n.stops { if let a = st.area { myAreas.insert(a) } } }
        for s in saved { if let a = s.area ?? known[s.key]?.area { myAreas.insert(a) } }
        let near = catalog.filter { $0.area.map(myAreas.contains) ?? false }
        var seenPick = Set<String>()
        // The pick among the nights isn't on the shelf too.
        var extra: WeekFeedItem?
        switch mix.extra {
        case .crowd?: extra = .trending
        case .pick(let place)?:
            extra = .lorePick
            seenPick.insert(place.key)
        case nil: break
        }
        let picks = Array((near.isEmpty ? catalog : near).filter { seenPick.insert($0.key).inserted }.prefix(6))
        var why: [String: String] = [:]
        // A pick says whose favorite it is, else "Lore pick" (as the mockup's cards do, even for a
        // place you saved: the bookmark already says that).
        for p in picks { why[p.key] = favorites[p.key].map(WeekCopy.favorite) ?? WeekCopy.pickLine }

        var sources: [String: String] = [:]
        for p in publicNights { sources[p.night.id] = p.source }
        // Nights you've seen, never the one "On this day" shows.
        let seenBefore = bands.seen.filter { $0.id != otd?.id }
        let seenIds = Set(seenBefore.map(\.id))
        let again = seenAgain.filter { seenIds.contains($0) }
        for id in again { if let line = seenLines[id] { sources[id] = line } }
        let recent = FeedMix.raise(mix.popular, in: bands.recent.map(\.id))
        let unseen = FeedMix.raise(mix.popular, in: bands.unseen.map(\.id))
        if let popular = mix.popular, recent.contains(popular) || unseen.contains(popular) {
            sources[popular] = FeedMixCopy.popular
        }
        let items = WeekFeed.items(recent: recent, unseen: unseen,
                                   publicNights: publicNights.map(\.night.id), lens: lens, seenAgain: again,
                                   hasDayRow: dayRow != nil, hasPeople: !mix.people.isEmpty, extra: extra,
                                   hasOnThisDay: otd != nil, hasPicks: !picks.isEmpty,
                                   finished: finished)
        return WeekFeedPlan(lens: lens, recap: recap, lead: lead, dayRow: dayRow, items: items, onThisDay: otd,
                            picks: picks, pickWhy: why, sources: sources, seenBefore: seenBefore)
    }

    /// Your own nights ranked by score (1 is your best), the way the recap and On this day read
    /// them. Unscored nights get no rank.
    public static func ranked(_ mine: [WeekNight]) -> [WeekNight] {
        let scored = mine.compactMap { n in n.score.map { (n.id, $0) } }
        return mine.map { n in
            var r = n
            if let s = n.score { r.ownRank = 1 + scored.filter { $0.1 > s }.count }
            return r
        }
    }
}
