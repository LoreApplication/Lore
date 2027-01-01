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

    // MARK: - Send again

    func testAPlanAlreadySentGoesOutAgainWithItsOwnLink() throws {
        let token = "0123456789abcdef0123456789abcdef"
        func sent(_ startsAt: Date?, _ token: String?) -> SentPlan {
            SentPlan(id: "p1", ownerId: "me", title: "Saturday at Smalls", startsAt: startsAt, expiresAt: Self.at(22, 12),
                     stops: ["Smalls", "Dante"], joiners: [], shareToken: token)
        }
        let link = try XCTUnwrap(PlanLink(token: token)).urlString
        XCTAssertEqual(sent(Self.at(19, 21), token).shareText(calendar: Self.ny),
                       "Saturday at Smalls\nSat, Dec 19, from 9 PM\n1. Smalls\n2. Dante\nJoin on Lore: \(link)")
        XCTAssertEqual(sent(nil, token).shareText(calendar: Self.ny),
                       "Saturday at Smalls\n1. Smalls\n2. Dante\nJoin on Lore: \(link)")
        XCTAssertNil(sent(Self.at(19, 21), nil).shareText(calendar: Self.ny), "no link, nothing to send")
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

    // MARK: - Only people you follow are pre-picked

    private static let followed: Set<String> = ["SAM", "ava", "ben"]

    private func picked(_ from: [SBFriend], tagged: [SBFriend] = [], follows: Set<String>?) -> [String] {
        var picks = PlanJoinPreselection()
        return picks.picks(from: from, tagged: tagged, followedIds: follows).map(\.id)
    }

    func testOnlyJoinersYouFollowArePrePicked() {
        XCTAssertEqual(picked([sam, ava], follows: ["SAM"]), ["sam"], "ava came by a forwarded link")
        XCTAssertEqual(picked([sam, ava], follows: []), [])
        XCTAssertEqual(picked([sam, ava], follows: nil), [], "not known: treated as not followed")
        XCTAssertEqual(picked([sam, ava], tagged: [sam], follows: ["sam", "ava"]), ["ava"], "already tagged")
    }

    func testSomeoneBlockedIsNeitherPickedNorOffered() {
        let found = PlanJoinPreselection.joiners(of: [plan([sam, ava])], nightDate: "2026-12-19", ownerId: "me", blockedIds: ["sam"],
                                                 now: Self.sunday, timeZone: Self.zone)
        XCTAssertEqual(found.map(\.id), ["ava"])
        XCTAssertEqual(picked(found, follows: ["sam", "ava"]), ["ava"])
    }

    func testAStrangerYouTapIsYoursAndOneYouTakeOffStaysOff() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: nil), [])
        picks.tagsChanged(from: [], to: ["sam"])
        picks.tagsChanged(from: ["sam"], to: [])
        XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: ["sam"]), [], "taken off stays off")
    }

    func testEveryJoinerIsOfferedPickedOrNot() {
        let many = (0..<12).map { SBFriend(id: "j\($0)", username: "j\($0)", displayName: nil, avatarUrl: nil) }
        let faces = whoOpeningFaces(planJoiners: many, usual: [], overlap: [], contactsOnLore: [sam], past: [])
        XCTAssertEqual(faces.compactMap(\.person.friend?.id), many.map(\.id))
        XCTAssertEqual(whoOpeningFaces(planJoiners: [ava, sam], usual: [], overlap: [], contactsOnLore: [], past: [],
                                       blockedIds: ["sam"]).count, 1)
    }

    // MARK: - The pre-pick respects your choices

    func testPicksLeaveOutWhoeverIsOnTheNightAlready() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [sam], followedIds: Self.followed).map(\.id), ["ava"])
    }

    func testSomeoneYouTookOffIsNeverPickedAgain() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [], followedIds: Self.followed).map(\.id), ["sam", "ava"])
        picks.tagsChanged(from: ["sam", "ava"], to: ["ava"])
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [ava], followedIds: Self.followed), [])
        XCTAssertEqual(picks.picks(from: [sam, ava, ben], tagged: [ava], followedIds: Self.followed).map(\.id), ["ben"], "someone new can still be picked")
    }

    /// Saturday, Friday, then Saturday again: the page took Sam off with the date, nobody else did.
    func testAnotherDateAndBackPicksThemAgain() {
        var picks = PlanJoinPreselection()
        for _ in 0..<2 {
            XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: Self.followed).map(\.id), ["sam"])
            picks.tagsChanged(from: [], to: ["sam"])
            picks.takeBack(["sam"])
            picks.tagsChanged(from: ["sam"], to: [])
        }
        // Picked for the next date before the page heard about the last one: taking Sam off now counts.
        _ = picks.picks(from: [sam], tagged: [], followedIds: Self.followed)
        picks.takeBack(["sam"])
        XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: Self.followed).map(\.id), ["sam"])
        picks.tagsChanged(from: ["sam"], to: [])
        picks.takeBack([])
        XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: Self.followed), [])
    }

    func testSomeoneTakenOffBeforeTheJoinersArriveStaysOff() {
        var picks = PlanJoinPreselection()
        // Added from your usual people, then taken off, while the plan was still loading.
        picks.tagsChanged(from: [], to: ["Sam"])
        picks.tagsChanged(from: ["Sam"], to: [])
        XCTAssertEqual(picks.picks(from: [sam, ava], tagged: [], followedIds: Self.followed).map(\.id), ["ava"])
    }

    func testSomeoneOnTheNightWhenOfferedStaysOffOnceRemoved() {
        var picks = PlanJoinPreselection()
        XCTAssertEqual(picks.picks(from: [sam], tagged: [sam], followedIds: Self.followed), [])
        XCTAssertEqual(picks.picks(from: [sam], tagged: [], followedIds: Self.followed), [], "offered once, even without hearing about the change")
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

    func testOneOddRowOrStopDoesNotHideTheOtherPlans() throws {
        let json = """
        [{"plan_id":"bad","title":"T","starts_at":null,"expires_at":"soon","stops":[],"owner_name":null},
         {"plan_id":"p1","title":"T","starts_at":null,"expires_at":"2026-12-22T17:00:00+00:00",
          "stops":[1,{"nome":"X"},{"name":"  "},{"name":"Smalls"}],"owner_name":"Noah"}]
        """
        let plans = try JoinedPlan.decodeList(Data(json.utf8))
        XCTAssertEqual(plans.map(\.id), ["p1"])
        XCTAssertEqual(plans.first?.stops, ["Smalls"])
        XCTAssertThrowsError(try JoinedPlan.decodeList(Data("{}".utf8)), "not a list at all is still an error")

        let sent = """
        [{"id":"bad"},{"id":"p1","user_id":"me","title":"T","starts_at":null,"expires_at":"2026-12-22T17:00:00+00:00",
          "stops":[{"name":"Dante"}],"share_token":"\(Self.token)","plan_joins":[]}]
        """
        let rows = try SentPlanRow.decodeList(Data(sent.utf8))
        XCTAssertEqual(rows.map(\.id), ["p1"])
        XCTAssertEqual(SentPlan(row: rows[0], profiles: []).shareToken, Self.token)
    }

    // MARK: - Sending the same plan again

    private static let token = "0123456789abcdef0123456789abcdef"

    func testTheSamePlanSentAgainKeepsItsLink() {
        let start = Self.at(19, 21)
        let open = SentPlan(id: "p1", ownerId: "me", title: "Saturday at Dante", startsAt: start, expiresAt: Self.at(22, 12),
                            stops: ["Dante", "Smalls"], joiners: [], shareToken: Self.token)
        func link(_ title: String = "Saturday at Dante", _ startsAt: Date? = start, _ stops: [String] = ["Dante", "Smalls"],
                  now: Date = Self.sunday) -> String? {
            SentPlan.link(in: [open], title: title, startsAt: startsAt, stopNames: stops, now: now)?.token
        }
        XCTAssertEqual(link(), Self.token)
        XCTAssertEqual(link(" Saturday at Dante ", start.addingTimeInterval(0.4)), Self.token, "as the server kept it")
        XCTAssertNil(link("Sunday at Dante"))
        XCTAssertNil(link("Saturday at Dante", Self.at(20, 21)))
        XCTAssertNil(link("Saturday at Dante", nil))
        XCTAssertNil(link("Saturday at Dante", start, ["Smalls", "Dante"]))
        XCTAssertNil(link(now: Self.at(22, 12)), "its link is over")
    }

    func testAPlanIsMadeOnceAndSentWithItsLink() {
        var send = PlanSend()
        XCTAssertEqual(send.tapped(), .make)
        XCTAssertTrue(send.isMaking)
        XCTAssertEqual(send.tapped(), .wait, "a double tap makes one plan")
        XCTAssertEqual(send.made(link: "L", planId: "p1"), .handOff(link: "L"))
        XCTAssertEqual(send.tapped(), .handOff(link: "L"), "sending again uses the same link")
        XCTAssertEqual(send.draftClosed(), .wait, "it was sent, so it stays")
    }

    func testAPlanThatCouldNotBeMadeGoesOutAsTextAndIsTriedAgain() {
        var send = PlanSend()
        _ = send.tapped()
        XCTAssertEqual(send.made(link: nil, planId: nil), .handOff(link: nil))
        XCTAssertEqual(send.tapped(), .make)
    }

    func testAPlanNobodyWasSentIsTakenBack() {
        // The sheet closes while the plan is being made, then the draft does.
        var send = PlanSend()
        _ = send.tapped()
        send.sheetClosed()
        XCTAssertEqual(send.made(link: "L", planId: "p1"), .wait)
        XCTAssertEqual(send.draftClosed(), .discard(planId: "p1"))
        XCTAssertEqual(send.draftClosed(), .wait, "once")
        // Both close before the server answers.
        send = PlanSend()
        _ = send.tapped()
        send.sheetClosed()
        XCTAssertEqual(send.draftClosed(), .wait)
        XCTAssertEqual(send.made(link: "L", planId: "p1"), .discard(planId: "p1"))
        // Closed while waiting, then sent after all.
        send = PlanSend()
        _ = send.tapped()
        send.sheetClosed()
        _ = send.made(link: "L", planId: "p1")
        XCTAssertEqual(send.tapped(), .handOff(link: "L"))
        XCTAssertEqual(send.draftClosed(), .wait)
        // One that was already there isn't this send's to delete.
        send = PlanSend()
        _ = send.tapped()
        send.sheetClosed()
        _ = send.made(link: "L", planId: nil)
        XCTAssertEqual(send.draftClosed(), .wait)
        // Another tab was in front of the draft, and it's back.
        send = PlanSend()
        _ = send.draftClosed()
        send.draftOpened()
        _ = send.tapped()
        send.sheetClosed()
        XCTAssertEqual(send.made(link: "L", planId: "p1"), .wait)
    }

    // MARK: - Reads and changes that overlap

    private func lists() -> PlanLists {
        var l = PlanLists()
        let read = l.beginRead()
        l.finishRead(read, sent: [plan([sam, ava])], joined: [joinedPlan], now: Self.sunday)
        return l
    }

    private let joinedPlan = JoinedPlan(id: "p2", title: "T", startsAt: nil, expiresAt: at(22, 12), stops: ["Dante"], ownerName: nil)
    private var samJoiner: PlanJoiner { PlanJoiner(userId: "sam", friend: sam) }

    func testAReadThatStartedBeforeAChangeIsDroppedAndAskedForAgain() {
        var l = lists()
        let read = l.beginRead()
        XCTAssertEqual(l.startRemoving(samJoiner, from: "p1"), 0)
        l.finishRead(read, sent: [plan([sam, ava, ben])], joined: nil, now: Self.sunday)
        XCTAssertEqual(l.sent.first?.joiners.map(\.userId), ["ava"])
        l.removed(samJoiner, from: "p1")
        XCTAssertTrue(l.takeMissedRead(), "Ben joined, and only the dropped read knew")
        XCTAssertFalse(l.takeMissedRead(), "once")
        var quiet = lists()
        quiet.left(planId: "p2")
        XCTAssertTrue(quiet.joined.isEmpty)
        XCTAssertFalse(quiet.takeMissedRead(), "nothing was being read")
    }

    func testAReadDuringARemovalDoesNotBringThemBack() {
        var l = lists()
        _ = l.startRemoving(samJoiner, from: "p1")
        XCTAssertNil(l.startRemoving(samJoiner, from: "p1"), "a double tap asks the server once")
        let read = l.beginRead()
        l.finishRead(read, sent: [plan([sam, ava])], joined: nil, now: Self.sunday)
        XCTAssertEqual(l.sent.first?.joiners.map(\.userId), ["ava"])
        l.putBack(samJoiner, on: "p1", at: 0)
        XCTAssertEqual(l.sent.first?.joiners.map(\.userId), ["sam", "ava"], "the server said no")
        l.putBack(samJoiner, on: "p1", at: 0)
        XCTAssertEqual(l.sent.first?.joiners.count, 2)
    }

    func testAFailedReadKeepsThePlansButNotExpiredOnes() {
        var l = lists()
        var read = l.beginRead()
        l.finishRead(read, sent: nil, joined: nil, now: Self.sunday)
        XCTAssertEqual(l.sent.count + l.joined.count, 2)
        read = l.beginRead()
        l.finishRead(read, sent: nil, joined: nil, now: Self.at(22, 12))
        XCTAssertEqual(l.sent.count + l.joined.count, 0)
    }

    func testSigningOutDropsThePlansAndAnyReadUnderWay() {
        var l = lists()
        let read = l.beginRead()
        l.clear()
        l.finishRead(read, sent: [plan([sam])], joined: [joinedPlan], now: Self.sunday)
        XCTAssertTrue(l.sent.isEmpty && l.joined.isEmpty)
        l.putBack(samJoiner, on: "p1", at: 0)
        XCTAssertTrue(l.sent.isEmpty)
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
        for claim in ["and a link code, for 3 days", "Then we delete it, with who joined",
                      "see its title, start time, places and your name", "Lore suggests who joined on \"Who was there?\" and you choose",
                      "You can take anyone off a plan, and a friend can leave it, at any time"] {
            XCTAssertTrue(policy.contains(claim), "the policy no longer says: \(claim)")
        }
    }
}
