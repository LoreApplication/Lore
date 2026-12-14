import XCTest
@testable import LoreCore

/// `profileUnlocks` decides when Profile shows the Year in review entry: at 10 nights in the
/// year, hidden before that.
final class ProfileUnlocksTests: XCTestCase {

    func testThresholds() {
        XCTAssertEqual(ProfileUnlocks.yearInReviewNights, 10)
    }

    func testYearInReviewHiddenAtNineNights() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 9).yearInReview)
    }

    func testYearInReviewShowsAtTenNights() {
        XCTAssertTrue(profileUnlocks(nightsThisYear: 10).yearInReview)
        XCTAssertTrue(profileUnlocks(nightsThisYear: 42).yearInReview)
    }

    func testYearInReviewHiddenWithNoNights() {
        XCTAssertFalse(profileUnlocks(nightsThisYear: 0).yearInReview)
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
        XCTAssertTrue(profileUnlocks(nightsThisYear: count).yearInReview)
    }

    func testNoYearAtTheThresholdStaysHidden() {
        let years = Array(repeating: 2025, count: 9) + Array(repeating: 2026, count: 9)
        XCTAssertFalse(profileUnlocks(nightsThisYear: yearInReviewUnlockNights(nightYears: years)).yearInReview)
    }
}
