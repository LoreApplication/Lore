import Foundation

/// Everything the feed's plan is made from, so a feed that redraws as you scroll makes it once
/// (`LastAnswer`). It holds the values themselves, not signs that they changed: a night, a name, a
/// score or a saved place that is different is a different key.
public struct WeekFeedInputs: Equatable {
    public var nights: [WeekNight]
    /// Your own, before they're ranked.
    public var mine: [WeekNight]
    public var saved: [WeekPlace]
    /// The nights a saved place's neighborhood is read from.
    public var index: [WeekNight]
    public var seen: Set<String>
    public var catalog: [WeekPlace]
    public var seenAgain: [String]
    public var seenLines: [String: String]
    public var extra: FeedExtra?
    /// This week's recap was closed.
    public var recapClosed: Bool
    public var finished: Bool
    public let calendar: Calendar
    /// The plan reads the time only as its day, which starts at 5 in the morning (`WeekRhythm.lensDay`).
    public let day: String
    /// Sunday's night ends at 7 on Monday morning, and the recap starts then.
    private let recapWeek: WeekWindow?
    private let now: Date

    public init(nights: [WeekNight], mine: [WeekNight], saved: [WeekPlace], index: [WeekNight], seen: Set<String>,
                catalog: [WeekPlace], seenAgain: [String], seenLines: [String: String], extra: FeedExtra?, recapClosed: Bool = false,
                finished: Bool, now: Date, calendar: Calendar) {
        self.nights = nights
        self.mine = mine
        self.saved = saved
        self.index = index
        self.seen = seen
        self.catalog = catalog
        self.seenAgain = seenAgain
        self.seenLines = seenLines
        self.extra = extra
        self.recapClosed = recapClosed
        self.finished = finished
        self.calendar = calendar
        self.now = now
        day = WeekRhythm.dayString(now, calendar: calendar)
        recapWeek = WeekRhythm.recapWeek(at: now, calendar: calendar)
    }

    /// `now` is left out: two moments of one day have one plan.
    public static func == (a: WeekFeedInputs, b: WeekFeedInputs) -> Bool {
        a.day == b.day && a.calendar == b.calendar && a.finished == b.finished && a.extra == b.extra
            && a.recapWeek == b.recapWeek && a.recapClosed == b.recapClosed
            && a.seenAgain == b.seenAgain && a.seenLines == b.seenLines && a.seen == b.seen
            && a.saved == b.saved && a.catalog == b.catalog
            && a.mine == b.mine && a.nights == b.nights && a.index == b.index
    }

    public func plan() -> WeekFeedPlan {
        var knownAreas: [String: String] = [:]
        for night in index {
            for stop in night.stops where knownAreas[stop.key] == nil { knownAreas[stop.key] = stop.area }
        }
        let places = saved.map { p in
            WeekPlace(name: p.name, area: p.area ?? knownAreas[p.key], latitude: p.latitude, longitude: p.longitude)
        }
        return WeekFeedPlan.make(nights: nights, mine: WeekFeedPlan.ranked(mine), saved: places, seen: seen,
                                 publicNights: [], catalog: catalog, trend: nil, seenAgain: seenAgain,
                                 seenLines: seenLines, extra: extra, recapClosed: recapClosed, finished: finished,
                                 now: now, calendar: calendar)
    }
}
