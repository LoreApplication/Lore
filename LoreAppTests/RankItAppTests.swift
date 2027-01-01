import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// "Rank it" where the score goes on a night of yours with no rank: on its feed card and its page, never
/// on anyone else's, and gone once it's ranked. Offline: made-up nights only.
@MainActor
final class RankItAppTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000b0"
    private let sam = "0de00000-0000-4000-8000-000000000042"
    private let night = "0de00000-0000-4000-8000-000000000041"
    private var session: TestSession!
    private var before = emptyDatabase()

    override func setUp() async throws {
        session = .signedIn(me)
        StubNetwork.start { _ in (200, "[]") }
        before = MyNightsSnapshot.shared.db
    }

    override func tearDown() async throws {
        MyNightsSnapshot.shared.db = before
        StubNetwork.stop()
        session.end()
    }

    /// The night as adding your side of a friend's leaves it: yours, with no take and no place in your order.
    private func library(ranked: Bool = false) -> AppDatabase {
        let evening = Evening(id: night, title: "WV Holiday Bar Crawl", person: "Sam", date: "2026-12-19", stopIds: [])
        return AppDatabase(evenings: [night: evening], eveningRank: ranked ? [night] : [],
                           eveningBucket: ranked ? [night: .loved] : [:])
    }

    private func post(owner: String, unranked: Bool = true) -> FeedPost {
        var post = FeedPost(id: night, who: "sam", initials: "S", when: "10h", dateLabel: "Dec 19",
                            title: "WV Holiday Bar Crawl", person: "", score: unranked ? 0 : 9.1, stops: [],
                            rankContext: "", comments: 0, ownerId: owner, nightDate: "2026-12-19",
                            nightId: night.uppercased())
        post.isUnranked = unranked
        return post
    }

    private func offersRank(_ post: FeedPost, size: DynamicTypeSize = .large) throws -> Bool {
        var offers = false
        try ScreenElements.read(FeedPostCard(post: .constant(post)), size: size) { elements in
            if let button = ScreenElements.button("Rank it", in: elements) {
                offers = true
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 43.5, "\(size)")
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 43.5, "\(size)")
            }
        }
        return offers
    }

    // MARK: The feed's card

    func testYourOwnUnrankedCardOffersIt() throws {
        MyNightsSnapshot.shared.db = library()
        for size in [DynamicTypeSize.large, .accessibility3] {
            XCTAssertTrue(try offersRank(post(owner: me), size: size), "\(size)")
        }
        XCTAssertFalse(try offersRank(post(owner: me, unranked: false)), "it has a score")
    }

    func testAFriendsUnrankedNightNeverDoes() throws {
        MyNightsSnapshot.shared.db = library()
        XCTAssertFalse(try offersRank(post(owner: sam)))
    }

    func testNotBeforeYourNightsLoadNorOnceItIsRanked() throws {
        MyNightsSnapshot.shared.db = emptyDatabase()
        XCTAssertFalse(try offersRank(post(owner: me)))
        MyNightsSnapshot.shared.db = library(ranked: true)
        XCTAssertFalse(try offersRank(post(owner: me)), "the server hasn't heard yet")
    }

    func testTheCardTakesTheRankBeforeTheServerHasIt() {
        let model = AppModel()
        model.db = library()
        var mine = post(owner: me), theirs = post(owner: sam)
        mine.takeOwnRank(from: model)
        XCTAssertNil(mine.shownScore, "still not ranked")
        model.db = library(ranked: true)
        mine.takeOwnRank(from: model)
        XCTAssertEqual(mine.shownScore, model.eveningScores[night])
        XCTAssertNotNil(mine.shownScore)
        theirs.takeOwnRank(from: model)
        XCTAssertNil(theirs.shownScore, "never on someone else's")
    }

    // MARK: The night's page

    func testTheNightsPageOffersItUntilItIsRanked() throws {
        for ranked in [false, true] {
            let model = AppModel()
            model.db = library(ranked: ranked)
            let page = NightRecapView(eveningId: night, model: model, isPresented: .constant(true),
                                      fixture: NightPageFixture(myId: me))
            try ScreenElements.read(page, height: 2_400) { elements in
                XCTAssertEqual(ScreenElements.button("Rank it", in: elements) != nil, !ranked,
                               "\(ScreenElements.labels(elements))")
            }
        }
    }

    /// It opens the questions for a first rank, about the whole night.
    func testANightJoinedFromAFriendIsRankedForTheFirstTime() {
        let session = RankSession(rerank: .night(night), db: library())
        XCTAssertTrue(session.isValid)
        XCTAssertNil(session.originalBucket)
        XCTAssertNil(session.currentPositionText)
        XCTAssertEqual(session.mode, "eveningTriage")
        session.beginSearch(.loved)
        XCTAssertTrue(session.finished, "the only night: nothing to compare")
        XCTAssertEqual(session.work.eveningBucket[night], .loved)
        XCTAssertEqual(session.work.eveningRank, [night])
    }
}
