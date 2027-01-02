import Foundation
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): Part 4's doors and its one call. The host starting
// the crawl, "We're here", "Time to move" and "That's the night"; anyone's "I'm here" and "Running
// late": each is one `CrawlLiveAction` through `CrawlCenter.live`. docs/universe/bar-crawls.md, section 5.7.

extension CrawlServices {
    /// The store the night goes through: the one on this phone.
    static var live: any CrawlLiveStoring = local

    /// How a "Time to move" reaches this phone: a banner on the crawl's page (`InAppCrawlMoves`),
    /// and nothing else. There is no notification on this branch (G3).
    @MainActor static var moves: any CrawlMoveDelivering = InAppCrawlMoves.shared
}

extension CrawlCenter {
    /// One action on a crawl's night, shown at once and put back if the store didn't take it.
    ///
    /// What's shown first is the engine's own answer over what this viewer can see
    /// (`CrawlLiveEngine.preview`). What comes back is the store's: the crawl read again. A tap
    /// that isn't allowed changes nothing, and isn't an error. A "Time to move" that took is
    /// handed to `moves`, once, for the banner.
    func live(_ action: CrawlLiveAction, on snapshot: CrawlSnapshot,
              through store: any CrawlLiveStoring = CrawlServices.live,
              moves: (any CrawlMoveDelivering)? = nil,
              now: Date = CrawlServices.now()) async throws -> CrawlSnapshot {
        let first = CrawlLiveEngine.preview(action, on: snapshot, now: now)
        let state = try await show({ list in
            if let at = list.firstIndex(where: { $0.id == snapshot.id }) { list[at] = first }
        }) {
            try await store.live(action, crawlId: snapshot.id)
        }
        // The store's own reading is the truth. If the crawl can't be read just now, it's what was
        // shown with the night the store handed back (already only what this viewer may see).
        var fresh = first
        if let read = await reread(snapshot.id) {
            fresh = read
        } else {
            fresh.live = CrawlVisibility.isOn(snapshot.plan, state: state, now: now) ? state : nil
        }
        // A move that wasn't there before: carry it to the banner. The store sends nothing itself.
        let had = snapshot.live?.moves ?? []
        for move in fresh.live?.moves ?? [] where !had.contains(move) {
            if let note = CrawlMoveRules.note(for: move, plan: fresh.plan, going: fresh.people) {
                await (moves ?? CrawlServices.moves).deliver(note)
            }
        }
        return fresh
    }
}
