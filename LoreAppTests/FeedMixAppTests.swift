import XCTest
import LoreCore
@testable import LoreApp

/// Whose turn the feed's one extra is on this phone, and what a trending night's card is made from. Offline.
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

    private func choose(_ store: FeedMixStore, _ ready: Set<FeedExtraKind>, waiting: Set<FeedExtraKind> = [], me: String = "me",
                        now: Date? = nil) {
        let states = Dictionary(uniqueKeysWithValues: FeedExtraKind.allCases.map { kind in
            (kind, ready.contains(kind) ? FeedExtraState.ready : waiting.contains(kind) ? .waiting : .nothing)
        })
        store.choose(states, items: feed, finished: false, me: me, now: now ?? saturday) { kind in
            switch kind {
            case .setup: return .setup
            case .people: return .people(["p"])
            case .popular: return .popular("e")
            case .trending: return .trending(FeedMixShot.route)
            case .day: return .day
            case .picks: return .picks
            }
        }
    }

    /// Opens the feed anew on the same phone, scrolls to the extra, and says which it was.
    private func open(_ defaults: UserDefaults, _ ready: Set<FeedExtraKind>, me: String = "me", scrolls: Bool = true) -> FeedExtraKind? {
        let store = FeedMixStore(defaults: defaults)
        choose(store, ready, me: me)
        if scrolls, let kind = store.extra?.kind { store.saw(kind, me: me) }
        return store.extra?.kind
    }

    func testEachOpeningHasOneAndTheNextComesTheNextTime() {
        let defaults = makeDefaults()
        let all = Set(FeedExtraKind.allCases)
        XCTAssertEqual((0..<7).map { _ in open(defaults, all) }, [.setup, .people, .popular, .trending, .day, .picks, .setup])
        XCTAssertEqual(open(defaults, all, me: "someone else"), .setup, "each account has its own turns")
    }

    func testOneNeverScrolledToKeepsItsTurn() {
        let defaults = makeDefaults()
        XCTAssertEqual(open(defaults, [.people, .picks], scrolls: false), .people)
        XCTAssertEqual(open(defaults, [.people, .picks]), .people)
        XCTAssertEqual(open(defaults, [.people, .picks]), .picks)
    }

    /// Nothing changes while the feed is open: not when another gets ready, and not when it's put away.
    func testItNeverSwapsWhileTheFeedIsOpen() {
        let store = FeedMixStore(defaults: makeDefaults())
        choose(store, [.people, .picks])
        choose(store, Set(FeedExtraKind.allCases))
        XCTAssertEqual(store.extra?.kind, .people)
        store.saw(.people, me: "me")
        store.putAwayPeople(me: "me", now: saturday, calendar: WeekShots.ny)
        XCTAssertNil(store.extra)
        choose(store, [.picks])
        XCTAssertNil(store.extra, "its spot stays empty until the next opening")
        store.startOver()
        choose(store, [.picks])
        XCTAssertEqual(store.extra?.kind, .picks)
    }

    func testTheFirstInLineIsWaitedForAWhile() {
        let store = FeedMixStore(defaults: makeDefaults())
        choose(store, [.picks], waiting: [.people])
        XCTAssertNil(store.extra)
        choose(store, [.picks], waiting: [.people], now: saturday.addingTimeInterval(FeedExtras.patience))
        XCTAssertEqual(store.extra?.kind, .picks)
    }

    func testItJoinsBelowWhatHasBeenRead() {
        let store = FeedMixStore(defaults: makeDefaults())
        store.saw("d", in: feed)
        store.saw("a", in: feed)
        XCTAssertEqual(store.reached, 4)
        choose(store, [.people])
        XCTAssertEqual(store.extra, FeedExtra(.people(["p"]), after: 4))
    }

    /// Pulling down opens the feed again; one not seen yet stays where it is.
    func testAPullMovesOnOnlyFromOneThatWasSeen() {
        let store = FeedMixStore(defaults: makeDefaults())
        choose(store, [.people, .picks])
        store.startOver()
        XCTAssertEqual(store.extra?.kind, .people)
        store.saw(.people, me: "me")
        store.startOver()
        XCTAssertNil(store.extra)
        choose(store, [.people, .picks])
        XCTAssertEqual(store.extra?.kind, .picks)
    }

    func testComingBackAfterAWhileMovesOnOnlyFromTheTop() {
        let store = FeedMixStore(defaults: makeDefaults())
        choose(store, [.people, .picks])
        store.saw("a", in: feed)
        store.saw(.people, me: "me")
        store.wentAway(now: saturday)
        XCTAssertFalse(store.cameBack(items: feed, now: saturday.addingTimeInterval(60)))
        XCTAssertEqual(store.extra?.kind, .people)
        // Further down: what you're looking at doesn't move.
        store.saw("d", in: feed)
        store.left("a")
        store.wentAway(now: saturday)
        XCTAssertFalse(store.cameBack(items: feed, now: saturday.addingTimeInterval(3_600)))
        store.saw("a", in: feed)
        store.wentAway(now: saturday)
        XCTAssertTrue(store.cameBack(items: feed, now: saturday.addingTimeInterval(3_600)))
        XCTAssertNil(store.extra)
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
        choose(store, [.people])
        store.putAwayPeople(me: "me", now: saturday, calendar: WeekShots.ny)
        XCTAssertNil(store.extra)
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
