import Foundation
import LoreCore

/// Your crawls: the ones you host, are going on, wait for or asked to join. The crawl twin of
/// `WeekPlans`: shared, so a crawl opened from a link shows on Explore, and a change shows at once
/// and is put back if the store didn't take it.
///
/// Parts 3, 4 and 5 add their calls in CrawlCenter+RSVP.swift, +Live.swift and +Recap.swift, each
/// through `show(_:while:)`.
@MainActor
final class CrawlCenter: ObservableObject {
    static let shared = CrawlCenter()

    /// Soonest first, each as far as you may see it (`CrawlVisibility`).
    @Published private(set) var crawls: [CrawlSnapshot] = []
    /// The list has come back at least once, so an empty one means no crawls.
    @Published private(set) var hasRead = false

    private let plans: () -> any CrawlPlanStoring
    private let viewer: () -> CrawlViewer
    /// Counts every change shown, so a read that was under way while one happened isn't believed.
    private var edits = 0

    /// The doors are read on every call, so a test that swaps one sees it used.
    init(plans: @escaping () -> any CrawlPlanStoring = { CrawlServices.plans },
         viewer: @escaping () -> CrawlViewer = { CrawlServices.viewer }) {
        self.plans = plans
        self.viewer = viewer
    }

    // MARK: Reading

    /// Reads the list again. A list that can't be read stays as it was.
    func refresh() async {
        let started = edits
        guard let fresh = try? await plans().crawls(for: viewer()) else { return }
        // A change was shown while this was on its way: what it read may be from before it.
        guard started == edits else { return }
        crawls = fresh
        hasRead = true
    }

    /// One of your crawls, from the list.
    func open(_ id: String) -> CrawlSnapshot? {
        crawls.first { $0.id.lowercased() == id.lowercased() }
    }

    /// A crawl from its link: the only way in for someone who isn't on it. Nil when the link
    /// opens nothing, or the store couldn't be asked.
    func open(_ link: CrawlLink) async -> CrawlSnapshot? {
        try? await plans().crawl(token: link.token, for: viewer())
    }

    /// One crawl, fresh from the store. In the list too, when it's one of yours.
    func reread(_ id: String) async -> CrawlSnapshot? {
        let started = edits
        guard let fresh = try? await plans().crawl(id: id, for: viewer()) else { return nil }
        if started == edits, let at = crawls.firstIndex(where: { $0.id == fresh.id }) { crawls[at] = fresh }
        return fresh
    }

    /// Nobody's signed in any more.
    func clear() {
        edits += 1
        crawls = []
        hasRead = false
    }

    // MARK: Changing

    /// Shows a change at once, then asks the store. If the store throws, the list goes back to
    /// what it was and the error is the caller's to put into words. If it takes it, the list is read again:
    /// the store's answer is the truth.
    @discardableResult
    func show<T>(_ change: (inout [CrawlSnapshot]) -> Void, while work: () async throws -> T) async throws -> T {
        let before = crawls
        change(&crawls)
        edits += 1
        let mine = edits
        do {
            let out = try await work()
            edits += 1
            await refresh()
            return out
        } catch {
            // Put back, unless something else has changed the list since: then reading again is the safe way back.
            if edits == mine {
                crawls = before
                edits += 1
            } else {
                edits += 1
                await refresh()
            }
            throw error
        }
    }

    /// Makes a crawl, or changes one of yours. It joins the list once the store has it.
    func save(_ draft: CrawlDraft, id: String? = nil, by organizer: CrawlPerson) async throws -> CrawlPlan {
        try await show({ _ in }) { try await plans().save(draft, id: id, by: organizer) }
    }

    /// Calls a crawl off. It leaves the list at once, and comes back if the store said no.
    func cancel(_ id: String, by personId: String) async throws {
        try await show({ $0.removeAll { $0.id.lowercased() == id.lowercased() } }) {
            try await plans().cancel(id: id, by: personId)
        }
    }
}
