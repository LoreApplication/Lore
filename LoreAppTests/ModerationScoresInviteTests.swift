import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

// BB-13, BB-14, BB-15 and BB-21. Every request goes to `StubNetwork`: nothing reaches the
// network or a live Supabase.

private let me = "11111111-1111-4111-8111-111111111111"
private let riley = "55555555-5555-4555-8555-555555555555"
private let commentId = "66666666-6666-4666-8666-666666666666"
private let nightId = "77777777-7777-4777-8777-777777777777"

/// Signs a fake user in through UserDefaults and puts everything back afterwards.
private final class FakeSession {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]

    func start() {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(me, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
    }

    func restore() {
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }
}

/// The parts of the server these tests talk to, after `FriendSearchBlockTests`' `BlockServer`.
/// The stub calls `handle` off the main thread.
private final class ModerationServer: @unchecked Sendable {
    private let lock = NSLock()
    private var _profileBody = "[]"
    private var _blockedRows: [String] = []
    private var _blocksStatus = 200
    private var _reports: [[String: Any]] = []
    private var _blockPosts: [[String: Any]] = []

    var profileBody: String { get { lock.withLock { _profileBody } } set { lock.withLock { _profileBody = newValue } } }
    var blocksStatus: Int { get { lock.withLock { _blocksStatus } } set { lock.withLock { _blocksStatus = newValue } } }
    var reports: [[String: Any]] { lock.withLock { _reports } }
    var blockPosts: [[String: Any]] { lock.withLock { _blockPosts } }

    func handle(_ rq: URLRequest) -> (Int, String) {
        let body = Self.body(of: rq)
        return lock.withLock {
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("POST", "/rest/v1/reports"):
                _reports.append(body ?? [:])
                return (201, "")
            case ("POST", "/rest/v1/blocks"):
                _blockPosts.append(body ?? [:])
                if let id = body?["blocked_id"] as? String { _blockedRows.append(id) }
                return (201, "")
            case (_, "/rest/v1/blocks"):
                guard _blocksStatus < 300 else { return (_blocksStatus, #"{"message":"down"}"#) }
                let rows = _blockedRows.map { #"{"blocked_id":"\#($0)"}"# }.joined(separator: ",")
                return (200, "[\(rows)]")
            case (_, "/rest/v1/rpc/friend_profile"):
                return (200, _profileBody)
            default:
                return (200, "[]")
            }
        }
    }

    /// A URLProtocol usually sees the body as a stream, not `httpBody`.
    private static func body(of rq: URLRequest) -> [String: Any]? {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            var out = Data()
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                out.append(buf, count: n)
            }
            data = out
        }
        guard let d = data else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
}

// MARK: - BB-13: report or block from a comment

/// Comments had only your own delete ✕: nobody could report a comment or block its author.
final class CommentModerationTests: XCTestCase {

    private func comment(by userId: String, name: String? = "riley") -> SBNightComment {
        SBNightComment(id: commentId, nightId: nightId, userId: userId, body: "hi",
                       createdAt: "2026-12-10T21:00:00Z", username: name)
    }

    func testSomeoneElsesCommentGetsACommentTarget() throws {
        let target = try XCTUnwrap(commentModerationTarget(comment(by: riley), me: me))
        guard case let .comment(id, authorId, authorName) = target else {
            return XCTFail("expected a comment target, got \(target)")
        }
        XCTAssertEqual(id, commentId)
        XCTAssertEqual(authorId, riley)
        XCTAssertEqual(authorName, "riley")
        XCTAssertEqual(target.userId, riley, "Block blocks the comment's author")
        XCTAssertEqual(target.reportLabel, "Report comment")
        XCTAssertEqual(target.handle, "@riley")
    }

    func testYourOwnCommentHasNoTarget() {
        XCTAssertNil(commentModerationTarget(comment(by: me), me: me))
        XCTAssertNil(commentModerationTarget(comment(by: me.uppercased()), me: me), "ids compare case-insensitively")
    }

    func testNoTargetWhenSignedOut() {
        XCTAssertNil(commentModerationTarget(comment(by: riley), me: nil))
        XCTAssertNil(commentModerationTarget(comment(by: riley), me: ""))
    }

    /// XL review of #165: beside ⋯ and ✕ the text column was 246pt at accessibility XL, so
    /// "alexandra_montgomery" broke mid-word, and "Add a comment…" was cut off beside Send.
    /// At accessibility sizes the buttons go under the text and Send under the field.
    func testControlsStackUnderTheTextAtAccessibilitySizes() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertTrue(commentsStackControls(at: size), "\(size)")
        }
        for size in [DynamicTypeSize.large, .xLarge, .xxxLarge] {
            XCTAssertFalse(commentsStackControls(at: size), "\(size): standard sizes keep the row as it was")
        }
    }

    /// The field goes into the scroll at the same sizes `ScreenWithActions` scrolls its actions,
    /// so the row's buttons and Send stack exactly when the composer stops being pinned.
    func testStackingMatchesScreenWithActions() {
        for size in DynamicTypeSize.allCases {
            XCTAssertEqual(commentsStackControls(at: size),
                           ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: size), "\(size)")
        }
    }

    /// XL review of #165: "alexandra_montgomery · 1h" wrapped and broke mid-word. The byline is
    /// one line at every size now: as tall with a long name as with a short one, in a column
    /// narrower than the name.
    @MainActor
    func testBylineStaysOneLineWithALongName() {
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let short = XLLayoutProbe.fittingSize(CommentByline(name: "riley", when: "1h"), width: 200, size: size)
            let long = XLLayoutProbe.fittingSize(CommentByline(name: "alexandra_montgomery_whitfield", when: "1h"),
                                                 width: 200, size: size)
            XCTAssertEqual(long.height, short.height, accuracy: 1, "\(size): the long name wrapped")
            XCTAssertLessThanOrEqual(long.width, 201, "\(size): the byline is wider than its column")
        }
    }

    @MainActor
    func testPlaceholderIsUnchanged() {
        XCTAssertEqual(NightCommentsView.placeholder, "Add a comment…")
    }

    func testAnUnreadableAuthorNameStillGetsATarget() throws {
        let target = try XCTUnwrap(commentModerationTarget(comment(by: riley, name: nil), me: me))
        XCTAssertEqual(target.handle, "this account")
    }
}

@MainActor
final class CommentReportRequestTests: XCTestCase {
    private let session = FakeSession()
    private var server = ModerationServer()

    override func setUp() async throws {
        session.start()
        server = ModerationServer()
        let s = server
        StubNetwork.start { rq in s.handle(rq) }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.restore()
    }

    func testReportingACommentPostsTheCommentAsTheTarget() async throws {
        let target = try XCTUnwrap(commentModerationTarget(
            SBNightComment(id: commentId, nightId: nightId, userId: riley, body: "hi",
                           createdAt: "2026-12-10T21:00:00Z", username: "riley"), me: me))
        XCTAssertTrue(target.isActionable, "the menu shows for this comment")

        try await SupabaseAPI.shared.submitReport(target, reason: .harassment, note: "  rude  ")

        XCTAssertEqual(server.reports.count, 1)
        let body = try XCTUnwrap(server.reports.first)
        XCTAssertEqual(body["target_type"] as? String, "comment")
        XCTAssertEqual(body["target_comment_id"] as? String, commentId)
        XCTAssertEqual(body["reason"] as? String, "harassment")
        XCTAssertEqual(body["note"] as? String, "rude")
        XCTAssertNil(body["target_night_id"])
        XCTAssertNil(body["target_user_id"], "the server works out whose comment it is")
    }
}

// MARK: - BB-14: report or block from a profile page and from follow requests

/// A profile page offered only Follow and Done, and request rows had no menu at all.
@MainActor
final class ProfileModerationTests: XCTestCase {
    private let session = FakeSession()
    private var server = ModerationServer()

    override func setUp() async throws {
        session.start()
        server = ModerationServer()
        let s = server
        StubNetwork.start { rq in s.handle(rq) }
        await BlockList.shared.refresh()
    }

    override func tearDown() async throws {
        session.restore()
        // Publish the restored list (the stub fails the server check, so the saved list
        // stays), then take the stub down.
        server.blocksStatus = 500
        await BlockList.shared.refresh()
        StubNetwork.stop()
    }

    func testSomeoneElsesProfileOffersAUserTarget() throws {
        let m = FriendProfileModel(ref: FriendRef(id: riley, username: "riley"))
        XCTAssertFalse(m.isMe)
        let target = try XCTUnwrap(m.moderationTarget)
        guard case let .user(id, name) = target else { return XCTFail("expected a user target, got \(target)") }
        XCTAssertEqual(id, riley)
        XCTAssertEqual(name, "riley")
        XCTAssertTrue(target.isActionable)
    }

    func testYourOwnProfileOffersNoTarget() {
        let m = FriendProfileModel(ref: FriendRef(id: me, username: "tester"))
        XCTAssertTrue(m.isMe)
        XCTAssertNil(m.moderationTarget)
        XCTAssertNil(FriendProfileModel(ref: FriendRef(id: me.uppercased())).moderationTarget)
    }

    /// Blocking from the toolbar menu goes through `BlockList`; the page's `onReceive` hands
    /// the new list to `blockListChanged`, which switches it to the blocked state.
    func testBlockFromTheProfileMenuShowsTheBlockedState() async throws {
        server.profileBody = #"[{"id":"\#(riley)","username":"riley","i_follow":true}]"#
        let m = FriendProfileModel(ref: FriendRef(id: riley, username: "riley"))
        await m.load()
        XCTAssertFalse(m.blocked)
        XCTAssertEqual(m.state, .following)
        m.posts = [FeedPost(id: nightId, who: "riley", initials: "R", when: "", title: "Tacos",
                            person: "", score: 8, stops: [], rankContext: "", comments: 0)]

        let target = try XCTUnwrap(m.moderationTarget)
        try await BlockList.shared.block(target.userId)   // what the menu's Block does
        await m.blockListChanged(BlockList.shared.ids)    // what the page's onReceive does

        XCTAssertEqual(server.blockPosts.first?["blocked_id"] as? String, riley)
        XCTAssertTrue(BlockList.shared.contains(riley))
        XCTAssertTrue(m.blocked)
        XCTAssertTrue(m.posts.isEmpty)
        XCTAssertNil(m.profile)
        XCTAssertNil(m.moderationTarget, "a blocked page offers Unblock, not the menu")
    }

    func testRequestRowsTargetTheRequester() {
        let profile = SBProfile(id: riley, username: "riley", phone: nil, displayName: "Riley",
                                bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)
        let target = requestModerationTarget(FollowRequest(profile: profile, createdAt: ""))
        guard case let .user(id, name) = target else { return XCTFail("expected a user target, got \(target)") }
        XCTAssertEqual(id, riley)
        XCTAssertEqual(name, "riley")
        XCTAssertTrue(target.isActionable)
    }
}

// MARK: - BB-15: locked scores stay locked in Search and on a spot's page

/// Search's night cards and place rows, and a spot's best/average tiles and visit pills,
/// showed numbers before scores unlocked.
@MainActor
final class LockedScoreDisplayTests: XCTestCase {

    /// `nights` nights, each with one ranked dinner stop at the same place, cycling the buckets.
    private func model(nights: Int) -> AppModel {
        var db = emptyDatabase()
        let buckets: [Bucket] = [.loved, .fine, .meh]
        for i in 0..<nights {
            let evId = "e\(i)", stopId = "s\(i)"
            db.evenings[evId] = Evening(id: evId, title: "Night \(i)", person: "Maya",
                                        date: "2026-11-\(String(format: "%02d", i + 1))", stopIds: [stopId])
            db.items[stopId] = Venue(id: stopId, name: "Bar Pisellino", category: .dinner,
                                     eveningId: evId, bucket: buckets[i % 3])
            db.catRanks[.dinner, default: []].append(stopId)
            db.eveningRank.append(evId)
            db.eveningBucket[evId] = buckets[i % 3]
        }
        let m = AppModel()
        m.db = db
        return m
    }

    private func hasDigit(_ s: String) -> Bool { s.contains { $0.isNumber } }

    func testSearchNightCardsShowNoNumberWhileLocked() throws {
        let m = model(nights: 3)
        XCTAssertFalse(m.nightScoresVisible)
        for ev in m.db.evenings.values {
            let pill = SearchView.nightPill(ev, model: m)
            XCTAssertNotNil(pill.score, "there is a score that would have shown")
            XCTAssertFalse(pill.showScore)
            let content = ScorePillContent.night(score: pill.score, bucket: pill.bucket,
                                                 scoresVisible: pill.showScore)
            XCTAssertTrue(content.hidden)
            XCTAssertFalse(hasDigit(content.text), content.text)
            XCTAssertEqual(content.text, band(for: m.db.eveningBucket[ev.id]!).label)
        }
    }

    func testSearchPlaceRowsShowNoNumberWhileLocked() throws {
        let m = model(nights: 3)
        XCTAssertFalse(m.stopScoresVisible)
        for v in m.db.items.values {
            let pill = SearchView.spotPill(v, model: m)
            XCTAssertNotNil(pill.score)
            XCTAssertFalse(pill.showScore)
            let content = ScorePillContent.stop(score: pill.score, bucket: v.bucket, scoresVisible: pill.showScore)
            XCTAssertFalse(hasDigit(content.text), content.text)
            XCTAssertEqual(content.text, band(for: v.bucket!).label)
        }
    }

    func testSearchShowsNumbersOnceUnlocked() throws {
        let m = model(nights: RankingConfig.standard.minRankedBeforeScores)
        XCTAssertTrue(m.nightScoresVisible)
        XCTAssertTrue(m.stopScoresVisible)
        let ev = try XCTUnwrap(m.db.evenings["e0"])
        let night = SearchView.nightPill(ev, model: m)
        XCTAssertTrue(hasDigit(ScorePillContent.night(score: night.score, bucket: night.bucket,
                                                      scoresVisible: night.showScore).text))
        let v = try XCTUnwrap(m.db.items["s0"])
        let spot = SearchView.spotPill(v, model: m)
        XCTAssertTrue(hasDigit(ScorePillContent.stop(score: spot.score, bucket: v.bucket,
                                                     scoresVisible: spot.showScore).text))
    }

    /// The night you open from Nights showed its number (and shared it) before scores unlocked.
    func testNightRecapShowsAndSharesNoNumberWhileLocked() {
        let locked = model(nights: 3)
        for ev in locked.db.evenings.values {
            let content = NightRecapView.pill(ev.id, model: locked)
            XCTAssertFalse(hasDigit(content.text), content.text)
            XCTAssertEqual(content.text, band(for: locked.db.eveningBucket[ev.id]!).label)
            XCTAssertNil(NightRecapView.shareScore(ev.id, model: locked))
        }
        let unlocked = model(nights: RankingConfig.standard.minRankedBeforeScores)
        XCTAssertTrue(hasDigit(NightRecapView.pill("e0", model: unlocked).text))
        XCTAssertNotNil(NightRecapView.shareScore("e0", model: unlocked))
    }

    func testSpotTilesShowOnlyTheVisitCountWhileLocked() {
        let tiles = SpotDetailView.statTiles(visits: 3, best: 9.1, average: 7.4, scoresVisible: false)
        XCTAssertEqual(tiles, [SpotDetailView.StatTile(value: "3", label: "visits")])
        XCTAssertFalse(tiles.contains { $0.label == "best" || $0.label == "average" })
    }

    func testSpotTilesShowBestAndAverageOnceUnlocked() {
        XCTAssertEqual(SpotDetailView.statTiles(visits: 3, best: 9.1, average: 7.4, scoresVisible: true), [
            SpotDetailView.StatTile(value: "3", label: "visits"),
            SpotDetailView.StatTile(value: "9.1", label: "best"),
            SpotDetailView.StatTile(value: "7.4", label: "average"),
        ])
        // One visit: no average, as before.
        XCTAssertEqual(SpotDetailView.statTiles(visits: 1, best: 9.1, average: 9.1, scoresVisible: true).map(\.label),
                       ["visit", "best"])
    }

    func testSpotVisitPillsShowNoNumberWhileLocked() {
        let m = model(nights: 3)
        XCTAssertFalse(m.stopScoresVisible)
        for v in m.db.items.values {
            let content = SpotDetailView.visitPill(v, model: m)
            XCTAssertNotNil(content.score)
            XCTAssertTrue(content.hidden)
            XCTAssertFalse(hasDigit(content.text), content.text)
            XCTAssertEqual(content.text, band(for: v.bucket!).label)
        }
    }

    func testScorePillTextIsTheNumberOnlyWhenNotHidden() {
        let loved = band(for: .loved)
        XCTAssertEqual(ScorePill.text(score: 8.44, band: loved, hidden: false), "8.4")
        XCTAssertEqual(ScorePill.text(score: 8.44, band: loved, hidden: true), "Loved it")
        XCTAssertEqual(ScorePill.text(score: nil, band: loved, hidden: true), "—")
        XCTAssertEqual(ScorePill.text(score: nil, band: loved, hidden: false), "—")
    }
}

// MARK: - BB-21: unfollowing a private account asks first, everywhere

final class UnfollowConfirmTests: XCTestCase {

    func testPrivateAccountYouFollowNeedsConfirm() {
        XCTAssertTrue(unfollowNeedsConfirm(state: .following, isPrivate: true))
    }

    func testPublicAccountUnfollowsInOneTap() {
        XCTAssertFalse(unfollowNeedsConfirm(state: .following, isPrivate: false))
    }

    /// Search rows and suggestions don't carry privacy; when it can't be checked, ask.
    func testUnknownPrivacyAsks() {
        XCTAssertTrue(unfollowNeedsConfirm(state: .following, isPrivate: nil))
    }

    func testOnlyAnUnfollowAsks() {
        for isPrivate in [true, false, nil] as [Bool?] {
            XCTAssertFalse(unfollowNeedsConfirm(state: .none, isPrivate: isPrivate))
            XCTAssertFalse(unfollowNeedsConfirm(state: .requested, isPrivate: isPrivate))
        }
    }

    func testMessageMatchesTheProfilePagesWording() {
        XCTAssertEqual(unfollowConfirmMessage(isPrivate: true),
                       "Their account is private, so you'd have to ask to follow them again.")
        XCTAssertFalse(unfollowConfirmMessage(isPrivate: nil).hasPrefix("Their account is private"),
                       "doesn't claim privacy it couldn't check")
    }

    func testFollowFailureMessageIsOnePlainSentence() {
        XCTAssertEqual(followFailureMessage(URLError(.notConnectedToInternet)), "No connection. Try again.")
        XCTAssertEqual(followFailureMessage(SupabaseAPI.Err.api("That account is no longer there.")),
                       "That account is no longer there.")
    }
}
