import Combine
import XCTest
import LoreCore
@testable import LoreApp

/// The second half of "a bar with no signal": rankings and friend links that outlive the app being
/// closed, requests sent again that change nothing twice, and answers that come back late.
///
/// Servers are stand-ins and direct calls go to `StubNetwork`: nothing leaves the test.
@MainActor
final class OfflineResilienceFollowupTests: XCTestCase {

    /// Takes nights and rankings. Offline, every write fails the way a dropped connection does.
    private final class Server: EditNightServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _offline = false
        private var _existingCopy: String?
        private var _created: [String] = []
        private var _refreshed: [String] = []
        private var _orders: [[String]] = []

        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        /// Your copy of the friend's night, made on another phone.
        var existingCopy: String? {
            get { lock.withLock { _existingCopy } }
            set { lock.withLock { _existingCopy = newValue } }
        }
        var created: [String] { lock.withLock { _created } }
        /// Nights whose stops were brought up to date after a save sent again.
        var refreshed: [String] { lock.withLock { _refreshed } }
        /// Every night order saved.
        var orders: [[String]] { lock.withLock { _orders } }

        private func connect() throws {
            if offline { throw URLError(.notConnectedToInternet) }
        }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            try connect()
            if taggedFromNightId != nil, let existingCopy { throw AlreadyRankedCopyError(copyId: existingCopy) }
            lock.withLock { _created.append(id) }
            return []
        }
        func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws {
            try connect()
            lock.withLock { _refreshed.append(nightId) }
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws { try connect() }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { try connect() }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            try connect()
            lock.withLock { _orders.append(nights.sorted { $0.rankIndex < $1.rankIndex }.map(\.id)) }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { try connect() }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private var session: TestSession!
    private let me = "77777777-7777-4777-8777-7777777777e1"
    private let friend = "55555555-5555-4555-8555-5555555555e1"
    private let ferry = "11111111-1111-4111-8111-1111111111e1"
    private let rooftop = "22222222-2222-4222-8222-2222222222e1"
    private let new = "33333333-3333-4333-8333-3333333333e1"
    private let stop = "44444444-4444-4444-8444-4444444444e1"
    private let source = "66666666-6666-4666-8666-6666666666e1"
    private let otherCopy = "99999999-9999-4999-8999-9999999999e1"
    private let missingFunction = #"{"code":"PGRST202","message":"Could not find the function"}"#
    private let missingColumn = #"{"code":"PGRST204","message":"Could not find the column"}"#
    private var folder: URL!
    private var store: NightOutbox!

    override func setUp() async throws {
        session = .signedIn(me, also: ["lore.commentSendIds", "lore.rankedCopies"])
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineResilienceFollowupTests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for id in [ferry, rooftop, new] {
            _ = NightTagQueue.shared.take(nightId: id)
            _ = NightTagQueue.shared.takeLeft(nightId: id)
        }
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// The server's library: the ferry night above the rooftop one.
    private func library(person: String = "") -> MyLibrary {
        var db = emptyDatabase()
        db.evenings[ferry] = Evening(id: ferry, title: "Dante, then the ferry", person: person,
                                     date: "2026-12-01", stopIds: [])
        db.evenings[rooftop] = Evening(id: rooftop, title: "Rooftop till sunrise", person: "",
                                       date: "2026-11-20", stopIds: [])
        db.eveningRank = [ferry, rooftop]
        db.eveningBucket = [ferry: .fine, rooftop: .fine]
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    private func launch(_ server: Server, _ library: MyLibrary? = nil,
                        tags: (([PendingNightTag], String) async -> NightTagSendResult)? = nil) -> AppModel {
        let m = AppModel(outbox: store)
        m.editNightServer = server
        if let tags { m.sendKeptTags = tags }
        m.finishLoad(library ?? self.library(), editsAtStart: 0)
        return m
    }

    /// Logs a new night with one stop, ranked first. `from`: a friend's night it was ranked from.
    private func logNight(_ m: AppModel, from: String? = nil) {
        var db = m.db
        db.items[stop] = Venue(id: stop, name: "Dante", category: .drinks, eveningId: new,
                               bucket: .loved, timeMinutes: 20 * 60)
        db.catRanks[.drinks, default: []].insert(stop, at: 0)
        db.evenings[new] = Evening(id: new, title: "Offline night", person: "", date: "2026-12-09", stopIds: [stop])
        db.eveningRank.insert(new, at: 0)
        db.eveningBucket[new] = .loved
        m.commit(db, addedId: new, taggedFromNightId: from)
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    // MARK: Rankings

    /// The bug: a re-rank made offline was only remembered until the app was closed.
    func testARerankMadeOfflineSurvivesARelaunch() async {
        let server = Server()
        server.offline = true
        let first = launch(server)
        var ranked = first.db
        ranked.eveningRank = [rooftop, ferry]
        first.applyRerank(ranked)
        await waitUntil { first.syncMessage != nil }
        XCTAssertNotNil(store.ranks(for: me), "kept on disk")

        server.offline = false
        let second = launch(server)
        XCTAssertEqual(second.db.eveningRank, [rooftop, ferry], "over the order the server still has")
        await waitUntil { server.orders.last == [self.rooftop, self.ferry] }
        await waitUntil { self.store.ranks(for: self.me) == nil }
    }

    // MARK: A friend linked to a name

    /// The bug: with the connection gone after the name was saved, the friend's tag was never sent.
    func testAFriendLinkedOfflineIsTaggedAfterARelaunch() async {
        let server = Server()
        server.offline = true
        let first = launch(server, library(person: "Theo"))
        let theo = SBFriend(id: friend, username: "theol", displayName: "Theo Lam", avatarUrl: nil)
        let entries = nameOnlyEntries(evenings: Array(first.db.evenings.values), nightTags: first.db.nightTags)
        let plan = nameOnlyLinkPlans(for: .account(theo), entries: entries, nightTags: first.db.nightTags,
                                     excludingNight: nil)[0]
        let noSignal = "No connection. Try again."
        let writer = NameOnlyLinkWriter(person: { _, _ in nil }, tag: { _, _ in noSignal }, invite: { _, _, _ in nil },
                                        untag: { _, _ in nil }, uninvite: { _ in }, clearInvites: { _, _ in })
        let undo = first.linkNameOnly(plan, to: .account(theo), writer: writer)
        await undo.writes?.value
        XCTAssertEqual(store.night(ferry, ownerId: me)?.tags.map(\.taggedUserId), [friend])

        server.offline = false
        var tagged: [String] = []
        let second = launch(server, library(person: "Theo Lam"), tags: { tags, night in
            tagged += tags.map { "\(night)|\($0.taggedUserId)" }
            return NightTagSendResult()
        })
        await waitUntil { self.store.night(self.ferry, ownerId: self.me) == nil }
        XCTAssertEqual(tagged, ["\(ferry)|\(friend)"])
        XCTAssertTrue(server.created.isEmpty, "a saved night is never sent as a new one")
        XCTAssertNotNil(second.db.evenings[ferry])
    }

    // MARK: A new night sent again

    /// The bug: a night edited after its first try kept the stops that try had left on the server.
    func testANightSentAgainAfterARelaunchRefreshesItsStops() async {
        let server = Server()
        server.offline = true
        let first = launch(server)
        logNight(first)
        await waitUntil { first.syncMessage != nil }
        XCTAssertTrue(server.refreshed.isEmpty)

        server.offline = false
        let second = launch(server)
        await second.serverWritesDone()
        await waitUntil { self.store.nights(for: self.me).isEmpty }
        XCTAssertEqual(server.created, [new])
        XCTAssertEqual(server.refreshed, [new])
    }

    func testANewNightDoesNotRefreshItsStops() async {
        let server = Server()
        let m = launch(server)
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { server.created == [self.new] }
        XCTAssertTrue(server.refreshed.isEmpty, "nothing of it was there before")
    }

    // MARK: Rank it too

    func testASecondCopyOfAFriendsNightIsNotKept() async {
        let server = Server()
        server.existingCopy = otherCopy
        // Your nights load again afterwards; here that fails, so what is checked is what the drop left.
        StubNetwork.start { _ in (500, "") }
        let m = launch(server)
        // Every line the banner showed: the load that follows can put its own there.
        var lines: [String] = []
        let watching = m.$syncMessage.sink { if let line = $0 { lines.append(line) } }
        defer { watching.cancel() }
        logNight(m, from: source)
        await waitUntil { lines.contains { $0.contains("already ranked") } }
        XCTAssertNil(m.db.evenings[new])
        XCTAssertTrue(store.nights(for: me).isEmpty)
        XCTAssertEqual(RankedCopies.copy(of: source), otherCopy)
        XCTAssertTrue(server.created.isEmpty)
    }

    private func saveCopy() async throws {
        _ = try await SupabaseAPI.shared.syncNight(id: new, title: "Dante", person: "", date: "2026-12-09", score: 9,
                                                   bucket: .loved, rankIndex: 0, stops: [], taggedFromNightId: source)
    }

    func testRankItTooAsksTheServerAndStopsAtTheCopyYouHave() async {
        let reply = #"[{"night_id":"\#(otherCopy)","created":false}]"#
        StubNetwork.start { $0.url?.path == "/rest/v1/rpc/save_ranked_copy" ? (200, reply) : (200, "[]") }
        do {
            try await saveCopy()
            XCTFail("a second copy was saved")
        } catch let error as AlreadyRankedCopyError {
            XCTAssertEqual(error.copyId, otherCopy)
        } catch {
            XCTFail("\(error)")
        }
        let body = sent("POST", "/rest/v1/rpc/save_ranked_copy").first?.json as? [String: Any]
        XCTAssertEqual(body?["p_id"] as? String, new)
        XCTAssertEqual(body?["p_source"] as? String, source)
        XCTAssertTrue(sent("POST", "/rest/v1/nights").isEmpty)
    }

    func testRankItTooStillSavesBeforeTheMigration() async throws {
        let missing = missingFunction
        StubNetwork.start { $0.url?.path == "/rest/v1/rpc/save_ranked_copy" ? (404, missing) : (200, "[]") }
        try await saveCopy()
        let row = sent("POST", "/rest/v1/nights").first?.json as? [String: Any]
        XCTAssertEqual(row?["tagged_from_night_id"] as? String, source)
    }

    // MARK: Reactions

    /// The bug: the old reaction was deleted first, so a connection that dropped left neither.
    func testChangingAReactionIsOneRequest() async throws {
        let saved = try await SupabaseAPI.shared.setReaction(nightId: ferry, .planet)
        XCTAssertEqual(saved, .planet)
        let body = sent("POST", "/rest/v1/rpc/set_reaction").first?.json as? [String: Any]
        XCTAssertEqual(body?["p_night_id"] as? String, ferry)
        XCTAssertEqual(body?["p_kind"] as? String, "planet")
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/night_likes" }.isEmpty)
    }

    func testAReactionStillSavesBeforeTheMigration() async throws {
        let missing = missingFunction
        StubNetwork.start { $0.url?.path == "/rest/v1/rpc/set_reaction" ? (404, missing) : (200, "[]") }
        try await SupabaseAPI.shared.setReaction(nightId: ferry, .planet)
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/night_likes" }.map(\.method), ["DELETE", "POST"])
    }

    /// A server without 20261229170000_star_reactions.sql refuses a new star: a supernova is saved, and
    /// that's what the card is told.
    func testANewStarBeforeItsMigrationIsSavedAsASupernova() async throws {
        let refused = #"{"code":"23514","message":"violates check constraint \"night_likes_kind_check\""}"#
        StubNetwork.start { _ in (400, refused) }
        do {
            try await SupabaseAPI.shared.setReaction(nightId: ferry, .planet)
            XCTFail("refused twice")
        } catch {}
        let sentKinds = sent("POST", "/rest/v1/rpc/set_reaction").map { ($0.json as? [String: Any])?["p_kind"] as? String }
        XCTAssertEqual(sentKinds, ["planet", "legendary"])

        // One without the column at all: a plain like.
        let missing = missingFunction
        StubNetwork.start { request in
            if request.url?.path == "/rest/v1/rpc/set_reaction" { return (404, missing) }
            let names = request.httpBody.map { String(decoding: $0, as: UTF8.self) }?.contains("\"kind\"") ?? false
            return names ? (400, #"{"code":"PGRST204","message":"no kind"}"#) : (200, "[]")
        }
        let saved = try await SupabaseAPI.shared.setReaction(nightId: ferry, .planet)
        XCTAssertEqual(saved, .supernova)
    }

    // MARK: Comments

    private var commentRow: String {
        #"[{"id":"c-1","night_id":"\#(ferry)","user_id":"\#(me)","body":"That ferry.","created_at":"2026-12-02T03:00:00Z"}]"#
    }

    /// The bug: a comment whose reply was lost was posted twice when sent again.
    func testACommentSentAgainKeepsItsIdAndIsFoundNotRepeated() async throws {
        StubNetwork.start { _ in (-2, "") }
        do {
            _ = try await SupabaseAPI.shared.addComment(nightId: ferry, body: "That ferry.")
            XCTFail("no reply")
        } catch {}
        let first = (sent("POST", "/rest/v1/night_comments").first?.json as? [String: Any])?["client_id"] as? String
        XCTAssertNotNil(first)

        // The server has that id: it skips the row, and the app reads the one there.
        let row = commentRow
        StubNetwork.start { $0.httpMethod == "POST" ? (201, "[]") : (200, row) }
        let comment = try await SupabaseAPI.shared.addComment(nightId: ferry, body: "That ferry.")
        XCTAssertEqual(comment.id, "c-1")
        let again = (sent("POST", "/rest/v1/night_comments").first?.json as? [String: Any])?["client_id"] as? String
        XCTAssertEqual(again, first)

        // Saying the same thing again later is a new comment.
        _ = try await SupabaseAPI.shared.addComment(nightId: ferry, body: "That ferry.")
        let later = (sent("POST", "/rest/v1/night_comments").last?.json as? [String: Any])?["client_id"] as? String
        XCTAssertNotEqual(later, first)
    }

    func testACommentStillPostsBeforeTheMigration() async throws {
        let row = commentRow
        let missing = missingColumn
        StubNetwork.start { rq in
            let body = rq.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return body.contains("client_id") ? (400, missing) : (201, row)
        }
        let comment = try await SupabaseAPI.shared.addComment(nightId: ferry, body: "That ferry.")
        XCTAssertEqual(comment.id, "c-1")
        XCTAssertEqual(sent("POST", "/rest/v1/night_comments").count, 2)
    }

    // MARK: Follow requests

    func testAcceptingARequestAsksForTheRepeatableAccept() async throws {
        StubNetwork.start { $0.url?.path == "/rest/v1/rpc/accept_follow" ? (200, "true") : (200, "[]") }
        try await SupabaseAPI.shared.acceptFollowRequest(from: friend)
        XCTAssertTrue(sent("POST", "/rest/v1/rpc/accept_follow_request").isEmpty)
    }

    /// The bug: accepting again after a lost reply said the request was no longer there.
    func testAcceptingAgainBeforeTheMigrationIsFineWhenTheyFollowYou() async throws {
        let missing = missingFunction
        let follows = #"[{"following_id":"\#(me)"}]"#
        StubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/rest/v1/rpc/accept_follow": return (404, missing)
            case "/rest/v1/rpc/accept_follow_request": return (200, "false")
            case "/rest/v1/follows": return (200, follows)
            default: return (200, "[]")
            }
        }
        try await SupabaseAPI.shared.acceptFollowRequest(from: friend)
    }

    func testAcceptingARequestTheyTookBackStillSaysSo() async {
        StubNetwork.start { $0.url?.path == "/rest/v1/rpc/accept_follow" ? (200, "false") : (200, "[]") }
        do {
            try await SupabaseAPI.shared.acceptFollowRequest(from: friend)
            XCTFail("nothing was accepted")
        } catch {}
    }

    /// The bug: with the check after it failed, the button said Follow about someone you may follow.
    func testACancelWhoseCheckFailedDoesNotGuess() async throws {
        StubNetwork.start { $0.url?.path == "/rest/v1/follows" ? (500, "{}") : (200, "[]") }
        let unknown = try await SupabaseAPI.shared.cancelFollowRequest(to: friend)
        XCTAssertNil(unknown)

        StubNetwork.start { _ in (200, "[]") }
        let gone = try await SupabaseAPI.shared.cancelFollowRequest(to: friend)
        XCTAssertEqual(gone, FollowState.none)
    }

    func testFollowStatesReplaceWhatTheButtonsSaid() async {
        let id = friend
        StubNetwork.start { $0.url?.path == "/rest/v1/follows" ? (200, #"[{"following_id":"\#(id)"}]"#) : (200, "[]") }
        var following: Set<String> = []
        var requested: Set<String> = [friend]
        await SupabaseAPI.shared.followStates(among: [friend]).apply(following: &following, requested: &requested)
        XCTAssertEqual(following, [friend])
        XCTAssertTrue(requested.isEmpty, "accepted since: no longer Requested")
    }

    // MARK: Blocks

    func testABlockIsRememberedAndALoadAfterItReplacesTheList() async throws {
        try await SupabaseAPI.shared.blockUser(friend)
        XCTAssertEqual(SupabaseAPI.shared.blockedIds, [friend])
        let ids = try await SupabaseAPI.shared.fetchBlockedIds()
        XCTAssertTrue(ids.isEmpty)
        XCTAssertTrue(SupabaseAPI.shared.blockedIds.isEmpty, "asked after the block ended, so the server's word goes")
    }

    // MARK: Want to try

    private func place(_ id: String) -> SBWantToTry {
        SBWantToTry(id: id, userId: me, placeName: "Bar Pisellino", placeId: nil, lat: nil, lng: nil, note: nil,
                    sourceNightId: nil, createdAt: "2026-12-01T00:00:00Z", doneAt: nil)
    }

    /// The bug: a list asked for before you took a place off came back after, and put it back.
    func testASlowWantToTryLoadNeverPutsAPlaceBack() async {
        let model = WantToTryModel()
        let row = place("w-1")
        var asked = 0
        var release: CheckedContinuation<Void, Never>?
        model.fetch = { @MainActor in
            asked += 1
            guard asked == 2 else { return asked == 1 ? [row] : [] }
            await withCheckedContinuation { release = $0 }
            return [row]
        }
        await model.refresh()
        XCTAssertEqual(model.items.map(\.id), ["w-1"])
        let slow = Task { await model.refresh() }
        await waitUntil { release != nil }
        let problem = await model.delete(row)
        XCTAssertNil(problem)
        release?.resume()
        await slow.value
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(asked, 3, "the late answer isn't shown; the list is asked for again")
        XCTAssertFalse(model.loading)
    }

    // MARK: Covers

    /// The bug: two covers tapped quickly were two requests that could land in either order.
    func testCoversTappedQuicklySaveOneAtATimeAndEndOnTheLast() async {
        var saves: [String] = []
        var release: CheckedContinuation<Void, Never>?
        let user = me
        let covers = NightCoverStore(save: { @MainActor _, photo in
            saves.append(photo)
            if saves.count == 1 { await withCheckedContinuation { release = $0 } }
        }, fetch: { _ in [:] }, columnMissing: { false }, userId: { user })
        let one = Task { await covers.setCover(nightId: self.ferry, photoId: "p-1") }
        await waitUntil { release != nil }
        let two = Task { await covers.setCover(nightId: self.ferry, photoId: "p-2") }
        await waitUntil { covers.chosen(for: self.ferry) == "p-2" }
        let three = Task { await covers.setCover(nightId: self.ferry, photoId: "p-3") }
        await waitUntil { covers.chosen(for: self.ferry) == "p-3" }
        XCTAssertEqual(saves, ["p-1"], "the next waits for the first")
        release?.resume()
        _ = await one.value
        _ = await two.value
        let saved = await three.value
        XCTAssertTrue(saved)
        XCTAssertEqual(saves, ["p-1", "p-3"], "one with a newer tap behind it isn't sent")
        XCTAssertEqual(covers.chosen(for: ferry), "p-3")
    }
}
