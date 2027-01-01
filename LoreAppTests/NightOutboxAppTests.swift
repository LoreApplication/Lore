import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The night outbox in the app (`AppModel` with a `NightOutbox`, and `syncNight`): every write of
/// a new night has an id made on the phone, so a resend lands on the same rows (23505 counts as
/// saved); a night that keeps failing is kept as a draft you can see, never dropped; the backoff
/// sends only nights whose wait is over; a load kept out by a local change loads again and merges
/// (#171); stop photos outlive log out; and another account never sends a kept night.
///
/// The server is a fake keyed by id (as Postgres's unique keys are), and the direct calls go to
/// `StubNetwork`. Nothing leaves the phone; the outbox is in a temporary folder.
@MainActor
final class NightOutboxAppTests: XCTestCase {

    private final class KeyedServer: EditNightServer, NightExitServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _offline = false
        private var _refuses = false
        private var _rows: Set<String> = []
        private var _inserts: [String] = []
        private var _calls: [(id: String, account: String?)] = []

        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        /// The server reads each new night and says no.
        var refuses: Bool {
            get { lock.withLock { _refuses } }
            set { lock.withLock { _refuses = newValue } }
        }
        var rows: Set<String> { lock.withLock { _rows } }
        var inserts: [String] { lock.withLock { _inserts } }
        var calls: [(id: String, account: String?)] { lock.withLock { _calls } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            let me = SupabaseAPI.shared.userId
            lock.withLock { _calls.append((id, me)) }
            if offline { throw URLError(.notConnectedToInternet) }
            if refuses { throw SupabaseAPI.Err.http(status: 400, code: nil, message: "Something went wrong.") }
            lock.withLock { if _rows.insert(id).inserted { _inserts.append(id) } }
            return []
        }
        func deleteNight(id: String) async throws {}
        func removeDeletedNightFiles() async {}
        func leaveNight(id: String) async throws {}
        func rejoinNight(id: String) async throws -> Bool { false }
        func leftNights() async throws -> [LeftNightRow] { [] }
        /// Runs while an edit is on its way.
        var duringUpdate: (@MainActor () -> Void)?
        func updateNight(id: String, title: String, person: String, date: String) async throws { await duringUpdate?() }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            if offline { throw URLError(.notConnectedToInternet) }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    /// Requests seen by `StubNetwork`, with their method and JSON body.
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var _seen: [(method: String, path: String, rows: [[String: Any]])] = []
        func add(_ rq: URLRequest) {
            let rows = Self.rows(rq)
            lock.withLock { _seen.append((rq.httpMethod ?? "GET", rq.url?.path ?? "", rows)) }
        }
        var seen: [(method: String, path: String, rows: [[String: Any]])] { lock.withLock { _seen } }
        func count(_ method: String, _ path: String) -> Int {
            seen.filter { $0.method == method && $0.path == path }.count
        }
        func count(_ method: String, prefix: String) -> Int {
            seen.filter { $0.method == method && $0.path.hasPrefix(prefix) }.count
        }

        /// The request's JSON body as rows (a single object counts as one row).
        static func rows(_ rq: URLRequest) -> [[String: Any]] {
            var data = rq.httpBody ?? Data()
            if data.isEmpty, let stream = rq.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    data.append(buffer, count: n)
                }
            }
            let json = try? JSONSerialization.jsonObject(with: data)
            if let rows = json as? [[String: Any]] { return rows }
            if let row = json as? [String: Any] { return [row] }
            return []
        }
    }

    private nonisolated static let duplicate = #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#

    private var session: TestSession!
    private let accountA = "77777777-7777-4777-8777-7777777777c1"
    private let accountB = "88888888-8888-4888-8888-8888888888c1"
    private let old = "11111111-1111-4111-8111-1111111111c1"
    private let night = "33333333-3333-4333-8333-3333333333c1"
    private let stop = "44444444-4444-4444-8444-4444444444c1"
    private let otherStop = "44444444-4444-4444-8444-4444444444c2"
    private let friend = "55555555-5555-4555-8555-5555555555c1"
    private let friendB = "55555555-5555-4555-8555-5555555555c2"
    private var folder: URL!
    private var store: NightOutbox!

    override func setUp() async throws {
        session = .signedIn(accountA, access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightOutboxAppTests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        _ = NightTagQueue.shared.takeLeft(nightId: night)
        StopPhotoUploads.shared.discard(nightId: night)
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func signIn(_ uid: String) { session.signIn(uid, access: "access", refresh: "refresh") }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func serverLibrary(including extra: Bool = false) -> MyLibrary {
        var db = emptyDatabase()
        db.evenings[old] = Evening(id: old, title: "Older night", person: "Sam", date: "2026-12-01", stopIds: [])
        db.eveningRank = [old]
        db.eveningBucket = [old: .fine]
        if extra {
            db.evenings[night] = Evening(id: night, title: "Offline night", person: "", date: "2026-12-09", stopIds: [])
            db.eveningRank.insert(night, at: 0)
            db.eveningBucket[night] = .loved
        }
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    private func launch(_ server: KeyedServer, library: MyLibrary? = nil) -> AppModel {
        let m = AppModel(outbox: store)
        m.editNightServer = server
        m.nightExitServer = server
        m.finishLoad(library ?? serverLibrary(), editsAtStart: 0)
        return m
    }

    private func loggedDatabase(_ base: AppDatabase) -> AppDatabase {
        var db = base
        db.items[stop] = Venue(id: stop, name: "Dante", category: .drinks, eveningId: night,
                               bucket: .loved, timeMinutes: 20 * 60)
        db.catRanks[.drinks, default: []].insert(stop, at: 0)
        db.evenings[night] = Evening(id: night, title: "Offline night", person: "", date: "2026-12-09", stopIds: [stop])
        db.eveningRank.insert(night, at: 0)
        db.eveningBucket[night] = .loved
        return db
    }

    private func logNight(_ m: AppModel, photos: [UIImage] = []) {
        m.commit(loggedDatabase(m.db), addedId: night, pendingPhotos: photos)
    }

    private func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    /// A stop ranked onto a night still on its way for the first time: closing Lore before that save
    /// came back lost it. It's kept with the night at once.
    func testAStopAddedToAnUnsavedNightIsKeptWithItAtOnce() async throws {
        let server = KeyedServer()
        server.offline = true
        let m = launch(server)
        logNight(m)
        await waitUntil { store.night(night, ownerId: accountA)?.lastError != nil }
        var next = m.db
        next.items[otherStop] = Venue(id: otherStop, name: "Smalls", category: .club, eveningId: night,
                                      bucket: .loved, timeMinutes: 23 * 60)
        next.catRanks[.club] = [otherStop]
        next.evenings[night]?.stopIds.append(otherStop)
        let write = m.saveRankedNewStop(next, params: AddStopWithRankParams(
            nightId: night, stopId: otherStop, name: "Smalls", category: .club, bucket: .loved, categoryRank: 0))
        XCTAssertEqual(store.night(night, ownerId: accountA)?.stops.map(\.id), [stop, otherStop], "before anything is sent")
        await write.value
    }

    /// An edit made while the night was being saved for the first time. That save landing took the
    /// night's record away, and closing Lore before the edit was sent lost it.
    func testAnEditMadeDuringTheFirstSaveIsKeptUntilItLands() async {
        let server = KeyedServer()
        let m = launch(server)
        var onItsWay: OutboxNight?
        server.duringUpdate = { [store, night, accountA] in onItsWay = store?.night(night, ownerId: accountA) }
        logNight(m)
        _ = m.updateNight(eveningId: night, title: "Dante, then home", person: "", date: "2026-12-09",
                          stops: StopDraft.saved(m.db.evenings[night]?.stopIds.compactMap { m.db.items[$0] } ?? [], highlights: []))
        await waitUntil { onItsWay != nil }
        XCTAssertEqual(server.inserts, [night], "after the first save")
        XCTAssertEqual(onItsWay?.evening.title, "Dante, then home")
        XCTAssertEqual(onItsWay?.unsentEdits, 1)
        await waitUntil { store.night(night, ownerId: accountA) == nil }
    }

    // MARK: Idempotent resend (syncNight)

    /// Ported from #119 (`testARepeatTagsTheRightStopAfterAReorder`, by way of #171). An earlier
    /// send landed with the stops in another order, and the night was reordered on the phone
    /// since. On the resend the server still has the old `sort_order`; a stop tag must go to its
    /// own stop (by its id), not to whatever sits at that position on the server.
    func testARepeatTagsTheRightStopAfterAReorder() async throws {
        let sent = Sent()
        let (first, second) = (stop, otherStop)
        StubNetwork.start { rq in
            sent.add(rq)
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("GET", "/rest/v1/stops"):
                // The server's order from the earlier send: `stop` first.
                return (200, #"[{"id":"\#(first)","sort_order":0},{"id":"\#(second)","sort_order":1}]"#)
            case ("POST", "/rest/v1/nights"), ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                // Both already landed on the earlier send.
                return (409, Self.duplicate)
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
        // The phone now has `otherStop` first, and friendB is tagged on `stop` (now second).
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friendB, stopIndex: 1, stopId: stop)], nightId: night)
        let stops = [
            SyncStop(id: otherStop, name: "Other", category: .dinner, subtype: nil, area: nil, highlight: false,
                     bucket: .loved, categoryRank: 0, timeMinutes: 1140, latitude: nil, longitude: nil),
            SyncStop(id: stop, name: "Spot", category: .drinks, subtype: nil, area: nil, highlight: false,
                     bucket: .loved, categoryRank: 0, timeMinutes: 1260, latitude: nil, longitude: nil),
        ]
        _ = try await SupabaseAPI.shared.syncNight(id: night, title: "T", person: "P", date: "2026-12-08",
                                                   score: 8, bucket: .loved, rankIndex: 0, stops: stops)

        let tagPosts = sent.seen.filter { $0.method == "POST" && $0.path == "/rest/v1/night_tags" }
        let rows = tagPosts.flatMap(\.rows)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["tagged_user_id"] as? String, friendB)
        XCTAssertEqual(rows.first?["stop_id"] as? String, stop, "its own stop, not the one at its old place")
    }

    /// Ben's call on #171: a 23505 reply means the row is already saved. A resend whose tags
    /// partly landed before has the whole batch refused; they then go one by one, and the ones
    /// already there count as saved, so the night shows no tag failure.
    func testATagBatchRefusedFor23505IsSentOneByOne() async throws {
        let sent = Sent()
        let already = friend
        StubNetwork.start { rq in
            sent.add(rq)
            guard rq.httpMethod == "POST", rq.url?.path == "/rest/v1/night_tags" else { return (200, "[]") }
            let rows = Sent.rows(rq)
            if rows.count > 1 { return (409, Self.duplicate) }
            return rows.first?["tagged_user_id"] as? String == already ? (409, Self.duplicate) : (201, "")
        }
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: nil),
                                    PendingNightTag(taggedUserId: friendB, stopIndex: nil)], nightId: night)
        let warnings = try await SupabaseAPI.shared.syncNight(id: night, title: "T", person: "", date: "2026-12-08",
                                                              score: nil, bucket: .loved, rankIndex: 0, stops: [])
        XCTAssertEqual(warnings, [], "nothing failed")
        XCTAssertEqual(sent.count("POST", "/rest/v1/night_tags"), 3, "the batch, then each tag")
    }

    /// A night photo's object is named by its own id and where it landed is kept before its row
    /// is added. The row's reply is lost; the next launch finds the row there and stores nothing
    /// twice: one object, one row.
    func testANightPhotoWhoseRowReplyWasLostIsNotStoredTwice() async throws {
        let sent = Sent()
        let lock = NSLock()
        var rowPosts = 0
        StubNetwork.start { rq in
            sent.add(rq)
            let path = rq.url?.path ?? ""
            if rq.httpMethod == "POST", path == "/rest/v1/night_photos" {
                let first = lock.withLock { () -> Bool in rowPosts += 1; return rowPosts == 1 }
                // The row went in, but the reply never came back.
                return first ? (500, "") : (201, "")
            }
            if rq.httpMethod == "GET", path == "/rest/v1/night_photos" {
                return (200, #"[{"url":"https://example.invalid/landed.jpg"}]"#)
            }
            return (200, "[]")
        }
        let server = KeyedServer()
        let first = launch(server)
        logNight(first, photos: [photo()])
        await first.serverWritesDone()
        await waitUntil { store.night(night, ownerId: accountA)?.photos.first?.uploadedURL != nil }
        await waitUntil { first.syncMessage?.contains("Photo 1 didn't upload.") == true }
        let kept = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(kept.photos.count, 1, "kept until its row is confirmed")
        let photoId = try XCTUnwrap(kept.photos.first?.id)
        XCTAssertTrue(sent.seen.contains { $0.path.hasSuffix("/\(photoId).jpg") }, "the object is named by the photo's id")

        // Next launch: the night goes again (an update), and the photo only checks for its row.
        let second = launch(server, library: serverLibrary(including: true))
        await second.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(sent.count("POST", prefix: "/storage/v1/object/night-photos/"), 1, "one object")
        XCTAssertEqual(sent.count("POST", "/rest/v1/night_photos"), 1, "one row")
        XCTAssertEqual(server.inserts, [night])
    }

    // MARK: Tags left after the night saved (Noah's review of #280)

    /// A server keyed like Postgres for the first save's own rows: the night and each ranked stop
    /// answer 23505 once they are there. `failTags` and `failStops` make that many writes fail
    /// first (a dropped connection).
    private final class Rows: @unchecked Sendable {
        private let lock = NSLock()
        private var have: Set<String> = []
        var failTags = 0
        var failStops = 0

        /// Rows already on the server: "night", or "stop|<id>".
        func seed(_ keys: String...) { lock.withLock { for k in keys { have.insert(k) } } }

        func answer(_ rq: URLRequest) -> (Int, String) {
            let method = rq.httpMethod ?? "GET"
            let path = rq.url?.path ?? ""
            guard method == "POST" else { return (200, "[]") }
            return lock.withLock { () -> (Int, String) in
                switch path {
                case "/rest/v1/night_tags":
                    if failTags > 0 { failTags -= 1; return (503, "") }
                    return (201, "")
                case "/rest/v1/rpc/add_stop_with_rank":
                    if failStops > 0 { failStops -= 1; return (503, "") }
                    let body = Sent.rows(rq).first ?? [:]
                    let key = (body["p_stop_id"] as? String) ?? "stop"
                    guard have.insert("stop|\(key)").inserted else { return (409, NightOutboxAppTests.duplicate) }
                    return (200, Self.savedStop(body, id: key))
                case "/rest/v1/nights":
                    return have.insert("night").inserted ? (201, "") : (409, NightOutboxAppTests.duplicate)
                default:
                    return (201, "")
                }
            }
        }

        /// What the real `add_stop_with_rank` answers on success: the saved stop as a one-row
        /// table (`returns table (id, night_id, bucket, category_rank, sort_order)`). The app
        /// treats any other reply as "the server didn't confirm this stop was saved".
        private static func savedStop(_ body: [String: Any], id: String) -> String {
            var row: [String: Any] = [
                "id": id,
                "night_id": body["p_night_id"] ?? "",
                "bucket": body["p_bucket"] ?? "",
                "category_rank": body["p_category_rank"] ?? 0,
            ]
            if let sort = body["p_sort_order"] { row["sort_order"] = sort }
            let data = (try? JSONSerialization.data(withJSONObject: [row])) ?? Data("[]".utf8)
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// The model as the app runs it, with `SupabaseAPI` itself (on `StubNetwork`) as the server.
    private func launchWithAPI(library: MyLibrary? = nil) -> AppModel {
        let m = AppModel(outbox: store)
        m.finishLoad(library ?? serverLibrary(), editsAtStart: 0)
        return m
    }

    private func tagPosts(_ sent: Sent) -> [[String: Any]] {
        sent.seen.filter { $0.method == "POST" && $0.path == "/rest/v1/night_tags" }.flatMap(\.rows)
    }

    /// Issue 1: a tag whose write fails after its night saved was dropped, though the outbox
    /// claimed resend covered it. Now the night's record stays, marked as on the server, holding
    /// only the tag; the backoff sends it again (not before its wait), and then the record goes.
    /// The night itself is never shown as unsaved.
    func testATagThatFailsAfterItsNightSavedIsKeptAndSentAgain() async throws {
        let sent = Sent()
        let rows = Rows()
        rows.failTags = 1
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        let m = launchWithAPI()
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: nil)], nightId: night)
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { store.night(night, ownerId: accountA)?.nightSaved == true }

        let kept = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(kept.tags, [OutboxTag(taggedUserId: friend, stopId: nil)], "only the tag that didn't land")
        XCTAssertEqual(kept.attempts, 1)
        XCTAssertEqual(kept.state, .waiting)
        let next = try XCTUnwrap(kept.nextAttemptAt)
        XCTAssertTrue(m.unsavedNights.isEmpty, "the night itself saved")
        XCTAssertFalse(m.bannerRetriesNights, "not offered as an unsaved night")
        XCTAssertTrue(NightTagQueue.shared.peek(nightId: night).isEmpty)
        XCTAssertEqual(tagPosts(sent).count, 1)

        // Not due yet: nothing goes.
        m.retryDueNights(now: Date())
        await m.serverWritesDone()
        XCTAssertEqual(sent.count("POST", "/rest/v1/night_tags"), 1)

        // Its wait is over: the same idempotent save runs again, and the tag lands.
        m.retryDueNights(now: next.addingTimeInterval(1))
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(sent.count("POST", "/rest/v1/night_tags"), 2)
        XCTAssertEqual(tagPosts(sent).last?["tagged_user_id"] as? String, friend)
        XCTAssertTrue(m.unsavedNights.isEmpty)
        XCTAssertNotNil(m.db.evenings[night])
    }

    /// A tag left from an earlier run goes at launch, as what is left of a night already on the
    /// server, not as an unsaved night: no "didn't save" banner, and it lands on its own stop.
    func testATagLeftFromAnEarlierRunIsSentAtLaunch() async throws {
        let sent = Sent()
        let rows = Rows()
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        // On the server already: the night and its stop.
        rows.seed("night", "stop|\(stop)")
        var kept = try XCTUnwrap(OutboxNight(nightId: night, in: loggedDatabase(serverLibrary().db), ownerId: accountA,
                                             createdAt: Date()))
        kept.markNightSaved(tagsLeft: [OutboxTag(taggedUserId: friend, stopId: stop)])
        kept.recordFailure("Friend tags didn't save.", at: Date(), random: 0)
        XCTAssertTrue(store.save(kept))

        let m = launchWithAPI(library: serverLibrary(including: true))
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(tagPosts(sent).count, 1)
        XCTAssertEqual(tagPosts(sent).first?["stop_id"] as? String, stop)
        XCTAssertTrue(m.unsavedNights.isEmpty)
        XCTAssertFalse(m.syncMessage?.contains(AppModel.nightSaveLead) ?? false)
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [stop])
    }

    /// Issue 2 (in the save itself): a tag on a stop that isn't on the server is never sent, so it
    /// shows no "tagged friends didn't" line. Here the stop's write fails: the tag waits with
    /// the night's leftovers, and goes, to its own stop, once the stop saves.
    func testAStopTagWaitsForItsStopAndShowsNoFalseFailure() async throws {
        let sent = Sent()
        let rows = Rows()
        rows.failStops = 1
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        let stops = [SyncStop(id: stop, name: "Dante", category: .drinks, subtype: nil, area: nil, highlight: false,
                              bucket: .loved, categoryRank: 0, timeMinutes: 1200, latitude: nil, longitude: nil)]
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: 0)], nightId: night)
        do {
            _ = try await SupabaseAPI.shared.syncNight(id: night, title: "T", person: "", date: "2026-12-08",
                                                       score: 8, bucket: .loved, rankIndex: 0, stops: stops)
            XCTFail("the stop should fail")
        } catch let e as NightSavedStopsFailedError {
            XCTAssertEqual(e.alsoFailed, [], "no tag line: the tag didn't fail, its stop isn't there yet")
        }
        XCTAssertTrue(tagPosts(sent).isEmpty, "never sent to a stop the server doesn't have")
        let left = NightTagQueue.shared.takeLeft(nightId: night)
        XCTAssertEqual(left.map(\.stopId), [stop], "waits, tied to its stop by id")

        // The next try saves the stop; the tag follows it.
        NightTagQueue.shared.stage(left, nightId: night)
        let warnings = try await SupabaseAPI.shared.syncNight(id: night, title: "T", person: "", date: "2026-12-08",
                                                              score: 8, bucket: .loved, rankIndex: 0, stops: stops)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(tagPosts(sent).count, 1)
        XCTAssertEqual(tagPosts(sent).first?["stop_id"] as? String, stop)
        XCTAssertTrue(NightTagQueue.shared.takeLeft(nightId: night).isEmpty)
    }

    /// Issue 2: a tag on a stop no longer in the night (removed since it was tagged) has nothing
    /// to go to. It isn't sent, isn't a failure, and doesn't take the night's other tags down.
    func testATagOnAStopThatIsGoneIsSkippedNotAFailure() async throws {
        let sent = Sent()
        let rows = Rows()
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        let stops = [SyncStop(id: stop, name: "Dante", category: .drinks, subtype: nil, area: nil, highlight: false,
                              bucket: .loved, categoryRank: 0, timeMinutes: 1200, latitude: nil, longitude: nil)]
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: 1, stopId: otherStop),
                                    PendingNightTag(taggedUserId: friendB, stopIndex: 0, stopId: stop)], nightId: night)
        let warnings = try await SupabaseAPI.shared.syncNight(id: night, title: "T", person: "", date: "2026-12-08",
                                                              score: 8, bucket: .loved, rankIndex: 0, stops: stops)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(tagPosts(sent).map { $0["stop_id"] as? String }, [stop])
        XCTAssertTrue(NightTagQueue.shared.takeLeft(nightId: night).isEmpty, "nothing to wait for")
    }

    /// Issue 2 in the app: the stop's write fails with the night's first save. The banner says the
    /// stop didn't save, never that the tag didn't; the record keeps the tag by its stop's id;
    /// the backoff sends the stop again and the tag after it.
    func testATagOnAStopThatDidntSaveFollowsItWithNoFalseFailure() async throws {
        let sent = Sent()
        let rows = Rows()
        rows.failStops = 1
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        let m = launchWithAPI()
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: 0)], nightId: night)
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { store.night(night, ownerId: accountA)?.nightSaved == true }
        await waitUntil { m.syncMessage?.contains("stop") == true }
        XCTAssertFalse(m.syncMessage?.contains("tagged friend") ?? false, "no false tag failure: \(m.syncMessage ?? "")")
        let kept = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(kept.tags, [OutboxTag(taggedUserId: friend, stopId: stop)])
        XCTAssertTrue(tagPosts(sent).isEmpty)
        XCTAssertTrue(m.unsavedNights.isEmpty)

        m.retryDueNights(now: try XCTUnwrap(kept.nextAttemptAt).addingTimeInterval(1))
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(sent.count("POST", "/rest/v1/rpc/add_stop_with_rank"), 2, "the stop, sent again")
        XCTAssertEqual(tagPosts(sent).count, 1)
        XCTAssertEqual(tagPosts(sent).first?["stop_id"] as? String, stop)
    }

    /// Issue 1, who was there: the night saved with everything and its record went; then a friend
    /// tagged on "Who was there?" fails to save. The tag goes into a record for the night (on the
    /// server already), and the backoff sends it again.
    func testAWhoWasThereTagThatFailsAfterTheNightSavedIsKeptAndSentAgain() async throws {
        let sent = Sent()
        let rows = Rows()
        StubNetwork.start { rq in sent.add(rq); return rows.answer(rq) }
        let m = launchWithAPI()
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertTrue(tagPosts(sent).isEmpty)

        rows.failTags = 1
        m.addPeople(nightId: night, person: "",
                    friends: [SBFriend(id: friend, username: "sam.k", displayName: "Sam", avatarUrl: nil)])
        // Kept before it is sent: wait for the try that failed.
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }
        XCTAssertEqual(store.night(night, ownerId: accountA)?.nightSaved, true)
        let kept = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(kept.tags, [OutboxTag(taggedUserId: friend, stopId: nil)])
        XCTAssertEqual(kept.state, .waiting)
        XCTAssertTrue(m.unsavedNights.isEmpty, "the night itself is on the server")
        XCTAssertEqual(tagPosts(sent).count, 1)

        m.retryDueNights(now: try XCTUnwrap(kept.nextAttemptAt).addingTimeInterval(1))
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(tagPosts(sent).count, 2)
        XCTAssertEqual(tagPosts(sent).last?["tagged_user_id"] as? String, friend)
    }

    // MARK: Someone taken off "Who was there?" after an earlier save (launch audit #1)

    private var sam: SBFriend { SBFriend(id: friend, username: "sam.k", displayName: "Sam", avatarUrl: nil) }

    /// The query of each request that dropped tags, in order.
    private final class Untags: @unchecked Sendable {
        private let lock = NSLock()
        private var _asked: [String] = []
        private var _fails = 0
        var asked: [String] { lock.withLock { _asked } }
        var fails: Int {
            get { lock.withLock { _fails } }
            set { lock.withLock { _fails = newValue } }
        }
        /// The answer to a request that drops tags, or nil for any other request.
        func answer(_ rq: URLRequest) -> (Int, String)? {
            guard rq.httpMethod == "DELETE", rq.url?.path == "/rest/v1/night_tags" else { return nil }
            return lock.withLock { () -> (Int, String) in
                _asked.append(rq.url?.query ?? "")
                if _fails > 0 { _fails -= 1; return (503, "") }
                return (204, "")
            }
        }
    }

    /// Search saved Sam, then Sam was removed and Done tapped: gone from the phone and the server.
    func testSomeoneTakenOffAfterAnEarlierSaveLeavesTheNightOnTheServerToo() async throws {
        let sent = Sent(), rows = Rows(), untags = Untags()
        StubNetwork.start { rq in sent.add(rq); return untags.answer(rq) ?? rows.answer(rq) }
        let m = launchWithAPI()
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }

        let first = m.addPeople(nightId: night, person: "Sam", friends: [sam], replacing: WhoSaved(person: ""))
        await waitUntil { tagPosts(sent).count == 1 }
        let second = m.addPeople(nightId: night, person: "", friends: [], replacing: first)
        XCTAssertEqual(m.db.nightTags[night] ?? [], [])
        XCTAssertEqual(m.db.evenings[night]?.person, "")
        XCTAssertEqual(second, WhoSaved(person: ""))
        await waitUntil { untags.asked.count == 1 && store.nights(for: accountA).isEmpty }
        XCTAssertTrue(untags.asked[0].contains(night))
        XCTAssertTrue(untags.asked[0].contains(friend))
        XCTAssertNil(m.syncMessage)
    }

    /// The server can't be reached: the removal stays on disk and goes again after its wait, without
    /// making the night again.
    func testARemovalThatFailsIsKeptAndSentAgain() async throws {
        let sent = Sent(), rows = Rows(), untags = Untags()
        StubNetwork.start { rq in sent.add(rq); return untags.answer(rq) ?? rows.answer(rq) }
        let m = launchWithAPI()
        logNight(m)
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        let saved = m.addPeople(nightId: night, person: "Sam", friends: [sam], replacing: WhoSaved(person: ""))
        await waitUntil { tagPosts(sent).count == 1 }
        let nightPosts = sent.count("POST", "/rest/v1/nights")

        untags.fails = 1
        m.addPeople(nightId: night, person: "", friends: [], replacing: saved)
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }
        let kept = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(kept.untags, [friend])
        XCTAssertTrue(m.unsavedNights.isEmpty, "the night itself is on the server")

        m.retryDueNights(now: try XCTUnwrap(kept.nextAttemptAt).addingTimeInterval(1))
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(untags.asked.count, 2)
        XCTAssertEqual(tagPosts(sent).count, 1, "never tagged again")
        XCTAssertEqual(sent.count("POST", "/rest/v1/nights"), nightPosts)
    }

    /// Taken off before the night reached the server: they are never tagged there.
    func testSomeoneTakenOffBeforeTheNightSavedIsNeverTagged() async throws {
        let sent = Sent(), rows = Rows(), untags = Untags()
        StubNetwork.start { rq in sent.add(rq); return untags.answer(rq) ?? rows.answer(rq) }
        let m = launchWithAPI()
        logNight(m)
        let saved = m.addPeople(nightId: night, person: "Sam", friends: [sam], replacing: WhoSaved(person: ""))
        XCTAssertEqual(store.night(night, ownerId: accountA)?.tags, [OutboxTag(taggedUserId: friend, stopId: nil)])
        m.addPeople(nightId: night, person: "", friends: [], replacing: saved)
        XCTAssertEqual(store.night(night, ownerId: accountA)?.tags, [])
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertTrue(tagPosts(sent).isEmpty)
    }

    // MARK: The cap, and drafts

    /// Being offline used to count here too, so about ten minutes without signal left a night
    /// waiting for a tap for good. Now only a server that says no does.
    func testBeingOfflineNeverMakesANightADraft() async throws {
        let server = KeyedServer()
        server.offline = true
        let m = launch(server)
        logNight(m)
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }
        let tries = OutboxRetryPolicy.standard.maxAttempts + 2
        for attempt in 2...tries {
            m.retryUnsavedNightsQuietly()
            await m.serverWritesDone()
            await waitUntil { store.night(night, ownerId: accountA)?.attempts == attempt }
        }
        XCTAssertEqual(store.night(night, ownerId: accountA)?.state, .waiting)

        server.offline = false
        m.connectionCameBack()
        await waitUntil { m.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.inserts, [night], "sent on its own, once")
    }

    /// The server refuses the night each time. (This test used to be offline instead: that is no
    /// longer a reason to give up, see `testBeingOfflineNeverMakesANightADraft`.)
    func testAfterTooManyFailuresTheNightIsKeptAsAVisibleDraft() async throws {
        let server = KeyedServer()
        server.refuses = true
        let m = launch(server)
        logNight(m)
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }
        m.syncMessage = nil

        let cap = OutboxRetryPolicy.standard.maxAttempts
        for attempt in 2...cap {
            m.retryUnsavedNightsQuietly()
            await m.serverWritesDone()
            await waitUntil { store.night(night, ownerId: accountA)?.attempts == attempt }
        }
        XCTAssertEqual(store.night(night, ownerId: accountA)?.state, .draft)
        XCTAssertNotNil(m.db.evenings[night], "still in your nights")
        await waitUntil { m.bannerRetriesNights }
        XCTAssertEqual(m.syncMessage?.contains(AppModel.keptDraftsLine(1)), true)
        XCTAssertEqual(server.calls.count, cap)

        // Reconnect and the foreground leave a draft alone.
        server.refuses = false
        m.connectionCameBack()
        m.retryUnsavedNightsQuietly()
        await m.serverWritesDone()
        XCTAssertEqual(server.calls.count, cap)

        // Try again sends it.
        m.retryUnsavedNights()
        await waitUntil { m.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.inserts, [night])
    }

    func testADraftFromAnEarlierRunComesBackAndWaitsForTryAgain() async throws {
        var draft = try XCTUnwrap(OutboxNight(nightId: night, in: loggedDatabase(serverLibrary().db), ownerId: accountA,
                                              createdAt: Date()))
        draft.state = .draft
        XCTAssertTrue(store.save(draft))
        let server = KeyedServer()
        let m = launch(server)
        await m.serverWritesDone()
        XCTAssertNotNil(m.db.evenings[night], "visible in your nights")
        XCTAssertEqual(m.db.eveningRank, [night, old])
        XCTAssertTrue(m.bannerRetriesNights)
        XCTAssertEqual(m.syncMessage?.contains(AppModel.keptDraftsLine(1)), true)
        XCTAssertTrue(server.calls.isEmpty, "not sent on its own")

        m.retryUnsavedNightsQuietly()
        await m.serverWritesDone()
        XCTAssertTrue(server.calls.isEmpty)

        m.retryUnsavedNights()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.inserts, [night])
        await waitUntil { m.syncMessage == nil }
    }

    // MARK: Backoff

    func testTheBackoffSendsOnlyNightsWhoseWaitIsOver() async throws {
        let server = KeyedServer()
        server.offline = true
        let m = launch(server)
        logNight(m)
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }
        let next = try XCTUnwrap(store.night(night, ownerId: accountA)?.nextAttemptAt)
        XCTAssertGreaterThan(next, Date(), "waits before the next try")

        server.offline = false
        m.retryDueNights(now: Date())
        await m.serverWritesDone()
        XCTAssertEqual(server.calls.count, 1, "not due yet")

        m.retryDueNights(now: next.addingTimeInterval(1))
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.calls.count, 2)
        XCTAssertEqual(server.inserts, [night])
    }

    // MARK: Merging the load (#171)

    /// A load that came back after a local change used to be dropped until the next launch. With
    /// the outbox it loads again once the change's writes are out, and merges: the history is in,
    /// and the night logged meanwhile is still there.
    func testALoadKeptOutByALocalChangeLoadsAgainAndKeepsTheNewNight() async throws {
        let server = KeyedServer()
        server.offline = true
        let m = AppModel(outbox: store)
        m.editNightServer = server
        m.isSignedIn = { true }
        let library = serverLibrary()
        m.fetchLibrary = { library }
        logNight(m)
        await waitUntil { m.unsavedNights.contains(night) }

        // A load that started before the night was logged.
        m.finishLoad(library, editsAtStart: 0)
        await waitUntil { m.serverLibraryApplied }
        await m.libraryLoadTask?.value
        XCTAssertNotNil(m.db.evenings[old], "the history is in")
        XCTAssertNotNil(m.db.evenings[night], "and the new night is still there")
        XCTAssertEqual(m.db.eveningRank, [night, old])
        XCTAssertEqual(server.calls.count, 1, "the night isn't sent twice by the merge")
    }

    // MARK: Accounts

    /// Account switch: A's night is never sent under B, by any trigger, and B never sees it.
    func testAnotherAccountNeverSendsAKeptNight() async throws {
        let server = KeyedServer()
        server.offline = true
        let a = launch(server)
        logNight(a)
        await waitUntil { store.night(night, ownerId: accountA)?.attempts == 1 }

        signIn(accountB)
        server.offline = false
        a.connectionCameBack()
        a.retryUnsavedNightsQuietly()
        a.retryDueNights(now: Date().addingTimeInterval(3_600))
        a.retryUnsavedNights()
        await a.serverWritesDone()
        let b = launch(server)
        await b.serverWritesDone()
        XCTAssertNil(b.db.evenings[night])
        XCTAssertEqual(server.calls.map(\.account), [accountA], "only A's own offline try")
        XCTAssertTrue(store.nights(for: accountB).isEmpty)
        XCTAssertEqual(store.nights(for: accountA).map(\.id), [night], "still kept for A")
    }

    /// Log out empties the stop photo queue. A waiting night's stop photos are copied into the
    /// outbox first (same ids), go back in the queue when the account signs in again, and leave
    /// the outbox once they land, so they are never uploaded twice.
    func testStopPhotosOutliveLogOutAndLeaveTheOutboxOnceTheyLand() async throws {
        let kept = try XCTUnwrap(OutboxNight(nightId: night, in: loggedDatabase(serverLibrary().db), ownerId: accountA,
                                             createdAt: Date()))
        XCTAssertTrue(store.save(kept))
        let jpeg = Data([1, 2, 3])
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop, stopName: "Dante", sortOrder: 0, jpegs: [jpeg])],
                                      nightId: night)
        let queued = try XCTUnwrap(StopPhotoUploads.shared.pending(for: night).first)

        keepStopPhotos(in: store, ownerId: accountA)
        let withPhoto = try XCTUnwrap(store.night(night, ownerId: accountA))
        XCTAssertEqual(withPhoto.stopPhotos.map(\.id), [queued.id])
        XCTAssertEqual(withPhoto.stopPhotos.first?.stopId, stop)

        // Log out empties the queue; signing in again puts the photo back, same id.
        StopPhotoUploads.shared.discard(nightId: night)
        XCTAssertFalse(StopPhotoUploads.shared.isQueued(queued.id))
        restageStopPhotos(withPhoto, from: store)
        XCTAssertTrue(StopPhotoUploads.shared.isQueued(queued.id))
        XCTAssertEqual(StopPhotoUploads.shared.jpeg(for: queued.id), jpeg)
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: night).first?.stopId, stop, "tied to its own stop")

        // It lands: it leaves the outbox.
        let m = AppModel(outbox: store)
        let item = try XCTUnwrap(StopPhotoUploads.shared.pending(for: night).first)
        StopPhotoUploads.shared.finish(item)
        await waitUntil { store.night(night, ownerId: accountA)?.photos.isEmpty == true }
        _ = m
    }

    /// Regression (#315): Lore killed after a refused refresh took the session off the phone, before log
    /// out ran, dropped the unsaved night's stop photos when the next launch finished the sign-out. They
    /// go to the outbox first, as at log out.
    func testStopPhotosSurviveASignOutFinishedAfterAKill() async throws {
        let kept = try XCTUnwrap(OutboxNight(nightId: night, in: loggedDatabase(serverLibrary().db), ownerId: accountA,
                                             createdAt: Date()))
        XCTAssertTrue(store.save(kept))
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop, stopName: "Dante", sortOrder: 0,
                                                      jpegs: [Data([1, 2, 3])])], nightId: night)
        let queued = try XCTUnwrap(StopPhotoUploads.shared.pending(for: night).first)

        // What the refusal leaves: the session is off the phone, the account's data isn't.
        SupabaseAPI.shared.clearSession()
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.set(accountA, forKey: SupabaseAPI.signOutUnfinishedUserKey)
        defer {
            UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
            UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedUserKey)
            StopPhotoUploads.shared.forgetKept(ownerId: accountA)
        }

        AuthModel().finishInterruptedSignOut(outbox: store)

        XCTAssertFalse(StopPhotoUploads.shared.isQueued(queued.id), "the upload queue was emptied")
        XCTAssertEqual(store.night(night, ownerId: accountA)?.stopPhotos.map(\.id), [queued.id],
                       "kept for when the account signs in again")
        XCTAssertNil(UserDefaults.standard.string(forKey: SupabaseAPI.signOutUnfinishedUserKey))
    }
}
