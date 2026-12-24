import XCTest
@testable import LoreCore

/// A feed card's words, its chip and what leads it.
final class NightCardContentTests: XCTestCase {
    private func feed(score: Double = 8.94, scoresVisible: Bool = true, rank: Int? = nil, isOwn: Bool = false,
                      photos: Int = 0, placed: Bool = false, person: String = "Jake and Sam") -> NightCardContent {
        NightCardContent.feed(title: "WV Holiday Bar Crawl", who: "maya", person: person,
                              dateLine: "Dec 19, 2025 · 10h", stops: ["Dante", " ", "Bar Pisellino"],
                              score: score, scoresVisible: scoresVisible, bandLabel: "Loved it",
                              rankPosition: rank, isOwn: isOwn, photoCount: photos, firstStopPlaced: placed)
    }

    // MARK: Feed

    func testAFeedPostsWords() {
        let card = feed()
        XCTAssertEqual(card.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(card.who, "maya")
        XCTAssertEqual(card.with, "with Jake and Sam")
        XCTAssertEqual(card.when, "Dec 19, 2025 · 10h")
        XCTAssertEqual(card.stops, ["Dante", "Bar Pisellino"], "a blank stop is left out")
        XCTAssertEqual(card.routeLine, "Dante → Bar Pisellino")
        XCTAssertNil(feed(person: "  ").with, "nobody named: no \"with\"")
    }

    func testAFriendsTopTenNightShowsItsPlaceWithTheScore() {
        XCTAssertEqual(feed(rank: 4).chip, .topTen(position: 4, score: "8.9"))
        XCTAssertEqual(feed(rank: 10).chip, .topTen(position: 10, score: "8.9"))
    }

    func testOutsideTheTopTenOnlyTheScoreShows() {
        // A friend's place only ever flatters the night (docs/emotion-guardrails.md, Feed).
        XCTAssertEqual(feed(rank: 11).chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(feed(rank: nil).chip, .score(text: "8.9", visible: true))
        XCTAssertEqual(feed(rank: 0).chip, .score(text: "8.9", visible: true))
    }

    func testYourOwnNightNeverShowsARank() {
        XCTAssertEqual(feed(rank: 1, isOwn: true).chip, .score(text: "8.9", visible: true))
    }

    func testWhileScoresAreLockedTheChipSaysTheBand() {
        XCTAssertEqual(feed(scoresVisible: false).chip, .score(text: "Loved it", visible: false))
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
}
