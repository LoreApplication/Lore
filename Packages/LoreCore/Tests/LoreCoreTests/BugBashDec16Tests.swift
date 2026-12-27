import XCTest
@testable import LoreCore

/// Regression tests for the Dec 16 bug bash of the day's merges.
final class BugBashDec16Tests: XCTestCase {

    // MARK: Nights' Share: only the last tap lands (`LatestRequest`)

    /// Share on night A, then on night B before A's photos come back: A's answer, landing last,
    /// used to open the editor with A's photos under B's id ("Save to this night" then saved
    /// A's card to B).
    func testAnOlderShareAnswerIsDroppedAfterANewerTap() {
        var requests = LatestRequest<String>()
        let a = requests.begin("night-a")
        let b = requests.begin("night-b")
        XCTAssertFalse(requests.isCurrent(a), "A's answer must not land after B was tapped")
        XCTAssertTrue(requests.isCurrent(b))
        XCTAssertEqual(b.id, "night-b")
    }

    func testFinishingAStaleRequestLeavesTheCurrentOne() {
        var requests = LatestRequest<String>()
        let a = requests.begin("night-a")
        let b = requests.begin("night-b")
        requests.finish(a)
        XCTAssertTrue(requests.isCurrent(b))
        requests.finish(b)
        XCTAssertNil(requests.current)
        XCTAssertFalse(requests.isCurrent(b), "a finished request can't land twice")
    }

    func testTheSameNightTappedTwiceOnlyLandsOnce() {
        var requests = LatestRequest<String>()
        let first = requests.begin("night-a")
        let second = requests.begin("night-a")
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(requests.isCurrent(first))
        XCTAssertTrue(requests.isCurrent(second))
    }

    // MARK: Photo pager after "Delete photo"

    func testPagerGoesToTheNextPhotoAfterADelete() {
        XCTAssertEqual(photoPagerIndex(afterDeleting: 1, from: [0, 1, 2]), 2)
        XCTAssertEqual(photoPagerIndex(afterDeleting: 2, from: [0, 1, 2]), 1, "the last one: the one before it")
        XCTAssertEqual(photoPagerIndex(afterDeleting: 2, from: [0, 2, 3]), 3, "one deleted earlier stays gone")
        XCTAssertNil(photoPagerIndex(afterDeleting: 0, from: [0]), "the only one: the pager closes")
    }

    // MARK: Photo pager after "Set as cover" (`photoPagerIndex`)

    /// On photo C of [A, B, C, D], Set as cover moves C to the front. The pager stayed at
    /// position 2 and showed B, with its own Set as cover button.
    func testThePagerFollowsThePhotoItWasOnToTheFront() {
        let before = ["a", "b", "c", "d"]
        let after = ["c", "a", "b", "d"]
        XCTAssertEqual(photoPagerIndex(following: before, at: 2, in: after), 0)
        XCTAssertEqual(photoPagerIndex(following: before, at: 3, in: after), 3)
        XCTAssertEqual(photoPagerIndex(following: before, at: 0, in: after), 1)
    }

    func testThePagerStaysInRangeWhenItsPhotoIsGone() {
        XCTAssertEqual(photoPagerIndex(following: ["a", "b", "c"], at: 2, in: ["a", "b"]), 1)
        XCTAssertEqual(photoPagerIndex(following: ["a", "b"], at: 1, in: ["x", "y", "z"]), 1)
        XCTAssertEqual(photoPagerIndex(following: ["a"], at: 0, in: []), 0)
        XCTAssertEqual(photoPagerIndex(following: [], at: 5, in: ["a", "b"]), 1)
        XCTAssertEqual(photoPagerIndex(following: ["a"], at: -1, in: ["a", "b"]), 0)
    }

    func testAnUnchangedListKeepsThePosition() {
        let urls = ["a", "b", "c"]
        for i in urls.indices {
            XCTAssertEqual(photoPagerIndex(following: urls, at: i, in: urls), i)
        }
    }

    // MARK: Profile's #1 card is kept only when complete (`heroCardRenderIsComplete`)

    /// Drawn offline (no photo, or 2 of 3), the card was cached for the whole session and
    /// never got its photos back.
    func testAHeroCardMissingAPhotoIsNotKept() {
        XCTAssertFalse(heroCardRenderIsComplete(requestedURLs: ["p1", "p2", "p3"], loadedURLs: ["p1", "p2"]))
        XCTAssertFalse(heroCardRenderIsComplete(requestedURLs: ["p1"], loadedURLs: []))
    }

    func testACompleteHeroCardIsKept() {
        XCTAssertTrue(heroCardRenderIsComplete(requestedURLs: ["p1", "p2"], loadedURLs: ["p1", "p2"]))
        XCTAssertTrue(heroCardRenderIsComplete(requestedURLs: [], loadedURLs: []),
                      "a night with no photos draws the receipt, which is complete")
    }
}
