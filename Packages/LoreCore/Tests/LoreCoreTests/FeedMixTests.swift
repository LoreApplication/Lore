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

    private func items(_ recent: Int, unseen: Int = 0, people: Bool = true, extra: WeekFeedItem? = .trending,
                       dayRow: Bool = true, finished: Bool = true) -> [WeekFeedItem] {
        WeekFeed.items(recent: (0..<recent).map { "r\($0)" }, unseen: (0..<unseen).map { "u\($0)" }, publicNights: [],
                       lens: .tonight, hasDayRow: dayRow, hasPeople: people, extra: extra, hasOnThisDay: false,
                       hasPicks: true, finished: finished)
    }

    /// "label night night people …", to read an order at a glance.
    private func shape(_ items: [WeekFeedItem]) -> String {
        items.map { item in
            switch item {
            case .label: return "label"
            case .night: return "n"
            case .people: return "people"
            case .trending: return "trending"
            case .lorePick: return "pick"
            case .dayRow: return "day"
            case .onThisDay: return "memory"
            case .picks: return "shelf"
            case .caughtUp: return "end"
            }
        }.joined(separator: " ")
    }

    // MARK: Where things go

    func testFeedsOfNoneOneThreeAndTenNights() {
        XCTAssertEqual(shape(items(0)), "shelf end")
        XCTAssertEqual(shape(items(1)), "label n people shelf end")
        XCTAssertEqual(shape(items(2)), "label n n people shelf end")
        XCTAssertEqual(shape(items(3)), "label n n people n day shelf end")
        XCTAssertEqual(shape(items(10)), "label n n people n n n trending n n n day n n shelf end")
    }

    func testNothingMixedInLeavesTheFeedAsItWas() {
        XCTAssertEqual(shape(items(8, people: false, extra: nil)), "label n n n n n n day n n shelf end")
        XCTAssertEqual(shape(items(1, people: false, extra: nil)), "label n day shelf end")
    }

    func testNeverFirstNeverTwoInARowAndNeverUnderALabel() {
        let mixed: Set<WeekFeedItem> = [.people, .trending, .dayRow]
        for recent in 0...9 {
            for unseen in 0...9 {
                for finished in [true, false] {
                    let feed = items(recent, unseen: unseen, finished: finished)
                    for (i, item) in feed.enumerated() where mixed.contains(item) {
                        guard i > 0, case .night = feed[i - 1] else {
                            return XCTFail("\(recent) and \(unseen): " + shape(feed))
                        }
                    }
                    XCTAssertLessThanOrEqual(feed.filter { $0 == .people }.count, 1)
                    XCTAssertLessThanOrEqual(feed.filter { $0 == .trending }.count, 1)
                }
            }
        }
    }

    func testAPageMoreNeverMovesWhatWasAbove() {
        let before = items(6, dayRow: false, finished: false)
        XCTAssertEqual(Array(items(20, dayRow: false, finished: false).prefix(before.count)), before)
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
    }

    // MARK: The whole feed

    private func plan(_ count: Int, mix: FeedMix) -> WeekFeedPlan {
        let nights = (0..<count).map {
            WeekNight(id: "n\($0)", ownerId: "sam", ownerName: "Sam", isMine: false, title: "Dante", nightDate: "2026-12-18")
        }
        let catalog = ["Dante", "Bar Pisellino", "Employees Only"].map { WeekPlace(name: $0, area: "West Village") }
        // A Friday, so there's no recap to take nights as tiles.
        return WeekFeedPlan.make(nights: nights, mine: [], saved: [], seen: [], publicNights: [], catalog: catalog, trend: nil,
                                 mix: mix, finished: true, now: now.addingTimeInterval(2 * 86_400), calendar: ny)
    }

    func testThePlanLabelsThePopularNightAndTakesThePickOffTheShelf() {
        let mixed = plan(10, mix: FeedMix(people: ["p"], popular: "n6", extra: .pick(WeekPlace(name: "Dante"))))
        XCTAssertEqual(mixed.sources, ["n6": "Popular with your friends"])
        XCTAssertEqual(FeedMix.nights(in: mixed.items).map(\.id).prefix(4), ["n0", "n1", "n6", "n2"])
        XCTAssertEqual(FeedMix.nights(in: mixed.items).count, 10)
        XCTAssertTrue(mixed.items.contains(.people) && mixed.items.contains(.lorePick))
        XCTAssertEqual(mixed.picks.map(\.name), ["Bar Pisellino", "Employees Only"])
        let plain = plan(10, mix: FeedMix())
        XCTAssertEqual(plain.sources, [:])
        XCTAssertEqual(plain.picks.count, 3)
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

    func testOnlyTheCrowdTrendsElseALorePick() {
        let picks = [WeekPlace(name: "Dante", area: "West Village")]
        XCTAssertEqual(FeedMix.extra(crowd: [route()], picks: picks, nights: 6), .crowd(route()))
        XCTAssertEqual(FeedMix.extra(crowd: [], picks: picks, nights: 12), .pick(picks[0]))
        // The shelf of picks is just below.
        XCTAssertNil(FeedMix.extra(crowd: [], picks: picks, nights: 6))
        XCTAssertNil(FeedMix.extra(crowd: [route()], picks: picks, nights: 3))
        // A friend's night is never called trending.
        XCTAssertNil(FeedMix.extra(crowd: [route(.friend)], picks: [], nights: 12))
    }

    func testTheWordsNamePlacesOnly() {
        XCTAssertEqual(FeedMixCopy.trending(route()), "Trending in the West Village")
        XCTAssertEqual(FeedMixCopy.trendingTitle(route()), "Dinner, then a bar")
        XCTAssertEqual(FeedMixCopy.trendingTitle(route(title: "Via Carota → Employees Only")), "A crowd favorite")
        let away = ExploreRoute(id: "x", kind: .crowd, title: "x", stops: [
            ExploreStop(name: "x", coordinate: ExploreCoordinate(latitude: 51.5, longitude: -0.12))])
        XCTAssertEqual(FeedMixCopy.trending(away), "A crowd favorite")
        XCTAssertEqual(FeedMixCopy.pickLine(WeekPlace(name: "Dante", area: "West Village")), "In the West Village")
        XCTAssertEqual(FeedMixCopy.pickLine(WeekPlace(name: "Dante")), "")
    }

    // MARK: Holding still

    func testNothingJoinsAboveWhatHasBeenRead() {
        let feed = items(10, people: false, extra: nil)
        let new = FeedMix(people: ["p"], popular: "r7", extra: .crowd(route()))
        XCTAssertEqual(FeedMix().settled(with: new, items: feed, reached: 0), new)
        XCTAssertEqual(FeedMix().settled(with: new, items: feed, reached: 2), new)
        XCTAssertEqual(FeedMix().settled(with: new, items: feed, reached: 3), FeedMix(extra: .crowd(route())))
        XCTAssertEqual(FeedMix().settled(with: new, items: feed, reached: 6), FeedMix())
    }

    func testWhatIsThereStaysWhileYouRead() {
        let feed = items(10, people: false, extra: nil)
        let old = FeedMix(people: ["p", "q"], popular: "r7", extra: .crowd(route()))
        // You followed p from the row, another night got ahead, and the crowd went quiet.
        let new = FeedMix(people: ["q"], popular: "r8", extra: nil)
        XCTAssertEqual(old.settled(with: new, items: feed, reached: 4), old)
        XCTAssertEqual(old.settled(with: FeedMix(), items: feed, reached: 0), old)
        // The popular night left the feed.
        XCTAssertNil(FeedMix(popular: "gone").settled(with: FeedMix(), items: feed, reached: 0).popular)
    }

    func testOnlyNewNightsCanBePopular() {
        let feed = WeekFeed.items(recent: ["a"], unseen: ["b"], publicNights: ["c"], lens: .tonight, seenAgain: ["d"],
                                  hasDayRow: false, hasOnThisDay: false, hasPicks: false, finished: true)
        XCTAssertEqual(FeedMix.newNights(in: feed), ["a", "b"])
    }

    func testThePopularNightCanStartABandFurtherDown() {
        let feed = items(4, unseen: 6)
        XCTAssertEqual(FeedMix().settled(with: FeedMix(popular: "u5"), items: feed, reached: 6).popular, "u5")
        XCTAssertNil(FeedMix().settled(with: FeedMix(popular: "u5"), items: feed, reached: 7).popular)
    }
}
