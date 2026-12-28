import XCTest
@testable import LoreCore

/// The night first, then first run's steps; where first run ends; and the words of "Who can follow you?".
final class FirstRunNightTests: XCTestCase {
    private typealias Now = NightFirst.Now

    /// Ticks until the steps start; nil if they haven't after a minute.
    private func run(_ first: inout NightFirst, _ now: Now) -> (seconds: Double, line: String?)? {
        for i in 1...150 {
            if case .start(let line) = first.tick(now) { return (Double(i) * NightFirst.beat, line) }
        }
        return nil
    }

    func testTheStepsWaitForTheNightHoweverLongItIsRead() throws {
        var first = NightFirst()
        XCTAssertEqual(first.tick(Now(isOnItsWay: true)), .wait)
        XCTAssertNil(run(&first, Now(nightIsUp: true)))
        let start = try XCTUnwrap(run(&first, Now()))
        XCTAssertNil(start.line)
        XCTAssertLessThanOrEqual(start.seconds, 1)
    }

    /// "Add your side" closes the night, then ranking comes up: the steps don't get in between.
    func testNothingComesBetweenTheNightAndRankingIt() {
        var first = NightFirst()
        _ = first.tick(Now(nightIsUp: true))
        XCTAssertEqual(first.tick(Now()), .wait)
        XCTAssertNil(run(&first, Now(isBusy: true)))
        XCTAssertEqual(first.tick(Now()), .wait)
        XCTAssertEqual(first.tick(Now()), .start(line: nil))
    }

    func testANightThatIsGoneSaysSoAndGoesOn() throws {
        var first = NightFirst()
        XCTAssertEqual(first.tick(Now(isGone: true)), .start(line: NightFirst.goneLine))
    }

    func testNoConnectionSaysSoAndGoesOn() {
        var first = NightFirst()
        XCTAssertEqual(first.tick(Now(isOnItsWay: true, couldNotAsk: true)), .start(line: NightFirst.laterLine))
    }

    /// A server that never answers: seconds, not a minute.
    func testASlowNightIsNotWaitedForForever() throws {
        var first = NightFirst()
        let start = try XCTUnwrap(run(&first, Now(isOnItsWay: true)))
        XCTAssertEqual(start.line, NightFirst.laterLine)
        XCTAssertEqual(start.seconds, NightFirst.patience, accuracy: 0.5)
    }

    /// Time under something they opened themselves isn't time spent waiting.
    func testOnlyWaitingCounts() {
        var first = NightFirst()
        XCTAssertNil(run(&first, Now(isBusy: true, isOnItsWay: true)))
        XCTAssertEqual(first.tick(Now(isOnItsWay: true)), .wait)
    }

    /// The invite was refused: its own line was up, and the steps follow with no other.
    func testARefusedInviteGoesOnQuietly() throws {
        var first = NightFirst()
        _ = first.tick(Now(isOnItsWay: true))
        XCTAssertNil(run(&first, Now(isBusy: true)))
        XCTAssertNil(try XCTUnwrap(run(&first, Now())).line)
    }

    /// Once the night has been seen, nothing about it can be said to have failed.
    func testAfterTheNightNoLineIsShown() throws {
        var first = NightFirst()
        _ = first.tick(Now(nightIsUp: true))
        XCTAssertNil(try XCTUnwrap(run(&first, Now(isGone: true, couldNotAsk: true))).line)
    }

    // MARK: Where it ends

    func testWhereFirstRunEnds() {
        let eve = "2026-12-31"
        func end(_ waits: Bool = false, _ night: String? = nil, seen: String? = nil, toRank: Bool = false) -> FirstRunEnding {
            .at(nightWaits: waits, newYearsEve: night, seenNight: seen, hasNightsToRank: toRank)
        }
        XCTAssertEqual(end(), .profile)
        XCTAssertEqual(end(toRank: true), .nightsToRank)
        XCTAssertEqual(end(false, eve, toRank: true), .newYearsEve(eve))
        XCTAssertEqual(end(true, eve, toRank: true), .friendsNight, "one that couldn't open before the steps")
        XCTAssertEqual(end(false, eve, seen: "2026-12-26"), .newYearsEve(eve), "they came for another night")
        XCTAssertEqual(end(false, eve, seen: eve), .profile, "they came for that one: no second")
        XCTAssertEqual(end(seen: "2026-12-26", toRank: true), .nightsToRank)
    }

    // MARK: Who can follow you

    func testAnyoneIsFirstAndMatchesANewAccount() {
        XCTAssertEqual(FollowRule.allCases, [.anyone, .approved])
        XCTAssertFalse(FollowRule.anyone.isPrivate)
        XCTAssertEqual(FollowRule(isPrivate: true), .approved)
    }

    /// Each promise has to hold for links, tags and followers already there (docs/who-can-see-what.md).
    func testTheWordsPromiseNoMoreThanTheServerKeeps() {
        let words = [FollowRuleCopy.title, FollowRuleCopy.line] + FollowRule.allCases.flatMap {
            [FollowRuleCopy.name($0), FollowRuleCopy.detail($0)]
        }
        for line in words {
            for claim in ["only", "nobody", "never", "hidden", "private", "everyone can see"] {
                XCTAssertFalse(line.lowercased().contains(claim), line)
            }
            XCTAssertLessThanOrEqual(line.count, 90, line)
        }
        for rule in FollowRule.allCases {
            XCTAssertEqual(FollowRuleCopy.detail(rule).filter { $0 == "." }.count, 1, "one sentence")
        }
        XCTAssertTrue(FollowRuleCopy.line.contains("Settings > \(WhoCanSeeCopy.title)"), "the page's real name")
    }

    /// The worst thing sign-up could do is let someone think they're private while anyone can follow them.
    func testNotSavedAlwaysSaysAnyoneMayFollow() {
        for line in [FollowRuleCopy.notPrivateYet, FollowRuleCopy.notPrivateYetElsewhere] {
            XCTAssertTrue(line.contains("isn't saved yet"))
            XCTAssertTrue(line.contains("anyone on Lore may be able to follow you"))
        }
    }
}
