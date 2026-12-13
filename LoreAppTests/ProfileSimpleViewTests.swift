import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The simplified Profile and feed card (round 3): Your people from the library, the #1 card's
/// data and its render without the wordmark, row scores, the nights you were both on, the hidden
/// tabs, and the new pieces at accessibility text sizes. Offline: nothing here reaches Supabase.
@MainActor
final class ProfileSimpleViewTests: XCTestCase {

    private let me = "00000000-0000-4000-8000-0000000000aa"
    private let friend = "00000000-0000-4000-8000-0000000000bb"
    private let pageWidth: CGFloat = 345

    private func library() -> AppDatabase {
        var db = emptyDatabase()
        let sam = SBFriend(id: friend, username: "samokafor", displayName: "Sam Okafor", avatarUrl: "https://example.invalid/sam.jpg")
        db.evenings["m1"] = Evening(id: "m1", title: "Tacos and a long walk", person: "Sam", date: "2026-12-06", stopIds: ["v1", "v2"])
        db.evenings["m2"] = Evening(id: "m2", title: "Birthday at Bar Lucia", person: "Jess, Theo +3", date: "2026-11-21", stopIds: ["v3"])
        db.evenings["m3"] = Evening(id: "m3", title: "Karaoke till close", person: "Sam, Jess", date: "2026-09-25", stopIds: [])
        db.eveningRank = ["m1", "m2", "m3"]
        db.eveningBucket = ["m1": .loved, "m2": .loved, "m3": .fine]
        db.nightTags["m1"] = [NightTag(friend: sam, stopId: nil)]
        db.items["v1"] = Venue(id: "v1", name: "Los Tacos No. 1", category: .dinner, eveningId: "m1", bucket: .loved, area: "Chelsea")
        db.items["v2"] = Venue(id: "v2", name: "Dante", category: .drinks, eveningId: "m1", bucket: .loved, area: "West Village")
        db.items["v3"] = Venue(id: "v3", name: "Bar Lucia", category: .drinks, eveningId: "m2", bucket: .loved, area: "East Village")
        return db
    }

    // MARK: Your people

    func testYourPeopleFromTheLibrary() {
        let db = library()
        let people = profilePeople(profilePeopleNights(db))
        // Sam: tagged on m1 and named on m3 (one account). Jess: m2 and m3. Theo: m2.
        XCTAssertEqual(people.map(\.name), ["Sam", "Jess", "Theo"])
        XCTAssertEqual(people.map(\.nights), [2, 2, 1])
        XCTAssertEqual(people[0].id, "u:\(friend)")
        XCTAssertEqual(people[0].nightIds, ["m1", "m3"])
        XCTAssertNil(people[1].userId)
        XCTAssertEqual(profilePeopleAvatars(db)["u:\(friend)"], "https://example.invalid/sam.jpg")
        // The header line counts them.
        XCTAssertEqual(profileHeaderLine(nights: 3, people: people.count, badges: 6).full,
                       "3 nights · 3 people · 6 badges")
    }

    func testFaceColourNeverChanges() {
        XCTAssertEqual(personFaceColor("u:abc").description, personFaceColor("u:abc").description)
    }

    // MARK: #1 card

    func testCardDataFollowsScoresAndCover() {
        let db = library()
        let ev = db.evenings["m1"]!
        let open = NightHeroContent.own(ev, db: db, score: 9.4, scoresVisible: true, total: 3,
                                        photoURLs: ["cover", "second"])
        let data = open.cardData(categories: [.dinner, .drinks])
        XCTAssertEqual(data.title, "Tacos and a long walk")
        XCTAssertEqual(data.score, 9.4)
        XCTAssertEqual(data.photoURLs.first, "cover")
        XCTAssertEqual(data.venues.map { $0.name }, [keepingNumbersWithLabels("Los Tacos No. 1"), "Dante"])
        XCTAssertEqual(data.venues.map { $0.category }, [.dinner, .drinks])

        // Scores still locked: no number on the card, and a different cache key.
        let locked = NightHeroContent.own(ev, db: db, score: 9.4, scoresVisible: false, total: 3,
                                          photoURLs: ["cover", "second"])
        XCTAssertNil(locked.cardData().score)
        XCTAssertNotNil(locked.cardData().bandLabel)
        XCTAssertNotEqual(open.cardCacheKey, locked.cardCacheKey)
    }

    func testCardDrawsWithoutTheWordmark() throws {
        let data = ShareCardData(title: "Tacos", person: "Sam", score: 9.4, dateLabel: "Dec 6, 2026",
                                 venues: [(name: "Dante", category: .drinks, timeMinutes: nil)], photoURLs: [])
        func png(_ wordmark: Bool) throws -> Data {
            let renderer = ImageRenderer(content: ShareCardView(data: data, images: [:],
                                                                showsWordmark: wordmark))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size, CGSize(width: 360, height: 640))
            return try XCTUnwrap(image.pngData())
        }
        XCTAssertNotEqual(try png(true), try png(false), "The wordmark should change the card")
    }

    // MARK: Rows

    func testRowScore() {
        XCTAssertEqual(simpleRowScore(8.06, scoresVisible: true, bandLabel: "Loved it"), "8.1")
        XCTAssertEqual(simpleRowScore(8.06, scoresVisible: false, bandLabel: "Loved it"), "Loved it")
        XCTAssertNil(simpleRowScore(nil, scoresVisible: true, bandLabel: "Loved it"))
    }

    // MARK: You & them

    func testNightsTogetherIds() throws {
        let json: [String: Any] = [
            "id": "t1", "user_id": friend, "title": "Karaoke for Kemi", "person": "", "date": "2026-12-05",
            "score": 9.2, "created_at": "2026-12-06T10:00:00Z", "stops": [] as [Any],
            "night_tags": [["tagged_user_id": me, "tagged": ["username": "riley", "avatar_url": NSNull()]]],
        ]
        let theirs = try JSONDecoder().decode(SBNight.self, from: JSONSerialization.data(withJSONObject: json))
        let ids = localTogetherNightIds(TogetherRequest(friendId: friend, myId: me, myLibrary: library(),
                                                        rankedCopies: [:], theirNights: [theirs],
                                                        canSeeTheirNights: true))
        XCTAssertEqual(ids, ["t1", "m1"])
    }

    // MARK: Hidden tabs

    func testTabsAreHiddenBehindTheFlag() {
        XCTAssertFalse(ProfileFlags.showsTabs)
        #if DEBUG
        XCTAssertFalse(ProfileShots.screens.contains("profile-own-spots"))
        XCTAssertFalse(ProfileShots.screens.contains("profile-own-stats"))
        XCTAssertTrue(ProfileShots.screens.contains("profile-friend-scrolled"))
        #endif
    }

    // MARK: Accessibility sizes

    func testNewPiecesFitThePageAtAccessibility3() {
        let person = ProfilePerson(id: "n:jess", name: "Jess", userId: nil, username: nil,
                                   nightIds: ["m2", "m3"], lastDate: "2026-11-21")
        let views: [(String, AnyView)] = [
            ("row", AnyView(SimpleNightRow(rank: 12, coverURL: nil,
                                           title: "The night we tried every bar on Bleecker Street",
                                           meta: "Jess, Theo +3 · Nov 21", score: "8.1"))),
            ("header line", AnyView(ProfileHeaderMetaLine(line: profileHeaderLine(nights: 24, people: 9, badges: 6),
                                                          onBadges: {}))),
            ("heading", AnyView(SimpleSectionHeading(title: "Your nights", count: 24) {
                NightsSortMenu(order: .constant(.best))
            })),
            ("together heading", AnyView(SimpleSectionHeading(title: "You & Sam", detail: "3 nights together"))),
            ("hero label", AnyView(HeroLabel(text: "Your #1 night"))),
        ]
        for (name, view) in views {
            let size = XLLayoutProbe.fittingSize(view, width: pageWidth, size: .accessibility3)
            XCTAssertLessThanOrEqual(size.width, pageWidth + 1, "\(name) is wider than the page")
            XCTAssertGreaterThan(size.height, 0, name)
        }
        // Faces scroll sideways, so only their height matters.
        let faces = XLLayoutProbe.fittingSize(PeopleFaces(people: [person], onOpen: { _ in }, onHide: { _ in }),
                                              width: pageWidth, size: .accessibility3)
        XCTAssertGreaterThan(faces.height, 0)
    }

    /// A row's tap area is at least 44 pt tall, even with a one-line title.
    func testRowIsAtLeast44Tall() {
        let size = XLLayoutProbe.fittingSize(SimpleNightRow(rank: 2, coverURL: nil, title: "A", meta: "", score: nil),
                                             width: pageWidth, size: .xSmall)
        XCTAssertGreaterThanOrEqual(size.height, 44)
    }
}
