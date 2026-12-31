import Foundation
import Combine
import LoreCore

// MARK: - Flattened nights

/// One stop on a night, flattened for stats.
struct StatStop {
    let name: String
    let category: Category
    let subtype: String?
    let area: String?
    let highlight: Bool
    /// Only known for stops ranked on this device. The server stores a score per night, not per stop.
    let score: Double?
    /// The stop's own id, to match the friends tagged at it. Empty when it isn't known.
    var id = ""
    var timeMinutes: Int? = nil
}

/// A night from the local database or from Supabase, in one shape so stats don't care which.
struct StatNight: Identifiable {
    /// Unique across a merged list. Local and server ids are namespaced because `IDGen`
    /// restarts on every launch, so two different nights can share a raw id.
    let id: String
    let nightId: String
    let title: String
    let person: String
    /// The date as stored. Pass it to `formatDateLabel(_:)` for display.
    let date: String
    /// Start of that day, or nil when `date` isn't a full yyyy-MM-dd (the seeded examples).
    /// Undated nights count toward all-time totals but not toward streaks or a year.
    let day: Date?
    let score: Double?
    let stops: [StatStop]
    /// Only me, or on its way there: never in anything that's shared.
    var isOnlyMe = false
}

// `statDay(_:)` lives in LoreCore (DatesAndLabels.swift).

private func statKey(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

extension StatNight {
    /// Nights in the local database, best first, scored from the current rankings.
    static func local(db: AppDatabase, nightScores: [String: Double],
                      stopScores: [String: Double]) -> [StatNight] {
        let ranked = db.eveningRank.compactMap { db.evenings[$0] }
        let rankedIds = Set(db.eveningRank)
        let unranked = db.evenings.values
            .filter { !rankedIds.contains($0.id) }
            .sorted { $0.id < $1.id }
        return (ranked + unranked).map { ev in
            let stops = ev.stopIds.compactMap { sid -> StatStop? in
                guard let v = db.items[sid] else { return nil }
                return StatStop(name: v.name, category: v.category, subtype: v.subtype, area: v.area,
                                highlight: db.highlights.contains(sid), score: stopScores[sid],
                                id: sid, timeMinutes: v.timeMinutes)
            }
            return StatNight(id: "local:\(ev.id)", nightId: ev.id, title: ev.title, person: ev.person,
                             date: ev.date, day: statDay(ev.date), score: nightScores[ev.id], stops: stops,
                             isOnlyMe: ev.privacy != nil)
        }
    }

    /// A night as Supabase returned it.
    init(server n: SBNight) {
        let ordered = (n.stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
        self.init(id: "server:\(n.id)", nightId: n.id, title: n.title, person: n.person,
                  date: n.date, day: statDay(n.date), score: n.score,
                  stops: ordered.map { s in
                      StatStop(name: s.name, category: Category(rawValue: s.category) ?? .other,
                               subtype: s.placeKind == "private" ? PrivatePlace.subtype : s.subtype, area: s.area,
                               highlight: s.highlight, score: nil, id: s.id ?? "", timeMinutes: s.timeMinutes)
                  }, isOnlyMe: n.visibility == "private")
    }

    /// Local nights, plus the server nights this device doesn't already hold.
    ///
    /// The local copy wins because its score follows the live rankings. A server id is only ever one
    /// night, whatever it's called or dated now. An id made on the phone restarts every launch, so
    /// there a matching id alone can be an older night: the date or title has to match too.
    static func merged(local: [StatNight], server: [StatNight]) -> [StatNight] {
        var localById: [String: [StatNight]] = [:]
        for n in local { localById[n.nightId.lowercased(), default: []].append(n) }
        let extra = server.filter { s in
            !(localById[s.nightId.lowercased()] ?? []).contains { $0.isSameNight(as: s) }
        }
        return local + extra
    }

    private func isSameNight(as other: StatNight) -> Bool {
        SupabaseAPI.isUUID(nightId) || date.prefix(10) == other.date.prefix(10) || statKey(title) == statKey(other.title)
    }
}

// MARK: - Aggregates

struct PersonStat: Identifiable {
    let id: String
    let name: String
    let nights: Int
    /// Average score of the scored nights with this person.
    let avg: Double?
}

struct PlaceStat: Identifiable {
    let id: String
    let name: String
    let category: Category
    let subtype: String?
    let area: String?
    /// Nights that included this place.
    let visits: Int
    /// Nights on which it was a starred stop.
    let highlights: Int
    /// Best score it has earned on this device, if it was ranked here.
    let score: Double?
}

/// Everything the profile and the year in review show, for whatever set of nights it is given.
struct NightStats {
    let nights: [StatNight]
    /// Mean of the scored nights. Nil when none has a score.
    let avg: Double?
    /// Scored nights, best first.
    let ranked: [StatNight]
    let bandCounts: [Bucket: Int]
    /// Stops per category.
    let catCounts: [Category: Int]
    /// Most nights first.
    let people: [PersonStat]
    /// Distinct places, most visited first.
    let places: [PlaceStat]
    /// Weeks in a row with a night out, counting back from this week (or last week, while this
    /// one is still open). Nil when no night has a full date.
    let currentStreak: Int?
    /// Longest run of consecutive weeks with a night out. Nil when no night has a full date.
    let longestStreak: Int?

    var nightCount: Int { nights.count }
    var spotCount: Int { places.count }
    var best: StatNight? { ranked.first }
    var scoredCount: Int { ranked.count }

    init(nights: [StatNight], now: Date = Date(), calendar: Calendar = .current) {
        self.nights = nights

        // Scores. Ties keep the order the nights came in: local rank order, then newest server night.
        let scored = nights.enumerated().filter { $0.element.score != nil }
        let scores = scored.compactMap { $0.element.score }
        avg = scores.isEmpty ? nil : scores.reduce(0, +) / Double(scores.count)
        ranked = scored.sorted { a, b in
            let sa = a.element.score ?? 0, sb = b.element.score ?? 0
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map { $0.element }
        var bands: [Bucket: Int] = [:]
        for s in scores { bands[bandForScore(s).key, default: 0] += 1 }
        bandCounts = bands

        // People.
        struct PersonAcc { var name: String; var nights = 0; var sum = 0.0; var scored = 0 }
        var peopleAcc: [String: PersonAcc] = [:]
        for n in nights {
            // "Sam and Nia" is a night out with each of them, not with one person of that name.
            var counted = Set<String>()
            for name in namedPeople(fromWithText: n.person) {
                let key = statKey(name)
                guard !key.isEmpty, counted.insert(key).inserted else { continue }
                var acc = peopleAcc[key] ?? PersonAcc(name: name)
                acc.nights += 1
                if let s = n.score { acc.sum += s; acc.scored += 1 }
                peopleAcc[key] = acc
            }
        }
        people = peopleAcc.map { key, acc in
            PersonStat(id: key, name: acc.name, nights: acc.nights,
                       avg: acc.scored > 0 ? acc.sum / Double(acc.scored) : nil)
        }.sorted { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            let aa = a.avg ?? -1, ab = b.avg ?? -1
            if aa != ab { return aa > ab }
            return a.id < b.id
        }

        // Places and categories.
        struct PlaceAcc {
            var name: String; var category: Category
            var subtype: String? = nil; var area: String? = nil
            var visits = 0; var highlights = 0; var score: Double? = nil
        }
        var placeAcc: [String: PlaceAcc] = [:]
        var cats: [Category: Int] = [:]
        for n in nights {
            // The same place can be on one night twice. It is still one visit and one starred night.
            var seenTonight = Set<String>()
            var starredTonight = Set<String>()
            for s in n.stops {
                cats[s.category, default: 0] += 1
                let key = statKey(s.name)
                guard !key.isEmpty else { continue }
                var acc = placeAcc[key]
                    ?? PlaceAcc(name: s.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                category: s.category)
                if seenTonight.insert(key).inserted { acc.visits += 1 }
                if s.highlight, starredTonight.insert(key).inserted { acc.highlights += 1 }
                if acc.subtype == nil { acc.subtype = s.subtype }
                if acc.area == nil { acc.area = s.area }
                if let sc = s.score { acc.score = max(acc.score ?? sc, sc) }
                placeAcc[key] = acc
            }
        }
        catCounts = cats
        places = placeAcc.map { key, acc in
            PlaceStat(id: key, name: acc.name, category: acc.category, subtype: acc.subtype,
                      area: acc.area, visits: acc.visits, highlights: acc.highlights, score: acc.score)
        }.sorted { a, b in
            if a.visits != b.visits { return a.visits > b.visits }
            if a.highlights != b.highlights { return a.highlights > b.highlights }
            let sa = a.score ?? -1, sb = b.score ?? -1
            if sa != sb { return sa > sb }
            return a.id < b.id
        }

        let streaks = NightStats.weekStreaks(days: nights.compactMap { $0.day }, now: now, calendar: calendar)
        currentStreak = streaks?.current
        longestStreak = streaks?.longest
    }

    /// Streaks are counted in weeks: nobody goes out every day, and a missed day shouldn't end one.
    /// "This week" is the week of the night it is at `now` (`nightDay`): until 7 AM on the first
    /// day of a week, the night still going belongs to the week before.
    static func weekStreaks(days: [Date], now: Date, calendar: Calendar) -> (current: Int, longest: Int)? {
        LoreCore.weekStreaks(weeks: Set(days.map { weekIndex(of: $0, calendar: calendar) }),
                             thisWeek: weekIndex(of: nightDay(of: now, calendar: calendar), calendar: calendar))
    }
}

// MARK: - Year in review

/// One calendar year of nights. Only nights with a full date can be placed in a year.
struct YearReview {
    let year: Int
    let stats: NightStats
    /// Nights per month, January first.
    let monthCounts: [Int]
    /// Index into `monthCounts`. Nil when two months tie, since neither is the busiest.
    let busiestMonth: Int?
    /// The night with the most stops, when it had at least three.
    let longestItinerary: StatNight?
    /// The place starred on the most nights, when that is more than once.
    let topHighlight: PlaceStat?
    let topCategory: (category: Category, stops: Int)?
    /// The lowest-scored night, when the year has enough nights for one to stand out as rough.
    let roughOne: StatNight?

    var topNights: [StatNight] { Array(stats.ranked.prefix(3)) }

    init(year: Int, nights: [StatNight], now: Date = Date(), calendar: Calendar = .current) {
        self.year = year
        let inYear = nights.filter { n in
            n.day.map { calendar.component(.year, from: $0) == year } ?? false
        }
        let stats = NightStats(nights: inYear, now: now, calendar: calendar)
        self.stats = stats

        var months = Array(repeating: 0, count: max(12, calendar.standaloneMonthSymbols.count))
        for n in inYear {
            guard let d = n.day else { continue }
            let m = calendar.component(.month, from: d) - 1
            if months.indices.contains(m) { months[m] += 1 }
        }
        monthCounts = months
        let peak = months.max() ?? 0
        let atPeak = months.indices.filter { months[$0] == peak }
        busiestMonth = peak > 0 && atPeak.count == 1 ? atPeak[0] : nil

        var longest: StatNight? = nil
        for n in stats.nights where n.stops.count >= 3 && n.stops.count > (longest?.stops.count ?? 0) {
            longest = n
        }
        longestItinerary = longest

        var starred: PlaceStat? = nil
        for p in stats.places where p.highlights >= 2 && p.highlights > (starred?.highlights ?? 0) {
            starred = p
        }
        topHighlight = starred

        var topCat: (category: Category, stops: Int)? = nil
        for c in Category.allCases {
            let n = stats.catCounts[c] ?? 0
            if n > (topCat?.stops ?? 0) { topCat = (c, n) }
        }
        topCategory = topCat

        // Below 5 is "a rough one" in the feed's rank context; keep the same line here.
        if stats.ranked.count >= 4, let last = stats.ranked.last, (last.score ?? 10) < 5 {
            roughOne = last
        } else {
            roughOne = nil
        }
    }

    /// Years that have nights, newest first, always including the current year: the year of the
    /// night it is at `now` (`nightDay`), so 3 AM on January 1 is still New Year's Eve's year.
    static func years(for nights: [StatNight], now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        var years = Set(nights.compactMap { n in n.day.map { calendar.component(.year, from: $0) } })
        years.insert(calendar.component(.year, from: nightDay(of: now, calendar: calendar)))
        return years.sorted(by: >)
    }

    /// Whether `year` is still going: by the night it is at `now`, like `years(for:)`. At 2 AM on
    /// January 1 the calendar's year said New Year's Eve's was already over.
    static func isCurrent(_ year: Int, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        year == calendar.component(.year, from: nightDay(of: now, calendar: calendar))
    }

    /// This year once it has a night; before that (early January), the latest year that does.
    /// "This year" follows the night it is at `now` (`nightDay`), like `years(for:)`.
    /// While the year that ended has a Jan 1 pack (`packYear`), it's that year, so the pack is there
    /// on opening even once January has a night.
    static func defaultYear(for nights: [StatNight], packYear: Int? = nil, now: Date = Date(),
                            calendar: Calendar = .current) -> Int {
        if let packYear { return packYear }
        let thisYear = calendar.component(.year, from: nightDay(of: now, calendar: calendar))
        let withNights = Set(nights.compactMap { n in n.day.map { calendar.component(.year, from: $0) } })
        if withNights.contains(thisYear) { return thisYear }
        return withNights.filter { $0 < thisYear }.max() ?? thisYear
    }
}

// MARK: - Loading

/// What a profile's nights and stats are made from: your library, the server's nights, and the day
/// (streaks move on with it).
struct ProfileStatsKey: Equatable {
    let db: Int
    let server: Int
    let today: ExploreDay
}

/// Fetches the signed-in user's nights from Supabase so stats cover more than this session.
/// The local database only holds what was logged since launch (plus the seeded examples).
@MainActor
final class ProfileStatsModel: ObservableObject {
    enum Phase { case idle, loading, loaded, failed }

    @Published private(set) var serverNights: [StatNight] = [] {
        didSet { revision &+= 1 }
    }
    /// Goes up when the server's nights change, for `ProfileStatsKey`.
    private(set) var revision = 0
    @Published private(set) var phase: Phase = .idle
    /// True until the first fetch finishes, either way. Later refreshes keep showing what they had.
    @Published private(set) var isFirstLoad = true

    /// Counts calls to `load()`, so only the newest one reports back.
    private var loadCount = 0

    /// The read `serverNights` came from. Nil after one that failed.
    private var read: OwnNightsRead?

    /// Coming back to Profile: nothing to ask for while the last answer still does.
    func loadIfNeeded() async {
        if phase == .loaded, let read, read.stillDoes(for: SupabaseAPI.shared.ownNightsRead()) { return }
        await load()
    }

    /// Always asks (Try again).
    func load() async {
        // A newer call replaces an older one rather than waiting behind it. Skipping while
        // `phase == .loading` would strand the model: when the screen leaves and comes straight
        // back, the new call arrives while the cancelled one still reads as loading, gets
        // skipped, and then the cancelled one resets to idle with nothing left to fetch.
        loadCount += 1
        let call = loadCount
        phase = .loading
        let asking = SupabaseAPI.shared.ownNightsRead()
        read = nil
        do {
            let nights = try await SupabaseAPI.shared.fetchMyNights().map { StatNight(server: $0) }
            guard call == loadCount else { return }
            serverNights = nights
            read = asking
            phase = .loaded
            isFirstLoad = false
        } catch {
            guard call == loadCount else { return }
            // Leaving the screen cancels the request. That isn't a failure worth reporting.
            if Task.isCancelled {
                phase = .idle
            } else {
                phase = .failed
                isFirstLoad = false
            }
        }
    }

    /// Local nights merged with whatever the server has returned so far.
    func nights(with model: AppModel) -> [StatNight] {
        StatNight.merged(
            local: StatNight.local(db: model.db, nightScores: model.eveningScores,
                                   stopScores: model.venueScores),
            // One deleted since they were read isn't counted again.
            server: serverNights.filter { !model.deletedNights.contains($0.nightId.lowercased()) })
    }
}
