import XCTest
@testable import LoreCore

/// One extra at a time in the feed (Noah and Ben, Dec 28 2026).
final class FeedExtrasTests: XCTestCase {
    private typealias States = [FeedExtraKind: FeedExtraState]
    private let all: States = Dictionary(uniqueKeysWithValues: FeedExtraKind.allCases.map { ($0, .ready) })

    /// Opens the feed `times` times, scrolling to whatever is in the spot.
    private func opens(_ times: Int, _ states: States, _ turns: inout FeedExtraTurns) -> [FeedExtraKind?] {
        (0..<times).map { _ in
            let kind = turns.next(states)
            if let kind { turns.shown(kind) }
            return kind
        }
    }

    func testTheOrder() {
        XCTAssertEqual(FeedExtraTurns().order, [.setup, .people, .popular, .trending, .day, .picks])
    }

    func testEveryoneGetsATurnBeforeAnyoneGetsTwo() {
        var turns = FeedExtraTurns()
        XCTAssertEqual(opens(12, all, &turns), FeedExtraKind.allCases + FeedExtraKind.allCases)
    }

    func testWhoeverHasNothingIsPassedOverAndComesFirstWhenItDoes() {
        var turns = FeedExtraTurns()
        XCTAssertEqual(opens(5, [.people: .ready, .picks: .ready], &turns), [.people, .picks, .people, .picks, .people])
        XCTAssertEqual(turns.next([.people: .ready, .picks: .ready, .trending: .ready]), .trending)
        XCTAssertNil(turns.next([:]))
    }

    func testNotScrolledToKeepsItsTurn() {
        let turns = FeedExtraTurns()
        XCTAssertEqual(turns.next(all), turns.next(all))
    }

    /// Nothing goes in while the first in line is loading, so the spot is never filled and refilled.
    func testTheFirstInLineIsWaitedForButNotForever() {
        var turns = FeedExtraTurns()
        let loading: States = [.people: .waiting, .picks: .ready]
        XCTAssertNil(turns.next(loading))
        XCTAssertEqual(turns.next(loading, waited: true), .picks)
        turns.shown(.picks)
        XCTAssertEqual(turns.next([.people: .ready, .picks: .ready]), .people, "it kept its turn")
        XCTAssertEqual(turns.next([.setup: .ready, .people: .waiting]), .setup, "someone behind loading holds nobody up")
    }

    func testTurnsAreKeptPerAccount() throws {
        var turns = FeedExtraTurns()
        turns.shown(.setup)
        let back = try JSONDecoder().decode(FeedExtraTurns.self, from: JSONEncoder().encode(turns))
        XCTAssertEqual(back, turns)
        XCTAssertEqual(back.next(all), .people)
        XCTAssertEqual(FeedExtraTurns.key(userId: "ABC"), "feed.extras.abc")
        XCTAssertNil(FeedExtraTurns.key(userId: " "))
    }

    /// Following fewer than 3 people, who to follow is the only one between the nights.
    func testANewFeedHasOnlyPeople() {
        for following in 0..<3 {
            XCTAssertEqual(Set(FeedExtras.allowed(all, following: following).keys), [.setup, .people], "\(following)")
        }
        XCTAssertEqual(FeedExtras.allowed(all, following: 3), all)
        XCTAssertNil(FeedExtraTurns().next(FeedExtras.allowed([.popular: .ready, .picks: .ready], following: 2)))
    }

    /// "On this day" waits for a feed long enough that it isn't the second one in the first five nights.
    func testNeverTwoInTheFirstFiveNights() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-17T20:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func night(_ id: String, _ date: String, mine: Bool = false) -> WeekNight {
            WeekNight(id: id, ownerId: mine ? "me" : "sam", ownerName: "Sam", isMine: mine, title: id, nightDate: date, stops: [])
        }
        func plan(_ count: Int, _ extra: FeedExtra?) -> WeekFeedPlan {
            WeekFeedPlan.make(nights: (0..<count).map { night("f\($0)", "2026-12-15") }, mine: [night("old", "2025-12-17", mine: true)],
                              saved: [], seen: [], publicNights: [], catalog: [WeekPlace(name: "Dante")], trend: nil,
                              extra: extra, finished: true, now: now, calendar: calendar)
        }
        XCTAssertFalse(plan(4, FeedExtra(.picks)).items.contains(.onThisDay))
        XCTAssertTrue(plan(5, FeedExtra(.picks)).items.contains(.onThisDay))
        XCTAssertTrue(plan(1, nil).items.contains(.onThisDay))
        XCTAssertTrue(plan(1, FeedExtra(.setup)).items.contains(.onThisDay), "the setup tips are above the nights")
    }

    // MARK: Steady

    func testNothingJoinsAboveWhatHasBeenRead() {
        XCTAssertEqual(FeedExtras.place(reached: 0, nights: 10, finished: false), 2)
        XCTAssertEqual(FeedExtras.place(reached: 2, nights: 10, finished: true), 2)
        XCTAssertEqual(FeedExtras.place(reached: 6, nights: 10, finished: true), 6)
        XCTAssertNil(FeedExtras.place(reached: 10, nights: 10, finished: true), "the end is on screen")
        XCTAssertEqual(FeedExtras.place(reached: 10, nights: 10, finished: false), 10, "more is coming under it")
        // A short feed is on screen whole: it goes at the end.
        XCTAssertEqual(FeedExtras.place(reached: 1, nights: 1, finished: true), 2)
        XCTAssertEqual(FeedExtras.place(reached: 0, nights: 0, finished: true), 2)
    }

    func testComingBackStartsAgainOnlyFromTheTopAndAfterAWhile() {
        XCTAssertTrue(FeedExtras.startsAgain(away: 1800, atTop: true))
        XCTAssertFalse(FeedExtras.startsAgain(away: 1799, atTop: true))
        XCTAssertFalse(FeedExtras.startsAgain(away: 86_400, atTop: false))
    }

    // MARK: What counts

    func testOnlySettingUpIsASetupTip() {
        XCTAssertTrue(GuideQuestion.people.isSetup)
        XCTAssertTrue(GuideQuestion.plan(.tonight).isSetup)
        for question in [GuideQuestion.lastNight("2026-12-27"), .weekend(["2026-12-25"]), .foundNights] {
            XCTAssertFalse(question.isSetup, "\(question) is about a real night")
        }
    }

    func testEachContentHasItsKindAndRow() {
        XCTAssertEqual(FeedExtra(.setup).kind, .setup)
        XCTAssertNil(FeedExtra(.setup).item)
        XCTAssertNil(FeedExtra(.popular("n")).item)
        XCTAssertEqual(FeedExtra(.people(["p"])).item, .people)
        XCTAssertEqual(FeedExtra(.day).item, .dayRow)
        XCTAssertEqual(FeedExtra(.picks).item, .picks)
        XCTAssertEqual(FeedExtra(.picks).after, 2)
    }
}
