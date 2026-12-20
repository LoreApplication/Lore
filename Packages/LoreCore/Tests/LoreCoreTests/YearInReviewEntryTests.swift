import XCTest
@testable import LoreCore

/// Streaks stay on the weekly recap, Year in review and the profile (Ben, Dec 17). In the launch
/// build (Profile v2, no tabs) Year in review had no way in, so its streak tile was never seen.
final class YearInReviewEntryTests: XCTestCase {
    func testTheLaunchBuildCanOpenYearInReview() {
        XCTAssertTrue(LaunchFlags.profileV2)
        // ProfileFlags.showsTabs is false in the launch build (LoreApp/Views/ProfileParts.swift).
        XCTAssertEqual(yearInReviewEntry(profileV2: LaunchFlags.profileV2, tabsShown: false), .profileHeader)
    }

    func testTheOldTabbedProfileKeepsItsStatsCard() {
        XCTAssertEqual(yearInReviewEntry(profileV2: false, tabsShown: true), .statsTab)
    }
}
