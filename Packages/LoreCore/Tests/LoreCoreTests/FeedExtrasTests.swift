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
        for question in [GuideQuestion.lastNight("2026-12-27"), .weekend(["2026-12-25"]), .foundNights, .build(with: "Sam", nights: ["2026-12-26"])] {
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
