import XCTest
@testable import LoreCore

/// `Resources/crawl-rsvp-cases.json`: about thirty-five small stories, each a crawl, a list of actions
/// with their times, and what's expected after each. This runs `CrawlRSVPEngine` over them. Part 6
/// runs the web page's JavaScript over the same file, which is how the two stay the same.
/// docs/universe/bar-crawls.md, Part 3.
final class CrawlRSVPCasesTests: XCTestCase {

    struct File: Decodable {
        let outcomes: [String]
        let cases: [Case]
    }

    struct Case: Decodable {
        struct Plan: Decodable {
            let start: String
            let cap: Int?
            let access: String
            let asks21: Bool
            let host: String
            let barHost: Bool
            let cancelled: Bool?
        }
        struct Step: Decodable {
            struct Action: Decodable {
                let `do`: String
                let person: String?
                let by: String?
                let confirmed21: Bool?
                let via: String?
                let cap: Int?
            }
            let at: String
            let action: Action
            let outcome: String
            let going: [String]
            let waiting: [String]
            let asked: [String]
            let movedUp: [String]
        }
        let name: String
        let rule: Int
        let plan: Plan
        let steps: [Step]
    }

    static func cases() throws -> File {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "crawl-rsvp-cases", withExtension: "json", subdirectory: "Resources"))
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: text), text)
    }

    /// The file's people are short ids ("sam"): the name is the id with a capital.
    private func person(_ id: String) -> CrawlPerson {
        CrawlPerson(id: id, userId: id == "kit" ? nil : id, name: id.prefix(1).uppercased() + id.dropFirst())
    }

    /// The outcome as the file writes it.
    static func text(_ outcome: CrawlRSVPOutcome) -> String {
        switch outcome {
        case .going: return "going"
        case .waitlisted(let isNext): return isNext ? "waitlisted:next" : "waitlisted"
        case .asked: return "asked"
        case .needs21: return "needs21"
        case .closed: return "closed"
        case .notOpen: return "notOpen"
        case .unchanged: return "unchanged"
        case .done: return "done"
        }
    }

    private func action(_ a: Case.Step.Action, file: StaticString = #filePath, line: UInt = #line) throws -> CrawlRSVPAction {
        let who = try XCTUnwrap(a.person ?? (a.do == "setCap" ? "" : nil), "\(a.do) needs a person", file: file, line: line)
        switch a.do {
        case "ask":
            return .ask(person(who), confirmed21: try XCTUnwrap(a.confirmed21), via: try XCTUnwrap(CrawlRSVP.Via(rawValue: a.via ?? "")))
        case "approve": return .approve(personId: who, by: try XCTUnwrap(a.by))
        case "turnDown": return .turnDown(personId: who, by: try XCTUnwrap(a.by))
        case "leave": return .leave(personId: who)
        case "takeOff": return .takeOff(personId: who, by: try XCTUnwrap(a.by))
        case "setCap": return .setCap(a.cap, by: try XCTUnwrap(a.by))
        default:
            XCTFail("unknown action \(a.do)", file: file, line: line)
            throw XCTSkip("unknown action")
        }
    }

    func testTheEngineAgreesWithEveryCase() throws {
        let file = try Self.cases()
        var steps = 0
        for c in file.cases {
            let start = try date(c.plan.start)
            var plan = CrawlSeed.westVillage
            plan.startsAt = start
            plan.spotCap = c.plan.cap
            plan.access = try XCTUnwrap(CrawlAccess(rawValue: c.plan.access), c.name)
            plan.asks21 = c.plan.asks21
            plan.organizerId = c.plan.host
            plan.host = c.plan.barHost ? .bar(CrawlSeed.juniperRoom) : .person(person(c.plan.host))
            if c.plan.cancelled == true { plan.cancelledAt = start.addingTimeInterval(-24 * 3600) }
            // Each case starts with only the host going.
            var roster = CrawlRoster(rsvps: [CrawlRSVP(person: person(c.plan.host), status: .going, order: 1, confirmed21At: start)])

            for (i, step) in c.steps.enumerated() {
                let tag = "\(c.name), step \(i + 1) (\(step.action.do))"
                let action = try self.action(step.action)
                let result = CrawlRSVPEngine.apply(action, to: roster, plan: plan, now: try date(step.at))
                plan = CrawlRSVPEngine.plan(plan, after: action, outcome: result.outcome)
                roster = result.roster
                XCTAssertEqual(Self.text(result.outcome), step.outcome, tag)
                XCTAssertEqual(roster.going.map(\.person.id), step.going, "going: " + tag)
                XCTAssertEqual(roster.waitlist.map(\.person.id), step.waiting, "waiting: " + tag)
                XCTAssertEqual(roster.asked.map(\.person.id), step.asked, "asked: " + tag)
                XCTAssertEqual(result.events.map { event -> String in
                    switch event { case .movedUp(let id): return id }
                }, step.movedUp, "moved up: " + tag)
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 120)
    }

    func testTheFileCoversEveryRuleAndEveryAnswer() throws {
        let file = try Self.cases()
        XCTAssertGreaterThanOrEqual(file.cases.count, 30, "about thirty")
        XCTAssertEqual(Set(file.cases.map(\.name)).count, file.cases.count, "each case has its own name")
        // Every rule in section 5.6 has a case of its own, and most have several.
        for rule in 1...9 {
            XCTAssertGreaterThanOrEqual(file.cases.filter { $0.rule == rule }.count, 1, "rule \(rule)")
        }
        XCTAssertGreaterThanOrEqual(file.cases.filter { (1...8).contains($0.rule) }.count, 16)
        // Every answer the engine can give on the web is asked for somewhere, and named as the file says it will be.
        let asked = Set(file.cases.flatMap { $0.steps.map(\.outcome) })
        XCTAssertEqual(asked, Set(file.outcomes))
        let all: [CrawlRSVPOutcome] = [.going, .waitlisted(isNext: true), .waitlisted(isNext: false), .asked, .needs21, .closed,
                                       .notOpen, .unchanged, .done]
        XCTAssertEqual(Set(all.map(Self.text)), Set(file.outcomes))
        // Every kind of action, both ways of joining, with and without a cap, and a bar's crawl.
        XCTAssertEqual(Set(file.cases.flatMap { $0.steps.map(\.action.do) }), ["ask", "approve", "turnDown", "leave", "takeOff", "setCap"])
        XCTAssertEqual(Set(file.cases.map(\.plan.access)), ["link", "approval"])
        XCTAssertTrue(file.cases.contains { $0.plan.cap == nil } && file.cases.contains { $0.plan.cap != nil })
        XCTAssertTrue(file.cases.contains { $0.plan.barHost })
        XCTAssertTrue(file.cases.contains { !$0.plan.asks21 })
        XCTAssertTrue(file.cases.contains { $0.steps.contains { $0.action.via == "web" } })
        XCTAssertTrue(file.cases.contains { $0.steps.contains { !$0.movedUp.isEmpty } })
        // The plain yes is the app's, for while the flag is off. It isn't the web page's to know.
        XCTAssertFalse(file.cases.contains { $0.steps.contains { $0.action.do == "joinPlainly" } })
    }

    func testTheFileIsPlainDataAWebPageCanRead() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "crawl-rsvp-cases", withExtension: "json", subdirectory: "Resources"))
        let text = try String(contentsOf: url, encoding: .utf8)
        // Times carry their own offset, so they mean the same in any time zone a test runs in.
        let file = try Self.cases()
        for c in file.cases {
            for stamp in [c.plan.start] + c.steps.map(\.at) {
                XCTAssertTrue(stamp.hasSuffix("-05:00"), "\(c.name): \(stamp)")
                XCTAssertNotNil(ISO8601DateFormatter().date(from: stamp), stamp)
            }
            XCTAssertEqual(c.plan.host, "noah")
            XCTAssertFalse(c.steps.isEmpty, c.name)
        }
        // Nobody real, nothing secret, no links: made-up first names and rules.
        for word in ["http", "@", "token", "password", "apikey"] { XCTAssertFalse(text.lowercased().contains(word), word) }
        XCTAssertLessThan(text.utf8.count, 80_000)
    }
}
