import XCTest
@testable import LoreCore

/// The rows Activity works out itself: which show, in what order, and what they say.
final class ActivityPromptsTests: XCTestCase {

    private let nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Monday, December 21 2026, 8 PM in New York, unless another day is given.
    private func at(_ day: Int = 21, _ hour: Int = 20, month: Int = 12) -> Date {
        nyc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private let dante = PromptPlace(name: "Dante", latitude: 40.7288, longitude: -74.0017, timeMinutes: 21 * 60)

    private func person(_ id: String, _ name: String, nights: Int = 2, last: String? = "2026-12-01",
                        follows: Bool = true) -> PromptPerson {
        PromptPerson(id: id, name: name, nights: nights, lastDate: last, follows: follows)
    }

    private func friendNight(_ id: String, _ owner: String, _ title: String, date: String = "2026-12-19",
                             hoursAgo: Double = 2, places: [PromptPlace] = [], tagged: Set<String> = []) -> PromptFriendNight {
        PromptFriendNight(id: id, ownerId: owner, title: title, date: date,
                          createdAt: at().addingTimeInterval(-hoursAgo * 3600), places: places, taggedIds: tagged)
    }

    private func build(_ input: ActivityPromptInput, now: Date? = nil) -> [ActivityPrompt] {
        ActivityPrompts.build(input, now: now ?? at(), calendar: nyc)
    }

    // MARK: Close people

    func testCloseIsTheTwoNearerRings() {
        let people = (1...6).map { person("p\($0)", "P\($0)", nights: 2 + $0) } + [person("once", "Once", nights: 1)]
        XCTAssertEqual(ActivityPrompts.closeCircle(people).map(\.id), ["p6", "p5", "p4", "p3", "p2", "p1"])
    }

    func testAFewClosePeopleAreFilledUpWithOneNightPeople() {
        let people = [person("sam", "Sam", nights: 4)] + (1...6).map { person("o\($0)", "O\($0)", nights: 1) }
            + (1...9).map { person("n\($0)", "N\($0)", nights: 0) }
        let close = ActivityPrompts.closeCircle(people).map(\.id)
        XCTAssertEqual(close, ["sam", "o1", "o2", "o3", "o4"], "nobody from a long follow list with no nights together")
    }

    func testANewAccountWithOneFriendHearsAboutThem() {
        let sam = person("sam", "Sam", nights: 0, last: nil)
        let rows = build(ActivityPromptInput(me: "me", people: [sam], friendNights: [friendNight("n1", "sam", "Dante")]))
        XCTAssertEqual(rows.map(\.text), ["Sam added Dante"])
    }

    func testSomeoneYouDontFollowIsNotClose() {
        XCTAssertTrue(ActivityPrompts.closeCircle([person("x", "X", nights: 9, follows: false)]).isEmpty)
    }

    // MARK: Added a night

    func testAFriendsNightsShareOneRowNewestFirst() {
        let rows = build(ActivityPromptInput(me: "me", people: [person("sam", "Sam Okafor")], friendNights: [
            friendNight("a", "sam", "Smalls", hoursAgo: 30), friendNight("b", "sam", "Dante", hoursAgo: 1)]))
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].text, "Sam added new nights")
        XCTAssertEqual(rows[0].nights.map(\.title), ["Dante", "Smalls"])
        XCTAssertEqual(rows[0].date, at().addingTimeInterval(-3600))
    }

    func testOldNightsAndOldPostsAreNotNews() {
        let rows = build(ActivityPromptInput(me: "me", people: [person("sam", "Sam")], friendNights: [
            friendNight("past", "sam", "Filled in", date: "2026-08-01"),
            friendNight("stale", "sam", "Two weeks ago", date: "2026-12-14", hoursAgo: 24 * 8),
            friendNight("mine", "sam", "Copied")], copied: ["mine"]))
        XCTAssertTrue(rows.isEmpty)
    }

    func testAQuietWeekIsQuiet() {
        XCTAssertTrue(build(ActivityPromptInput(me: "me", people: [person("sam", "Sam")])).isEmpty)
    }

    // MARK: Were you there?

    func testAskedWhenYourNightSharesAPlace() {
        let mine = PromptOwnNight(id: "m", title: "Drinks", date: "2026-12-19", places: [PromptPlace(name: "the dante")],
                                  hasPeople: true)
        let input = ActivityPromptInput(me: "me", people: [person("sam", "Sam")],
                                        friendNights: [friendNight("n1", "sam", "Dante", places: [dante])],
                                        ownNights: [mine], askable: ["N1"])
        XCTAssertEqual(build(input).map(\.text), ["Sam added Dante. Were you there?"])
        var answered = input
        answered.answered = ["were:n1"]
        XCTAssertEqual(build(answered).map(\.text), ["Sam added Dante"], "answered once: a plain row from then on")
        var cannot = input
        cannot.askable = []
        XCTAssertEqual(build(cannot).map(\.text), ["Sam added Dante"], "the server can't take an ask yet")
    }

    func testPlausible() {
        let theirs = friendNight("n1", "sam", "Dante", places: [dante])
        func mine(_ places: [PromptPlace], people: Set<String> = []) -> [PromptOwnNight] {
            [PromptOwnNight(id: "m", title: "Mine", date: "2026-12-19", places: places, peopleIds: people)]
        }
        func asks(_ own: [PromptOwnNight], _ nights: Int = 1) -> Bool {
            ActivityPrompts.plausiblyThere(theirs, own: own, nightsTogether: nights)
        }
        XCTAssertTrue(asks(mine([PromptPlace(name: "Bar Pisellino", latitude: 40.7290, longitude: -74.0019, timeMinutes: 22 * 60)])),
                      "next door an hour later")
        XCTAssertFalse(asks(mine([PromptPlace(name: "Bar Pisellino", latitude: 40.7290, longitude: -74.0019, timeMinutes: 60)])),
                       "next door four hours later")
        XCTAssertFalse(asks(mine([PromptPlace(name: "Dante", latitude: 40.6782, longitude: -73.9442)])), "another Dante")
        XCTAssertFalse(asks(mine([PromptPlace(name: "Smalls")]), 9), "you were somewhere else")
        XCTAssertFalse(asks(mine([dante], people: ["SAM"])), "Sam is on your night: you both know")
        XCTAssertTrue(asks([], 3), "often out together, no night of your own")
        XCTAssertFalse(asks([], 2))
    }

    func testTaggedAddsYourSideWithoutAsking() {
        let input = ActivityPromptInput(me: "ME", people: [person("sam", "Sam")],
                                        friendNights: [friendNight("n1", "sam", "Dante", tagged: ["me"])])
        XCTAssertEqual(build(input).map(\.kind), [.addYourSide])
        var answered = input
        answered.answered = ["were:n1"]
        XCTAssertTrue(build(answered).isEmpty, "the inbox's own \"Sam added you to Dante\" is there already")
    }

    // MARK: The others

    func testATakeOnYourNightComesInsteadOfTheirCopyAsANewNight() {
        let mine = PromptOwnNight(id: "M1", title: "WV Holiday Bar Crawl", date: "2026-12-19", hasPeople: true, bucket: .loved)
        let take = PromptTake(copyId: "c1", nightId: "m1", personId: "sam", createdAt: at(21, 12))
        let rows = build(ActivityPromptInput(me: "me", people: [person("sam", "Sam")],
                                             friendNights: [friendNight("c1", "sam", "WV Holiday Bar Crawl")],
                                             ownNights: [mine], takes: [take]))
        XCTAssertEqual(rows.map(\.text), ["Sam added their side of WV Holiday Bar Crawl. See how it compares with yours."])
        XCTAssertEqual(rows[0].nights.map(\.id), ["M1"])
    }

    func testAYearAgoTonight() {
        XCTAssertEqual(ActivityPrompts.yearAgoTonight(now: at(24, 2), calendar: nyc), "2025-12-23", "2 AM is still the 23rd")
        let night = PromptOwnNight(id: "y", title: "Employees Only", date: "2025-12-21", hasPeople: true, bucket: .fine)
        XCTAssertEqual(build(ActivityPromptInput(me: "me", ownNights: [night])).map(\.text), ["A year ago tonight: Employees Only"])
        let meh = PromptOwnNight(id: "y", title: "Employees Only", date: "2025-12-21", hasPeople: true, bucket: .meh)
        XCTAssertTrue(build(ActivityPromptInput(me: "me", ownNights: [meh])).isEmpty)
        XCTAssertTrue(build(ActivityPromptInput(me: "me", ownNights: [night]), now: at(22)).isEmpty, "only that night")
    }

    func testMovedCloserOnlyOnTheNightThatDidItAndOnceTheWebHasRings() {
        // Jess has 10 nights: someone is on the inner ring from 6, the middle one from 3.
        func rows(_ nights: Int, last: String = "2026-12-19", web: Int = 6) -> [ActivityPrompt] {
            build(ActivityPromptInput(me: "me", people: [person("sam", "Sam", nights: nights, last: last),
                                                         person("jess", "Jess", nights: 10, last: "2026-10-01")], webCount: web))
        }
        XCTAssertEqual(rows(6).map(\.text), ["You're up to 6 nights with Sam"])
        XCTAssertEqual(rows(3).count, 1)
        XCTAssertTrue(rows(5).isEmpty)
        XCTAssertTrue(rows(7).isEmpty)
        XCTAssertTrue(rows(6, last: "2026-11-01").isEmpty)
        XCTAssertTrue(rows(6, web: 3).isEmpty, "a small web draws no rings to move on")
    }

    func testASavedPlaceSaysOnlyWhoWentAndNamesTheWeekend() {
        let input = ActivityPromptInput(me: "me", people: [person("sam", "Sam"), person("jess", "Jess")], friendNights: [
            friendNight("a", "sam", "Saturday", places: [dante]),
            friendNight("b", "jess", "Date", hoursAgo: 5, places: [dante])], savedPlaces: [PromptPlace(name: "Dante")])
        let rows = build(input)
        let saved = rows.first { $0.kind == .savedPlace }
        XCTAssertEqual(saved?.text, "Sam and Jess went to Dante last weekend. It\u{2019}s on your list.")
        XCTAssertEqual(saved?.nights.map(\.id), ["a"])
        XCTAssertFalse(rows.contains { $0.kind == .added && $0.nights.contains { $0.id == "a" } }, "one row a night")
        XCTAssertFalse(rows.contains { $0.text.lowercased().contains("busy") })
    }

    func testTheWeekendsWords() {
        XCTAssertEqual(ActivityPrompts.weekend(now: at(20), calendar: nyc)?.words, "this weekend")
        XCTAssertEqual(ActivityPrompts.weekend(now: at(20), calendar: nyc)?.window.friday, "2026-12-18")
        XCTAssertEqual(ActivityPrompts.weekend(now: at(18), calendar: nyc)?.window.sunday, "2026-12-20")
        XCTAssertEqual(ActivityPrompts.weekend(now: at(23), calendar: nyc)?.window.friday, "2026-12-18")
        XCTAssertNil(ActivityPrompts.weekend(now: at(24), calendar: nyc), "nothing on Thursday")
    }

    func testAnyoneElseAsksOnceAndNotStraightAfterLogging() {
        let night = PromptOwnNight(id: "m", title: "Smalls", date: "2026-12-20", loggedAt: at(21, 1))
        let input = ActivityPromptInput(me: "me", ownNights: [night])
        XCTAssertEqual(build(input).map(\.text), ["Smalls. Anyone else?"])
        XCTAssertTrue(build(input, now: at(21, 9)).isEmpty, "\"Who was there?\" was only just asked")
        var shown = input
        shown.firstShown = ["anyone:m": at(21, 14)]
        XCTAssertEqual(build(shown).count, 1)
        XCTAssertTrue(build(shown, now: at(22, 15)).isEmpty, "a day later it has gone by itself")
        var answered = input
        answered.answered = ["anyone:m"]
        XCTAssertTrue(build(answered).isEmpty)
        let unknown = PromptOwnNight(id: "m", title: "Smalls", date: "2026-12-20", loggedAt: at(21, 1), tagsKnown: false)
        XCTAssertTrue(build(ActivityPromptInput(me: "me", ownNights: [unknown])).isEmpty, "the tags couldn't be read")
    }

    func testAtMostSixAndAYearAgoKeepsItsPlace() {
        let people = (1...8).map { person("p\($0)", "P\($0)", nights: 5, last: "2026-12-19") }
        let nights = people.map { friendNight("n-" + $0.id, $0.id, "Night", places: [dante]) }
        let own = [PromptOwnNight(id: "mine", title: "Mine", date: "2026-12-19", places: [dante], hasPeople: true, bucket: .loved),
                   PromptOwnNight(id: "y", title: "Then", date: "2025-12-21", hasPeople: true),
                   PromptOwnNight(id: "alone", title: "Smalls", date: "2026-12-20", loggedAt: at(21, 1))]
        let takes = (1...3).map { PromptTake(copyId: "t\($0)", nightId: "mine", personId: "p\($0)", createdAt: at(20)) }
        let rows = build(ActivityPromptInput(me: "me", people: people, webCount: 8, friendNights: nights, ownNights: own,
                                             takes: takes, askable: Set(nights.map(\.id))))
        XCTAssertEqual(rows.count, ActivityPrompts.maxShown)
        XCTAssertEqual(rows.prefix(2).map(\.kind), [.wereYouThere, .wereYouThere])
        XCTAssertEqual(rows.last?.kind, .yearAgo)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    // MARK: In the inbox

    func testTheyJoinTheInboxsOwnSections() {
        func tag(_ id: String, night: String, _ date: Date) -> ActivityEvent {
            ActivityEvent(id: id, kind: .tag, createdAt: date, actorId: "sam", actorUsername: "sam", nightId: night, nightTitle: "Dante")
        }
        let rows = ActivityInbox.rows([tag("t1", night: "N1", at(21, 19)), tag("t2", night: "n2", at(21, 18)),
                                       tag("t3", night: "n3", at(18))])
        let prompts = [
            ActivityPrompt(id: "year", kind: .yearAgo, date: at(), lead: "A year ago tonight"),
            ActivityPrompt(id: "were:n1", kind: .addYourSide, date: at(21, 19), nights: [.init(id: "n1", title: "Dante")], lead: ""),
            ActivityPrompt(id: "added:jess", kind: .added, date: at(17), lead: ""),
        ]
        let sections = ActivityPrompts.sections(rows: rows, prompts: prompts, now: at(), calendar: nyc)
        XCTAssertEqual(sections.map(\.section), [.today, .thisWeek])
        XCTAssertEqual(sections[0].entries.map(\.id), ["prompt:were:n1", "row:t2", "prompt:year"],
                       "the tag gives way to its question, and your own night comes last")
        XCTAssertEqual(sections[1].entries.map(\.id), ["row:t3", "prompt:added:jess"])
    }

    /// In-app only: nothing about these rows reaches push-notify or a notification.
    func testNothingHereIsAPush() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        for path in ["LoreApp/Views/ActivityPromptRows.swift", "Packages/LoreCore/Sources/LoreCore/ActivityPrompts.swift"] {
            guard let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else {
                throw XCTSkip("\(path) not reachable from this test run")
            }
            XCTAssertFalse(text.contains("UNUserNotificationCenter") || text.contains("UNMutable"), path)
        }
    }
}
