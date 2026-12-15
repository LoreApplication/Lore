import XCTest
@testable import LoreApp

/// Your own posts show in your feed alongside the people you follow.
final class FeedOwnPostsTests: XCTestCase {

    func testYouAreAddedToThePeopleYouFollow() {
        XCTAssertEqual(FeedView.feedAuthors(["a", "b"], me: "me"), ["a", "b", "me"])
    }

    func testYourPostsShowEvenWhenYouFollowNobody() {
        XCTAssertEqual(FeedView.feedAuthors([], me: "me"), ["me"])
    }

    func testYouAreNotAddedTwice() {
        XCTAssertEqual(FeedView.feedAuthors(["a", "ME"], me: "me"), ["a", "ME"])
    }

    func testSignedOutLeavesTheFollowsAlone() {
        XCTAssertEqual(FeedView.feedAuthors(["a"], me: nil), ["a"])
        XCTAssertEqual(FeedView.feedAuthors(["a"], me: ""), ["a"])
    }
}
