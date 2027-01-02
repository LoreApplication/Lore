import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): who's coming. The cap, the waitlist, 21 and over,
// and asking to join. docs/universe/bar-crawls.md, section 5.6.
//
// Pure: a roster and an action in, a roster out. `LocalCrawlStore` applies it
// (LocalCrawlStore+RSVP.swift), the draft SQL mirrors it (0002_crawl_rsvps.sql), and Part 6's web
// page is held to the same cases (Tests/LoreCoreTests/Resources/crawl-rsvp-cases.json).
//
// The rules, each one a test in `CrawlRSVPEngineTests`:
//   1. 21 and over first. On a crawl that asks, an ask without the yes answers `needs21`.
//   2. A link crawl: an ask is going while there's room, else waitlisted.
//   3. An ask-to-join crawl: an ask is asked. The host's yes is going, or waitlisted when it's
//      full: one yes is enough. The host's no is silent.
//   4. Moving up is automatic: when a spot opens, the one who's waited longest is going.
//   5. Lowering the cap takes nobody off. It can't go under who's going.
//   6. The host has a place, and counts.
//   7. Someone who left can ask again, from the back of the line. Someone taken off can't, ever.
//   8. The list closes when the crawl starts: nobody new, and no moving up. Leaving stays
//      possible. Twelve hours after the start, nothing is.
//   9. A bar's crawl is always a link crawl: a bar never sees who asks, so it can't say yes.

public enum CrawlRSVPAction: Equatable, Sendable {
    /// "I'm in", "Join the waitlist" or "Ask to join": which one it turns out to be is the crawl's
    /// to say. `confirmed21` is the tap on "I'm 21 or older".
    case ask(CrawlPerson, confirmed21: Bool, via: CrawlRSVP.Via)
    /// The plain yes of a night people can join, for while the RSVP flag is off
    /// (`LaunchFlags.barCrawlRSVP`): no cap, no waitlist, no 21 and over, no asking the host.
    /// Not on the web page, and not in the draft SQL.
    case joinPlainly(CrawlPerson)
    /// The host's yes to someone who asked.
    case approve(personId: String, by: String)
    /// The host's no. The asker is never told (G8).
    case turnDown(personId: String, by: String)
    /// "Can't make it": off the crawl, the waitlist, or the asking.
    case leave(personId: String)
    /// The host takes someone off. Quiet, and final.
    case takeOff(personId: String, by: String)
    /// "Room for" this many, the host included. Nil: no limit.
    case setCap(Int?, by: String)
}

public enum CrawlRSVPOutcome: Equatable, Sendable {
    /// They're on the crawl.
    case going
    /// They're waiting. `isNext`: first in line.
    case waitlisted(isNext: Bool)
    /// They've asked, and the host hasn't answered (or has said no, which reads the same).
    case asked
    /// The crawl asks for 21 and over, and they haven't said so. Nothing was kept.
    case needs21
    /// The list is closed: the crawl has started, is over, or was called off.
    case closed
    /// Not open to whoever's acting: they were taken off, or it isn't theirs to do.
    case notOpen
    /// Nothing to do: asked twice, not on it to leave, a cap that can't be.
    case unchanged
    /// The change was made (leaving, the host's no, taking someone off, the cap).
    case done
}

public enum CrawlRSVPEvent: Equatable, Sendable {
    /// A spot opened, and someone waiting got it.
    case movedUp(personId: String)
}

/// What the room can be set to.
public enum CrawlCapRules {
    /// The room a crawl is offered when it had no limit.
    public static let usual = 12

    /// Room is for `CrawlRules.minCap` to `CrawlRules.maxCap`, and never under who's already going:
    /// lowering it takes nobody off. No limit is always fine.
    public static func canSet(_ cap: Int?, going: Int) -> Bool {
        guard let cap else { return true }
        return (CrawlRules.minCap...CrawlRules.maxCap).contains(cap) && cap >= going
    }

    /// What the stepper runs between. Nil when more are going than a cap can hold: then it's no limit.
    public static func range(going: Int) -> ClosedRange<Int>? {
        let floor = max(CrawlRules.minCap, going)
        return floor <= CrawlRules.maxCap ? floor...CrawlRules.maxCap : nil
    }

    /// Where the stepper starts: the room there is, or the usual, inside what it can be.
    public static func start(cap: Int?, going: Int) -> Int? {
        guard let range = range(going: going) else { return nil }
        return min(range.upperBound, max(range.lowerBound, cap ?? usual))
    }
}

public enum CrawlRSVPEngine {
    public typealias Result = (roster: CrawlRoster, outcome: CrawlRSVPOutcome, events: [CrawlRSVPEvent])

    /// Whether anyone new can get on, and anyone waiting can move up: until the crawl starts.
    public static func isListOpen(_ plan: CrawlPlan, now: Date) -> Bool {
        !plan.isCancelled && now < plan.startsAt
    }

    /// How a crawl is joined. A bar's crawl is always a link crawl, whatever it was saved as.
    public static func access(of plan: CrawlPlan) -> CrawlAccess {
        plan.host.venue != nil ? .link : plan.access
    }

    /// One action, applied. `plan` is the crawl as it stands before it; for `setCap`, the new cap
    /// is the plan's once the outcome is `.done` (`plan(_:after:outcome:)`).
    public static func apply(_ action: CrawlRSVPAction, to roster: CrawlRoster, plan: CrawlPlan, now: Date) -> Result {
        func refused(_ outcome: CrawlRSVPOutcome) -> Result { (roster, outcome, []) }
        // Called off, or twelve hours past its start: nothing more happens on it.
        guard !plan.isCancelled, !plan.isOver(now: now) else { return refused(.closed) }

        let listIsOpen = isListOpen(plan, now: now)
        func isHost(_ id: String) -> Bool { crawlSameId(plan.organizerId, id) }
        var next = roster
        var cap = plan.spotCap
        /// Whose place the outcome tells, once everything has settled.
        var subject: String?

        switch action {
        case .ask(let person, let confirmed21, let via):
            guard listIsOpen else { return refused(.closed) }
            let mine = roster.rsvp(for: person.id)
            switch mine?.status {
            case .takenOff: return refused(.notOpen)
            // Someone the host said no to reads as still asked, here too.
            case .going, .waitlisted, .asked, .turnedDown: return refused(.unchanged)
            case .left, nil: break
            }
            guard Crawl21Gate.passes(asks21: plan.asks21, confirmed: confirmed21 || mine?.confirmed21At != nil) else {
                return refused(.needs21)
            }
            let status: CrawlRSVPStatus = access(of: plan) == .approval ? .asked : open(in: roster, cap: cap)
            // A new place in line, for someone back after leaving too.
            next.put(CrawlRSVP(person: person, status: status, order: roster.nextOrder,
                               confirmed21At: Crawl21Gate.confirmedAt(asks21: plan.asks21, earlier: mine?.confirmed21At, now: now),
                               via: via, moveNotes: mine?.moveNotes ?? false))
            subject = person.id

        case .joinPlainly(let person):
            let mine = roster.rsvp(for: person.id)
            switch mine?.status {
            case .takenOff: return refused(.notOpen)
            case .going: return refused(.unchanged)
            case .waitlisted, .asked, .turnedDown:
                next.set(person.id, to: .going)
            case .left, nil:
                next.put(CrawlRSVP(person: person, status: .going, order: roster.nextOrder, confirmed21At: mine?.confirmed21At,
                                   moveNotes: mine?.moveNotes ?? false))
            }
            subject = person.id

        case .approve(let personId, let by):
            guard listIsOpen else { return refused(.closed) }
            guard isHost(by), plan.host.venue == nil else { return refused(.notOpen) }
            guard roster.rsvp(for: personId)?.status == .asked else { return refused(.unchanged) }
            // One yes is enough: with no room they wait, and move up without being asked about again.
            next.set(personId, to: open(in: roster, cap: cap))
            subject = personId

        case .turnDown(let personId, let by):
            guard listIsOpen else { return refused(.closed) }
            guard isHost(by), plan.host.venue == nil else { return refused(.notOpen) }
            guard roster.rsvp(for: personId)?.status == .asked else { return refused(.unchanged) }
            next.set(personId, to: .turnedDown)

        case .leave(let personId):
            // The host has a place: a crawl is called off, not left.
            guard !isHost(personId), let mine = roster.rsvp(for: personId) else { return refused(.unchanged) }
            switch mine.status {
            case .going, .waitlisted, .asked, .turnedDown: next.set(personId, to: .left)
            case .left, .takenOff: return refused(.unchanged)
            }

        case .takeOff(let personId, let by):
            guard isHost(by) else { return refused(.notOpen) }
            guard !isHost(personId), let theirs = roster.rsvp(for: personId), theirs.status != .takenOff else {
                return refused(.unchanged)
            }
            next.set(personId, to: .takenOff)

        case .setCap(let wanted, let by):
            guard listIsOpen else { return refused(.closed) }
            guard isHost(by) else { return refused(.notOpen) }
            guard wanted != plan.spotCap, CrawlCapRules.canSet(wanted, going: roster.going.count) else { return refused(.unchanged) }
            cap = wanted
        }

        // A spot that opened goes to whoever has waited longest. Not once the crawl has started:
        // nobody gets "you're in" at 11 for a crawl that left at 8.
        let events = listIsOpen ? moveUp(in: &next, cap: cap) : []
        let outcome = subject.map { standing(of: $0, in: next) } ?? .done
        return (next, outcome, events)
    }

    /// The crawl once an action has been applied: only `setCap` changes it, and only when it was done.
    public static func plan(_ plan: CrawlPlan, after action: CrawlRSVPAction, outcome: CrawlRSVPOutcome) -> CrawlPlan {
        guard case .setCap(let cap, _) = action, outcome == .done else { return plan }
        var out = plan
        out.spotCap = cap
        return out
    }

    /// Moves people up from the waitlist while there's room, with no other change: for a cap
    /// that was raised by saving the crawl (`LocalCrawlStore.save`). Nothing once it has started.
    public static func settle(_ roster: CrawlRoster, plan: CrawlPlan, now: Date) -> (roster: CrawlRoster, events: [CrawlRSVPEvent]) {
        guard isListOpen(plan, now: now) else { return (roster, []) }
        var next = roster
        let events = moveUp(in: &next, cap: plan.spotCap)
        return (next, events)
    }

    /// "A spot opened. You're in.", said once: the place this phone last showed for the crawl was
    /// the waitlist, and the place it reads now is going. There's no notification (G3); the
    /// phone notices the next time the crawl is read.
    public static func spotOpened(lastSeen: CrawlRSVPStatus?, now: CrawlRSVPStatus?) -> Bool {
        lastSeen == .waitlisted && now == .going
    }

    // MARK: The pieces

    private static func hasRoom(_ roster: CrawlRoster, cap: Int?) -> Bool {
        cap.map { roster.going.count < $0 } ?? true
    }

    /// Where someone new lands on a crawl that takes them: on it while there's room and nobody
    /// is ahead of them in line, else at the back of the waitlist.
    private static func open(in roster: CrawlRoster, cap: Int?) -> CrawlRSVPStatus {
        hasRoom(roster, cap: cap) && roster.waitlist.isEmpty ? .going : .waitlisted
    }

    private static func moveUp(in roster: inout CrawlRoster, cap: Int?) -> [CrawlRSVPEvent] {
        var events: [CrawlRSVPEvent] = []
        while hasRoom(roster, cap: cap), let first = roster.waitlist.first {
            roster.set(first.person.id, to: .going)
            events.append(.movedUp(personId: first.person.id))
        }
        return events
    }

    private static func standing(of personId: String, in roster: CrawlRoster) -> CrawlRSVPOutcome {
        switch roster.rsvp(for: personId)?.status {
        case .going: return .going
        case .waitlisted: return .waitlisted(isNext: roster.waitlist.first.map { crawlSameId($0.person.id, personId) } ?? false)
        case .asked: return .asked
        default: return .unchanged
        }
    }
}

extension CrawlRoster {
    /// Puts someone on the list, in place of any row they already had.
    mutating func put(_ rsvp: CrawlRSVP) {
        if let at = rsvps.firstIndex(where: { crawlSameId($0.person.id, rsvp.person.id) }) {
            rsvps[at] = rsvp
        } else {
            rsvps.append(rsvp)
        }
    }

    /// Changes where someone stands. Their place in line stays theirs.
    mutating func set(_ personId: String, to status: CrawlRSVPStatus) {
        guard let at = rsvps.firstIndex(where: { crawlSameId($0.person.id, personId) }) else { return }
        rsvps[at].status = status
    }
}

// MARK: - What the phone shows at once

public extension CrawlSnapshot {
    /// How many are going, as far as this viewer may know: the number a bar's organizer is given,
    /// or the names a person who hosts sees. What the cap can't go under.
    var goingCount: Int { headcount ?? people.count }
}

public extension CrawlRSVPEngine {
    /// The crawl as its page should read the moment a button is tapped, before the store has
    /// answered: the same rules, applied to what this viewer can see. The store's answer is the
    /// truth, and replaces this (`CrawlCenter.rsvp`); if the store says no, the page goes back.
    ///
    /// A viewer who doesn't see the whole list (anyone but a person who hosts) sees a full crawl
    /// as full and their own place, and that's all this needs: the people they can't see are
    /// stood in for, and never named.
    static func preview(_ action: CrawlRSVPAction, on snapshot: CrawlSnapshot, now: Date)
        -> (snapshot: CrawlSnapshot, outcome: CrawlRSVPOutcome) {
        let plan = snapshot.plan
        let seesAll = snapshot.isHost && CrawlVisibility.organizerSees(plan) == .everyone

        // The list as far as this viewer sees it, in the order they see it.
        var rsvps: [CrawlRSVP] = []
        func has(_ id: String) -> Bool { rsvps.contains { crawlSameId($0.person.id, id) } }
        for (i, person) in snapshot.people.enumerated() {
            var rsvp = snapshot.mine.flatMap { crawlSameId($0.person.id, person.id) ? $0 : nil }
                ?? CrawlRSVP(person: person, status: .going, order: 0)
            rsvp.status = .going
            // Ahead of everyone who's waiting or has asked.
            rsvp.order = i - snapshot.people.count
            rsvps.append(rsvp)
        }
        for rsvp in snapshot.waitlist + snapshot.asked where !has(rsvp.person.id) { rsvps.append(rsvp) }
        if let mine = snapshot.mine, !has(mine.person.id) { rsvps.append(mine) }
        // The ones going that this viewer can't see: a bar's organizer is told how many there are,
        // and anyone can see that a crawl is full.
        let known = snapshot.headcount ?? (snapshot.isFull ? plan.spotCap : nil)
        let unseen = max(0, (known ?? 0) - snapshot.people.count)
        for i in 0..<unseen {
            rsvps.append(CrawlRSVP(person: CrawlPerson(id: Self.unseen + String(i), name: ""), status: .going,
                                   order: -snapshot.people.count - unseen + i))
        }

        let result = apply(action, to: CrawlRoster(rsvps: rsvps), plan: plan, now: now)
        guard result.roster.rsvps != rsvps || result.outcome == .done else { return (snapshot, result.outcome) }

        func isSeen(_ rsvp: CrawlRSVP) -> Bool { !rsvp.person.id.hasPrefix(Self.unseen) }
        var out = snapshot
        out.plan = Self.plan(plan, after: action, outcome: result.outcome)
        out.people = result.roster.going.filter(isSeen).map(\.person)
        if seesAll {
            out.asked = result.roster.asked
            out.waitlist = result.roster.waitlist
        }
        if snapshot.headcount != nil { out.headcount = CrawlRules.headcount(result.roster.going.count) }
        out.isFull = out.plan.spotCap.map { result.roster.going.count >= $0 } ?? false

        let meId = snapshot.mine?.person.id ?? Self.asker(of: action)?.id
        out.mine = meId.flatMap { result.roster.rsvp(for: $0) }
        // Their place in line is the one they had, unless they've just asked afresh.
        if let before = snapshot.mine, before.status != .left, out.mine != nil { out.mine?.order = before.order }
        // Only the host and people going see who's going (`CrawlVisibility`).
        if !snapshot.isHost, out.mine?.status != .going { out.people = [] }
        // Only someone who sees the line knows who's first in it. Anyone else keeps what they were told.
        let amFirst = meId.flatMap { id in result.roster.waitlist.first.map { crawlSameId($0.person.id, id) } } ?? false
        out.isNext = out.mine?.status == .waitlisted && (seesAll ? amFirst : snapshot.isNext)

        var outcome = result.outcome
        if case .waitlisted = outcome, !seesAll { outcome = .waitlisted(isNext: out.isNext) }
        return (out, outcome)
    }

    /// The id that stands in for someone this viewer can't see. Never shown, never kept.
    private static let unseen = "unseen:"

    /// Whoever is asking for a place of their own.
    private static func asker(of action: CrawlRSVPAction) -> CrawlPerson? {
        switch action {
        case .ask(let person, _, _), .joinPlainly(let person): return person
        default: return nil
        }
    }
}
