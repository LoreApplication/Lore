import XCTest
@testable import LoreCore

/// `getStartedSteps` builds Profile's "Get started" checklist: make your account, log your
/// first night, follow 3 friends, rank nights until scores unlock.
final class GetStartedTests: XCTestCase {

    private let unlockAt = RankingConfig.standard.minRankedBeforeScores

    private func steps(nights: Int, ranked: Int, following: Int?) -> [GetStartedStep] {
        getStartedSteps(nights: nights, rankedNights: ranked, following: following, unlockAt: unlockAt)
    }

    func testFreshUser() {
        let s = steps(nights: 0, ranked: 0, following: 0)
        XCTAssertEqual(s.map(\.kind), [.account, .firstNight, .follow, .rank])
        XCTAssertEqual(s.map(\.done), [true, false, false, false])
        XCTAssertEqual(s.map(\.title),
                       ["Make your account", "Log your first night", "Follow 3 friends", "Rank \(unlockAt) nights"])
        XCTAssertEqual(s.map(\.detail), [nil, "It becomes your #1", nil, "Then your scores show up"])
        XCTAssertEqual(s.map(\.progressLabel), [nil, nil, "0 of 3", "0 of \(unlockAt)"])
        XCTAssertEqual(getStartedDoneCount(s), 1)
        XCTAssertFalse(getStartedAllDone(s))
        XCTAssertTrue(getStartedCardVisible(s, following: 0, libraryLoaded: true, dismissed: false))
    }

    func testRankStepUsesTheScoresThreshold() {
        let s = getStartedSteps(nights: 3, rankedNights: 3, following: 0, unlockAt: 7)
        XCTAssertEqual(s[3].title, "Rank 7 nights")
        XCTAssertEqual(s[3].progressLabel, "3 of 7")
        XCTAssertTrue(getStartedSteps(nights: 7, rankedNights: 7, following: 0, unlockAt: 7)[3].done)
    }

    func testPartial() {
        let s = steps(nights: 4, ranked: 4, following: 2)
        XCTAssertEqual(s.map(\.done), [true, true, false, false])
        XCTAssertEqual(s.map(\.progressLabel), [nil, nil, "2 of 3", "4 of \(unlockAt)"])
        XCTAssertEqual(getStartedDoneCount(s), 2)
        XCTAssertFalse(getStartedAllDone(s))
        XCTAssertTrue(getStartedCardVisible(s, following: 2, libraryLoaded: true, dismissed: false))
    }

    func testOneShortOfEachThreshold() {
        let s = steps(nights: unlockAt - 1, ranked: unlockAt - 1, following: 2)
        XCTAssertFalse(s[2].done)
        XCTAssertFalse(s[3].done)
    }

    /// Following without logging still counts, and a done counted step shows a check, not "3 of 3".
    func testFollowDoneBeforeAnyNight() {
        let s = steps(nights: 0, ranked: 0, following: 5)
        XCTAssertEqual(s.map(\.done), [true, false, true, false])
        XCTAssertNil(s[2].progressLabel)
        XCTAssertEqual(s[2].progress, 3)
    }

    /// Logged nights that aren't ranked yet don't count toward the rank step.
    func testUnrankedNightsDoNotCountTowardRanking() {
        let s = steps(nights: 12, ranked: 2, following: 3)
        XCTAssertTrue(s[1].done)
        XCTAssertFalse(s[3].done)
        XCTAssertEqual(s[3].progressLabel, "2 of \(unlockAt)")
    }

    func testAllDone() {
        let s = steps(nights: 25, ranked: 25, following: 8)
        XCTAssertEqual(s.map(\.done), [true, true, true, true])
        XCTAssertEqual(s.map(\.progressLabel), [nil, nil, nil, nil])
        XCTAssertEqual(getStartedDoneCount(s), 4)
        XCTAssertTrue(getStartedAllDone(s))
        XCTAssertFalse(getStartedCardVisible(s, following: 8, libraryLoaded: true, dismissed: false))
    }

    func testAllDoneExactlyAtThresholds() {
        XCTAssertTrue(getStartedAllDone(steps(nights: 1, ranked: unlockAt, following: 3)))
    }

    /// While the following count hasn't loaded, the follow step is not done and shows no count.
    func testFollowingUnknown() {
        let s = steps(nights: 0, ranked: 0, following: nil)
        XCTAssertFalse(s[2].done)
        XCTAssertNil(s[2].progress)
        XCTAssertNil(s[2].progressLabel)
        XCTAssertFalse(getStartedAllDone(s))
        // Unknown isn't 0: the card waits for the count instead of showing the step unchecked.
        XCTAssertFalse(getStartedCardVisible(s, following: nil, libraryLoaded: true, dismissed: false))
    }

    /// Everything else done and following unknown: keep the card hidden instead of flashing it.
    func testFollowingUnknownWithEverythingElseDoneStaysHidden() {
        let s = steps(nights: 30, ranked: 30, following: nil)
        XCTAssertFalse(getStartedAllDone(s))
        XCTAssertFalse(getStartedCardVisible(s, following: nil, libraryLoaded: true, dismissed: false))
    }

    /// Regression: before the library loads (or when it can't, offline) nights and ranked
    /// nights read 0, so an existing user saw "Rank 10 nights 0 of 10" flash in, and an
    /// offline user saw the card with the wrong progress.
    func testHiddenUntilTheLibraryHasLoaded() {
        let s = steps(nights: 0, ranked: 0, following: 5)
        XCTAssertFalse(getStartedCardVisible(s, following: 5, libraryLoaded: false, dismissed: false))
        XCTAssertTrue(getStartedCardVisible(s, following: 5, libraryLoaded: true, dismissed: false))
    }

    func testDismissedHidesTheCard() {
        let s = steps(nights: 0, ranked: 0, following: 0)
        XCTAssertFalse(getStartedCardVisible(s, following: 0, libraryLoaded: true, dismissed: true))
    }

    func testCountsAreClampedForDisplay() {
        let s = steps(nights: 0, ranked: -1, following: -2)
        XCTAssertEqual(s[2].progressLabel, "0 of 3")
        XCTAssertEqual(s[3].progressLabel, "0 of \(unlockAt)")
    }
}
