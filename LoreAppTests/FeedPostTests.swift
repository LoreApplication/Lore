import XCTest
import LoreCore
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

    /// Noon on a day in the phone's time zone, which is the one the year is read in.
    private func noon(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    func testShareDateHasTheYearButTheFeedDateDoesNot() throws {
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"P","date":"2026-12-05",
         "score":8.0,"created_at":"not a date","stops":[]}
        """)
        let post = night.toFeedPost(now: try noon(2026, 12, 13))
        XCTAssertEqual(post.shareDateLabel, formatShareCardDate("2026-12-05"))
        XCTAssertTrue(post.shareDateLabel?.hasSuffix("2026") ?? false)
        XCTAssertFalse(post.dateLabel?.contains("2026") ?? true)
    }

    /// A past night added today sits next to last night's, so it says which year it was.
    func testANightFromAnotherYearSaysSoInTheFeed() throws {
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"Rooftop birthday","person":"Sam","date":"2025-02-14",
         "score":8.0,"created_at":"not a date","stops":[]}
        """)
        XCTAssertEqual(night.toFeedPost(now: try noon(2026, 12, 13)).dateLabel, formatShareCardDate("2025-02-14"))
        XCTAssertEqual(night.toFeedPost(now: try noon(2025, 12, 13)).dateLabel, formatDateLabel("2025-02-14"))
    }

    // MARK: A run of past nights

    /// The pager the feed uses, with real rows: one person's 20 past nights never run more than two
    /// in a row while there are other people's to show, and none are lost.
    func testAFeedFullOfOnePersonsPastNightsIsSpreadOut() async throws {
        func row(_ n: Int, by owner: String) throws -> SBNight {
            let id = String(format: "00000000-0000-4000-8000-%012d", n)
            return try decodeNight("""
            {"id":"\(id)","user_id":"\(owner)","title":"Friday dinner","person":"","date":"2026-03-06",
             "score":8.0,"created_at":"x","stops":[]}
            """)
        }
        let maya = "A1B2C3D4-E5F6-4789-8ABC-DEF012345678", sam = "b1b2c3d4-e5f6-4789-8abc-def012345678"
        // Newest saved first: Maya's 20 past nights, then 20 of Sam's. The ids' case varies, as it
        // can between rows.
        let rows = try (0..<20).map { try row($0, by: $0.isMultiple(of: 2) ? maya : maya.lowercased()) }
            + (20..<40).map { try row($0, by: sam) }
        var pager = FeedView.newPager()
        var shown: [SBNight] = []
        while pager.hasMore {
            shown += try await pager.load { Array(rows.dropFirst($0).prefix(SupabaseAPI.feedPageSize)) }
        }
        XCTAssertEqual(Set(shown.map(\.id)), Set(rows.map(\.id)))
        XCTAssertEqual(shown.count, rows.count)
        var run = 0, longest = 0, last = ""
        for owner in shown.map({ $0.userId.lowercased() }) {
            run = owner == last ? run + 1 : 1
            // Sam's are last, with nobody's left to put between them.
            if owner == maya.lowercased() { longest = max(longest, run) }
            last = owner
        }
        XCTAssertEqual(longest, feedMaxRun)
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
        night.users = SBProfileSlim(username: "niabrooks", avatarUrl: "n.jpg")
        let post = night.toFeedPost()
        XCTAssertEqual(post.id, nightId)
        XCTAssertEqual(post.nightId, nightId)
        XCTAssertEqual(post.ownerId, ownerId)
        XCTAssertEqual(post.who, "niabrooks")
        XCTAssertEqual(post.initials, "N")
        XCTAssertEqual(post.avatarURL, "n.jpg")
        XCTAssertEqual(post.title, "Tacos")
        XCTAssertEqual(post.person, "Devin")
        XCTAssertEqual(post.score, 8.6)
        XCTAssertEqual(post.likes, 0)
        XCTAssertFalse(post.likedByMe)
        XCTAssertEqual(post.comments, 0)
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

    private func plainPost(id: String, when: String = "") -> FeedPost {
        FeedPost(id: id, who: "w", initials: "W", when: when, title: "t", person: "p",
                 score: 0, stops: [], rankContext: "", comments: 0)
    }

    func testDateLineJoinsDateAndAgeAndSkipsBlanks() {
        var post = plainPost(id: nightId, when: "2h")
        post.dateLabel = "Dec 5"
        XCTAssertEqual(post.dateLine, "Dec 5 · 2h")
        post.dateLabel = nil
        XCTAssertEqual(post.dateLine, "2h")
        post.dateLabel = ""
        XCTAssertEqual(post.dateLine, "2h")
    }

    func testServerNightNeedsBothAUUIDAndAnOwner() {
        var local = plainPost(id: "id1001")
        local.ownerId = ownerId
        XCTAssertFalse(local.isServerNight, "a non-uuid id with an owner is still not a server night")

        let real = plainPost(id: nightId)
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

    // nightTimelineKey and formatDateLabel are in LoreCore; their feed tests are in
    // Packages/LoreCore/Tests/LoreCoreTests/FeedPostFormatterTests.swift.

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

    // MARK: A fresh page

    private func card(_ id: String, comments: Int = 0, reaction: ReactionKind? = nil) -> FeedPost {
        var post = FeedPost(id: id, who: "sam", initials: "S", when: "2h", title: "Out", person: "", score: 8, stops: [],
                            rankContext: "", comments: comments)
        post.myReaction = reaction
        return post
    }

    /// The first page waits a moment for its stars: one given on a saved card meanwhile was lost.
    func testAStarGivenWhileAFreshPageWaitsStays() {
        let before = [card("a"), card("b"), card("c")]
        let now = [card("a", reaction: .planet), card("b"), card("c", comments: 1)]
        // What the server said: `b` has a new comment, `d` is new.
        var page = [card("d"), card("a"), card("b", comments: 4), card("c")]
        let kept = page.keepSocialChanges(from: now, since: Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) }))
        XCTAssertEqual(kept, ["a", "c"])
        XCTAssertEqual(page.map(\.id), ["d", "a", "b", "c"])
        XCTAssertEqual(page[1].myReaction, .planet)
        XCTAssertEqual(page.map(\.comments), [0, 0, 4, 1])
    }

    // MARK: See their nights

    /// It stood on the first feed after a request, an unfollow or a block too, with nobody's nights to see.
    func testSeeTheirNightsIsForSomeoneYouFollowNow() {
        var follows = NewFollows()
        follows.heard(.requested, of: "A")
        XCTAssertTrue(follows.isEmpty, "a private account hasn't said yes yet")
        follows.heard(.following, of: "A")
        XCTAssertFalse(follows.isEmpty)
        follows.heard(.none, of: "a")
        XCTAssertTrue(follows.isEmpty)
        follows.heard(.following, of: "B")
        follows.leaveOut(["b"])
        XCTAssertTrue(follows.isEmpty, "blocked")
        var waiting = NewFollows()
        waiting.heard(.following, of: "C")
        follows.putBack(waiting)
        XCTAssertFalse(follows.isEmpty, "the load failed, so they're still to come")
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

    func testScoreTextAndCountLabel() {
        XCTAssertEqual(scoreText(nil), "—")
        XCTAssertEqual(scoreText(8.64), "8.6")
        XCTAssertEqual(scoreText(10), "10.0")
        XCTAssertEqual(countLabel(1, "night"), "1 night")
        XCTAssertEqual(countLabel(0, "night"), "0 nights")
        XCTAssertEqual(countLabel(3, "stop"), "3 stops")
    }
}
