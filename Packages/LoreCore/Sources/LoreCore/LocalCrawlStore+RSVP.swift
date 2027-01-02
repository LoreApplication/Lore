import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the RSVP door of the store boundary. Part 3's own
// protocol, in its own file, so nobody edits another part's. docs/universe/bar-crawls.md, section 5.4.

public protocol CrawlRSVPStoring: Sendable {
    /// One action on who's coming: asking, the host's yes or no, leaving, taking someone off, the cap.
    /// The answer is what came of it (`CrawlRSVPOutcome`); a refusal is an answer, not an error.
    func rsvp(_ action: CrawlRSVPAction, crawlId: String) async throws -> CrawlRSVPOutcome
}

extension LocalCrawlStore: CrawlRSVPStoring {
    public func rsvp(_ action: CrawlRSVPAction, crawlId: String) throws -> CrawlRSVPOutcome {
        try rsvpResult(action, crawlId: crawlId).outcome
    }

    /// The same, with who moved up from the waitlist because of it. Nothing on this branch is
    /// sent to them (G3): the day there's a note to send, this is where it's read from.
    public func rsvpResult(_ action: CrawlRSVPAction, crawlId: String) throws
        -> (outcome: CrawlRSVPOutcome, events: [CrawlRSVPEvent]) {
        guard let plan = world.plan(id: crawlId) else { throw CrawlStoreError.notFound }
        let now = self.now()
        // Thin on purpose: the engine decides, and the store keeps what it decided.
        let result = CrawlRSVPEngine.apply(action, to: world.roster(of: plan.id), plan: plan, now: now)
        change { world in
            world.setRoster(result.roster, of: plan.id)
            let after = CrawlRSVPEngine.plan(plan, after: action, outcome: result.outcome)
            if after != plan, let at = world.plans.firstIndex(where: { crawlSameId($0.id, plan.id) }) { world.plans[at] = after }
            // Someone new to this phone's world, once they're on a list.
            for rsvp in result.roster.rsvps where world.person(id: rsvp.person.id) == nil { world.people.append(rsvp.person) }
        }
        return (result.outcome, result.events)
    }
}

extension CrawlWorld {
    /// Keeps a crawl's list under the key it already has, whatever its case.
    mutating func setRoster(_ roster: CrawlRoster, of crawlId: String) {
        let key = rosters.keys.first { crawlSameId($0, crawlId) } ?? crawlId
        rosters[key] = roster
    }
}

public extension CrawlHostRules {
    /// Whether a crawl would be hosted by the same host: a person both times (the one who set it
    /// up), or the same bar. Who hosts decides who sees who's coming, so it can't change under
    /// people who are already on the crawl (`LocalCrawlStore.save`).
    static func sameHost(_ a: CrawlHost, _ b: CrawlHost) -> Bool {
        switch (a.venue, b.venue) {
        case (nil, nil): return true
        case (let one?, let other?): return crawlSameId(one.id, other.id)
        default: return false
        }
    }
}

extension FailingCrawlStore: CrawlRSVPStoring {
    public func rsvp(_ action: CrawlRSVPAction, crawlId: String) async throws -> CrawlRSVPOutcome { throw error }
}
