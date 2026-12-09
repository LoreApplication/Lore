import XCTest
@testable import LoreApp

/// Feed helpers: turning a server night into a feed card, and the small
/// formatters the card uses.
final class FeedPostTests: XCTestCase {

    private let nightId = "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"
    private let ownerId = "a1b2c3d4-e5f6-4789-8abc-def012345678"
    private let stopA = "11111111-1111-4111-8111-111111111111"
    private let stopB = "22222222-2222-4222-8222-222222222222"

    private func decodeNight(_ json: String) throws -> SBNight {
        try JSONDecoder().decode(SBNight.self, from: Data(json.utf8))
    }

    // MARK: SBNight.toFeedPost

    func testStopsFollowSortOrderAndUnknownCategoryFallsBackToOther() throws {
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":8.0,"created_at":"not a date",
         "stops":[
           {"id":"\(stopB)","name":"Second","category":"Karaoke","highlight":true,"sort_order":1,"time_minutes":1380},
           {"id":"\(stopA)","name":"First","category":"Dinner","highlight":false,"sort_order":0}
         ]}
        """)
        let post = night.toFeedPost()
        XCTAssertEqual(post.stops.map { $0.name }, ["First", "Second"])
        XCTAssertEqual(post.stops[0].category, .dinner)
        XCTAssertEqual(post.stops[1].category, .other)
        XCTAssertTrue(post.stops[1].highlight)
        XCTAssertEqual(post.stops[1].timeMinutes, 1380)
        XCTAssertNil(post.stops[0].timeMinutes)
    }

    func testPhotosSplitBetweenStopsAndTheNightStrip() throws {
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":null,"created_at":"not a date",
         "stops":[{"id":"\(stopA)","name":"A","category":"Drinks","highlight":false,"sort_order":0}],
         "night_photos":[
           {"url":"stop.jpg","stop_id":"\(stopA)"},
           {"url":"night.jpg","stop_id":null},
           {"url":"orphan.jpg","stop_id":"\(stopB)"},
           {"url":"no-column.jpg"}
         ]}
        """)
        let post = night.toFeedPost()
        XCTAssertEqual(post.stops.first?.photoURLs, ["stop.jpg"])
        // No stop_id, or a stop_id that isn't one of this night's stops: night strip.
        XCTAssertEqual(post.photoURLs, ["night.jpg", "orphan.jpg", "no-column.jpg"])
    }

    func testStopWithoutIdGetsNoStopPhotos() throws {
        // A stop row with a null id must not claim photos whose stop_id is also null.
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":5,"created_at":"x",
         "stops":[{"id":null,"name":"A","category":"Drinks","highlight":false,"sort_order":0}],
         "night_photos":[{"url":"night.jpg","stop_id":null}]}
        """)
        let post = night.toFeedPost()
        XCTAssertEqual(post.stops.first?.photoURLs, [])
        XCTAssertEqual(post.photoURLs, ["night.jpg"])
    }

    func testTaggedFriendsAreDedupedAndHiddenProfilesDropped() throws {
        let friend = "33333333-3333-4333-8333-333333333333"
        let hidden = "44444444-4444-4444-8444-444444444444"
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":5,"created_at":"x","stops":[],
         "night_tags":[
           {"tagged_user_id":"\(friend)","tagged":{"username":"maya","avatar_url":"m.jpg"}},
           {"tagged_user_id":"\(friend)","tagged":{"username":"maya","avatar_url":"m.jpg"}},
           {"tagged_user_id":"\(hidden)","tagged":null},
           {"tagged_user_id":null,"tagged":{"username":"ghost","avatar_url":null}}
         ]}
        """)
        let tagged = night.toFeedPost().tagged
        XCTAssertEqual(tagged.map { $0.id }, [friend])
        XCTAssertEqual(tagged.first?.username, "maya")
        XCTAssertEqual(tagged.first?.avatarURL, "m.jpg")
    }

    func testOwnerFieldsAndCountsStartEmpty() throws {
        var night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"Tacos","person":"Devin","date":"2026-12-05",
         "score":8.6,"created_at":"x","stops":[]}
        """)
        night.users = SBProfileSlim(username: "priya", avatarUrl: "p.jpg")
        let post = night.toFeedPost()
        XCTAssertEqual(post.id, nightId)
        XCTAssertEqual(post.nightId, nightId)
        XCTAssertEqual(post.ownerId, ownerId)
        XCTAssertEqual(post.who, "priya")
        XCTAssertEqual(post.initials, "P")
        XCTAssertEqual(post.avatarURL, "p.jpg")
        XCTAssertEqual(post.title, "Tacos")
        XCTAssertEqual(post.person, "Devin")
        XCTAssertEqual(post.score, 8.6)
        XCTAssertEqual(post.likes, 0)
        XCTAssertFalse(post.likedByMe)
        XCTAssertEqual(post.comments, 0)
        XCTAssertTrue(post.reactions.isEmpty)
        XCTAssertFalse(post.isThrowback)
        XCTAssertTrue(post.isServerNight)
    }

    func testMissingProfileReadsAsSomeone() throws {
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":null,"created_at":"x","stops":null}
        """)
        let post = night.toFeedPost()
        XCTAssertEqual(post.who, "someone")
        XCTAssertEqual(post.initials, "S")
        XCTAssertEqual(post.score, 0)
        XCTAssertTrue(post.stops.isEmpty)
    }

    func testRankContextBands() throws {
        func context(_ score: Double?) throws -> String {
            let scoreJSON = score.map { "\($0)" } ?? "null"
            return try decodeNight("""
            {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"d",
             "score":\(scoreJSON),"created_at":"x","stops":[]}
            """).toFeedPost().rankContext
        }
        XCTAssertEqual(try context(9.0), "a standout night")
        XCTAssertEqual(try context(8.99), "a great night")
        XCTAssertEqual(try context(7.0), "a great night")
        XCTAssertEqual(try context(6.99), "a solid night")
        XCTAssertEqual(try context(5.0), "a solid night")
        XCTAssertEqual(try context(4.99), "a rough one")
        XCTAssertEqual(try context(nil), "a rough one")
    }

    // MARK: FeedPost

    func testDateLineJoinsDateAndAgeAndSkipsBlanks() {
        var post = FeedPost(id: nightId, who: "w", initials: "W", when: "2h", title: "t", person: "p",
                            score: 0, stops: [], rankContext: "", streak: nil, reactions: [:],
                            comments: 0, isThrowback: false)
        post.dateLabel = "Dec 5"
        XCTAssertEqual(post.dateLine, "Dec 5 · 2h")
        post.dateLabel = nil
        XCTAssertEqual(post.dateLine, "2h")
        post.dateLabel = ""
        XCTAssertEqual(post.dateLine, "2h")
    }

    func testSampleFeedNeverTalksToTheServer() {
        XCTAssertFalse(FEED.isEmpty)
        XCTAssertEqual(Set(FEED.map { $0.id }).count, FEED.count, "sample ids must be unique")
        for post in FEED {
            XCTAssertFalse(post.isServerNight, post.id)
            XCTAssertNil(post.nightId, post.id)
            XCTAssertNil(post.ownerId, post.id)
        }
    }

    func testServerNightNeedsBothAUUIDAndAnOwner() {
        var post = FEED[0]
        post.ownerId = ownerId
        XCTAssertFalse(post.isServerNight, "sample id with an owner is still not a server night")

        let real = FeedPost(id: nightId, who: "w", initials: "W", when: "", title: "t", person: "p",
                            score: 0, stops: [], rankContext: "", streak: nil, reactions: [:],
                            comments: 0, isThrowback: false)
        XCTAssertFalse(real.isServerNight, "no owner")
        var owned = real
        owned.ownerId = ownerId
        XCTAssertTrue(owned.isServerNight)
    }

    // MARK: Formatters

    func testShortTime() {
        XCTAssertEqual(shortTime(0), "12 AM")
        XCTAssertEqual(shortTime(12 * 60), "12 PM")
        XCTAssertEqual(shortTime(21 * 60), "9 PM")
        XCTAssertEqual(shortTime(21 * 60 + 5), "9:05 PM")
        XCTAssertEqual(shortTime(23 * 60 + 59), "11:59 PM")
        // Times stored past midnight wrap back round the clock.
        XCTAssertEqual(shortTime(25 * 60 + 30), "1:30 AM")
    }

    func testNightTimelineKeyPutsSmallHoursLast() {
        // 1:00 AM and 4:59 AM belong to the night before, so they sort after 11:00 PM.
        XCTAssertLessThan(nightTimelineKey(23 * 60), nightTimelineKey(60))
        XCTAssertLessThan(nightTimelineKey(23 * 60), nightTimelineKey(4 * 60 + 59))
        // From 5:00 AM on it's a new day and sorts before the evening.
        XCTAssertLessThan(nightTimelineKey(5 * 60), nightTimelineKey(21 * 60))
        XCTAssertEqual(nightTimelineKey(5 * 60), 5 * 60)
        XCTAssertEqual(nightTimelineKey(0), 24 * 60)
    }

    func testTimeAgoBuckets() {
        let iso = ISO8601DateFormatter()
        func ago(_ seconds: TimeInterval) -> String {
            timeAgo(iso.string(from: Date().addingTimeInterval(-seconds)))
        }
        // Each value sits well inside its bucket so a slow run can't cross a boundary.
        XCTAssertEqual(ago(10 * 60 + 30), "10m")
        XCTAssertEqual(ago(5), "1m", "under a minute still reads as 1m")
        XCTAssertEqual(ago(2.5 * 3600), "2h")
        XCTAssertEqual(ago(30 * 3600), "Yesterday")
        XCTAssertEqual(ago(3.5 * 86400), "3d")
    }

    func testTimeAgoReadsFractionalSecondsAndRejectsJunk() {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = fractional.string(from: Date().addingTimeInterval(-2.5 * 3600))
        XCTAssertTrue(stamp.contains("."), "fixture should carry fractional seconds")
        XCTAssertEqual(timeAgo(stamp), "2h")
        XCTAssertEqual(timeAgo(""), "")
        XCTAssertEqual(timeAgo("yesterday"), "")
    }

    func testFormatDateLabelLeavesNonISODatesAlone() {
        XCTAssertEqual(formatDateLabel("May 3"), "May 3")
        XCTAssertEqual(formatDateLabel("2026-12"), "2026-12")
        XCTAssertEqual(formatDateLabel(""), "")
        // An ISO day is reformatted (locale decides the exact text).
        XCTAssertNotEqual(formatDateLabel("2026-12-05"), "2026-12-05")
    }

    func testScoreTextAndCountLabel() {
        XCTAssertEqual(scoreText(nil), "—")
        XCTAssertEqual(scoreText(8.64), "8.6")
        XCTAssertEqual(scoreText(10), "10.0")
        XCTAssertEqual(countLabel(1, "night"), "1 night")
        XCTAssertEqual(countLabel(0, "night"), "0 nights")
        XCTAssertEqual(countLabel(3, "stop"), "3 stops")
    }
}
