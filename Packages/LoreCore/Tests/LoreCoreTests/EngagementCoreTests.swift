import XCTest
@testable import LoreCore

/// Decoding of the engagement core RPC rows (ranked_feed, suggested_follows,
/// who_was_there_suggestions) and the phone-side contact merge for suggested follows.
final class EngagementCoreTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

    // MARK: suggested_follows

    func testSuggestedFollowDecodesAllColumns() throws {
        let rows = try JSONDecoder().decode([SuggestedFollow].self, from: data("""
        [{"user_id":"u1","username":"kemi","display_name":"Kemi Adeyemi","avatar_url":"a.jpg",
          "tier":1,"reason":"You were out together 3×","mutual_count":4,"score":363.5}]
        """))
        XCTAssertEqual(rows, [SuggestedFollow(userId: "u1", username: "kemi", displayName: "Kemi Adeyemi",
                                              avatarUrl: "a.jpg", tier: 1, reason: "You were out together 3×",
                                              mutualCount: 4, score: 363.5)])
        XCTAssertEqual(rows[0].id, "u1")
    }

    func testSuggestedFollowNullsAndMissingOptionalColumns() throws {
        let row = try JSONDecoder().decode(SuggestedFollow.self, from: data("""
        {"user_id":"u2","username":"hana","display_name":null,"avatar_url":null,"tier":3,"reason":"14 mutual friends"}
        """))
        XCTAssertNil(row.displayName)
        XCTAssertNil(row.avatarUrl)
        XCTAssertEqual(row.mutualCount, 0)
        XCTAssertEqual(row.score, 0)
    }

    func testSuggestedFollowWithoutReasonFails() {
        XCTAssertThrowsError(try JSONDecoder().decode(SuggestedFollow.self, from: data("""
        {"user_id":"u2","username":"hana","tier":3}
        """)))
    }

    func testMutualFriendsText() {
        XCTAssertNil(mutualFriendsText(0))
        XCTAssertEqual(mutualFriendsText(1), "1 mutual friend")
        XCTAssertEqual(mutualFriendsText(14), "14 mutual friends")
    }

    // MARK: Contact merge (tier 4)

    private let server = [
        SuggestedFollow(userId: "A", username: "a", tier: 1, reason: "Tagged you on Halloween", score: 320),
        SuggestedFollow(userId: "B", username: "b", tier: 3, reason: "6 mutual friends", mutualCount: 6, score: 130),
    ]

    func testContactAlreadySuggestedKeepsItsPlaceAndIsMarked() {
        let merged = mergingContactMatches(server, contacts: [ContactMatch(userId: "b", username: "b")])
        XCTAssertEqual(merged.map(\.userId), ["A", "B"])
        XCTAssertEqual(merged[1].reason, "6 mutual friends · In your contacts")
        XCTAssertEqual(merged[1].tier, 3)
    }

    func testOtherContactsGoAtTheBottomByMutualCount() {
        let merged = mergingContactMatches(server, contacts: [
            ContactMatch(userId: "C", username: "c"),
            ContactMatch(userId: "D", username: "d", mutualCount: 2),
            ContactMatch(userId: "E", username: "e"),
        ])
        XCTAssertEqual(merged.map(\.userId), ["A", "B", "D", "C", "E"])
        XCTAssertEqual(merged[2].reason, "2 mutual friends · In your contacts")
        XCTAssertEqual(merged[3].reason, "In your contacts")
        XCTAssertEqual(merged[3].tier, 4)
    }

    func testExcludedAndDuplicateContactsNeverAppear() {
        let merged = mergingContactMatches(server, contacts: [
            ContactMatch(userId: "C", username: "c"),
            ContactMatch(userId: "c", username: "c"),
            ContactMatch(userId: "ME", username: "me"),
            ContactMatch(userId: "FOLLOWED", username: "f"),
        ], excluding: ["me", "followed", "a"])
        XCTAssertEqual(merged.map(\.userId), ["B", "C"])
    }

    func testMergeRespectsTheLimit() {
        let contacts = (0..<10).map { ContactMatch(userId: "c\($0)", username: "c\($0)") }
        XCTAssertEqual(mergingContactMatches(server, contacts: contacts, limit: 4).count, 4)
        XCTAssertEqual(mergingContactMatches(server, contacts: contacts, limit: 0), [])
    }

    // MARK: who_was_there_suggestions

    func testWhoWasThereSuggestionDecodes() throws {
        let rows = try JSONDecoder().decode([WhoWasThereSuggestion].self, from: data("""
        [{"user_id":"s","username":"sam","display_name":"Sam Okafor","avatar_url":null,"reason":"Out 6×","score":3182.4},
         {"user_id":"b","username":"ben","display_name":null,"avatar_url":null,"reason":"with Sam","score":2002}]
        """))
        XCTAssertEqual(rows.map(\.reason), ["Out 6×", "with Sam"])
        XCTAssertEqual(rows[0].displayName, "Sam Okafor")
        XCTAssertEqual(rows[1].score, 2002)
    }

    // MARK: ranked_feed

    func testRankedFeedScoreReadsOnlyIdAndFeedScore() throws {
        let rows = try JSONDecoder().decode([RankedFeedScore].self, from: data("""
        [{"id":"n1","user_id":"u","title":"Karaoke","score":9.2,"stops":[],"night_photos":[],"night_tags":[],"feed_score":0.5575},
         {"id":"n2","user_id":"u","title":"Jazz","score":null,"feed_score":0.0023}]
        """))
        XCTAssertEqual(rows, [RankedFeedScore(id: "n1", feedScore: 0.5575), RankedFeedScore(id: "n2", feedScore: 0.0023)])
    }

    func testRankedFeedScoreNeedsFeedScore() {
        XCTAssertThrowsError(try JSONDecoder().decode([RankedFeedScore].self, from: data(#"[{"id":"n1","score":9.2}]"#)))
    }
}
