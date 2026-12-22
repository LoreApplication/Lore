import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

// Guideline 1.2: blocking someone takes their comments off the thread right away, and a comment
// row offers Report and Block on a long press. All offline: requests go to `StubNetwork`.

private let me = "11111111-1111-4111-8111-111111111111"
private let dante = "22222222-2222-4222-8222-222222222222"
private let sam = "33333333-3333-4333-8333-333333333333"
private let nightId = "44444444-4444-4444-8444-444444444444"

final class CommentBlockHidingTests: XCTestCase {

    private func comment(_ id: String, by userId: String) -> SBNightComment {
        SBNightComment(id: id, nightId: nightId, userId: userId, body: "Bar Pisellino next?",
                       createdAt: "2026-12-10T21:00:00Z", username: nil)
    }

    func testBlockedAuthorsCommentsLeaveTheThreadInOrder() {
        let thread = [comment("c1", by: sam), comment("c2", by: dante), comment("c3", by: sam),
                      comment("c4", by: dante.uppercased())]
        let shown = commentsHidingBlocked(thread, blocked: [dante])
        XCTAssertEqual(shown.map(\.id), ["c1", "c3"], "ids compare case-insensitively")
    }

    func testNothingBlockedKeepsTheWholeThread() {
        let thread = [comment("c1", by: sam), comment("c2", by: dante)]
        XCTAssertEqual(commentsHidingBlocked(thread, blocked: []).map(\.id), ["c1", "c2"])
        XCTAssertEqual(commentsHidingBlocked(thread, blocked: [me]).map(\.id), ["c1", "c2"])
    }

    @MainActor
    func testLongPressMenuAttachesToARow() {
        // Your own comment (no target) and someone else's both build; the menu hides itself
        // on your own.
        _ = Text("Employees Only at 11").moderationContextMenu(nil)
        let target = ReportTarget.comment(id: "c1", authorId: dante, authorName: "dante")
        _ = Text("Employees Only at 11").moderationContextMenu(target) {}
        XCTAssertEqual(moderationMenuItems(canModerate: true), [.report, .block])
    }
}

/// `fetchComments` leaves out anyone blocked on this phone, for a block made a moment ago.
final class CommentFetchHidesBlockedTests: XCTestCase {
    private var session: TestSession?

    override func setUp() {
        session = TestSession.signedIn(me)
        let rows = """
        [{"id":"c3","night_id":"\(nightId)","user_id":"\(sam)","body":"WV Holiday Bar Crawl!","created_at":"2026-12-10T21:02:00Z"},
         {"id":"c2","night_id":"\(nightId)","user_id":"\(dante)","body":"hi","created_at":"2026-12-10T21:01:00Z"},
         {"id":"c1","night_id":"\(nightId)","user_id":"\(sam)","body":"first","created_at":"2026-12-10T21:00:00Z"}]
        """
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/night_comments" ? (200, rows) : (200, "[]")
        }
    }

    override func tearDown() {
        StubNetwork.stop()
        session?.end()
        session = nil
    }

    func testABlockedAuthorsCommentsAreNotReturned() async throws {
        UserDefaults.standard.set([dante.lowercased()], forKey: "sb.blocked")
        let comments = try await SupabaseAPI.shared.fetchComments(nightId: nightId)
        XCTAssertEqual(comments.map(\.id), ["c1", "c3"], "oldest first, without the blocked author")
    }

    func testWithNobodyBlockedEveryCommentComesBack() async throws {
        let comments = try await SupabaseAPI.shared.fetchComments(nightId: nightId)
        XCTAssertEqual(comments.map(\.id), ["c1", "c2", "c3"])
    }
}
