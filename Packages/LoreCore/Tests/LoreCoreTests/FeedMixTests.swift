import XCTest
@testable import LoreCore

/// Trending nights and people you might know among the feed's nights (Noah, Dec 23).
final class FeedMixTests: XCTestCase {
    private let ny: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Wednesday Dec 23 2026, 8 PM.
    private var now: Date { ny.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 20))! }

    private func items(_ recent: Int, unseen: Int = 0, extra: WeekFeedItem? = .trending, after: Int = 2,
                       finished: Bool = true) -> [WeekFeedItem] {
        WeekFeed.items(recent: (0..<recent).map { "r\($0)" }, unseen: (0..<unseen).map { "u\($0)" }, publicNights: [],
                       extra: extra.map { ($0, after) }, hasOnThisDay: false, finished: finished)
    }

    /// "label night night people …", to read an order at a glance.
    private func shape(_ items: [WeekFeedItem]) -> String {
        items.map { item in
            switch item {
            case .label: return "label"
            case .night: return "n"
            case .people: return "people"
            case .trending: return "trending"
            case .dayRow: return "day"
            case .onThisDay: return "memory"
            case .picks: return "shelf"
            case .caughtUp: return "end"
            }
        }.joined(separator: " ")
    }

    // MARK: Where the one extra goes

    func testFeedsOfNoneOneThreeAndTenNights() {
        XCTAssertEqual(shape(items(0, extra: .picks)), "shelf end")
        XCTAssertEqual(shape(items(1, extra: .people)), "label n people end")
        XCTAssertEqual(shape(items(3, extra: .people)), "label n n people n end")
        XCTAssertEqual(shape(items(10)), "label n n trending n n n n n n n n end")
        XCTAssertEqual(shape(items(10, after: 5)), "label n n n n n trending n n n n n end")
        XCTAssertEqual(shape(items(8, extra: nil)), "label n n n n n n n n end")
    }

    func testNeverMoreThanOneNeverAboveTheNightsAndNeverUnderALabel() {
        let extras: Set<WeekFeedItem> = [.people, .trending, .dayRow, .picks]
        for extra in extras {
            for recent in 0...6 {
                for unseen in 0...6 where recent + unseen > 0 {
                    for finished in [true, false] {
                        for after in 2...5 {
                            let feed = items(recent, unseen: unseen, extra: extra, after: after, finished: finished)
                            XCTAssertLessThanOrEqual(feed.filter(extras.contains).count, 1)
                            for (i, item) in feed.enumerated() where extras.contains(item) {
                                guard i > 0, case .night = feed[i - 1] else {
                                    return XCTFail("\(recent) and \(unseen): " + shape(feed))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testAPageMoreNeverMovesWhatWasAbove() {
        let before = items(6, finished: false)
        XCTAssertEqual(Array(items(20, finished: false).prefix(before.count)), before)
    }

    // MARK: Popular with your friends

    private func buzz(_ id: String, _ date: String = "2026-12-21", mine: Bool = false, total: Int, friends: Int = 2) -> FeedMix.Buzz {
        FeedMix.Buzz(id: id, nightDate: date, isMine: mine, total: total, friends: friends)
    }

    private func popular(_ nights: [FeedMix.Buzz]) -> String? { FeedMix.popular(nights, now: now, calendar: ny) }

    func testTheMostReactedToFriendsNightIsPopular() {
        XCTAssertEqual(popular([buzz("a", total: 3), buzz("b", total: 5), buzz("c", total: 5)]), "b")
        XCTAssertNil(popular([]))
    }

    func testPopularIsNeverYoursNeverOldAndNeverAFewTapsFromOnePerson() {
        XCTAssertEqual(popular([buzz("mine", mine: true, total: 9), buzz("a", total: 3)]), "a")
        XCTAssertNil(popular([buzz("old", "2026-12-15", total: 9)]))
        XCTAssertEqual(popular([buzz("week", "2026-12-16", total: 9)]), "week")
        XCTAssertNil(popular([buzz("quiet", total: 2)]))
        XCTAssertNil(popular([buzz("one", total: 6, friends: 1)]))
    }

    func testThePopularNightComesUpToThirdOnce() {
        XCTAssertEqual(FeedMix.raise("e", in: ["a", "b", "c", "d", "e", "f"]), ["a", "b", "e", "c", "d", "f"])
        XCTAssertEqual(FeedMix.raise("a", in: ["a", "b", "c", "d"]), ["a", "b", "c", "d"])
        XCTAssertEqual(FeedMix.raise("gone", in: ["a"]), ["a"])
        XCTAssertEqual(FeedMix.raise(nil, in: ["a"]), ["a"])
        XCTAssertEqual(FeedMix.raise("d", in: ["a", "b", "c", "d"], to: -1), ["d", "a", "b", "c"], "the band above it has passed the spot")
    }

    // MARK: The whole feed

    private func plan(_ count: Int, extra: FeedExtra?, catalog names: [String] = ["Dante", "Bar Pisellino", "Employees Only"]) -> WeekFeedPlan {
        let nights = (0..<count).map {
            WeekNight(id: "n\($0)", ownerId: "sam", ownerName: "Sam", isMine: false, title: "Dante", nightDate: "2026-12-18")
        }
        let catalog = names.map { WeekPlace(name: $0, area: "West Village") }
        // A Friday, so there's no recap to take nights as tiles.
        return WeekFeedPlan.make(nights: nights, mine: [], saved: [], seen: [], publicNights: [], catalog: catalog, trend: nil,
                                 extra: extra, finished: true, now: now.addingTimeInterval(2 * 86_400), calendar: ny)
    }

    func testThePopularNightComesUpToTheSpotAndIsLabelled() {
        let popular = plan(10, extra: FeedExtra(.popular("n6")))
        XCTAssertEqual(popular.sources, ["n6": "Popular with your friends"])
        XCTAssertEqual(FeedMix.nights(in: popular.items).map(\.id).prefix(4), ["n0", "n1", "n6", "n2"])
        XCTAssertEqual(FeedMix.nights(in: popular.items).count, 10)
        XCTAssertEqual(FeedMix.nights(in: plan(10, extra: FeedExtra(.popular("n6"), after: 4)).items).map(\.id).prefix(5),
                       ["n0", "n1", "n2", "n3", "n6"], "below what has been read")
        XCTAssertEqual(plan(10, extra: nil).sources, [:])
    }

    func testWhatHasGoneLeavesTheSpotEmpty() {
        XCTAssertTrue(plan(5, extra: FeedExtra(.picks)).items.contains(.picks))
        XCTAssertFalse(plan(5, extra: FeedExtra(.picks), catalog: []).items.contains(.picks))
        XCTAssertFalse(plan(5, extra: FeedExtra(.people([]))).items.contains(.people))
        XCTAssertFalse(plan(5, extra: FeedExtra(.day)).items.contains(.dayRow), "one idea is already at the top")
        XCTAssertEqual(plan(5, extra: FeedExtra(.setup)).items, plan(5, extra: nil).items, "drawn at the top")
    }

    // MARK: People

    func testPeopleYouFollowBlockedOrYourselfNeverShow() {
        XCTAssertEqual(FeedMix.people(["A", "b", "c", "B", "d"], leavingOut: ["a", "C", ""]), ["b", "d"])
        XCTAssertEqual(FeedMix.people((0..<40).map { "p\($0)" }, leavingOut: []).count, FeedMix.mostPeople)
    }

    func testTheXPutsPeopleAwayForAWeek() {
        XCTAssertFalse(FeedMix.peopleRest(putAway: nil, today: "2026-12-23"))
        XCTAssertTrue(FeedMix.peopleRest(putAway: "2026-12-23", today: "2026-12-23"))
        XCTAssertTrue(FeedMix.peopleRest(putAway: "2026-12-23", today: "2026-12-29"))
        XCTAssertFalse(FeedMix.peopleRest(putAway: "2026-12-23", today: "2026-12-30"))
        // The phone's clock went back.
        XCTAssertFalse(FeedMix.peopleRest(putAway: "2026-12-23", today: "2026-12-20"))
    }

    // MARK: Trending

    private func route(_ kind: ExploreRouteKind = .crowd, title: String = "Dinner, then a bar") -> ExploreRoute {
        ExploreRoute(id: "r", kind: kind, title: title, stops: [
            ExploreStop(name: "Via Carota", coordinate: ExploreCoordinate(latitude: 40.7331, longitude: -74.0035)),
            ExploreStop(name: "Employees Only", coordinate: ExploreCoordinate(latitude: 40.7334, longitude: -74.0061)),
        ], note: "10+ people did this one this month")
    }

    func testOnlyTheCrowdTrends() {
        XCTAssertEqual(FeedMix.trending([route()]), route())
        XCTAssertNil(FeedMix.trending([]))
        XCTAssertNil(FeedMix.trending([route(.friend)]), "a friend's night is never called trending")
    }

    func testTheWordsNamePlacesOnly() {
        XCTAssertEqual(FeedMixCopy.trending(route()), "Trending in the West Village")
        XCTAssertEqual(FeedMixCopy.trendingTitle(route()), "Dinner, then a bar")
        XCTAssertEqual(FeedMixCopy.trendingTitle(route(title: "Via Carota → Employees Only")), "A crowd favorite")
        let away = ExploreRoute(id: "x", kind: .crowd, title: "x", stops: [
            ExploreStop(name: "x", coordinate: ExploreCoordinate(latitude: 51.5, longitude: -0.12))])
        XCTAssertEqual(FeedMixCopy.trending(away), "A crowd favorite")
    }

    // MARK: Holding still

    func testOnlyNewNightsNotYetReadCanBeRaised() {
        let feed = WeekFeed.items(recent: ["a", "b"], unseen: ["c"], publicNights: ["d"], seenAgain: ["e"], hasOnThisDay: false, finished: true)
        XCTAssertEqual(FeedMix.newNights(in: feed), ["a", "b", "c"])
        XCTAssertTrue(FeedMix.canRaise("c", in: feed, reached: 2))
        XCTAssertFalse(FeedMix.canRaise("c", in: feed, reached: 3), "it has been on screen")
        XCTAssertFalse(FeedMix.canRaise("e", in: feed, reached: 0))
        XCTAssertFalse(FeedMix.canRaise("gone", in: feed, reached: 0))
    }
}
