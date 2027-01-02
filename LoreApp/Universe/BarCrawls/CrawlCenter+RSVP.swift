import Foundation
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): Part 3's doors and its one call. Joining, the
// waitlist, 21 and over, asking to join, the host's answers and the room, all as one
// `CrawlRSVPAction` through `CrawlCenter.rsvp`. docs/universe/bar-crawls.md, section 5.6.

extension CrawlServices {
    /// The store RSVPs go through: the one on this phone.
    static var rsvps: any CrawlRSVPStoring = local

    /// The lower bound of the age band the phone's owner is in, when something trustworthy has said
    /// (Apple's Declared Age Range, one day). 21 or over answers a crawl's question without the tap
    /// (`Crawl21Gate`). Nothing on this branch asks, so it's nil and the tap is the answer.
    static var ageBandLowerBound: () -> Int? = { nil }

    /// Where you stood on each crawl the last time this phone showed it.
    static var seenPlaces = CrawlSeenPlaces.standard
}

/// Where you stood on each crawl the last time this phone showed it to you, so the page can say
/// "A spot opened. You're in." once: the first time it's read after you moved up from the waitlist.
///
/// It's the phone's own memory, and only a status by crawl: no names, nothing about anyone else.
/// The store keeps no record of having told you (the server draft has no column for it), and
/// there's no notification on this branch; the rule itself is `CrawlRSVPEngine.spotOpened`.
struct CrawlSeenPlaces {
    static let key = "universe.barCrawls.seenPlaces"

    /// Nil: remembers nothing (tests, screenshots).
    let defaults: UserDefaults?

    static var standard: CrawlSeenPlaces {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        // The Debug walk through starts from the seed every launch, and so does this.
        return CrawlSeenPlaces(defaults: isTesting || CrawlSwitch.isSeeded ? nil : .standard)
    }

    private var all: [String: String] {
        defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func last(_ crawlId: String) -> CrawlRSVPStatus? {
        all[crawlId.lowercased()].flatMap(CrawlRSVPStatus.init(rawValue:))
    }

    /// Whether a spot opened for them since this phone last showed the crawl.
    func spotOpened(on snapshot: CrawlSnapshot) -> Bool {
        CrawlRSVPEngine.spotOpened(lastSeen: last(snapshot.id), now: snapshot.mine?.status)
    }

    func note(_ status: CrawlRSVPStatus?, for crawlId: String) {
        guard let defaults else { return }
        var next = all
        next[crawlId.lowercased()] = status?.rawValue
        defaults.set(next, forKey: Self.key)
    }

    /// Signing out takes it with it.
    func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}

extension CrawlCenter {
    /// One RSVP action on a crawl, shown at once and put back if the store didn't take it.
    ///
    /// What's shown first is the engine's own answer over what this viewer can see
    /// (`CrawlRSVPEngine.preview`). What comes back is the store's: its outcome, and the crawl read
    /// again. A refusal (`needs21`, `closed`, `notOpen`) isn't an error: it comes back as the outcome.
    func rsvp(_ action: CrawlRSVPAction, on snapshot: CrawlSnapshot,
              through store: any CrawlRSVPStoring = CrawlServices.rsvps,
              now: Date = CrawlServices.now()) async throws -> (outcome: CrawlRSVPOutcome, snapshot: CrawlSnapshot) {
        let first = CrawlRSVPEngine.preview(action, on: snapshot, now: now)
        let outcome = try await show({ list in
            if let at = list.firstIndex(where: { $0.id == snapshot.id }) {
                list[at] = first.snapshot
            } else if Self.lists(first.snapshot.mine?.status) {
                // A crawl opened from its link joins Your crawls the moment you're on it.
                list.append(first.snapshot)
                list.sort { $0.plan.startsAt < $1.plan.startsAt }
            }
        }) {
            try await store.rsvp(action, crawlId: snapshot.id)
        }
        // The store's own reading is the truth. If it can't be read just now, what was shown stands
        // when the store agreed with it, and the page stays as it was when it didn't.
        if let fresh = await reread(snapshot.id) { return (outcome, fresh) }
        return (outcome, outcome == first.outcome ? first.snapshot : snapshot)
    }

    /// A place that puts a crawl on your list: going, waiting, or asked.
    private static func lists(_ status: CrawlRSVPStatus?) -> Bool {
        switch status {
        case .going, .waitlisted, .asked: return true
        case .turnedDown, .left, .takenOff, nil: return false
        }
    }
}
