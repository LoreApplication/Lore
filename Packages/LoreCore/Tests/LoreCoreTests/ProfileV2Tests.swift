import XCTest
@testable import LoreCore

/// Profile v2 (behind `LaunchFlags.profileV2`): the circle web's layout, breadcrumbs, the
/// weekend streak, the month calendar, reading `circle` / `nights_together`, and the copy.
final class ProfileV2Tests: XCTestCase {

    /// Profile v2 ships in the launch build (Noah, Dec 16).
    func testFlagIsOnForTheLaunchBuild() {
        XCTAssertTrue(LaunchFlags.profileV2)
    }

    // MARK: - Circle layout

    private func members(_ weights: [Int]) -> [CircleLayoutInput] {
        weights.enumerated().map { CircleLayoutInput(id: "m\($0.offset)", weight: $0.element) }
    }

    func testLayoutIsDeterministic() {
        let input = members([11, 9, 7, 7, 4, 3, 2, 2])
        let a = CircleLayout.layout(members: input, privateCount: 2, width: 342)
        let b = CircleLayout.layout(members: input, privateCount: 2, width: 342)
        XCTAssertEqual(a, b)
    }

    func testHeavierMembersSitCloserAndBigger() {
        let layout = CircleLayout.layout(members: members([3, 11, 7, 1, 9, 5, 2, 4]), privateCount: 0, width: 342)
        let center = layout.center.center
        // Heaviest first.
        XCTAssertEqual(layout.members.map(\.id), ["m1", "m4", "m2", "m5", "m7", "m0", "m6", "m3"])
        for (heavier, lighter) in zip(layout.members, layout.members.dropFirst()) {
            XCTAssertGreaterThanOrEqual(heavier.radius, lighter.radius)
            // Closeness as a share of the ellipse (the ellipse is wider than tall).
            let rx = 342 / 2 - CircleLayout.maxNodeRadius - CircleLayout.labelHalfWidth
            let ry = CircleLayout.preferredHeight / 2 - CircleLayout.maxNodeRadius - CircleLayout.labelRoom
            func share(_ p: CircleNodePlacement) -> Double {
                let dx = (p.center.x - center.x) / rx, dy = (p.center.y - center.y) / ry
                return (dx * dx + dy * dy).squareRoot()
            }
            XCTAssertLessThan(share(heavier), share(lighter) + 1e-9)
        }
        XCTAssertEqual(layout.members.first?.radius, CircleLayout.maxNodeRadius)
    }

    func testEqualWeightsKeepTheServersOrder() {
        let layout = CircleLayout.layout(members: members([5, 5, 5]), privateCount: 0, width: 342)
        XCTAssertEqual(layout.members.map(\.id), ["m0", "m1", "m2"])
    }

    func testNothingOverlapsAndEverythingFitsForEveryCount() {
        for width in [300.0, 342, 390] {
            for count in 0...8 {
                for privateCount in [0, 3] {
                    let layout = CircleLayout.layout(members: members((0..<count).map { 20 - 2 * $0 }),
                                                     privateCount: privateCount, width: width)
                    let nodes = [layout.center] + layout.members + (layout.privateBubble.map { [$0] } ?? [])
                    for (i, a) in nodes.enumerated() {
                        XCTAssertGreaterThanOrEqual(a.center.x - a.radius, 0, "\(width) \(count)")
                        XCTAssertLessThanOrEqual(a.center.x + a.radius, width, "\(width) \(count)")
                        XCTAssertGreaterThanOrEqual(a.center.y - a.radius, 0, "\(width) \(count)")
                        XCTAssertLessThanOrEqual(a.center.y + a.radius + CircleLayout.labelRoom, layout.height)
                        for b in nodes.dropFirst(i + 1) {
                            let gap = a.center.distance(to: b.center) - a.radius - b.radius
                            XCTAssertGreaterThan(gap, 4, "\(a.id) and \(b.id) touch at \(width), \(count) members")
                        }
                    }
                }
            }
        }
    }

    func testPrivateBubbleOnlyWithPrivatePeopleAndInTheNextSlot() {
        XCTAssertNil(CircleLayout.layout(members: members([4]), privateCount: 0, width: 342).privateBubble)
        let layout = CircleLayout.layout(members: members([4, 3]), privateCount: 2, width: 342)
        let bubble = try? XCTUnwrap(layout.privateBubble)
        XCTAssertEqual(bubble?.id, CircleLayout.privateId)
        XCTAssertFalse(layout.members.contains { $0.center == bubble?.center })
        // Eight members and private people: the bubble takes the ninth slot.
        let full = CircleLayout.layout(members: members(Array(repeating: 3, count: 8)), privateCount: 1, width: 342)
        XCTAssertNotNil(full.privateBubble)
    }

    func testAtMostEightMembersEachOnce() {
        var input = members(Array(1...10))
        input.append(CircleLayoutInput(id: "m9", weight: 99))   // a duplicate id
        let layout = CircleLayout.layout(members: input, privateCount: 0, width: 342)
        XCTAssertEqual(layout.members.count, 8)
        XCTAssertEqual(Set(layout.members.map(\.id)).count, 8)
        XCTAssertEqual(layout.members.first?.id, "m9")
    }

    func testSpokeWidthGrowsWithWeight() {
        XCTAssertEqual(CircleLayout.spokeWidth(weight: 10, maxWeight: 10), 5)
        XCTAssertEqual(CircleLayout.spokeWidth(weight: 0, maxWeight: 10), 1.5)
        XCTAssertEqual(CircleLayout.spokeWidth(weight: 3, maxWeight: 0), 1.5)
        XCTAssertLessThan(CircleLayout.spokeWidth(weight: 4, maxWeight: 10), CircleLayout.spokeWidth(weight: 6, maxWeight: 10))
        XCTAssertLessThan(CircleLayout.edgeWidth, CircleLayout.spokeWidth(weight: 0, maxWeight: 10))
    }

    func testLineHitFindsTheNearestLineButNotAFace() {
        let layout = CircleLayout.layout(members: members([5, 4]), privateCount: 0, width: 342)
        let center = layout.center, m0 = layout.members[0], m1 = layout.members[1]
        let lines: [(a: String, b: String)] = [(CircleLayout.centerId, "m0"), (CircleLayout.centerId, "m1"), ("m0", "m1")]
        // Halfway along the spoke to m0.
        let mid = CirclePoint(x: (center.center.x + m0.center.x) / 2, y: (center.center.y + m0.center.y) / 2)
        let hit = CircleLayout.lineHit(at: mid, lines: lines, in: layout)
        XCTAssertEqual(hit?.a, CircleLayout.centerId)
        XCTAssertEqual(hit?.b, "m0")
        // Halfway between the two friends.
        let between = CirclePoint(x: (m0.center.x + m1.center.x) / 2, y: (m0.center.y + m1.center.y) / 2)
        XCTAssertEqual(CircleLayout.lineHit(at: between, lines: lines, in: layout)?.b, "m1")
        // On a face: the face's tap, not a line's.
        XCTAssertNil(CircleLayout.lineHit(at: m0.center, lines: lines, in: layout))
        // Far from everything.
        XCTAssertNil(CircleLayout.lineHit(at: CirclePoint(x: 0, y: layout.height), lines: lines, in: layout))
    }

    func testDistanceToSegment() {
        let a = CirclePoint(x: 0, y: 0), b = CirclePoint(x: 10, y: 0)
        XCTAssertEqual(CircleLayout.distance(from: CirclePoint(x: 5, y: 3), toSegment: a, b), 3, accuracy: 1e-9)
        XCTAssertEqual(CircleLayout.distance(from: CirclePoint(x: 13, y: 4), toSegment: a, b), 5, accuracy: 1e-9)
        XCTAssertEqual(CircleLayout.distance(from: CirclePoint(x: 3, y: 4), toSegment: a, a), 5, accuracy: 1e-9)
    }

    // MARK: - Breadcrumbs

    func testBreadcrumbsPushPopJump() {
        var trail = Breadcrumbs(["Noah"])
        trail.push("Ben")
        trail.push("Dante")
        XCTAssertEqual(trail.items, ["Noah", "Ben", "Dante"])
        XCTAssertEqual(trail.current, "Dante")
        XCTAssertEqual(trail.pop(), "Dante")
        XCTAssertEqual(trail.items, ["Noah", "Ben"])
        trail.push("Maya")
        trail.push("Sam")
        trail.jump(to: 1)
        XCTAssertEqual(trail.items, ["Noah", "Ben"])
        trail.jump(to: 7)   // outside: nothing changes
        XCTAssertEqual(trail.items, ["Noah", "Ben"])
        trail.jump(to: 1)   // the current page: nothing changes
        XCTAssertEqual(trail.items, ["Noah", "Ben"])
        trail.jump(to: 0)
        XCTAssertEqual(trail.items, ["Noah"])
        XCTAssertEqual(trail.pop(), "Noah")
        XCTAssertNil(trail.pop())
        XCTAssertTrue(trail.isEmpty)
    }

    func testBreadcrumbsShowFiveWithAnEllipsisInFront() {
        let short = Breadcrumbs(["A", "B", "C"]).visible()
        XCTAssertFalse(short.showsEllipsis)
        XCTAssertNil(short.ellipsisIndex)
        XCTAssertEqual(short.crumbs.map(\.element), ["A", "B", "C"])

        let five = Breadcrumbs(["A", "B", "C", "D", "E"]).visible()
        XCTAssertFalse(five.showsEllipsis)
        XCTAssertEqual(five.crumbs.count, 5)

        let long = Breadcrumbs(["A", "B", "C", "D", "E", "F", "G"]).visible()
        XCTAssertTrue(long.showsEllipsis)
        XCTAssertEqual(long.hiddenCount, 2)
        XCTAssertEqual(long.ellipsisIndex, 1)
        XCTAssertEqual(long.crumbs.map(\.element), ["C", "D", "E", "F", "G"])
        // Each crumb keeps its place in the whole trail, for a jump.
        XCTAssertEqual(long.crumbs.map(\.index), [2, 3, 4, 5, 6])

        XCTAssertEqual(Breadcrumbs(["A", "B"]).visible(cap: 0).crumbs.map(\.element), ["B"])
        XCTAssertTrue(Breadcrumbs<String>().visible().crumbs.isEmpty)
    }

    // MARK: - Weekend streak

    private let gmt: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "GMT")!
        return c
    }()

    private func day(_ s: String) -> Date { WeekendStreak.date(ofStoredDay: s, calendar: gmt)! }

    func testWeekendStreakCountsBackFromLastWeekend() {
        let wednesday = day("2026-12-16")
        // Sat Dec 12, Sat Dec 5, Sat Nov 28.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-12"), day("2026-12-05"), day("2026-11-28")],
                                           now: wednesday, calendar: gmt), 3)
        // Sunday and Friday count as the weekend too.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-13"), day("2026-12-04")],
                                           now: wednesday, calendar: gmt), 2)
        // A gap ends it.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-12"), day("2026-11-28")],
                                           now: wednesday, calendar: gmt), 1)
        // Two nights on one weekend are one weekend.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-11"), day("2026-12-12")],
                                           now: wednesday, calendar: gmt), 1)
    }

    func testWeekendStreakIsZeroWhenLastWeekendHadNone() {
        let wednesday = day("2026-12-16")
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-05"), day("2026-11-28")],
                                           now: wednesday, calendar: gmt), 0)
        // Weeknights don't make a weekend: Thursday Dec 10 and Wednesday Dec 9.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-10"), day("2026-12-09")],
                                           now: wednesday, calendar: gmt), 0)
        XCTAssertEqual(WeekendStreak.count(nightDates: [], now: wednesday, calendar: gmt), 0)
    }

    func testAWeekendUnderWayDoesNotBreakTheStreak() {
        let saturday = day("2026-12-19")
        // Nothing yet this weekend: still 2, from last weekend back.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-12"), day("2026-12-05")],
                                           now: saturday, calendar: gmt), 2)
        // Friday of this weekend already: 3.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-18"), day("2026-12-12"), day("2026-12-05")],
                                           now: saturday, calendar: gmt), 3)
        // Monday after: last weekend is the one to start from.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-13")], now: day("2026-12-14"), calendar: gmt), 1)
        // Sunday, with Friday's night: 1.
        XCTAssertEqual(WeekendStreak.count(nightDates: [day("2026-12-18")], now: day("2026-12-20"), calendar: gmt), 1)
    }

    func testWeekendStreakFromStoredDaysSkipsJunk() {
        XCTAssertEqual(WeekendStreak.count(nightDays: ["2026-12-12", "2026-12-05", "not a date", "2026-02-30"],
                                           now: day("2026-12-16"), calendar: gmt), 2)
        XCTAssertNil(WeekendStreak.date(ofStoredDay: "2026-02-30", calendar: gmt))
        XCTAssertNil(WeekendStreak.date(ofStoredDay: "", calendar: gmt))
    }

    func testWeekendKeyIsTheFriday() {
        XCTAssertEqual(WeekendStreak.weekendKey(of: day("2026-12-13"), calendar: gmt), 20261211)
        XCTAssertEqual(WeekendStreak.weekendKey(of: day("2026-12-11"), calendar: gmt), 20261211)
        XCTAssertNil(WeekendStreak.weekendKey(of: day("2026-12-10"), calendar: gmt))
        // Across a month end: Sun Jan 3, 2027 belongs to Fri Jan 1.
        XCTAssertEqual(WeekendStreak.weekendKey(of: day("2027-01-03"), calendar: gmt), 20270101)
    }

    // MARK: - Month calendar

    func testDecember2026MondayFirstMatchesTheMockup() {
        let grid = MonthGrid(month: CalendarMonth(year: 2026, month: 12), firstWeekday: 2)
        XCTAssertEqual(grid.weeks.count, 5)
        XCTAssertTrue(grid.weeks.allSatisfy { $0.count == 7 })
        // Nov 30 leads, then Tuesday Dec 1.
        XCTAssertEqual(grid.weeks[0][0], MonthGridDay(day: "2026-11-30", dayOfMonth: 30, inMonth: false))
        XCTAssertEqual(grid.weeks[0][1], MonthGridDay(day: "2026-12-01", dayOfMonth: 1, inMonth: true))
        // Fri Dec 11, Sat 12, Sun 13 in the second week's last three columns.
        XCTAssertEqual(grid.weeks[1][4...6].map(\.day), ["2026-12-11", "2026-12-12", "2026-12-13"])
        // Thursday Dec 31, then Jan 1–3 to fill the week.
        XCTAssertEqual(grid.weeks[4].map(\.dayOfMonth), [28, 29, 30, 31, 1, 2, 3])
        XCTAssertEqual(grid.weeks[4][4].day, "2027-01-01")
        XCTAssertEqual(grid.weeks.flatMap { $0 }.filter(\.inMonth).count, 31)
    }

    func testSundayFirstAndAFourWeekFebruary() {
        let december = MonthGrid(month: CalendarMonth(year: 2026, month: 12), firstWeekday: 1)
        XCTAssertEqual(december.weeks[0].prefix(3).map(\.dayOfMonth), [29, 30, 1])
        // February 2026 starts on a Sunday and has 28 days: exactly four weeks.
        let february = MonthGrid(month: CalendarMonth(year: 2026, month: 2), firstWeekday: 1)
        XCTAssertEqual(february.weeks.count, 4)
        XCTAssertTrue(february.weeks.flatMap { $0 }.allSatisfy(\.inMonth))
        // A leap February.
        XCTAssertEqual(CalendarMonth(year: 2028, month: 2).dayCount, 29)
    }

    func testCalendarMonthArithmetic() {
        XCTAssertEqual(CalendarMonth(year: 2026, month: 12).next, CalendarMonth(year: 2027, month: 1))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 1).previous, CalendarMonth(year: 2025, month: 12))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 13), CalendarMonth(year: 2027, month: 1))
        XCTAssertEqual(CalendarMonth(storedDay: "2026-12-12"), CalendarMonth(year: 2026, month: 12))
        XCTAssertNil(CalendarMonth(storedDay: "2026-13-01"))
        XCTAssertNil(CalendarMonth(storedDay: "Dec 12"))
        XCTAssertLessThan(CalendarMonth(year: 2025, month: 12), CalendarMonth(year: 2026, month: 1))
        XCTAssertEqual(MonthGrid.columnWeekdays(firstWeekday: 2), [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(MonthGrid.columnWeekdays(firstWeekday: 1), [1, 2, 3, 4, 5, 6, 7])
    }

    func testNightsByDayAndMonthRange() {
        let byDay = nightIdsByDay([(id: "a", day: "2026-12-12"), (id: "b", day: "2026-12-12"),
                                   (id: "a", day: "2026-12-12"), (id: "c", day: "2026-11-28")])
        XCTAssertEqual(byDay["2026-12-12"], ["a", "b"])
        XCTAssertEqual(byDay["2026-11-28"], ["c"])
        let range = calendarMonthsRange(storedDays: ["2026-12-12", "2025-10-01", "junk", "2026-03-04"])
        XCTAssertEqual(range?.lowerBound, CalendarMonth(year: 2025, month: 10))
        XCTAssertEqual(range?.upperBound, CalendarMonth(year: 2026, month: 12))
        XCTAssertNil(calendarMonthsRange(storedDays: []))
    }

    // MARK: - Reading `circle`

    private let circleJSON = """
    {
      "user_id": "u-noah",
      "members": [
        {"user_id": "u-ben", "username": "ben", "display_name": "Ben Wilson", "avatar_url": null,
         "nights_together": 7, "weight": 11, "last_night_at": "2026-12-12", "is_mutual": true,
         "something_new": {"x": 1}},
        {"user_id": "u-dante", "username": "dante", "display_name": null,
         "nights_together": 3, "weight": 4, "last_night_at": null, "is_mutual": false},
        {"username": "no-id"},
        {"user_id": "u-maya", "username": "maya", "nights_together": "seven", "weight": null}
      ],
      "edges": [{"a": "u-ben", "b": "u-dante", "nights_together": 3}, {"a": "u-ben"}],
      "private_count": 2,
      "future_key": true
    }
    """

    func testCircleDecodesTolerantly() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(circleJSON.utf8)))
        XCTAssertEqual(payload.userId, "u-noah")
        XCTAssertEqual(payload.members.map(\.userId), ["u-ben", "u-dante", "u-maya"])
        XCTAssertEqual(payload.members[0].shownName, "Ben Wilson")
        XCTAssertEqual(payload.members[0].firstName, "Ben")
        XCTAssertTrue(payload.members[0].isMutual)
        XCTAssertEqual(payload.members[1].shownName, "dante")
        XCTAssertNil(payload.members[1].lastNightAt)
        // A count of the wrong type reads as 0, and a missing weight falls back to the count.
        XCTAssertEqual(payload.members[2].nightsTogether, 0)
        XCTAssertEqual(payload.members[2].weight, 0)
        XCTAssertEqual(payload.edges, [CircleEdge(a: "u-ben", b: "u-dante", nightsTogether: 3)])
        XCTAssertEqual(payload.privateCount, 2)
    }

    func testCircleNullAndOtherShapes() {
        XCTAssertNil(circlePayload(fromRPCBody: Data("null".utf8)))
        XCTAssertNil(circlePayload(fromRPCBody: Data("".utf8)))
        XCTAssertNil(circlePayload(fromRPCBody: Data("{\"message\":\"function not found\"}".utf8)))
        XCTAssertEqual(circlePayload(fromRPCBody: Data("[\(circleJSON)]".utf8))?.members.count, 3)
        XCTAssertEqual(circlePayload(fromRPCBody: Data("{\"circle\": \(circleJSON)}".utf8))?.privateCount, 2)
        let empty = circlePayload(fromRPCBody: Data("{\"members\": [], \"edges\": [], \"private_count\": 0}".utf8))
        XCTAssertEqual(empty, CirclePayload.empty)
        XCTAssertTrue(empty?.isEmpty == true)
        XCTAssertFalse(CirclePayload(userId: nil, members: [], edges: [], privateCount: 1).isEmpty)
    }

    func testNormalizedCircle() {
        func m(_ id: String, _ w: Int, _ last: String? = nil) -> CircleMember {
            CircleMember(userId: id, username: id, nightsTogether: w, weight: w, lastNightAt: last)
        }
        let payload = CirclePayload(
            userId: "owner",
            members: [m("a", 3, "2026-11-01"), m("OWNER", 50), m("b", 9), m("c", 3, "2026-12-01"), m("A", 3),
                      m("d", 1), m("e", 1), m("f", 1), m("g", 1), m("h", 1), m("i", 1)],
            edges: [CircleEdge(a: "a", b: "b", nightsTogether: 2), CircleEdge(a: "B", b: "a", nightsTogether: 2),
                    CircleEdge(a: "a", b: "a", nightsTogether: 2), CircleEdge(a: "a", b: "hidden", nightsTogether: 5)],
            privateCount: 4)
        let shown = payload.normalized()
        // Never the owner, each person once, heaviest first, latest night breaking ties, at most 8.
        XCTAssertEqual(shown.members.map(\.userId), ["b", "c", "a", "d", "e", "f", "g", "h"])
        XCTAssertEqual(shown.edges, [CircleEdge(a: "a", b: "b", nightsTogether: 2)])
        XCTAssertEqual(shown.privateCount, 4)
    }

    func testNightsTogetherReply() {
        XCTAssertEqual(nightsTogetherIds(fromRPCBody: Data("[\"n1\", \"n2\", \"N1\"]".utf8)), ["n1", "n2"])
        XCTAssertEqual(nightsTogetherIds(fromRPCBody: Data("[{\"nights_together\": \"n3\"}, {\"id\": \"n4\"}, {\"x\": 5}]".utf8)),
                       ["n3", "n4"])
        XCTAssertEqual(nightsTogetherIds(fromRPCBody: Data("[]".utf8)), [])
        XCTAssertNil(nightsTogetherIds(fromRPCBody: Data("null".utf8)))
        XCTAssertNil(nightsTogetherIds(fromRPCBody: Data("{\"code\": \"42883\"}".utf8)))
    }

    // MARK: - Copy

    func testYouAndLine() {
        // The number stays on its word's line: a no-break space after it (audit #335, 169).
        XCTAssertEqual(ProfileV2Copy.youAnd(name: "Ben", weekendStreak: 3, nightsTogether: 7),
                       "You and Ben · 3\u{00A0}weekends in a row")
        XCTAssertEqual(ProfileV2Copy.youAnd(name: "Ben", weekendStreak: 1, nightsTogether: 7),
                       "You and Ben · 7\u{00A0}nights together")
        XCTAssertEqual(ProfileV2Copy.youAnd(name: "Ben", weekendStreak: 0, nightsTogether: 1),
                       "You and Ben · 1\u{00A0}night together")
        // Nothing at all rather than "0 nights" or anything that sounds like a miss.
        XCTAssertNil(ProfileV2Copy.youAnd(name: "Ben", weekendStreak: 0, nightsTogether: 0))
    }

    func testCircleCopy() {
        XCTAssertEqual(ProfileV2Copy.circleHeading(isOwn: true, firstName: "Noah"), "Your circle")
        XCTAssertEqual(ProfileV2Copy.circleHeading(isOwn: false, firstName: "Ben"), "Ben\u{2019}s circle")
        XCTAssertEqual(ProfileV2Copy.nightsTogether(1), "1 night together")
        XCTAssertEqual(ProfileV2Copy.nightsTogether(14), "14 nights together")
        XCTAssertEqual(ProfileV2Copy.privateBubble(2), "+2 private")
        XCTAssertEqual(ProfileV2Copy.privateExplanation(1), "1 person in this circle keeps their profile private")
        XCTAssertEqual(ProfileV2Copy.privateExplanation(3), "3 people in this circle keep their profile private")
        XCTAssertEqual(ProfileV2Copy.webSummary(isOwn: true, firstName: "Noah", memberNames: ["Ben", "Maya", "Sam"],
                                                privateCount: 2),
                       "Your circle: Ben, Maya and Sam, and 2 private people")
        XCTAssertEqual(ProfileV2Copy.webSummary(isOwn: false, firstName: "Ben", memberNames: ["Dante"], privateCount: 0),
                       "Ben\u{2019}s circle: Dante")
        let ben = CircleMember(userId: "b", username: "ben", displayName: "Ben Wilson", nightsTogether: 14, weight: 20,
                               isMutual: true)
        XCTAssertEqual(ProfileV2Copy.faceLabel(ben), "Ben Wilson, 14 nights together, mutual")
        XCTAssertEqual(ProfileV2Copy.galleryLine(photos: 128, nights: 42), "128 photos from 42 nights")
        XCTAssertEqual(ProfileV2Copy.galleryLine(photos: 1, nights: 1), "1 photo from 1 night")
        XCTAssertEqual(ProfileV2Tab.allCases.map(\.title), ["People", "Nights", "Gallery"])
    }

    /// Your own Profile opens on Nights until People has someone in it, then on People.
    func testOwnProfileOpensOnNightsUntilPeopleHasSomeone() {
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(hasPeople: false), .nights)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(hasPeople: true), .people)
        // Only private people still counts as someone: People says "2 private people".
        let onlyPrivate = CirclePayload(userId: "me", members: [], edges: [], privateCount: 2)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(hasPeople: !onlyPrivate.isEmpty), .people)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(hasPeople: !CirclePayload.empty.isEmpty), .nights)
    }

    /// Your web grows with you (#363): nights first while the web is "Two of you", People from
    /// "Your table" (2 people with nights together) on.
    func testOwnProfileOpensOnNightsUntilTheWebIsATable() {
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: .twoOfYou), .nights)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: .table), .people)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: .orbit), .people)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: .sky), .people)
        let t = WebTierThresholds.standard
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: t.tier(count: 1)), .nights, "one person: still nights first")
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: t.tier(count: 2)), .people)
        // The web never steps back down: a night deleted under the table line keeps People.
        let shown = WebTierMark.shown(computed: t.tier(count: 1), seen: WebTier.table.rawValue)
        XCTAssertEqual(ProfileV2Tab.ownProfileOpening(tier: shown), .people)
    }

    // MARK: - How a member shows

    func testMemberDisplayForYouAndOthers() {
        let ben = CircleMember(userId: "u-ben", username: "ben", displayName: "Ben Wilson", avatarUrl: "b.jpg",
                               nightsTogether: 14, weight: 20, isMutual: true)
        let you = CircleMember(userId: "U-ME", username: "noah", displayName: "Noah Butler", avatarUrl: "server.jpg",
                               nightsTogether: 9, weight: 12, isMutual: true)
        let benOnTheirs = CircleMemberDisplay(member: ben, myId: "u-me", isOwnCircle: false)
        XCTAssertFalse(benOnTheirs.isMe)
        XCTAssertEqual(benOnTheirs.name, "Ben Wilson")
        XCTAssertEqual(benOnTheirs.label, "Ben")
        XCTAssertEqual(benOnTheirs.initial, "B")
        XCTAssertEqual(benOnTheirs.avatarURL, "b.jpg")
        XCTAssertTrue(benOnTheirs.showsMutual)
        XCTAssertEqual(benOnTheirs.tap, .pushProfile)
        // Nobody is mutual on your own circle.
        XCTAssertFalse(CircleMemberDisplay(member: ben, myId: "u-me", isOwnCircle: true).showsMutual)

        let shown = CircleMemberDisplay(member: you, myId: "u-me", isOwnCircle: false, myAvatarURL: "mine.jpg",
                                        myInitial: "n")
        XCTAssertTrue(shown.isMe)
        XCTAssertEqual(shown.name, "You")
        XCTAssertEqual(shown.label, "You")
        XCTAssertEqual(shown.avatarURL, "mine.jpg")
        XCTAssertEqual(shown.initial, "N")
        XCTAssertFalse(shown.showsMutual)
        XCTAssertEqual(shown.tap, .showOwnProfile)
        XCTAssertEqual(shown.accessibilityLabel, "You, 9 nights together")
    }

    // MARK: - Nights tab and gallery

    func testTimelineIsEveryNightNewestFirst() {
        let ids = profileTimelineNightIds(rankedIds: ["best", "old", "new", "sameDayLower", "best"],
                                          dates: ["best": "2026-12-05", "old": "2026-10-01", "new": "2026-12-12",
                                                  "sameDayLower": "2026-12-05"])
        // The #1 is in the list, in date order; same-day nights keep the ranking's order.
        XCTAssertEqual(ids, ["new", "best", "sameDayLower", "old"])
    }

    func testGalleryNewestNightFirstEachPhotoOnce() {
        let photos = profileGallery([
            GalleryNight(nightId: "dante", date: "2026-12-04", title: "Dinner then dancing", photoURLs: ["d1", "d2"]),
            GalleryNight(nightId: "crawl", date: "2026-12-12", title: "WV Holiday Bar Crawl", photoURLs: ["c1", "", "c2", "d1"]),
            GalleryNight(nightId: "none", date: "2026-12-20", title: "No photos", photoURLs: []),
        ])
        XCTAssertEqual(photos.map(\.url), ["c1", "c2", "d1", "d2"])
        XCTAssertEqual(photos.first?.nightId, "crawl")
        XCTAssertEqual(photos.last?.title, "Dinner then dancing")
    }
}
