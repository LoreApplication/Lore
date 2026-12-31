import XCTest
@testable import LoreCore

/// A night card's words, its chip and what leads it, on the feed and on Explore.
final class NightCardContentTests: XCTestCase {
    private var nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = nyc.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    private let dante = ExploreStop(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.7288, longitude: -74.0018))
    private let pisellino = ExploreStop(name: "Bar Pisellino",
                                        coordinate: ExploreCoordinate(latitude: 40.7330, longitude: -74.0034))

    private func feed(score: Double? = 8.94, scoresVisible: Bool = true, rank: Int? = nil, isOwn: Bool = false,
                      photos: Int = 0, placed: Bool = false, person: String = "Jake and Sam") -> NightCardContent {
        NightCardContent.feed(title: "WV Holiday Bar Crawl", who: "maya", person: person,
                              dateLine: "Dec 19, 2025 · 10h", stops: ["Dante", " ", "Bar Pisellino"],
                              score: score, scoresVisible: scoresVisible, bandLabel: "Loved it",
                              rankPosition: rank, isOwn: isOwn, photoCount: photos, firstStopPlaced: placed)
    }

    // MARK: Feed

    /// A night its owner never ranked read "0.0", the worst score there is (Noah, Dec 30 2026).
    func testANightNobodyRankedShowsNoScore() {
        XCTAssertEqual(feed(score: nil).chip, .none)
        XCTAssertEqual(feed(score: nil, scoresVisible: false, rank: 2, isOwn: true).chip, .none)
        XCTAssertEqual(feed(score: 0).chip, .score(text: "0.0", visible: true), "a real 0.0 still shows")
    }

    func testAFeedPostsWords() {
        let card = feed()
        XCTAssertEqual(card.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(card.who, "maya")
        XCTAssertEqual(card.with, "with Jake and Sam")
        XCTAssertEqual(card.when, "Dec 19, 2025 · 10h")
        XCTAssertEqual(card.stops, ["Dante", "Bar Pisellino"], "a blank stop is left out")
        XCTAssertEqual(card.routeLine, "Dante → Bar Pisellino")
        XCTAssertEqual(card.tone, .person)
        XCTAssertNil(card.label)
        XCTAssertNil(feed(person: "  ").with, "nobody named: no \"with\"")
    }

    func testAFriendsTopTenNightShowsItsPlaceWithTheScore() {
        XCTAssertEqual(feed(rank: 4).chip, .topTen(position: 4, score: "8.9"))
        XCTAssertEqual(feed(rank: 10).chip, .topTen(position: 10, score: "8.9"))
        XCTAssertEqual(feed(rank: 4).chipSpoken, "Their number 4, score 8.9")
    }

    func testOutsideTheTopTenOnlyTheScoreShows() {
        // A friend's place only ever flatters the night (docs/emotion-guardrails.md, Feed).
        XCTAssertEqual(feed(rank: 11).chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(feed(rank: nil).chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(feed(rank: 0).chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(feed(rank: nil).chipSpoken, "Score 8.9")
    }

    func testYourOwnNightNeverShowsARank() {
        XCTAssertEqual(feed(rank: 1, isOwn: true).chip, .score(text: "8.9", visible: true))
    }

    func testWhileScoresAreLockedTheChipSaysTheBand() {
        XCTAssertEqual(feed(scoresVisible: false).chip, .score(text: "Loved it", visible: false))
        XCTAssertEqual(feed(scoresVisible: false).chipSpoken, "Loved it")
        XCTAssertEqual(feed(scoresVisible: false, rank: 2).chip, .topTen(position: 2, score: nil),
                       "a friend's place still shows, without the number")
    }

    func testAFeedScoreIsNeverNotANumber() {
        XCTAssertEqual(feed(score: .nan).chip, .score(text: "0.0", visible: true))
        XCTAssertEqual(feed(score: 11).chip, .score(text: "10.0", visible: true))
    }

    // MARK: The cover

    func testWhatLeadsANight() {
        XCTAssertEqual(NightCardContent.cover(photoCount: 3, firstStopPlaced: false), .photo)
        XCTAssertEqual(NightCardContent.cover(photoCount: 3, firstStopPlaced: true), .photo, "its own photo first")
        XCTAssertEqual(NightCardContent.cover(photoCount: 0, firstStopPlaced: true), .place)
        XCTAssertEqual(NightCardContent.cover(photoCount: 0, firstStopPlaced: false), .none)
        XCTAssertTrue(feed(photos: 2).hasCover)
        XCTAssertTrue(feed(placed: true).hasCover)
        XCTAssertFalse(feed().hasCover, "no photo and no place: the card starts at its title")
        XCTAssertEqual(feed(photos: -4).photoCount, 0)
    }

    // MARK: Explore

    func testAFriendsRouteReadsLikeTheirFeedPost() {
        let route = ExploreRoute(id: "friend:n1", kind: .friend, nightId: "n1", ownerId: "u-sam",
                                 ownerUsername: "samokafor", ownerDisplayName: "Sam Okafor",
                                 title: "Karaoke for Kemi", score: 8.94, nightDate: "2026-12-12",
                                 stops: [dante, pisellino], withLine: "Kemi")
        let now = date("2026-12-13 21:00")
        let card = NightCardContent.explore(route: route, scoreVisible: true, photoCount: 2,
                                            now: now, calendar: nyc)
        XCTAssertEqual(card.who, "Sam")
        XCTAssertEqual(card.with, "with Kemi")
        XCTAssertEqual(card.when, "Last night", "never \"tonight\" or \"now\"")
        XCTAssertEqual(card.routeLine, "Dante → Bar Pisellino")
        XCTAssertEqual(card.chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(card.cover, .photo)
        XCTAssertEqual(card.photoCount, 2)
        XCTAssertEqual(card.spoken, "Karaoke for Kemi, Sam, with Kemi, Last night, Dante then Bar Pisellino, Score 8.9")

        let hidden = NightCardContent.explore(route: route, scoreVisible: false, now: now, calendar: nyc)
        XCTAssertEqual(hidden.chip, .none, "friends' scores stay hidden until they're unlocked")
        XCTAssertEqual(hidden.cover, .place, "no photo: a picture of its first place")
        let nameless = ExploreRoute(id: "friend:n2", kind: .friend, title: "Smalls", stops: [dante])
        XCTAssertEqual(NightCardContent.explore(route: nameless, scoreVisible: true).who, "A friend", "their profile didn't load")
    }

    func testYourOwnRouteSaysYou() {
        let route = ExploreRoute(id: "mine:e1", kind: .mine, nightId: "e1", title: "Wrong bar, best night",
                                 score: nil, nightDate: "2025-06-14", stops: [dante])
        let card = NightCardContent.explore(route: route, scoreVisible: true,
                                            now: date("2026-12-13 21:00"), calendar: nyc)
        XCTAssertEqual(card.who, "You")
        XCTAssertEqual(card.when, "Jun 14, 2025")
        XCTAssertEqual(card.chip, .none, "an unranked night has no score to show")
    }

    func testAPickAndACrowdRouteNameNobodyAndShowNoScore() {
        let pick = ExploreRoute(id: "pick:x", kind: .pick, title: "Jazz, then a late plate", score: 9.9,
                                stops: [dante, pisellino], note: "Music around 9, a late plate after 11 · West Village")
        let card = NightCardContent.explore(route: pick, scoreVisible: true)
        XCTAssertEqual(card.who, "")
        XCTAssertNil(card.with)
        XCTAssertEqual(card.label, ExplorePeekCopy.pickShortLabel)
        XCTAssertEqual(card.tone, .pick)
        XCTAssertEqual(card.chip, .none, "a suggestion is never scored")
        XCTAssertEqual(card.when, "")
        XCTAssertEqual(card.spoken, "Jazz, then a late plate, A pick, suggested, Dante then Bar Pisellino")

        let crowd = ExploreRoute(id: "crowd:0", kind: .crowd, title: "Dinner, then a bar", stops: [dante, pisellino],
                                 note: "10+ people did this one this month")
        let crowdCard = NightCardContent.explore(route: crowd, scoreVisible: true)
        XCTAssertEqual(crowdCard.label, ExplorePeekCopy.crowdLabel)
        XCTAssertEqual(crowdCard.when, "10+ people did this one this month")
        XCTAssertEqual(crowdCard.tone, .crowd)
        XCTAssertEqual(crowdCard.chip, .none)
    }

    // MARK: The same card

    /// One night, as a friend's feed post and as their Explore route: the card says the same
    /// title, person, company, route and score in both places.
    func testOneNightReadsTheSameOnFeedAndExplore() {
        let route = ExploreRoute(id: "friend:n1", kind: .friend, nightId: "n1", ownerId: "u-sam",
                                 ownerUsername: "sam", title: "WV Holiday Bar Crawl", score: 8.94,
                                 nightDate: "2026-12-12", stops: [dante, pisellino], withLine: "Jake and Sam")
        let onExplore = NightCardContent.explore(route: route, scoreVisible: true, photoCount: 1,
                                                 now: date("2026-12-13 21:00"), calendar: nyc)
        let onFeed = NightCardContent.feed(title: "WV Holiday Bar Crawl", who: "sam", person: "Jake and Sam",
                                           dateLine: "10h", stops: ["Dante", "Bar Pisellino"], score: 8.94,
                                           scoresVisible: true, bandLabel: "Loved it", rankPosition: nil,
                                           isOwn: false, photoCount: 1, firstStopPlaced: true)
        XCTAssertEqual(onExplore.title, onFeed.title)
        XCTAssertEqual(onExplore.who, onFeed.who)
        XCTAssertEqual(onExplore.with, onFeed.with)
        XCTAssertEqual(onExplore.routeLine, onFeed.routeLine)
        XCTAssertEqual(onExplore.chip, onFeed.chip)
        XCTAssertEqual(onExplore.cover, onFeed.cover)
        XCTAssertEqual(onExplore.tone, onFeed.tone)
    }
}
