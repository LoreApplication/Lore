import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the morning after's door of the store boundary.
// Part 5's own protocol, in its own file, so nobody edits another part's.
// docs/universe/bar-crawls.md, sections 5.4 and 5.8.

public protocol CrawlRecapStoring: Sendable {
    /// One action on the morning after: a take, a photo added, taken back or hidden, a night
    /// saved. The answer is what came of it; a refusal is an answer, not an error.
    func recap(_ action: CrawlRecapAction, crawlId: String) async throws -> CrawlRecapOutcome
    /// The recap as `viewer` may see it. Nil until the night is over, once the crawl is gone, and
    /// for anyone who wasn't going.
    func recap(crawlId: String, for viewer: CrawlViewer) async throws -> CrawlRecap?
    /// What the viewer's log opens with: a seed for each crawl they were going on that's over,
    /// best first (`CrawlConversion.seeds`). Nothing here writes a night for anyone.
    func nightSeeds(for viewer: CrawlViewer) async throws -> [CrawlNightSeed]
}

public extension CrawlRecapStoring {
    /// "Add yours".
    @discardableResult
    func add(_ photo: CrawlPhoto, crawlId: String) async throws -> CrawlRecapOutcome {
        try await recap(.addPhoto(photo), crawlId: crawlId)
    }

    /// "Take it back": only ever your own.
    @discardableResult
    func remove(photoId: String, crawlId: String, by personId: String) async throws -> CrawlRecapOutcome {
        try await recap(.takeBack(photoId: photoId, by: personId), crawlId: crawlId)
    }

    /// "How was the crawl?"
    @discardableResult
    func give(_ take: CrawlTake, crawlId: String) async throws -> CrawlRecapOutcome {
        try await recap(.give(take), crawlId: crawlId)
    }
}

extension LocalCrawlStore: CrawlRecapStoring {
    public func recap(_ action: CrawlRecapAction, crawlId: String) throws -> CrawlRecapOutcome {
        guard let plan = world.plan(id: crawlId) else { throw CrawlStoreError.notFound }
        let now = self.now()
        // Thin on purpose: the rules decide, and the store keeps what they decided.
        let result = CrawlRecapRules.apply(action, to: world.recapBook(of: plan.id), plan: plan, roster: world.roster(of: plan.id),
                                           live: world.live.first { crawlSameId($0.key, plan.id) }?.value, now: now)
        change { world in
            if result.outcome == .done { world.setRecapBook(result.book, of: plan.id) }
            // A recap never outlives its crawl.
            world.forgetGoneRecaps(now: now)
        }
        return result.outcome
    }

    public func recap(crawlId: String, for viewer: CrawlViewer) throws -> CrawlRecap? {
        world.plan(id: crawlId).flatMap { CrawlRecap.make(of: $0, in: world, for: viewer, now: now()) }
    }

    public func nightSeeds(for viewer: CrawlViewer) throws -> [CrawlNightSeed] {
        guard case .person(let personId) = viewer else { return [] }
        return CrawlConversion.seeds(for: personId, in: world, now: now())
    }

    /// Drops the takes, photos and saved nights of every crawl that's gone: two days after it
    /// starts, with the plan. Hands back the crawls that still have a recap, so the app can
    /// clear the photo files of the rest.
    @discardableResult
    public func forgetGoneRecaps() -> [String] {
        let now = self.now()
        change { $0.forgetGoneRecaps(now: now) }
        return Array(Set(world.photos.keys).union(world.takes.keys).union(world.nights.keys)).sorted()
    }
}

extension FailingCrawlStore: CrawlRecapStoring {
    public func recap(_ action: CrawlRecapAction, crawlId: String) async throws -> CrawlRecapOutcome { throw error }
    public func recap(crawlId: String, for viewer: CrawlViewer) async throws -> CrawlRecap? { throw error }
    public func nightSeeds(for viewer: CrawlViewer) async throws -> [CrawlNightSeed] { throw error }
}
