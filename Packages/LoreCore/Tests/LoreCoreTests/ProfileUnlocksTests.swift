import XCTest
@testable import LoreCore

/// `profileUnlocks` decides when Profile shows the Year in review and friend leaderboard
/// entries: at 10 nights in the year and 3 people followed, hidden before that.
final class ProfileUnlocksTests: XCTestCase {

    func testThresholds() {
        XCTAssertEqual(ProfileUnlocks.yearInReviewNights, 10)
        XCTAssertEqual(ProfileUnlocks.leaderboardFollowing, 3)
    }

    func testYearInReviewHiddenAtNineNights() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 9, followingCount: 5).yearInReview)
    }

    func testYearInReviewShowsAtTenNights() {
        XCTAssertTrue(profileUnlocks(nightsThisYear: 10, followingCount: 5).yearInReview)
        XCTAssertTrue(profileUnlocks(nightsThisYear: 42, followingCount: 5).yearInReview)
    }

    func testYearInReviewHiddenWithNoNights() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 0, followingCount: nil).yearInReview)
    }

    /// The Jan 1 pack is in Year in review, so someone with a pack and only a few nights can still
    /// get to it. The pack unlocks nothing else.
    func testYearInReviewShowsWithAPackHoweverFewNights() {
        XCTAssertEqual(profileUnlocks(nightsThisYear: 1, followingCount: 0, hasYearPack: true),
                       ProfileUnlocks(yearInReview: true, leaderboard: false))
        XCTAssertTrue(profileUnlocks(nightsThisYear: 10, followingCount: 0, hasYearPack: true).yearInReview)
        XCTAssertFalse(profileUnlocks(nightsThisYear: 9, followingCount: 0, hasYearPack: false).yearInReview)
    }

    func testLeaderboardHiddenAtTwoFollowing() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 20, followingCount: 2).leaderboard)
    }

    func testLeaderboardShowsAtThreeFollowing() {
        XCTAssertTrue(profileUnlocks(nightsThisYear: 20, followingCount: 3).leaderboard)
        XCTAssertTrue(profileUnlocks(nightsThisYear: 20, followingCount: 50).leaderboard)
    }

    func testLeaderboardHiddenWhileFollowingIsUnknown() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 20, followingCount: nil).leaderboard)
    }

    func testLeaderboardHiddenWhenFollowingNobody() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 20, followingCount: 0).leaderboard)
    }

    /// The two entries are decided independently.
    func testEachEntryIndependent() {
        XCTAssertEqual(profileUnlocks(nightsThisYear: 10, followingCount: 2),
                       ProfileUnlocks(yearInReview: true, leaderboard: false))
        XCTAssertEqual(profileUnlocks(nightsThisYear: 9, followingCount: 3),
                       ProfileUnlocks(yearInReview: false, leaderboard: true))
        XCTAssertEqual(profileUnlocks(nightsThisYear: 9, followingCount: nil),
                       ProfileUnlocks(yearInReview: false, leaderboard: false))
        XCTAssertEqual(profileUnlocks(nightsThisYear: 10, followingCount: 3),
                       ProfileUnlocks(yearInReview: true, leaderboard: true))
    }
}

/// Year in review stays unlocked once any one year has had enough nights.
final class YearInReviewUnlockNightsTests: XCTestCase {

    func testCountsTheBusiestYear() {
        XCTAssertEqual(yearInReviewUnlockNights(nightYears: []), 0)
        XCTAssertEqual(yearInReviewUnlockNights(nightYears: [2026, 2026, 2025]), 2)
    }

    /// Regression: 12 nights in 2026, then the first night of 2027 on Jan 2. Counting only the
    /// review year (now 2027, one night) hid the entry and last year's review with it.
    func testFirstNightOfTheNewYearKeepsLastYearsReview() {
        let years = Array(repeating: 2026, count: 12) + [2027]
        let count = yearInReviewUnlockNights(nightYears: years)
        XCTAssertEqual(count, 12)
        XCTAssertTrue(profileUnlocks(nightsThisYear: count, followingCount: nil).yearInReview)
    }

    func testNoYearAtTheThresholdStaysHidden() {
        let years = Array(repeating: 2025, count: 9) + Array(repeating: 2026, count: 9)
        XCTAssertFalse(profileUnlocks(nightsThisYear: yearInReviewUnlockNights(nightYears: years),
                                      followingCount: nil).yearInReview)
    }
}
