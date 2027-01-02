import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): "Time to move". docs/universe/bar-crawls.md,
// sections 3 (G3) and 5.7.
//
// The rules:
//   - It's sent only by the host's tap, at most once per walk (`CrawlLiveEngine.apply(.move)`).
//   - The clock never sends one. It only lights the host's own button, from five minutes before
//     the walk has to begin (`lightsAt`, `CrawlLiveEngine.suggestsMove`).
//   - It's for the people going, and nobody else: not someone waiting, someone who asked, someone
//     who left or was taken off, and never a bar.
//   - On this branch it's a banner on the crawl's page, up for two minutes or until it's tapped,
//     and nothing else. There is no notification here, and no crawl file may schedule one
//     (`CrawlCopyGuardTests`). A real one would need a new rule first: on a crawl night, people
//     who said yes and turned it on (`CrawlRSVP.moveNotes`) can get one note per move, muted from
//     the note itself. That's written down in the plan, not built.

public enum CrawlMoveRules {
    /// The host's button lights this many minutes before the walk has to begin.
    public static let headStart = 5
    /// How long a move's banner stays up, unless it's tapped away first.
    public static let bannerFor: TimeInterval = 120

    /// When "Time to move" lights for the walk ahead: the next stop's time, less the walk, less
    /// five minutes. Nil when the crawl isn't at a stop with one after it.
    public static func lightsAt(_ moment: CrawlMoment, plan: CrawlPlan) -> Date? {
        guard let here = moment.stopIndex, let next = moment.nextIndex else { return nil }
        let walk = plan.leg(from: plan.stops[here].id)?.walkMinutes ?? 0
        return plan.stops[next].arrivesAt.addingTimeInterval(-Double(walk + headStart) * 60)
    }

    /// Who a move is for: everyone going, the host included (their own page shows it went).
    /// Never anyone waiting, asked, gone or taken off.
    public static func recipients(in roster: CrawlRoster) -> [CrawlPerson] {
        roster.going.map(\.person)
    }

    /// One move as the note that's carried to the people going. Nil when the stop it names
    /// isn't on the route.
    public static func note(for move: CrawlMove, plan: CrawlPlan, going: [CrawlPerson]) -> CrawlMoveNote? {
        guard let to = plan.stops.firstIndex(where: { $0.id == move.toStopId }) else { return nil }
        let walk = to > 0 ? plan.leg(from: plan.stops[to - 1].id).flatMap { $0.toStopId == move.toStopId ? $0 : nil } : nil
        return CrawlMoveNote(crawlId: plan.id, move: move, stopName: plan.stops[to].place.name, walk: walk,
                             to: going.map(\.id))
    }

    /// The notes to carry for what an action did: one per "Time to move", so at most one.
    public static func notes(for events: [CrawlLiveEvent], plan: CrawlPlan, roster: CrawlRoster) -> [CrawlMoveNote] {
        events.compactMap { event -> CrawlMoveNote? in
            guard case .moved(let move) = event else { return nil }
            return note(for: move, plan: plan, going: recipients(in: roster))
        }
    }

    /// For a phone that reads the crawl rather than being told: the latest move, while its
    /// banner would still be up. `going` is who that phone may see, themselves included.
    public static func current(_ state: CrawlLiveState?, plan: CrawlPlan, going: [CrawlPerson], now: Date) -> CrawlMoveNote? {
        guard let move = state?.moves.max(by: { $0.at < $1.at }),
              let note = note(for: move, plan: plan, going: going), note.isUp(now: now) else { return nil }
        return note
    }
}

/// One "Time to move", as it's carried to the people going.
public struct CrawlMoveNote: Equatable, Identifiable, Sendable {
    public let crawlId: String
    public let move: CrawlMove
    /// Where they're heading.
    public let stopName: String
    /// The walk there, when it's known.
    public let walk: CrawlLeg?
    /// The people it's for: ids of people going.
    public let to: [String]

    public init(crawlId: String, move: CrawlMove, stopName: String, walk: CrawlLeg? = nil, to: [String]) {
        self.crawlId = crawlId
        self.move = move
        self.stopName = stopName
        self.walk = walk
        self.to = to
    }

    /// One per crawl and walk: the same move carried twice is the same note.
    public var id: String { crawlId.lowercased() + ">" + move.toStopId }

    public func isFor(_ personId: String) -> Bool { to.contains { crawlSameId($0, personId) } }

    /// Whether its banner is still up: for two minutes from when it was sent.
    public func isUp(now: Date) -> Bool {
        now >= move.at && now < move.at.addingTimeInterval(CrawlMoveRules.bannerFor)
    }
}

/// How a "Time to move" reaches people. On this branch the only real one is the app's
/// `InAppCrawlMoves`, a banner on the crawl's page. There is no notification implementation (G3).
public protocol CrawlMoveDelivering: Sendable {
    func deliver(_ note: CrawlMoveNote) async
}

/// Keeps what it was handed, for tests.
public final class RecordingCrawlMoves: CrawlMoveDelivering, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [CrawlMoveNote] = []

    public init() {}

    public var notes: [CrawlMoveNote] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    public func deliver(_ note: CrawlMoveNote) async { keep(note) }

    private func keep(_ note: CrawlMoveNote) {
        lock.lock()
        defer { lock.unlock() }
        kept.append(note)
    }
}
