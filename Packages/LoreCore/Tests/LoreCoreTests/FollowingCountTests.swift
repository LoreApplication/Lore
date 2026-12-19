import XCTest
@testable import LoreCore

/// The count beside "Following" on a friend's profile (#335 finding 178).
final class FollowingCountTests: XCTestCase {
    func testItSaysHowManyPeopleTheyFollow() {
        XCTAssertEqual(followingCountLabel(1), "1 following")
        XCTAssertEqual(followingCountLabel(12), "12 following")
    }

    /// Not loaded, not on the server yet, or nobody: no number, never "0 following".
    func testNothingShowsWithoutACount() {
        XCTAssertNil(followingCountLabel(nil))
        XCTAssertNil(followingCountLabel(0))
        XCTAssertNil(followingCountLabel(-1))
    }
}
