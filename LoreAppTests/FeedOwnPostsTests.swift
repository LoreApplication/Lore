import XCTest
@testable import LoreApp

/// Your own posts show in your feed alongside the people you follow.
@MainActor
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

    // MARK: On main's relevance feed loader (#198)

    nonisolated private func night(_ id: String, by user: String) -> SBNight {
        SBNight(id: id, userId: user, title: "Night \(id)", person: "", date: "2026-12-11",
                score: 8, createdAt: "2026-12-12T01:00:00Z", stops: [])
    }

    /// Without the relevance feed, the newest-first pages the feed asks for are the follows and you.
    func testNewestFirstFeedAsksForYourNightsToo() async throws {
        let fake = FakeEngagementService()   // every function missing
        var cursor = EngagementFeedLoader.Cursor()
        var askedFor: [[String]] = []
        let nights = try await EngagementFeedLoader.next(
            &cursor, followedIds: FeedView.feedAuthors(["a"], me: "me"), service: fake,
            newest: { ids, _ in askedFor.append(ids); return [self.night("1", by: "a"), self.night("2", by: "me")] },
            isBlocked: { _ in false })
        XCTAssertEqual(askedFor, [["a", "me"]])
        XCTAssertEqual(nights.map(\.userId), ["a", "me"])
    }

    /// Following nobody, the relevance feed (follows only) comes back empty; your own nights still
    /// load newest first after it instead of the feed ending there.
    func testFollowingNobodyYourNightsLoadAfterAnEmptyRelevanceFeed() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success([])
        var cursor = EngagementFeedLoader.Cursor()
        var askedFor: [[String]] = []
        let nights = try await EngagementFeedLoader.next(
            &cursor, followedIds: FeedView.feedAuthors([], me: "me"), service: fake,
            newest: { ids, _ in askedFor.append(ids); return [self.night("1", by: "me")] },
            isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0])
        XCTAssertEqual(askedFor, [["me"]])
        XCTAssertEqual(nights.map(\.id), ["1"])
    }
}
