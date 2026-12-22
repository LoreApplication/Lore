import XCTest
@testable import LoreCore

/// Who joined a plan (`PlanJoins.swift`): who "Who was there?" pre-picks, reading the server's
/// rows, and the copy on Your plans. Saturday Dec 19 2026, New York.
final class PlanJoinsTests: XCTestCase {
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static var ny: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    private static func at(_ day: Int, _ hour: Int) -> Date {
        ny.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
    /// The morning after.
    private static let sunday = at(20, 11)

    private let sam = SBFriend(id: "sam", username: "sam", displayName: "Sam Park", avatarUrl: nil)
    private let ava = SBFriend(id: "ava", username: "ava", displayName: nil, avatarUrl: nil)
    private let ben = SBFriend(id: "ben", username: "ben", displayName: "Ben", avatarUrl: nil)

    private func plan(_ joiners: [SBFriend], id: String = "p1", owner: String = "me", startsAt: Date? = at(19, 21),
                      expiresAt: Date = at(22, 12)) -> SentPlan {
        SentPlan(id: id, ownerId: owner, title: "Saturday in the West Village", startsAt: startsAt, expiresAt: expiresAt,
                 stops: ["Smalls"], joiners: joiners.map { PlanJoiner(userId: $0.id, friend: $0) })
    }

    private func joiners(_ plans: [SentPlan], night: String = "2026-12-19", blocked: Set<String> = [],
                         now: Date = sunday) -> [String] {
        PlanJoinPreselection.joiners(of: plans, nightDate: night, ownerId: "me", blockedIds: blocked, now: now,
                                     timeZone: Self.zone).map(\.id)
    }

    // MARK: - Whose joins count

    func testFriendsWhoJoinedThatEveningsPlanArePicked() {
        XCTAssertEqual(joiners([plan([sam, ava])]), ["sam", "ava"])
        XCTAssertEqual(joiners([plan([sam])], night: "2026-12-19T00:00:00"), ["sam"], "a stored date with a time on it")
        XCTAssertEqual(joiners([]), [])
    }

    func testAnotherEveningsPlanIsNotThisNights() {
        XCTAssertEqual(joiners([plan([sam])], night: "2026-12-18"), [])
        XCTAssertEqual(joiners([plan([sam], startsAt: nil)]), [], "a plan with no time belongs to no evening")
        XCTAssertEqual(joiners([plan([sam], startsAt: Self.at(20, 1))]), ["sam"], "1 AM on Sunday is still Saturday night")
        XCTAssertEqual(joiners([plan([sam], startsAt: Self.at(20, 5))]), [], "5 AM is the next day")
    }

    func testAnExpiredPlanIsIgnored() {
        let p = plan([sam], expiresAt: Self.sunday)
        XCTAssertEqual(joiners([p]), [], "over at the very moment it expires, as on the server")
        XCTAssertEqual(joiners([p], now: Self.sunday.addingTimeInterval(-1)), ["sam"])
        XCTAssertEqual(joiners([p, plan([ava], id: "p2")]), ["ava"], "an open plan beside it still counts")
    }

    func testTheOwnerIsNeverPickedAndNorIsSomeoneElsesPlan() {
        let me = SBFriend(id: "ME", username: "me", displayName: "Me", avatarUrl: nil)
        XCTAssertEqual(joiners([plan([me, sam])]), ["sam"])
        XCTAssertEqual(joiners([plan([sam], owner: "noah")]), [])
        XCTAssertEqual(joiners([plan([sam], owner: "Me")]), ["sam"], "ids match in any case")
    }

    func testEachFriendIsPickedOnce() {
        let samAgain = SBFriend(id: "SAM", username: "sam", displayName: "Sam Park", avatarUrl: nil)
        XCTAssertEqual(joiners([plan([sam, ava]), plan([samAgain, ben], id: "p2")]), ["sam", "ava", "ben"])
    }

    func testBlockedAndUnreadableAccountsAreNotPicked() {
        XCTAssertEqual(joiners([plan([sam, ava])], blocked: ["SAM"]), ["ava"])
        var p = plan([ava])
        p.joiners.insert(PlanJoiner(userId: "gone", friend: nil), at: 0)
        XCTAssertEqual(joiners([p]), ["ava"])
    }

    // MARK: - The pre-pick respects your choices

    func testPicksLeaveOutWhoeverIsOnTheNightAlready() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [sam]).map(\.id), ["ava"])
    }

    func testSomeoneYouTookOffIsNeverPickedAgain() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: []).map(\.id), ["sam", "ava"])
        picks.tagsChanged(from: ["sam", "ava"], to: ["ava"])
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [ava]), [])
        XCTAssertEqual(picks.picks(from: [sam, ava, ben], tagged: [ava]).map(\.id), ["ben"], "someone new can still be picked")
    }

    func testSomeoneTakenOffBeforeTheJoinersArriveStaysOff() {
        var picks = PlanJoinPreselection()
        // Added from your usual people, then taken off, while the plan was still loading.
        picks.tagsChanged(from: [], to: ["Sam"])
        picks.tagsChanged(from: ["Sam"], to: [])
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: []).map(\.id), ["ava"])
    }

    func testSomeoneOnTheNightWhenOfferedStaysOffOnceRemoved() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam], tagged: [sam]), [])
        XCTAssertEqual(picks.picks(from: [sam], tagged: []), [], "offered once, even without hearing about the change")
    }

    // MARK: - The server's rows

    func testReadingAPlanYouSent() throws {
        let json = """
        [{"id":"p1","user_id":"me","title":"Saturday in the West Village","starts_at":"2026-12-20T02:00:00+00:00",
          "expires_at":"2026-12-22T17:00:00.123456+00:00","stops":[{"name":"Bar Pisellino"},{"name":"Smalls"}],
          "plan_joins":[{"user_id":"ghost","joined_at":"2026-12-19T20:00:00.5+00:00"},
                        {"user_id":"SAM","joined_at":"2026-12-19T19:00:00+00:00"}]},
         {"id":"p2","user_id":"me","title":"T","starts_at":null,"expires_at":"2026-12-22T17:00:00+00:00",
          "stops":[{"name":"Dante"}],"plan_joins":[]}]
        """
        let rows = try JSONDecoder().decode([SentPlanRow].self, from: Data(json.utf8))
        let p = SentPlan(row: rows[0], profiles: [sam])
        XCTAssertEqual(p.stops, ["Bar Pisellino", "Smalls"])
        XCTAssertEqual(p.startsAt, Self.at(19, 21))
        XCTAssertEqual(p.joiners.map(\.userId), ["SAM", "ghost"], "first to join first")
        XCTAssertEqual(p.joiners.map(\.name), ["Sam Park", "Someone on Lore"])
        XCTAssertEqual(p.joiners.map(\.handle), ["@sam", nil])
        XCTAssertTrue(p.isActive(at: Self.sunday))
        XCTAssertNil(rows[1].startsAt)
        XCTAssertEqual(rows[1].joinerIds, [])
    }

    func testReadingAPlanYouJoined() throws {
        let json = """
        [{"plan_id":"p1","title":"Saturday in the West Village","starts_at":"2026-12-20T02:00:00+00:00",
          "expires_at":"2026-12-22T17:00:00+00:00","stops":[{"name":"Smalls"}],"owner_name":"Noah",
          "joined_at":"2026-12-19T19:00:00+00:00"},
         {"plan_id":"p2","title":"A plan","starts_at":null,"expires_at":"2026-12-22T17:00:00+00:00","stops":[],
          "owner_name":null,"joined_at":"2026-12-19T19:00:00+00:00"}]
        """
        let plans = try JSONDecoder().decode([JoinedPlan].self, from: Data(json.utf8))
        XCTAssertEqual(plans[0], JoinedPlan(id: "p1", title: "Saturday in the West Village", startsAt: Self.at(19, 21),
                                            expiresAt: Self.at(22, 12), stops: ["Smalls"], ownerName: "Noah"))
        XCTAssertEqual(plans.map(PlanCopy.fromLine), ["from Noah", "you joined this plan"])
        XCTAssertFalse(plans[0].isActive(at: Self.at(22, 12)))
    }

    func testAPlanWithoutAReadableExpiryIsAnError() {
        let json = #"{"plan_id":"p1","title":"T","starts_at":null,"expires_at":"soon","stops":[],"owner_name":null}"#
        XCTAssertThrowsError(try JSONDecoder().decode(JoinedPlan.self, from: Data(json.utf8)))
    }

    // MARK: - The copy

    func testTheCopy() {
        XCTAssertEqual(PlanCopy.when(Self.at(19, 21), calendar: Self.ny), "sat, dec 19 \u{00B7} from 9 pm")
        XCTAssertNil(PlanCopy.when(nil, calendar: Self.ny))
        XCTAssertEqual(PlanCopy.joinedLine(plan([sam, ava])), "Sam and ava joined")
        XCTAssertEqual(PlanCopy.joinedLine(plan([])), PlanCopy.nobodyJoined)
        XCTAssertEqual(PlanCopy.pickLabel("Sam", picked: true), "Sam added. Remove Sam")
        XCTAssertEqual(PlanCopy.pickLabel("Sam", picked: false), "Add Sam")
    }

    /// Docs and code agree on how long a plan is kept, and the policy says what the app does.
    func testThePrivacyPolicyMatchesThePlan() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        guard let policy = try? String(contentsOf: root.appendingPathComponent("docs/privacy-policy.md"), encoding: .utf8) else {
            throw XCTSkip("docs not reachable from this test run")
        }
        XCTAssertEqual(PlanJoinRules.lifetime, 3 * 24 * 3600)
        for claim in ["and a link code, for 3 days", "Lore suggests who joined on \"Who was there?\" and you choose",
                      "You can take anyone off a plan, and a friend can leave it, at any time"] {
            XCTAssertTrue(policy.contains(claim), "the policy no longer says: \(claim)")
        }
    }
}
