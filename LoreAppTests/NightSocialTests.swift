import XCTest
@testable import LoreApp

/// Likes and comments: which ids may be sent to the server, how the
/// `night_social_summary` RPC and comment rows decode, and the comment clamp.
final class NightSocialTests: XCTestCase {

    // MARK: UUID guards

    func testOnlyUUIDsAreServerNightIds() {
        XCTAssertTrue(SupabaseAPI.isServerNightId("5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"))
        XCTAssertTrue(SupabaseAPI.isServerNightId("5F0E8C2A-3B1D-4C8E-9F7A-2D6B1E4C9A01"))
        // Sample posts, seed nights, old IDGen ids, and junk never reach the endpoints.
        for id in ["f1", "e1", "id1001", "", "example", "5f0e8c2a-3b1d-4c8e-9f7a",
                   " 5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01", "5f0e8c2a3b1d4c8e9f7a2d6b1e4c9a01"] {
            XCTAssertFalse(SupabaseAPI.isServerNightId(id), "\(id.debugDescription) is not a server id")
        }
    }

    func testAllUUIDGuardsAgree() {
        for id in ["5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01", "f1", "id1001", ""] {
            XCTAssertEqual(SupabaseAPI.isServerNightId(id), SupabaseAPI.isUUID(id), id)
            XCTAssertEqual(SupabaseAPI.isServerNightId(id), isServerUUID(id), id)
        }
    }

    /// New nights get `IDGen` ids, so those must be postable to uuid columns.
    func testNewLocalIdsAreServerIds() {
        let ids = (0..<50).map { _ in IDGen.next() }
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in ids {
            XCTAssertTrue(SupabaseAPI.isServerNightId(id), id)
            XCTAssertEqual(id, id.lowercased(), "ids are compared lowercased against the server")
        }
    }

    // MARK: night_social_summary

    func testSummaryRowsDecode() throws {
        let json = """
        [{"night_id":"5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01","like_count":3,"comment_count":12,"liked_by_me":true},
         {"night_id":"22222222-2222-4222-8222-222222222222","like_count":0,"comment_count":0,"liked_by_me":false}]
        """
        let rows = try JSONDecoder().decode([SBNightSocial].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].nightId, "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01")
        XCTAssertEqual(rows[0].likeCount, 3)
        XCTAssertEqual(rows[0].commentCount, 12)
        XCTAssertTrue(rows[0].likedByMe)
        XCTAssertEqual(rows[1].likeCount, 0)
        XCTAssertFalse(rows[1].likedByMe)
    }

    func testEmptySummaryDecodes() throws {
        let rows = try JSONDecoder().decode([SBNightSocial].self, from: Data("[]".utf8))
        XCTAssertTrue(rows.isEmpty)
    }

    /// A row missing a column (an older RPC) is a decode error, which the feed
    /// treats as "leave the counts as they are", rather than zeros.
    func testSummaryMissingAColumnFailsToDecode() {
        let json = #"[{"night_id":"5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01","like_count":3,"comment_count":1}]"#
        XCTAssertThrowsError(try JSONDecoder().decode([SBNightSocial].self, from: Data(json.utf8)))
    }

    // MARK: Comments

    func testCommentRowDecodesWithoutAUsername() throws {
        let json = """
        [{"id":"c1","night_id":"n1","user_id":"u1","body":"Great night","created_at":"2026-12-08T01:02:03.456Z"}]
        """
        let comments = try JSONDecoder().decode([SBNightComment].self, from: Data(json.utf8))
        XCTAssertEqual(comments.count, 1)
        XCTAssertEqual(comments[0].id, "c1")
        XCTAssertEqual(comments[0].nightId, "n1")
        XCTAssertEqual(comments[0].userId, "u1")
        XCTAssertEqual(comments[0].body, "Great night")
        XCTAssertEqual(comments[0].createdAt, "2026-12-08T01:02:03.456Z")
        XCTAssertNil(comments[0].username, "filled in after the fetch, never decoded")
    }

    func testCommentLimitsMatchTheDatabase() {
        // night_comments_body_check: char_length(body) <= 500.
        XCTAssertEqual(SupabaseAPI.commentMaxLength, 500)
        XCTAssertGreaterThan(SupabaseAPI.commentPageSize, 0)
    }

    func testClampTrimsWhitespace() {
        XCTAssertEqual(SupabaseAPI.clampedComment("  hi there \n\n"), "hi there")
        XCTAssertEqual(SupabaseAPI.clampedComment(" \n\t "), "")
        XCTAssertEqual(SupabaseAPI.clampedComment("line one\nline two"), "line one\nline two")
    }

    func testClampKeepsExactlyTheLimit() {
        let atLimit = String(repeating: "a", count: SupabaseAPI.commentMaxLength)
        XCTAssertEqual(SupabaseAPI.clampedComment(atLimit), atLimit)
        let over = atLimit + "bcd"
        XCTAssertEqual(SupabaseAPI.clampedComment(over), atLimit)
    }

    /// Postgres counts code points, which is what `unicodeScalars` counts. A
    /// skin-toned thumbs-up is one Character but two scalars.
    func testClampCountsUnicodeScalars() {
        let thumbs = "👍🏽"
        XCTAssertEqual(thumbs.count, 1)
        XCTAssertEqual(thumbs.unicodeScalars.count, 2)
        let text = String(repeating: thumbs, count: 300) // 600 scalars
        let clamped = SupabaseAPI.clampedComment(text)
        XCTAssertEqual(clamped.unicodeScalars.count, SupabaseAPI.commentMaxLength)
        XCTAssertEqual(clamped, String(repeating: thumbs, count: 250))
    }

    func testClampTrimsBeforeCounting() {
        // Leading spaces must not use up the allowance.
        let body = String(repeating: "x", count: SupabaseAPI.commentMaxLength)
        XCTAssertEqual(SupabaseAPI.clampedComment("     " + body + "     "), body)
    }
}
