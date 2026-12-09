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
