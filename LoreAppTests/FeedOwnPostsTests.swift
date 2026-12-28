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

    // MARK: The first page asked for ahead of the follows

    func testTheFirstRankedPageIsUsedOnceAndNotAskedForAgain() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success([])
        var cursor = EngagementFeedLoader.Cursor()
        let size = SupabaseAPI.feedPageSize
        var given = 0
        let early: () async throws -> RankedFeedBatch = {
            given += 1
            return RankedFeedBatch(nights: [RankedFeedNight(night: self.night("1", by: "a"), score: nil)], serverCount: size)
        }
        let first = try await EngagementFeedLoader.next(&cursor, followedIds: ["a"], service: fake, newest: { _, _ in [] },
                                                        firstRanked: early, isBlocked: { _ in false })
        XCTAssertEqual(first.map(\.id), ["1"])
        XCTAssertEqual(fake.rankedOffsets, [])
        _ = try await EngagementFeedLoader.next(&cursor, followedIds: ["a"], service: fake, newest: { _, _ in [] },
                                                firstRanked: early, isBlocked: { _ in false })
        XCTAssertEqual(given, 1)
        XCTAssertEqual(fake.rankedOffsets, [size], "the next page carries on after it")
    }

    func testWithoutTheRelevanceFeedTheEarlyPageStillFallsBack() async throws {
        let fake = FakeEngagementService()
        var cursor = EngagementFeedLoader.Cursor()
        let nights = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a", "me"], service: fake, newest: { _, _ in [self.night("1", by: "me")] },
            firstRanked: { throw EngagementError.missingFunction }, isBlocked: { _ in false })
        XCTAssertEqual(nights.map(\.id), ["1"])
        XCTAssertEqual(cursor.source, .newest)
    }

    func testAFailedEarlyPageIsAFailedLoad() async {
        var cursor = EngagementFeedLoader.Cursor()
        do {
            _ = try await EngagementFeedLoader.next(
                &cursor, followedIds: ["a"], service: FakeEngagementService(), newest: { _, _ in [self.night("1", by: "a")] },
                firstRanked: { throw URLError(.notConnectedToInternet) }, isBlocked: { _ in false })
            XCTFail("the feed says it couldn't load")
        } catch { XCTAssertEqual(cursor.source, .ranked) }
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

    // MARK: Option B: ranked_feed ranks your own nights (20261216165822_ranked_feed_own_nights.sql)

    /// The server now sends your own nights inside the ranked pages, at their ranked spot. The
    /// loader shows them where the server put them: not dropped, not moved to the end, and with no
    /// newest-first request while the ranked feed lasts.
    func testYourNightsInTheRankedPageKeepTheirRankedSpot() async throws {
        let fake = FakeEngagementService()
        let page = [night("f1", by: "a"), night("m1", by: "me"), night("f2", by: "b"), night("m2", by: "me")]
        fake.ranked = .success(page.map { RankedFeedNight(night: $0, score: nil) })
        fake.rankedServerCount = SupabaseAPI.feedPageSize   // a full page: the ranked feed goes on
        var cursor = EngagementFeedLoader.Cursor()
        var askedFor: [[String]] = []
        let nights = try await EngagementFeedLoader.next(
            &cursor, followedIds: FeedView.feedAuthors(["a", "b"], me: "me"), service: fake,
            newest: { ids, _ in askedFor.append(ids); return [] },
            isBlocked: { _ in false })
        XCTAssertEqual(nights.map(\.id), ["f1", "m1", "f2", "m2"])
        XCTAssertEqual(cursor.source, .ranked)
        XCTAssertTrue(askedFor.isEmpty)
    }

    /// Following nobody, the ranked page is your own nights; once it runs out the newest-first
    /// pages still go on (to older nights of yours past the server's 30 days).
    func testFollowingNobodyTheRankedPageIsYourNightsAndTheFeedGoesOn() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success([RankedFeedNight(night: night("m1", by: "me"), score: 0.4)])
        var cursor = EngagementFeedLoader.Cursor()
        let nights = try await EngagementFeedLoader.next(
            &cursor, followedIds: FeedView.feedAuthors([], me: "me"), service: fake,
            newest: { _, _ in XCTFail("no newest-first page until the next load"); return [] },
            isBlocked: { _ in false })
        XCTAssertEqual(nights.map(\.id), ["m1"])
        XCTAssertEqual(cursor.source, .newest)
        XCTAssertTrue(cursor.hasMore)
    }
}
