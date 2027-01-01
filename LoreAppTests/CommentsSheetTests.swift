import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

private let me = "11111111-1111-4111-8111-111111111111"
private let sam = "33333333-3333-4333-8333-333333333333"
private let nightId = "44444444-4444-4444-8444-444444444444"

/// Comments as a conversation (`CommentsSheet`): what you send shows at once and is never lost. Offline:
/// requests go to `StubNetwork`.
@MainActor
final class CommentsSheetTests: XCTestCase {
    private var session: TestSession?
    private var folder: URL!

    override func setUp() async throws {
        session = TestSession.signedIn(me, username: "jo", also: ["lore.commentSendIds"])
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("comments-\(UUID().uuidString)")
        OfflineCopies.store = SavedCopies(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        OfflineCopies.store = nil
        try? FileManager.default.removeItem(at: folder)
        session?.end()
        session = nil
    }

    // MARK: A small server

    private static func row(_ id: String, _ user: String, _ body: String, at: String = "2026-12-10T21:00:00Z") -> String {
        #"{"id":"\#(id)","night_id":"\#(nightId)","user_id":"\#(user)","body":"\#(body)","created_at":"\#(at)"}"#
    }

    private static let first = row("c1", sam, "Dante next time?")
    private static let saved = row("c2", me, "Smalls after", at: "2026-12-10T21:10:00Z")

    /// The thread, and what a post answers.
    private func serve(thread: String, post: (Int, String)) {
        StubNetwork.start { rq in
            switch (rq.url?.path, rq.httpMethod) {
            case ("/rest/v1/night_comments", "POST"): return post
            case ("/rest/v1/night_comments", _): return (200, "[\(thread)]")
            case ("/rest/v1/public_profiles", _):
                return (200, #"[{"id":"\#(sam)","username":"sam","avatar_url":"https://example.test/sam.jpg"}]"#)
            default: return (200, "[]")
            }
        }
    }

    private func wait(_ what: String, _ done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what)
    }

    private func opened(_ count: Binding<Int> = .constant(0)) async -> CommentsModel {
        let model = CommentsModel(nightId: nightId, me: me)
        model.count = count
        await model.load()
        return model
    }

    // MARK: Sending

    func testACommentShowsAtOnceAndKeepsItsPlaceWhenItLands() async throws {
        serve(thread: Self.first, post: (201, "[\(Self.saved)]"))
        var count = 1
        let model = await opened(Binding(get: { count }, set: { count = $0 }))
        XCTAssertTrue(model.send("  Smalls after "))
        let id = try XCTUnwrap(model.unsent.first?.id)
        XCTAssertEqual(model.entries.map(\.id), ["c1", id], "there before the server has it")
        XCTAssertEqual(model.sending, id)
        XCTAssertFalse(model.send("another"), "one at a time")
        await wait("it lands") { model.sending == nil }
        XCTAssertEqual(model.entries.map(\.id), ["c1", id], "the same row, now posted")
        XCTAssertTrue(model.unsent.isEmpty)
        XCTAssertEqual(model.comments.map(\.id), ["c1", "c2"])
        XCTAssertEqual(count, 2)
        XCTAssertTrue(CommentsModel(nightId: nightId, me: me).unsent.isEmpty, "nothing left behind")
    }

    func testOneThatDidntSendStaysSurvivesClosingAndGoesOnTryAgain() async throws {
        serve(thread: Self.first, post: (503, "{}"))
        let model = await opened()
        XCTAssertTrue(model.send("Smalls after"))
        await wait("it gives up") { model.sending == nil }
        XCTAssertEqual(model.unsent.map(\.text), ["Smalls after"])
        XCTAssertTrue(model.didntSend)

        // Lore closed and opened again.
        serve(thread: Self.first, post: (201, "[\(Self.saved)]"))
        let again = await opened()
        XCTAssertEqual(again.unsent.map(\.text), ["Smalls after"])
        again.retry(try XCTUnwrap(again.unsent.first?.id))
        await wait("it lands") { again.sending == nil }
        XCTAssertEqual(again.comments.map(\.id), ["c1", "c2"])
        XCTAssertTrue(again.unsent.isEmpty)
    }

    /// The first try posted and only its reply was lost: Try again finds it and posts nothing.
    func testTryAgainNeverPostsTwice() async throws {
        serve(thread: Self.first, post: (503, "{}"))
        let model = await opened()
        XCTAssertTrue(model.send("Smalls after"))
        await wait("it gives up") { model.sending == nil }
        let id = try XCTUnwrap(model.unsent.first?.id)

        serve(thread: Self.saved + "," + Self.first, post: (500, "{}"))
        model.retry(id)
        await wait("it's found") { model.sending == nil }
        XCTAssertEqual(model.entries.map(\.id), ["c1", id])
        XCTAssertTrue(model.unsent.isEmpty)
        XCTAssertFalse(StubNetwork.requests.contains { $0.method == "POST" && $0.path == "/rest/v1/night_comments" })
    }

    func testSentWithTheThreadUnreadLoadsTheWholeThread() async {
        StubNetwork.start { _ in (503, "{}") }
        let model = await opened()
        XCTAssertTrue(model.loadFailed)
        serve(thread: Self.saved + "," + Self.first, post: (201, "[\(Self.saved)]"))
        XCTAssertTrue(model.send("Smalls after"))
        await wait("the thread comes too") { model.sending == nil && !model.loading && !model.loadFailed }
        XCTAssertEqual(model.comments.map(\.id), ["c1", "c2"])
    }

    func testACommentThatDidntSendCanBeTakenAway() async throws {
        serve(thread: Self.first, post: (503, "{}"))
        let model = await opened()
        XCTAssertTrue(model.send("Smalls after"))
        let id = try XCTUnwrap(model.unsent.first?.id)
        model.discard(id)
        XCTAssertEqual(model.unsent.count, 1, "not while it's on its way")
        await wait("it gives up") { model.sending == nil }
        model.discard(id)
        XCTAssertTrue(model.unsent.isEmpty)
        XCTAssertTrue(CommentsModel(nightId: nightId, me: me).unsent.isEmpty)
    }

    func testAnUnfinishedCommentIsThereWhenYouComeBack() async {
        serve(thread: Self.first, post: (201, "[]"))
        let model = await opened()
        model.draft = "Was that Bar Pis"
        model.keep()
        XCTAssertEqual(CommentsModel(nightId: nightId, me: me).draft, "Was that Bar Pis")
    }

    /// Closed with a comment on its way and opened again: the same thread, not one that says it didn't send.
    func testOpenedAgainWhileSendingIsTheSameThread() {
        let model = CommentsModel.of(nightId)
        XCTAssertTrue(CommentsModel.of(nightId.uppercased()) === model)
    }

    // MARK: Who and what

    func testAFaceComesWithTheNameInOneRequest() async {
        serve(thread: Self.saved + "," + Self.first, post: (201, "[]"))
        let model = await opened()
        XCTAssertEqual(model.comments.first?.username, "sam")
        XCTAssertEqual(model.comments.first?.avatarURL, "https://example.test/sam.jpg")
        XCTAssertEqual(model.comments.last?.username, "jo")
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/public_profiles" }.count, 1)
    }

    func testABlockTakesTheirCommentsAndTheCountDown() async {
        serve(thread: Self.saved + "," + Self.first, post: (201, "[]"))
        var count = 0
        let model = await opened(Binding(get: { count }, set: { count = $0 }))
        XCTAssertEqual(count, 2)
        model.hideBlocked([sam])
        XCTAssertEqual(model.comments.map(\.id), ["c2"])
        XCTAssertEqual(count, 1)
    }

    func testTheMenuIsWhatTheListAllowed() {
        XCTAssertEqual(CommentsSheet.acts(canModerate: true, canDelete: false), [.report, .block])
        XCTAssertEqual(CommentsSheet.acts(canModerate: true, canDelete: true), [.report, .block, .delete], "on your night")
        XCTAssertEqual(CommentsSheet.acts(canModerate: false, canDelete: true), [.delete], "your own")
    }

    // MARK: On screen

    private func sheet(_ comments: [SBNightComment], unsent: [UnsentComment] = [], sending: String? = nil) -> some View {
        let post = FeedPost(id: nightId, who: "Sam", initials: "S", when: "2h", dateLabel: "Dec 19", title: "WV Holiday Bar Crawl",
                            person: "", score: 9, stops: [], rankContext: "", comments: 2, ownerId: sam, nightId: nightId)
        return CommentsSheet(post: .constant(post), isPresented: .constant(true),
                             model: CommentsModel(fixed: comments, me: me, unsent: unsent, sending: sending))
    }

    private func comment(_ id: String, _ user: String, _ name: String, _ body: String) -> SBNightComment {
        SBNightComment(id: id, nightId: nightId, userId: user, body: body, createdAt: "2026-12-10T21:00:00Z", username: name)
    }

    func testReportAndBlockAreInPlainSightOnSomeoneElsesCommentOnly() throws {
        let thread = [comment("c1", sam, "sam", "Dante next time?"), comment("c2", me, "jo", "Smalls after")]
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(sheet(thread), size: size) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("More options for sam"), "\(size) \(labels)")
                XCTAssertFalse(labels.contains("More options for jo"), "\(size) \(labels)")
                XCTAssertTrue(labels.contains { $0.hasPrefix("sam: Dante next time?") }, "\(size) \(labels)")
                XCTAssertTrue(labels.contains { $0.hasPrefix("You: Smalls after") }, "\(size) \(labels)")
                XCTAssertTrue(labels.contains { $0.contains("their night") }, "\(size) \(labels)")
                XCTAssertTrue(labels.contains("Comments on WV Holiday Bar Crawl. Sam's night · Dec 19"), "\(size) \(labels)")
            }
        }
    }

    func testWhatDidntSendSaysSoAndWhatsSendingDoesnt() throws {
        let mine = UnsentComment(id: "u", text: "Smalls after")
        try ScreenElements.read(sheet([], unsent: [mine])) { elements in
            XCTAssertTrue(ScreenElements.labels(elements).contains(CommentThread.didntSend))
        }
        try ScreenElements.read(sheet([], unsent: [mine], sending: "u")) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertFalse(labels.contains(CommentThread.didntSend), "\(labels)")
            XCTAssertFalse(labels.contains(CommentThread.empty), "\(labels)")
        }
        try ScreenElements.read(sheet([])) { elements in
            XCTAssertTrue(ScreenElements.labels(elements).contains(CommentThread.empty))
        }
    }

    /// A long name and a full-length comment stay inside the phone at every text size.
    func testLongWordsFitTheWidth() {
        let row = CommentThread.rows([.init(id: "a", userId: sam, date: nil)], me: me, owner: sam)[0]
        for size in [DynamicTypeSize.large, .accessibility5] {
            let view = CommentBubbleRow(row: row, userId: sam, name: "alexandra_montgomery_whitfield", avatarURL: nil, when: "2h",
                                        words: String(repeating: "Employees Only ", count: 33), state: .posted,
                                        stacked: commentsStackControls(at: size), opensProfile: false, acts: [.report, .block]) { _ in }
            let fitted = XLLayoutProbe.fittingSize(view, width: 357, size: size)
            XCTAssertLessThanOrEqual(fitted.width, 358, "\(size)")
        }
    }
}
