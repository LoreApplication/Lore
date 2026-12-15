import XCTest
@testable import LoreApp

/// Follow requests answered inline at the top of Activity.
final class ActivityRequestsTests: XCTestCase {

    private func request(_ id: String) -> FollowRequest {
        FollowRequest(profile: SBProfile(id: id, username: "user_\(id)", phone: nil, displayName: nil, bio: nil,
                                         avatarUrl: nil, tasteTags: nil, inviteCode: nil),
                      createdAt: "")
    }

    func testTheNewestThreeShowInline() {
        let all = ["a", "b", "c", "d", "e"].map(request)
        XCTAssertEqual(ActivityRequestsSection.visible(all).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ActivityRequestsSection.visible(Array(all.prefix(2))).map(\.id), ["a", "b"])
    }

    func testSeeAllOnlyWhenSomeAreHidden() {
        XCTAssertNil(ActivityRequestsSection.seeAllTitle(0))
        XCTAssertNil(ActivityRequestsSection.seeAllTitle(3))
        XCTAssertEqual(ActivityRequestsSection.seeAllTitle(5), "See all 5")
    }
}
