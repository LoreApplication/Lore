import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the night's door of the store boundary. Part 4's
// own protocol, in its own file, so nobody edits another part's. docs/universe/bar-crawls.md,
// sections 5.4 and 5.7.

public protocol CrawlLiveStoring: Sendable {
    /// One action on the night: the host starting it, saying they've arrived, "Time to move" or
    /// "That's the night"; someone's "I'm here" or "Running late". The answer is the night as
    /// whoever acted may see it afterwards. A tap that isn't allowed changes nothing, and isn't an error.
    func live(_ action: CrawlLiveAction, crawlId: String) async throws -> CrawlLiveState
}

public extension CrawlLiveAction {
    /// Whoever is acting: the host, or the person tapping for themselves.
    var actorId: String {
        switch self {
        case .start(let by), .arrive(_, let by), .move(let by), .finish(let by): return by
        case .checkIn(let personId, _), .runningLate(let personId, _): return personId
        }
    }
}

extension LocalCrawlStore: CrawlLiveStoring {
    public func live(_ action: CrawlLiveAction, crawlId: String) throws -> CrawlLiveState {
        try liveResult(action, crawlId: crawlId).state
    }

    /// The same, with what the action did and the "Time to move" notes to carry because of it
    /// (`CrawlMoveDelivering`). The store sends nothing itself.
    public func liveResult(_ action: CrawlLiveAction, crawlId: String) throws
        -> (state: CrawlLiveState, events: [CrawlLiveEvent], notes: [CrawlMoveNote]) {
        guard let plan = world.plan(id: crawlId) else { throw CrawlStoreError.notFound }
        let now = self.now()
        let roster = world.roster(of: plan.id)
        // Thin on purpose: the engine decides, and the store keeps what it decided.
        let result = CrawlLiveEngine.apply(action, to: world.night(of: plan), plan: plan, roster: roster, now: now)
        change { world in
            if !result.events.isEmpty { world.setNight(result.state, of: plan.id) }
            // A check-in never outlives its crawl (G2).
            world.forgetGoneNights(now: now)
        }
        // What's handed back is what whoever acted may see: on a bar's crawl, only the taps of
        // the people they follow (`CrawlVisibility`). Never the whole night. Once it's over, or
        // before it's on, someone going gets where it stands and nobody's taps; anyone else, nothing.
        let theirs = CrawlVisibility.snapshot(of: plan, in: world, for: .person(action.actorId), now: now)
        let isOnIt = theirs.map { $0.isHost || $0.mine?.status == .going } ?? false
        let seen = theirs?.live ?? (isOnIt ? CrawlLiveState(phase: result.state.phase, since: result.state.since)
                                            : CrawlLiveEngine.untouched(plan))
        return (seen, result.events, CrawlMoveRules.notes(for: result.events, plan: plan, roster: roster))
    }

    /// Drops the night (where it was, who tapped "I'm here", who was running late) of every crawl
    /// that's gone: two days after it starts, with the plan.
    public func forgetGoneNights() {
        let now = self.now()
        change { $0.forgetGoneNights(now: now) }
    }
}

extension CrawlWorld {
    /// A crawl's night as the store holds it, or one nobody has tapped on yet.
    func night(of plan: CrawlPlan) -> CrawlLiveState {
        live.first { crawlSameId($0.key, plan.id) }?.value ?? CrawlLiveEngine.untouched(plan)
    }

    /// Keeps a crawl's night under the key it already has, whatever its case.
    mutating func setNight(_ state: CrawlLiveState, of crawlId: String) {
        let key = live.keys.first { crawlSameId($0, crawlId) } ?? crawlId
        live[key] = state
    }

    /// A night goes with its plan: two days after the crawl starts (`CrawlRules.keptFor`), or
    /// when the plan is no longer there at all.
    mutating func forgetGoneNights(now: Date) {
        live = live.filter { key, _ in plan(id: key).map { !$0.isGone(now: now) } ?? false }
    }
}

extension FailingCrawlStore: CrawlLiveStoring {
    public func live(_ action: CrawlLiveAction, crawlId: String) async throws -> CrawlLiveState { throw error }
}
