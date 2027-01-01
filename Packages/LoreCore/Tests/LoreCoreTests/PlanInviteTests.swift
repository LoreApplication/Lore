import XCTest
@testable import LoreCore

/// Nights people can join (`PlanInvite.swift`). Wednesday Dec 30 2026, New York.
final class PlanInviteTests: XCTestCase {
    private static var ny: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private let cal = PlanInviteTests.ny
    private static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        ny.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { Self.at(day, hour, minute) }
    private let token = "0123456789abcdef0123456789abcdef"
    private let sam = SBFriend(id: "sam", username: "sam", displayName: "Sam Park", avatarUrl: nil)
    private let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
    private let jo = SBFriend(id: "jo", username: "jo", displayName: nil, avatarUrl: nil)
    private let leo = SBFriend(id: "leo", username: "leo", displayName: "Leo", avatarUrl: nil)

    private func crawl() -> PlanDraft {
        var d = PlanDraft(startsAt: at(30, 20))
        for name in ["Bar Pisellino", "Dante", "Smalls"] { d.add(InviteStop(name: name)) }
        return d
    }
    private func times(_ d: PlanDraft) -> [String] { d.stops.map { PlanTime.label($0.at, cal) } }

    // MARK: - Making one

    func testANewPlanOpensOnTheNextEvening() {
        XCTAssertEqual(PlanDraft.usualStart(now: at(30, 15), calendar: cal), at(30, 20))
        XCTAssertEqual(PlanDraft.usualStart(now: at(30, 21), calendar: cal), at(31, 20))
        XCTAssertEqual(PlanDraft.usualStart(now: at(25, 12), calendar: cal), at(25, 21), "9 PM on a Friday")
    }

    func testStopsFollowOneAnotherUpToSix() {
        var d = crawl()
        XCTAssertEqual(times(d), ["8 PM", "9:15 PM", "10:30 PM"])
        for i in 0..<5 { d.add(InviteStop(name: "\(i)")) }
        XCTAssertEqual(d.stops.count, 6)
        XCTAssertTrue(d.isFull)
        XCTAssertEqual(Set(d.stops.map(\.id)).count, 6)
    }

    func testAStopsTimePutsItInOrder() {
        var d = crawl()
        d.setTime(d.stops[2].id, to: at(1, 0, 30), calendar: cal)
        XCTAssertEqual(d.stops[2].at, at(31, 0, 30), "half past midnight is later that night")
        d.setTime(d.stops[2].id, to: at(1, 20, 30), calendar: cal)
        XCTAssertEqual(d.stops.map(\.place.name), ["Bar Pisellino", "Smalls", "Dante"])
        d.setTime(d.stops[2].id, to: at(1, 19), calendar: cal)
        XCTAssertEqual(d.stops.first?.place.name, "Dante")
        XCTAssertEqual(d.startsAt, at(30, 19), "the night starts at its first stop")
    }

    /// The wheel says every time it passes. Each one used to move a plan's only stop another day on.
    func testSpinningTheWheelAndBackKeepsTheDay() {
        var d = PlanDraft(startsAt: at(30, 20))
        d.add(InviteStop(name: "Dante"))
        let id = d.stops[0].id
        for hour in [8, 20, 8, 11, 2, 20] { d.setTime(id, to: at(1, hour), calendar: cal) }
        XCTAssertEqual(d.startsAt, at(30, 20))
        XCTAssertEqual(d.stops[0].at, at(30, 20))

        var three = crawl()
        for hour in [11, 2, 20] { three.setTime(three.stops.first { $0.place.name == "Bar Pisellino" }!.id, to: at(1, hour), calendar: cal) }
        XCTAssertEqual(three, crawl(), "and with others on it")

        d.start(at: at(31, 21))
        d.setTime(id, to: at(1, 22), calendar: cal)
        XCTAssertEqual(d.startsAt, at(31, 22), "a new day for the night is kept")
    }

    func testTheWholeNightMovesWithItsStart() {
        var d = crawl()
        d.start(at: at(31, 21))
        XCTAssertEqual(d.stops.map(\.at), [at(31, 21), at(31, 22, 15), at(31, 23, 30)])
    }

    func testTakingOffTheFirstStopKeepsTheStart() {
        var d = crawl()
        d.remove(d.stops[0].id)
        XCTAssertEqual(d.startsAt, at(30, 20))
        XCTAssertEqual(times(d), ["8 PM", "9:15 PM"])
        d.remove(d.stops[1].id)
        d.remove("nothing")
        XCTAssertEqual(times(d), ["8 PM"])
    }

    func testAPlanIsNamedForItsDayUntilYouNameIt() {
        var d = PlanDraft(startsAt: at(30, 20))
        XCTAssertEqual(d.title(calendar: cal), "Wednesday night")
        d.add(InviteStop(name: "Dante"))
        XCTAssertEqual(d.title(calendar: cal), "Wednesday at Dante")
        d.name = "  One before New Year's "
        XCTAssertEqual(d.title(calendar: cal), "One before New Year's")
    }

    func testTryThisNightMakesTheSamePlan() {
        let plan = NightPlan(start: WeekPlace(name: "Dante", area: "Greenwich Village", latitude: 40.7, longitude: -74),
                             next: (0..<8).map { WeekPlace(name: "\($0)") })
        let d = PlanDraft(copying: plan, startsAt: at(30, 20))
        XCTAssertEqual(d.stops.count, 6)
        XCTAssertEqual(d.stops[0].place, InviteStop(name: "Dante", at: at(30, 20), area: "Greenwich Village", latitude: 40.7, longitude: -74))
    }

    // MARK: - The sky

    func testEveryStopAndEveryoneHasAStarOfTheirOwn() {
        for n in 0...6 {
            let names = Array(repeating: "Bar Pisellino", count: n)
            let stops = PlanSky.stops(n)
            XCTAssertEqual(stops.count, n)
            XCTAssertEqual(stops.map(\.y), stops.map(\.y).sorted())
            let lit = PlanSky.lit(40, stopNames: names)
            XCTAssertGreaterThanOrEqual(lit.count, 8, "\(n) stops")
            XCTAssertLessThanOrEqual(lit.count, PlanSky.maxLit)
            for p in stops + lit.map(\.at) { XCTAssertTrue((0.04...0.96).contains(p.x) && (0.08...0.92).contains(p.y)) }
            XCTAssertEqual(PlanSky.lit(3, stopNames: names), Array(lit.prefix(3)), "a yes never moves a star that's lit")
            XCTAssertEqual(lit.dropFirst().filter { $0.from == nil }.count, 0)
        }
    }

    func testTheFourSkies() {
        XCTAssertEqual(PlanLook.allCases.map(\.rawValue), ["midnight", "dusk", "dawn", "ember"], "as night_plans_look")
        XCTAssertEqual(PlanLook(server: "aurora"), .midnight)
        XCTAssertEqual(PlanLook(server: nil), .midnight)
    }

    // MARK: - The invite

    private func invite(host: String? = nil, people: [SBFriend] = [], stars: Int = 0, mine: Bool = false) -> PlanInvite {
        PlanInvite(id: "p", token: mine ? token : nil, title: "One before New Year's", startsAt: at(30, 20),
                   stops: crawl().stops.map(\.place), look: .dusk, host: host, ownerName: "Noah Butler", isMine: mine,
                   stars: stars, people: people)
    }

    func testReadingTheServersAnswer() throws {
        let json = """
        {"id":"p","token":null,"title":"T","starts_at":"2026-12-31T01:00:00+00:00","expires_at":null,"look":"ember",
         "stops":[{"name":"Dante","at":"2026-12-31T01:00:00Z","lat":40.7,"lng":-74,"cat":"Drinks"},{"nope":1},{"name":" "},{"name":"Smalls","at":7}],
         "host":"Juniper Room","owner":"Noah","link_joins":true,"mine":false,"joined":true,"open":true,"stars":9,
         "people":[{"id":"sam","username":"sam","display_name":"Sam","avatar_url":null},{"id":1}]}
        """
        let p = try XCTUnwrap(PlanInvite.decode(Data(json.utf8)))
        XCTAssertEqual(p.startsAt, at(30, 20))
        XCTAssertEqual(p.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(p.stops[0].category, .drinks)
        XCTAssertNil(p.stops[1].at)
        XCTAssertEqual(p.look, .ember)
        XCTAssertEqual(p.people.map(\.id), ["sam"])
        XCTAssertEqual(p.litCount, 9)
        XCTAssertNil(p.link)
        XCTAssertNil(try PlanInvite.decode(Data("null".utf8)))
    }

    func testAStopGoesToTheServerAndBack() throws {
        let stop = InviteStop(name: "Dante", at: at(30, 20), area: "Greenwich Village", latitude: 40.7, longitude: -74, category: .drinks)
        let data = try JSONSerialization.data(withJSONObject: stop.json)
        XCTAssertEqual(try JSONDecoder().decode(InviteStop.self, from: data), stop)
        let home = InviteStop(name: "Sam's place", area: "Chelsea", latitude: 40.7, longitude: -74, isPrivate: true)
        XCTAssertEqual(home.json.keys.sorted(), ["cat", "home", "name"], "someone's place never says where")
    }

    func testAnEarlierLoreStillReadsANewPlan() throws {
        // `SentPlanRow` and `JoinedPlan` in 1.0.1 read only each stop's name.
        let json = """
        [{"id":"p","user_id":"me","title":"T","starts_at":null,"expires_at":"2027-01-01T01:00:00Z","share_token":"\(token)",
          "stops":[{"name":"Dante","at":"2026-12-31T01:00:00Z","area":"Greenwich Village","cat":"Drinks"}],"plan_joins":[]}]
        """
        let row = try XCTUnwrap(SentPlanRow.decodeList(Data(json.utf8)).first)
        XCTAssertEqual(row.stops, ["Dante"])
        XCTAssertEqual(SentPlan(row: row, profiles: []).places.first?.area, "Greenwich Village")
    }

    func testTheTextThatGoesOut() {
        XCTAssertEqual(invite(mine: true).shareText(calendar: cal), """
        One before New Year's
        Wed, Dec 30, 8 PM
        8 PM Bar Pisellino
        9:15 PM Dante
        10:30 PM Smalls
        Join: https://loreapplication.github.io/Lore/plan.html?t=\(token)
        """)
        XCTAssertNil(invite().shareText(calendar: cal), "only its owner has the link")
    }

    func testWhosInIsNamesNeverANumber() {
        XCTAssertNil(PlanInviteCopy.whosIn([], me: "me"))
        XCTAssertEqual(PlanInviteCopy.whosIn([sam], me: "me"), "Sam is in")
        XCTAssertEqual(PlanInviteCopy.whosIn([sam], me: "SAM"), "You're in")
        XCTAssertEqual(PlanInviteCopy.whosIn([sam, ava, jo], me: "ava"), "You, Sam and jo are in")
        XCTAssertEqual(PlanInviteCopy.whosIn([sam, ava, jo, leo], me: nil), "Sam, Ava and others are in")
    }

    func testAnsweringLightsYourStarAndTakesItBack() {
        let before = invite(people: [sam])
        let isIn = before.answered(isIn: true, me: ava)
        XCTAssertEqual(isIn.people.map(\.id), ["sam", "ava"])
        XCTAssertEqual(isIn.litCount, 2)
        XCTAssertEqual(isIn.answered(isIn: true, me: ava), isIn, "twice is once")
        XCTAssertEqual(isIn.answered(isIn: false, me: ava), before)
    }

    func testTheInvitesWords() {
        XCTAssertEqual(PlanInviteCopy.kicker(invite()), "noah's planning a night")
        XCTAssertEqual(PlanInviteCopy.kicker(invite(mine: true)), "your plan")
        XCTAssertEqual(PlanInviteCopy.when(at(30, 20), calendar: cal), "wed, dec 30 · 8 pm")
        XCTAssertEqual(PlanInviteCopy.when(at(30, 20, 30), calendar: cal), "wed, dec 30 · 8:30 pm")
        XCTAssertTrue(PlanInviteCopy.whoSees(invite(host: "Juniper Room")).hasPrefix("Juniper Room never sees who's in."))
        XCTAssertEqual(PlanInviteCopy.route(invite().stops, calendar: cal),
                       "Bar Pisellino at 8 PM, then Dante at 9:15 PM, then Smalls at 10:30 PM")
    }

    /// What the invite says about who sees a yes is what the policy says.
    func testThePrivacyPolicyMatchesTheInvite() throws {
        XCTAssertEqual(PlanInviteCopy.whoSees(PlanInvite(id: "p", title: "T", startsAt: nil, stops: [], linkJoins: false)),
                       "Only whoever sent it sees that you're in.")
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        guard let policy = try? String(contentsOf: root.appendingPathComponent("docs/privacy-policy.md"), encoding: .utf8) else {
            throw XCTSkip("docs not reachable from this test run")
        }
        for claim in ["2 days after it starts", "Anyone who has the link can see", "so do people who open the plan in Lore",
                      "only once there are at least 10, and never who", "Joining never adds anyone to your night"] {
            XCTAssertTrue(policy.contains(claim), "the policy no longer says: \(claim)")
        }
    }

    // MARK: - Now and next

    func testNowAndNextFollowThePlansTimes() {
        let p = invite()
        func line(_ d: Date) -> String? {
            PlanInviteCopy.moment(.at(d, startsAt: p.startsAt, stops: p.stops), stops: p.stops, calendar: cal)
        }
        XCTAssertNil(line(at(30, 19)))
        XCTAssertEqual(line(at(30, 20)), "now Bar Pisellino · next Dante, 9:15 PM")
        XCTAssertEqual(line(at(30, 22)), "now Dante · next Smalls, 10:30 PM")
        XCTAssertEqual(line(at(31, 1)), "now Smalls")
        XCTAssertNil(line(at(31, 9)))
        XCTAssertTrue(p.isOver(now: at(31, 9)))
        XCTAssertEqual(PlanMoment.at(at(30, 21), startsAt: p.startsAt, stops: [InviteStop(name: "Dante"), InviteStop(name: "Smalls")]),
                       PlanMoment(now: nil, next: nil), "no times, no route")
    }

    // MARK: - The morning after

    private func sent(_ id: String, _ startsAt: Date, joiners: [SBFriend] = [], owner: String = "me") -> SentPlan {
        SentPlan(id: id, ownerId: owner, title: id, startsAt: startsAt, expiresAt: startsAt.addingTimeInterval(48 * 3600),
                 stops: ["Dante"], joiners: joiners.map { PlanJoiner(userId: $0.id, friend: $0) })
    }

    func testTheMorningAfterFindsYourPlan() {
        func found(_ plans: [SentPlan], night: String = "2026-12-30", now: Date) -> String? {
            PlanMorning.plan(for: night, in: plans, ownerId: "ME", now: now, calendar: cal)?.id
        }
        let wed = sent("wed", at(30, 20))
        XCTAssertEqual(found([wed], now: at(31, 10)), "wed")
        XCTAssertNil(found([wed], now: at(30, 23)), "not while the night is on")
        XCTAssertNil(found([wed], now: at(31, 4)), "nor before 5 AM")
        XCTAssertNil(found([wed], night: "2026-12-29", now: at(31, 10)))
        XCTAssertNil(found([sent("theirs", at(30, 20), owner: "sam")], now: at(31, 10)))
        XCTAssertEqual(found([sent("late", at(31, 1))], now: at(31, 10)), "late", "1 AM is still Wednesday night")
        XCTAssertEqual(found([wed, sent("joined", at(30, 21), joiners: [sam])], now: at(31, 10)), "joined")
    }
}
