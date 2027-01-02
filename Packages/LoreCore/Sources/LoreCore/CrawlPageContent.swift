import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): what a crawl's page says, as text. Pure, so every
// line is tested without a view, and Part 6's web page can be held to the same lines.
// docs/universe/bar-crawls.md, section 10, Part 2.
//
// It's made from a `CrawlSnapshot`, so it can only say what that viewer may see
// (`CrawlVisibility`). Nothing here counts people: who's in is names, "and others" past three.

public struct CrawlPageContent: Equatable, Sendable {

    /// One stop, as a row: its number on the route, its name, when, its mark, and the walk on to the next.
    public struct StopLine: Equatable, Identifiable, Sendable {
        public let id: String
        /// 1 for the first bar: the number on its pin.
        public let number: Int
        public let name: String
        public let area: String?
        /// "8 PM", "9:15 PM", in the crawl's own time zone.
        public let time: String
        /// "Host", "Partner". Nil for a plain stop, and for a partner that's only been asked.
        public let mark: String?
        /// "6 min walk" to the next stop, "about 6 min walk" for an estimate. Nil after the last, or when it isn't known.
        public let walk: String?
        /// The row for VoiceOver: "Stop 2, Dante, 9:15 PM, Partner. Then about a 6 minute walk."
        public let spoken: String

        public init(id: String, number: Int, name: String, area: String? = nil, time: String, mark: String? = nil,
                    walk: String? = nil, spoken: String) {
            self.id = id
            self.number = number
            self.name = name
            self.area = area
            self.time = time
            self.mark = mark
            self.walk = walk
            self.spoken = spoken
        }
    }

    public let title: String
    /// "your crawl", "noah's planning a crawl". Drawn when there's no host line.
    public let kicker: String
    /// "Hosted by Juniper Room", on a bar's crawl.
    public let hostLine: String?
    /// "sat, jan 16 · 8 pm".
    public let when: String
    /// "Sat, Jan 16, 8 PM", for VoiceOver and the text that goes out with the link.
    public let whenSpoken: String
    public let stops: [StopLine]
    /// "0.9 miles on foot", the whole route. Nil until every walk is known.
    public let distance: String?
    /// The whole route for VoiceOver: "Bar Pisellino at 8 PM, then a 6 minute walk to Dante at 9:15 PM".
    public let route: String
    /// "Sam, Ava and Jo are in", as far as this viewer may see. Names, never a number.
    public let whosIn: String?
    /// "This crawl has been.", "This crawl was called off." Nil while it's open.
    public let status: String?
    /// The text that goes out with the link. Only the host holds the link, so nil for anyone else.
    public let shareText: String?

    /// The page for whoever holds this snapshot, at `now`. Times are written in the crawl's own
    /// time zone unless a calendar is passed in.
    public init(_ snapshot: CrawlSnapshot, now: Date, calendar: Calendar? = nil) {
        let plan = snapshot.plan
        let calendar = calendar ?? plan.calendar
        let rows = Self.lines(stops: plan.stops, legs: plan.legs, calendar: calendar) { stop in
            CrawlCopy.mark(CrawlHostRules.mark(for: stop, in: plan))
        }
        title = plan.name
        kicker = CrawlCopy.kicker(plan, isHost: snapshot.isHost)
        hostLine = plan.host.venue.map { PlanInviteCopy.hosted($0.name) }
        when = PlanInviteCopy.when(plan.startsAt, calendar: calendar)
        whenSpoken = PlanTime.day(plan.startsAt, calendar) + ", " + PlanTime.label(plan.startsAt, calendar)
        stops = rows
        distance = Self.distance(stops: plan.stops, legs: plan.legs)
        route = Self.route(stops: plan.stops, legs: plan.legs, calendar: calendar)
        whosIn = plan.isCancelled ? nil : PlanInviteCopy.whosIn(snapshot.people.map(\.friend), me: snapshot.mine?.person.id)
        status = plan.isCancelled ? CrawlCopy.calledOff : plan.isOver(now: now) ? CrawlCopy.over : nil

        if snapshot.isHost, let link = plan.link, !plan.isCancelled {
            var out = [plan.name]
            if let hostLine { out.append(hostLine) }
            out.append(whenSpoken)
            out += rows.map { "\($0.time) \($0.name)" }
            if let distance { out.append(distance) }
            out.append("Join: " + link.urlString)
            shareText = out.joined(separator: "\n")
        } else {
            shareText = nil
        }
    }

    // MARK: The pieces, shared with the maker

    /// The walk from one stop to the one after it, from the walks that are known.
    static func leg(from a: String, to b: String, in legs: [CrawlLeg]) -> CrawlLeg? {
        legs.first { $0.fromStopId == a && $0.toStopId == b }
    }

    /// The stops as rows. `mark` says what's beside each name.
    static func lines(stops: [CrawlStop], legs: [CrawlLeg], calendar: Calendar,
                      mark: (CrawlStop) -> String?) -> [StopLine] {
        stops.enumerated().map { i, stop in
            let next = i + 1 < stops.count ? leg(from: stop.id, to: stops[i + 1].id, in: legs) : nil
            let time = PlanTime.label(stop.arrivesAt, calendar)
            let marked = mark(stop)
            var spoken = (["Stop \(i + 1)", stop.place.name, time] + [marked].compactMap { $0 }).joined(separator: ", ") + "."
            if let next { spoken += " Then \(CrawlCopy.walkSpoken(next))." }
            return StopLine(id: stop.id, number: i + 1, name: stop.place.name, area: stop.place.area, time: time,
                            mark: marked, walk: next.map(CrawlCopy.walk), spoken: spoken)
        }
    }

    /// The whole route's length, once there's a walk between every stop and the next.
    static func distance(stops: [CrawlStop], legs: [CrawlLeg]) -> String? {
        guard stops.count > 1 else { return nil }
        let walks = zip(stops, stops.dropFirst()).map { leg(from: $0.id, to: $1.id, in: legs) }
        guard walks.allSatisfy({ $0 != nil }) else { return nil }
        return CrawlCopy.distance(meters: walks.compactMap { $0?.meters }.reduce(0, +))
    }

    /// "Bar Pisellino at 8 PM, then a 6 minute walk to Dante at 9:15 PM".
    static func route(stops: [CrawlStop], legs: [CrawlLeg], calendar: Calendar) -> String {
        var out = ""
        for (i, stop) in stops.enumerated() {
            let here = "\(stop.place.name) at \(PlanTime.label(stop.arrivesAt, calendar))"
            if i == 0 {
                out = here
            } else if let walk = leg(from: stops[i - 1].id, to: stop.id, in: legs) {
                out += ", then \(CrawlCopy.walkSpoken(walk)) to \(here)"
            } else {
                out += ", then \(here)"
            }
        }
        return out
    }
}

// MARK: - The crawl being made, as rows

public extension CrawlDraft {
    /// The time zone its times are written in.
    var timeZone: TimeZone { TimeZone(identifier: timeZoneId) ?? .current }

    /// The calendar its times are written in.
    var calendar: Calendar { storedDayCalendar(timeZone: timeZone) }

    /// The stops as the maker lists them, with the walks it was last timed with. The maker is the
    /// host's own screen, so a partner that's only been asked says so here, and nowhere else.
    func lines(calendar: Calendar? = nil) -> [CrawlPageContent.StopLine] {
        let host = self.host
        return CrawlPageContent.lines(stops: crawlStops, legs: legs, calendar: calendar ?? self.calendar) { stop in
            if stop.partner?.status == .asked, CrawlHostRules.mark(for: stop, host: host) == nil { return CrawlCopy.partnerAskedMark }
            return CrawlCopy.mark(CrawlHostRules.mark(for: stop, host: host))
        }
    }

    /// "0.9 miles on foot", once every walk is known.
    var distance: String? { CrawlPageContent.distance(stops: crawlStops, legs: legs) }

    /// The route for VoiceOver.
    func route(calendar: Calendar? = nil) -> String {
        CrawlPageContent.route(stops: crawlStops, legs: legs, calendar: calendar ?? self.calendar)
    }
}
