import XCTest
@testable import LoreCore

/// Who's coming, under anything a week of taps could do to it: 500 runs of 200 random actions from
/// a seeded generator, and after every action the things that must always be true.
/// docs/universe/bar-crawls.md, section 5.6 and Part 3.
final class CrawlRSVPInvariantTests: XCTestCase {

    /// SplitMix64: the same seed is the same run, on any machine.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let start = CrawlSeed.westVillage.startsAt
    private let people = CrawlSeed.people   // 14, Noah first: the host

    private func plan(_ random: inout Seeded) -> CrawlPlan {
        var plan = CrawlSeed.westVillage
        plan.spotCap = Bool.random(using: &random) ? Int.random(in: 2...8, using: &random) : nil
        plan.access = Int.random(in: 0..<3, using: &random) == 0 ? .approval : .link
        plan.asks21 = Int.random(in: 0..<4, using: &random) != 0
        if plan.access == .link, Int.random(in: 0..<4, using: &random) == 0 { plan.host = .bar(CrawlSeed.juniperRoom) }
        return plan
    }

    private func action(_ random: inout Seeded) -> CrawlRSVPAction {
        let host = CrawlSeed.noah.id
        let person = people.randomElement(using: &random)!
        // Now and then someone who isn't the host tries the host's part.
        let by = Int.random(in: 0..<8, using: &random) == 0 ? people.randomElement(using: &random)!.id : host
        switch Int.random(in: 0..<20, using: &random) {
        case 0..<8: return .ask(person, confirmed21: Int.random(in: 0..<5, using: &random) != 0,
                                via: Bool.random(using: &random) ? .app : .web)
        case 8..<11: return .leave(personId: person.id)
        case 11..<14: return .approve(personId: person.id, by: by)
        case 14..<15: return .turnDown(personId: person.id, by: by)
        case 15..<17: return .takeOff(personId: person.id, by: by)
        default: return .setCap(Int.random(in: 0..<6, using: &random) == 0 ? nil : Int.random(in: 1...10, using: &random), by: by)
        }
    }

    func testFiveHundredRunsOfTwoHundredRandomActions() {
        var random = Seeded(state: 0x10AE_2027)
        var seen: [String: Int] = [:]
        var movedUp = 0

        for run in 0..<500 {
            var plan = self.plan(&random)
            var roster = CrawlRoster(rsvps: [CrawlRSVP(person: CrawlSeed.noah, status: .going, order: 1)])
            var everOff: Set<String> = []
            // The clock only goes forward: mostly the week before, sometimes into the night, rarely past it.
            var now = start.addingTimeInterval(-7 * 24 * 3600)
            let step = Double([3000, 3000, 3000, 3200, 4200].randomElement(using: &random)!)

            for n in 0..<200 {
                now = now.addingTimeInterval(step)
                let action = self.action(&random)
                let before = roster
                let result = CrawlRSVPEngine.apply(action, to: roster, plan: plan, now: now)
                plan = CrawlRSVPEngine.plan(plan, after: action, outcome: result.outcome)
                roster = result.roster
                let tag = "run \(run), action \(n): \(action) -> \(result.outcome)"
                seen[String(describing: result.outcome).components(separatedBy: "(")[0], default: 0] += 1
                movedUp += result.events.count
                let started = now >= plan.startsAt

                // Going is never over the cap. (Lowering it under who's going is refused, so it never is.)
                if let cap = plan.spotCap { XCTAssertLessThanOrEqual(roster.going.count, cap, tag) }
                // Nobody waits while there's room, before the start.
                if !started, !roster.waitlist.isEmpty {
                    XCTAssertNotNil(plan.spotCap, tag)
                    XCTAssertEqual(roster.going.count, plan.spotCap, tag)
                }
                // Nobody is in two states: one row each.
                XCTAssertEqual(Set(roster.rsvps.map { $0.person.id.lowercased() }).count, roster.rsvps.count, tag)
                // The waitlist, and every other list, is in the order they asked, and no two share a place.
                XCTAssertEqual(roster.waitlist.map(\.order), roster.waitlist.map(\.order).sorted(), tag)
                XCTAssertEqual(Set(roster.rsvps.map(\.order)).count, roster.rsvps.count, tag)
                // Someone taken off never comes back.
                for rsvp in roster.rsvps where rsvp.status == .takenOff { everOff.insert(rsvp.person.id) }
                for id in everOff { XCTAssertEqual(roster.rsvp(for: id)?.status, .takenOff, tag) }
                // The host has a place, always.
                XCTAssertEqual(roster.rsvp(for: CrawlSeed.noah.id)?.status, .going, tag)
                // On a crawl that asks, nobody is on any list without having said they're 21 or older.
                if plan.asks21 {
                    for rsvp in roster.rsvps where rsvp.person.id != CrawlSeed.noah.id { XCTAssertNotNil(rsvp.confirmed21At, tag) }
                }
                // A bar's crawl never has anyone asking.
                if plan.host.venue != nil { XCTAssertEqual(roster.asked, [], tag) }
                // Whoever moved up was waiting, is going now, and only before the start.
                for case .movedUp(let id) in result.events {
                    XCTAssertFalse(started, tag)
                    XCTAssertEqual(roster.rsvp(for: id)?.status, .going, tag)
                    let was = before.rsvp(for: id)?.status
                    XCTAssertTrue(was == .waitlisted || was == .asked, tag)
                }
                // An answer that says nothing changed changed nothing.
                switch result.outcome {
                case .needs21, .closed, .notOpen, .unchanged:
                    XCTAssertEqual(roster, before, tag)
                    XCTAssertEqual(result.events, [], tag)
                default: break
                }
                // Once it's over, nothing moves.
                if plan.isOver(now: now) { XCTAssertEqual(result.outcome, .closed, tag) }
                // Once it has started, nobody new is on it.
                if started { XCTAssertLessThanOrEqual(roster.going.count, before.going.count, tag) }
            }
        }

        // The generator reached every kind of answer, so the checks above weren't run over nothing.
        for outcome in ["going", "waitlisted", "asked", "needs21", "closed", "notOpen", "unchanged", "done"] {
            XCTAssertGreaterThan(seen[outcome, default: 0], 50, outcome)
        }
        XCTAssertGreaterThan(movedUp, 500, "people moved up from the waitlist")
    }

    func testTheSameSeedIsTheSameRun() {
        func run() -> [CrawlRSVPOutcome] {
            var random = Seeded(state: 7)
            var plan = self.plan(&random)
            var roster = CrawlRoster(rsvps: [CrawlRSVP(person: CrawlSeed.noah, status: .going, order: 1)])
            return (0..<200).map { _ in
                let action = self.action(&random)
                let result = CrawlRSVPEngine.apply(action, to: roster, plan: plan, now: start.addingTimeInterval(-3600))
                plan = CrawlRSVPEngine.plan(plan, after: action, outcome: result.outcome)
                roster = result.roster
                return result.outcome
            }
        }
        XCTAssertEqual(run(), run())
    }
}
