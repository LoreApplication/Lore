import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the crawl becomes last night's log.
// docs/universe/bar-crawls.md, sections 3 (G7) and 5.8.
//
// Pure: a crawl, its night and who was going in, what one person's log opens with out. Nothing
// here saves a night, posts one or tags anyone: the seed fills a form, and the person saves it
// (or doesn't) with their own taps.
//
// The rules, each one a test in `CrawlConversionTests`:
//   1. Only someone who was going, and only once the night is over (`CrawlLiveEngine.isOver`).
//      A crawl that was called off gives nothing. Someone who left or was taken off gets nothing.
//   2. The stops are the ones they tapped "I'm here" at, in the route's order, at the minute of
//      each tap.
//   3. With no taps at all (they never opened the app that night), it's every stop at the plan's
//      own times: the best guess, and theirs to change.
//   4. The people are the others going who tapped at one of the same stops. They're faces to tap
//      on "Who was there?". Only the ones this person follows are pre-picked
//      (`PlanJoinRules.preselected`), and nobody is tagged until the person saving taps.
//   5. On a bar's crawl, who's in stays private: only the people they follow are offered at all,
//      for whoever set it up too (`CrawlVisibility.organizerOfABarsCrawlSees`).
//   6. The night's date is the evening it started, past midnight too.
//   7. The log asks for the evening's date, and gets that evening's crawl only once the evening
//      is behind us: never tonight's (as `PlanMorning`). With two, the one they tapped in at.

public enum CrawlConversion {

    // MARK: The night's date

    /// The evening a crawl started, "yyyy-MM-dd", in the crawl's own time zone. A crawl that
    /// starts at half past midnight belongs to the evening before, as every night in Lore does.
    public static func nightDate(of plan: CrawlPlan, calendar: Calendar? = nil) -> String {
        WeekRhythm.dayString(plan.startsAt, calendar: calendar ?? plan.calendar)
    }

    /// Minutes after midnight, as the log keeps a stop's time: 12:30 AM is 30.
    public static func minutes(of time: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: One person's log

    /// Whether this person tapped "I'm here" anywhere on the crawl.
    public static func tappedIn(_ personId: String, live: CrawlLiveState?) -> Bool {
        live?.checkIns.contains { crawlSameId($0.personId, personId) } ?? false
    }

    /// What one person's log opens with the morning after. Nil unless they were going and the
    /// night is over. `follows` is who they follow (nil: not known, so nobody is pre-picked, and
    /// on a bar's crawl nobody is offered).
    public static func seed(for personId: String, plan: CrawlPlan, live: CrawlLiveState?, roster: CrawlRoster,
                            follows: Set<String>?, now: Date, calendar: Calendar? = nil,
                            onABarsCrawl rule: CrawlOrganizerView = CrawlVisibility.organizerOfABarsCrawlSees) -> CrawlNightSeed? {
        guard !plan.isCancelled, roster.isGoing(personId), CrawlLiveEngine.isOver(live, plan: plan, now: now) else { return nil }
        let calendar = calendar ?? plan.calendar
        let taps = live?.checkIns ?? []
        func tap(by id: String, at stop: CrawlStop) -> CrawlCheckIn? {
            taps.first { crawlSameId($0.personId, id) && $0.stopId == stop.id }
        }

        // Where they were: the stops they tapped at, in route order. With no taps, the whole plan.
        let mine = plan.stops.compactMap { stop in tap(by: personId, at: stop).map { (stop, $0.at) } }
        let been = mine.isEmpty ? plan.stops.map { ($0, $0.arrivesAt) } : mine
        let stops = been.map { CrawlNightSeed.Stop(place: $0.0.place, minutes: minutes(of: $0.1, calendar: calendar)) }

        // Who else was there: still going, and tapped at one of the same stops. In the order they joined.
        let followed = Set((follows ?? []).map { $0.lowercased() })
        let isOrganizer = crawlSameId(plan.organizerId, personId)
        let friendsOnly = plan.host.venue != nil && !(isOrganizer && CrawlVisibility.organizerSees(plan, onABarsCrawl: rule) == .everyone)
        let others = roster.going.map(\.person).filter { other in
            guard !crawlSameId(other.id, personId) else { return false }
            guard been.contains(where: { tap(by: other.id, at: $0.0) != nil }) else { return false }
            return !friendsOnly || followed.contains(other.id.lowercased())
        }
        let prepicked = PlanJoinRules.preselected(joinedIds: others.map(\.id), followedIds: follows, alreadyTagged: [])

        return CrawlNightSeed(crawlId: plan.id, nightDate: nightDate(of: plan, calendar: calendar), title: plan.name,
                              stops: stops, people: others, prepickedIds: prepicked)
    }

    // MARK: Every crawl someone went on

    /// One seed for each crawl this person was going on that's over and not yet gone. Newest
    /// evening first; for one evening, a crawl they tapped in at comes before one they didn't.
    public static func seeds(for personId: String, in world: CrawlWorld, now: Date) -> [CrawlNightSeed] {
        let follows = world.follows.first { crawlSameId($0.key, personId) }?.value
        let found = world.plans.filter { !$0.isGone(now: now) }.compactMap { plan -> (seed: CrawlNightSeed, tapped: Bool, starts: Date)? in
            let live = world.live.first { crawlSameId($0.key, plan.id) }?.value
            guard let made = Self.seed(for: personId, plan: plan, live: live, roster: world.roster(of: plan.id),
                                       follows: follows, now: now) else { return nil }
            return (made, tappedIn(personId, live: live), plan.startsAt)
        }
        return found.sorted { a, b in
            if a.seed.nightDate != b.seed.nightDate { return a.seed.nightDate > b.seed.nightDate }
            if a.tapped != b.tapped { return a.tapped }
            return (a.starts, a.seed.crawlId) < (b.starts, b.seed.crawlId)
        }.map(\.seed)
    }

    /// The seed for the evening dated `nightDate`, from `seeds` (best first, as `seeds(for:in:now:)`
    /// gives them). Nil while that evening isn't behind us: `today` is the day the phone's own
    /// clock reads (`WeekRhythm.dayString`), and the log never opens on tonight's crawl.
    public static func morning(for nightDate: String, from seeds: [CrawlNightSeed], today: String) -> CrawlNightSeed? {
        let night = String(nightDate.prefix(10))
        guard night < today else { return nil }
        return seeds.first { $0.nightDate == night }
    }

    /// The people to pre-pick on "Who was there?" from a seed, minus anyone already on the night.
    public static func prepicked(from seed: CrawlNightSeed, alreadyTagged: Set<String> = []) -> [CrawlPerson] {
        let taken = Set(alreadyTagged.map { $0.lowercased() })
        let picked = Set(seed.prepickedIds.map { $0.lowercased() })
        return seed.people.filter { picked.contains($0.id.lowercased()) && !taken.contains($0.id.lowercased()) }
    }
}
