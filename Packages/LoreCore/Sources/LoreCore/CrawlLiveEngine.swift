import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the night itself. Where the crawl is, "I'm here",
// "Time to move" and "Running late". docs/universe/bar-crawls.md, sections 3 (G2, G3, G4) and 5.7.
//
// Pure: a state and an action in, a state out. `LocalCrawlStore` applies it
// (LocalCrawlStore+Live.swift), and the draft SQL mirrors it (0003_crawl_live.sql).
//
// The rules, each one a test in `CrawlLiveEngineTests`:
//   1. The crawl has a place; people don't. It moves when the host taps, or by the plan's own
//      times when they don't: with no taps at all the plan's times decide, and a host who has
//      fallen a whole stop behind the plan is caught up by it.
//   2. Only the host starts it, and not more than an hour early.
//   3. "I'm here" is a tap, never the phone's location: only by someone going, only at the stop
//      the crawl is at (or the one after it, for whoever gets there first) or the one it's
//      walking to, and once per stop.
//   4. "Time to move" is the host's, once per walk, never before the crawl starts and never
//      after the last stop.
//   5. "Running late" is only ever said by the person themselves, in one tap. Checking in
//      anywhere clears it, without comment. Nobody is marked late by the clock, by the host, or
//      by not checking in.
//   6. It ends when the host says so at the last stop, or by the clock: three hours after the
//      last stop's time, or twelve hours after the start, whichever is first.
//   7. After the end, nothing changes.

public enum CrawlLiveAction: Equatable, Sendable {
    /// The host: "Start the crawl", up to an hour before its time.
    case start(by: String)
    /// The host: "We're here", at a stop further along.
    case arrive(stopIndex: Int, by: String)
    /// The host: "Time to move", once per walk.
    case move(by: String)
    /// "I'm here": a tap. Never the phone's location.
    case checkIn(personId: String, stopId: String)
    /// "Running late", by the person themselves. `meetsAtStopId` is the stop they'll catch up
    /// at ("Meet you at Employees Only"), or nil ("On my way").
    case runningLate(personId: String, meetsAtStopId: String?)
    /// The host: "That's the night", at the last stop.
    case finish(by: String)
}

/// What an action did. None: it changed nothing.
public enum CrawlLiveEvent: Equatable, Sendable {
    case started(stopIndex: Int)
    case arrived(stopIndex: Int)
    /// A "Time to move" to carry to the people going (`CrawlMoveRules`, `CrawlMoveDelivering`).
    case moved(CrawlMove)
    case checkedIn(CrawlCheckIn)
    case saidLate(CrawlLateNote)
    /// A check-in cleared their "Running late". Nothing is said about it.
    case lateCleared(personId: String)
    case finished
}

/// Where the crawl is at one moment: "Stop 2 of 4", at it or walking to it.
public struct CrawlMoment: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        /// It hasn't started.
        case before
        /// At `stopIndex`.
        case at
        /// Walking to `stopIndex`.
        case walking
        /// The night is done.
        case over
    }

    public var place: Place
    /// The stop the crawl is at, or is walking to. Nil before and after.
    public var stopIndex: Int?
    public var stopCount: Int
    /// The plan's own times put it here, not a tap from the host.
    public var byThePlan: Bool

    public init(place: Place, stopIndex: Int? = nil, stopCount: Int, byThePlan: Bool = false) {
        self.place = place
        self.stopIndex = stopIndex
        self.stopCount = stopCount
        self.byThePlan = byThePlan
    }

    /// The crawl has started and isn't over.
    public var isOn: Bool { place == .at || place == .walking }

    /// 2, for "Stop 2 of 4".
    public var stopNumber: Int? { stopIndex.map { $0 + 1 } }

    public var isLastStop: Bool { stopIndex.map { $0 == stopCount - 1 } ?? false }

    /// The stop after the one the crawl is at. Nil at the last stop, and while walking.
    public var nextIndex: Int? {
        guard place == .at, let stopIndex, stopIndex + 1 < stopCount else { return nil }
        return stopIndex + 1
    }

    /// Where "I'm here" can be tapped: the stop the crawl is at and the one after it (for whoever
    /// gets there first), or the one it's walking to. Nowhere before it starts or after it ends.
    public var checkInIndexes: [Int] {
        guard let stopIndex else { return [] }
        switch place {
        case .at: return [stopIndex] + (nextIndex.map { [$0] } ?? [])
        case .walking: return [stopIndex]
        case .before, .over: return []
        }
    }

    /// The stop someone running late can say they'll catch up at: the next one, or the one the
    /// crawl is already walking to. Nil at the last stop.
    public var meetIndex: Int? {
        switch place {
        case .at: return nextIndex
        case .walking: return stopIndex
        case .before, .over: return nil
        }
    }
}

public enum CrawlLiveEngine {
    public typealias Result = (state: CrawlLiveState, events: [CrawlLiveEvent])

    /// The host can start the crawl this long before its time, and the night's card shows from then.
    public static let opensBefore: TimeInterval = 3600
    /// With no "That's the night" from the host, it ends this long after the last stop's time.
    public static let endsAfterLastStop: TimeInterval = 3 * 3600

    // MARK: The clock

    /// When the night ends by the clock: three hours after the last stop's time, or twelve hours
    /// after the start (`CrawlRules.openFor`), whichever is first.
    public static func endsAt(_ plan: CrawlPlan) -> Date {
        let closes = plan.startsAt.addingTimeInterval(Double(CrawlRules.openFor) * 3600)
        guard let last = plan.stops.last else { return closes }
        return min(closes, last.arrivesAt.addingTimeInterval(endsAfterLastStop))
    }

    /// The night is done: the host said so, the clock did, or the crawl was called off.
    /// What the morning after waits for (Part 5).
    public static func isOver(_ state: CrawlLiveState?, plan: CrawlPlan, now: Date) -> Bool {
        plan.isCancelled || state?.phase == .over || now >= endsAt(plan)
    }

    /// The stop the plan's own times put the crawl at: the last one whose time has come.
    /// Nil before the start. As `PlanMoment` reads a plan.
    public static func planIndex(_ plan: CrawlPlan, now: Date) -> Int? {
        guard now >= plan.startsAt else { return nil }
        return plan.stops.lastIndex { $0.arrivesAt <= now } ?? (plan.stops.isEmpty ? nil : 0)
    }

    /// A night nobody has tapped on yet.
    public static func untouched(_ plan: CrawlPlan) -> CrawlLiveState {
        CrawlLiveState(phase: .notStarted, since: plan.startsAt)
    }

    // MARK: Where the crawl is

    /// Where the crawl is at `now`. The host's taps decide; with none, the plan's own times do,
    /// as `PlanMoment` does. A host who stopped tapping doesn't strand it: once the plan is a
    /// whole stop past where they left it, the plan's times take over.
    public static func moment(_ state: CrawlLiveState, plan: CrawlPlan, now: Date) -> CrawlMoment {
        let count = plan.stops.count
        func made(_ place: CrawlMoment.Place, _ index: Int? = nil, byThePlan: Bool = false) -> CrawlMoment {
            CrawlMoment(place: place, stopIndex: index, stopCount: count, byThePlan: byThePlan)
        }
        guard count > 0, !isOver(state, plan: plan, now: now) else { return made(.over) }
        let planned = planIndex(plan, now: now)
        func inRange(_ i: Int) -> Int { min(count - 1, max(0, i)) }

        switch state.phase {
        case .over:
            return made(.over)
        case .notStarted:
            guard let planned else { return made(.before) }
            return made(.at, planned, byThePlan: true)
        case .at(let stopIndex):
            let index = inRange(stopIndex)
            if let planned, planned >= index + 2 { return made(.at, planned, byThePlan: true) }
            return made(.at, index)
        case .walking(let toStopIndex):
            let index = inRange(toStopIndex)
            if let planned, planned >= index + 1 { return made(.at, planned, byThePlan: true) }
            return made(.walking, index)
        }
    }

    /// The host's own prompt: it's about time to go, so "Time to move" lights. True from five
    /// minutes before the walk to the next stop has to begin, until they've said it for that
    /// walk. It only lights a button: nothing is ever sent by this.
    public static func suggestsMove(_ state: CrawlLiveState, plan: CrawlPlan, now: Date) -> Bool {
        let moment = Self.moment(state, plan: plan, now: now)
        guard canMove(state, plan: plan, moment: moment), let lights = CrawlMoveRules.lightsAt(moment, plan: plan) else {
            return false
        }
        return now >= lights
    }

    /// Whether "Time to move" can still be said for the walk ahead: the crawl is at a stop that
    /// isn't the last, and it hasn't been said for this walk.
    public static func canMove(_ state: CrawlLiveState, plan: CrawlPlan, moment: CrawlMoment) -> Bool {
        guard let next = moment.nextIndex else { return false }
        return !state.moves.contains { $0.toStopId == plan.stops[next].id }
    }

    /// Whether the host can start it now: it hasn't started, and its time is within the hour.
    public static func canStart(_ state: CrawlLiveState, plan: CrawlPlan, now: Date) -> Bool {
        moment(state, plan: plan, now: now).place == .before && now >= plan.startsAt.addingTimeInterval(-opensBefore)
    }

    // MARK: One action

    /// One action, applied. A tap that isn't allowed is dropped: the state comes back as it
    /// was, with no events. `roster` says who's going; `plan.organizerId` is the host.
    public static func apply(_ action: CrawlLiveAction, to state: CrawlLiveState, plan: CrawlPlan, roster: CrawlRoster,
                             now: Date) -> Result {
        let dropped: Result = (state, [])
        // Called off, or over by the tap or by the clock: nothing more happens on it.
        guard !plan.isCancelled, !isOver(state, plan: plan, now: now) else { return dropped }

        let moment = Self.moment(state, plan: plan, now: now)
        let stops = plan.stops
        func isHost(_ id: String) -> Bool { crawlSameId(plan.organizerId, id) }
        func index(of stopId: String) -> Int? { stops.firstIndex { $0.id == stopId } }
        var next = state

        switch action {
        case .start(let by):
            guard isHost(by) else { return dropped }
            switch state.phase {
            case .at, .walking, .over:
                return dropped
            case .notStarted:
                // Early: at the first bar. Already under way by the plan's times: where the plan has it.
                guard let index = moment.place == .before ? 0 : moment.stopIndex,
                      now >= plan.startsAt.addingTimeInterval(-opensBefore) else { return dropped }
                next.phase = .at(stopIndex: index)
                next.since = now
                return (next, [.started(stopIndex: index)])
            }

        case .arrive(let stopIndex, let by):
            // Only forwards: the stop it's walking to, or one further along.
            guard isHost(by), stops.indices.contains(stopIndex), let here = moment.stopIndex else { return dropped }
            guard moment.place == .walking ? stopIndex >= here : moment.place == .at && stopIndex > here else { return dropped }
            next.phase = .at(stopIndex: stopIndex)
            next.since = now
            return (next, [.arrived(stopIndex: stopIndex)])

        case .move(let by):
            // Once per walk, not before the start, not after the last stop.
            guard isHost(by), let to = moment.nextIndex, canMove(state, plan: plan, moment: moment) else { return dropped }
            let move = CrawlMove(toStopId: stops[to].id, sentBy: by, at: now)
            next.phase = .walking(toStopIndex: to)
            next.since = now
            next.moves.append(move)
            return (next, [.moved(move)])

        case .checkIn(let personId, let stopId):
            guard roster.isGoing(personId), let at = index(of: stopId), moment.checkInIndexes.contains(at) else { return dropped }
            // Once per stop: a second tap changes nothing.
            guard !state.checkIns.contains(where: { crawlSameId($0.personId, personId) && $0.stopId == stopId }) else { return dropped }
            let checkIn = CrawlCheckIn(personId: personId, stopId: stopId, at: now)
            next.checkIns.append(checkIn)
            var events: [CrawlLiveEvent] = [.checkedIn(checkIn)]
            // Checking in anywhere clears "running late", without comment.
            if next.late.contains(where: { crawlSameId($0.personId, personId) }) {
                next.late.removeAll { crawlSameId($0.personId, personId) }
                events.append(.lateCleared(personId: personId))
            }
            return (next, events)

        case .runningLate(let personId, let meetsAtStopId):
            guard roster.isGoing(personId), moment.isOn, let here = moment.stopIndex else { return dropped }
            // Someone who's tapped "I'm here" where the crawl is, or is heading, isn't running late.
            guard !state.checkIns.contains(where: { crawlSameId($0.personId, personId) && $0.stopId == stops[here].id }) else {
                return dropped
            }
            // They'll catch up at the next stop, or they're on their way. Nowhere else.
            if let meetsAtStopId {
                guard let meet = moment.meetIndex, stops[meet].id == meetsAtStopId else { return dropped }
            }
            if let said = state.late.first(where: { crawlSameId($0.personId, personId) }), said.meetsAtStopId == meetsAtStopId {
                return dropped
            }
            let note = CrawlLateNote(personId: personId, meetsAtStopId: meetsAtStopId, at: now)
            next.late.removeAll { crawlSameId($0.personId, personId) }
            next.late.append(note)
            return (next, [.saidLate(note)])

        case .finish(let by):
            guard isHost(by), moment.place == .at, moment.isLastStop else { return dropped }
            next.phase = .over
            next.since = now
            return (next, [.finished])
        }
    }
}

// MARK: - What the phone shows at once

public extension CrawlLiveEngine {
    /// The crawl as its page should read the moment a button is tapped, before the store has
    /// answered: the same rules, applied to what this viewer can see. The store's reading is
    /// the truth, and replaces this (`CrawlCenter.live`); if the store says no, the page goes back.
    ///
    /// The rules only ask who's going and who hosts, and a viewer always sees themselves, so
    /// what they can't see of a bar's crawl doesn't change the answer.
    static func preview(_ action: CrawlLiveAction, on snapshot: CrawlSnapshot, now: Date) -> CrawlSnapshot {
        let plan = snapshot.plan
        let state = snapshot.live ?? untouched(plan)
        // A night that has started and isn't handed out any more is over: nothing to show a change on.
        guard snapshot.live != nil || now < plan.startsAt else { return snapshot }
        var going = snapshot.people.enumerated().map { CrawlRSVP(person: $1, status: .going, order: $0 + 1) }
        if let mine = snapshot.mine, mine.status == .going, !going.contains(where: { crawlSameId($0.person.id, mine.person.id) }) {
            going.append(mine)
        }
        let result = apply(action, to: state, plan: plan, roster: CrawlRoster(rsvps: going), now: now)
        guard !result.events.isEmpty else { return snapshot }
        var out = snapshot
        out.live = CrawlVisibility.isOn(plan, state: result.state, now: now) ? result.state : nil
        return out
    }
}
