import XCTest
import LoreCore
@testable import LoreApp

/// What the phone keeps of the feed's mix, and what a trending night's card is made from. Offline.
@MainActor
final class FeedMixAppTests: XCTestCase {
    private let saturday = WeekShots.at(12, 19, 15, 40)
    private let feed: [WeekFeedItem] = ["a", "b", "c", "d", "e"].map { .night(id: $0, band: .recent) }

    private func makeDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "FeedMixAppTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func settle(_ store: FeedMixStore, _ mix: FeedMix, me: String = "me", now: Date? = nil) {
        store.settle(mix, items: feed, me: me, now: now ?? saturday, calendar: WeekShots.ny)
    }

    func testTheDaysPopularNightIsTheSameOnTheNextLaunchAndForThisAccountOnly() {
        let defaults = makeDefaults()
        settle(FeedMixStore(defaults: defaults), FeedMix(popular: "d"))
        let next = FeedMixStore(defaults: defaults)
        settle(next, FeedMix(popular: "e"))
        XCTAssertEqual(next.mix.popular, "d")
        let other = FeedMixStore(defaults: defaults)
        settle(other, FeedMix(), me: "someone else")
        XCTAssertNil(other.mix.popular)
        let tomorrow = FeedMixStore(defaults: defaults)
        settle(tomorrow, FeedMix(popular: "e"), now: saturday.addingTimeInterval(86_400))
        XCTAssertEqual(tomorrow.mix.popular, "e")
    }

    func testCountsThatLandAfterYouScrolledWaitForThePull() {
        let store = FeedMixStore(defaults: makeDefaults())
        store.saw("d", in: feed)
        store.saw("a", in: feed)
        XCTAssertEqual(store.reached, 4)
        settle(store, FeedMix(people: ["p"], popular: "e"))
        XCTAssertEqual(store.mix, FeedMix())
        store.startOver()
        settle(store, FeedMix(people: ["p"], popular: "e"))
        XCTAssertEqual(store.mix, FeedMix(people: ["p"], popular: "e"))
    }

    /// Offline, the crowd's answer is empty. Pulling down asks again; a real answer is kept.
    func testAPullAsksAgainForATrendingNightThatNeverCame() {
        let store = FeedMixStore(defaults: makeDefaults())
        store.crowd = []
        store.startOver()
        XCTAssertNil(store.crowd)
        store.crowd = [FeedMixShot.route]
        store.startOver()
        XCTAssertEqual(store.crowd, [FeedMixShot.route])
    }

    func testTheXPutsTheRowAwayForAWeek() {
        let defaults = makeDefaults()
        let store = FeedMixStore(defaults: defaults)
        settle(store, FeedMix(people: ["p"]))
        store.putAwayPeople(me: "me", now: saturday, calendar: WeekShots.ny)
        XCTAssertEqual(store.mix.people, [])
        let next = FeedMixStore(defaults: defaults)
        XCTAssertTrue(next.isResting(me: "me", now: saturday.addingTimeInterval(6 * 86_400), calendar: WeekShots.ny))
        XCTAssertFalse(next.isResting(me: "me", now: saturday.addingTimeInterval(7 * 86_400), calendar: WeekShots.ny))
        XCTAssertFalse(next.isResting(me: "someone else", now: saturday, calendar: WeekShots.ny))
    }

    func testATrendingCardHasPlacesAndNobodyOnIt() {
        let card = NightBrief(crowd: FeedMixShot.route)
        XCTAssertEqual(card.stops.map(\.name), ["Via Carota", "Employees Only", "Smalls"])
        XCTAssertEqual(card.tiles, [.map])
        XCTAssertEqual(card.who, "")
        XCTAssertNil(card.with)
        XCTAssertEqual(card.date, "")
        XCTAssertNil(card.score)
    }

    /// The area comes from your nights, and someone's place never counts.
    func testTheAreaIsWhereYouGoOut() {
        XCTAssertEqual(ExploreHome.make(own: []), .manhattan)
        var night = WeekShots.post("x1", "you", "Westlight", "2026-12-12", stops: ["westlight"], photo: "rooftop", mine: true)
        night.stops = [FeedStop(name: "Westlight", category: .drinks, subtype: nil, highlight: false, repeatCount: 1,
                                latitude: 40.7220, longitude: -73.9573)]
        XCTAssertEqual(ExploreHome.make(own: [night], now: saturday).reach.boroughs, [.brooklyn])
        night.stops = [FeedStop(name: "Sam's place", category: .drinks, subtype: PrivatePlace.subtype, highlight: false,
                                repeatCount: 1, latitude: 40.7220, longitude: -73.9573)]
        XCTAssertEqual(ExploreHome.make(own: [night], now: saturday), .manhattan)
    }
}
