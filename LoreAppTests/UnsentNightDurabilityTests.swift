import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// Regression (#230, OfflineMidLogTests): a night logged offline was only in memory. Nothing sent
/// it again on its own, and after a relaunch it was gone, though the banner said "Try again".
/// Now it is kept on disk per account until the server has it, and sent again on reconnect, on
/// coming to the foreground, after the next launch's library load and on Try again, never twice.
///
/// The server is a fake table of nights keyed by id: an insert of an id it already has updates
/// that row, as `syncNight` does with the server's unique key. A "relaunch" is a new `AppModel`
/// on the same folder. The few direct calls (photo uploads) go to `StubNetwork`.
@MainActor
final class UnsentNightDurabilityTests: XCTestCase {

    /// The server's `nights` table, and the stops saved on each night, as far as a new night's
    /// first save goes. Like `syncNight`, a save writes the night row first and its stops after,
    /// and a repeat updates the row and adds only the stops not saved yet.
    private final class TableServer: EditNightServer, NightExitServer, @unchecked Sendable {
        struct Row { var title: String; var person: String; var ownerId: String? }
        private let lock = NSLock()
        private var _offline = false
        private var _loseNextReply = false
        private var _rowOnlyNextSave = false
        private var _slowFirstCall = false
        private var _rows: [String: Row] = [:]
        private var _stops: [String: [String]] = [:]
        private var _inserts: [String] = []
        private var _calls: [(id: String, account: String?)] = []
        private var _rankWrites: [[String]] = []

        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        /// The next save lands, but its reply never arrives (the phone sees a dropped connection).
        var loseNextReply: Bool {
            get { lock.withLock { _loseNextReply } }
            set { lock.withLock { _loseNextReply = newValue } }
        }
        /// The next save writes the night row, then the connection drops: its stops are never
        /// saved and the reply never arrives.
        var rowOnlyNextSave: Bool {
            get { lock.withLock { _rowOnlyNextSave } }
            set { lock.withLock { _rowOnlyNextSave = newValue } }
        }
        /// The first `syncNight` takes half a second to answer.
        var slowFirstCall: Bool {
            get { lock.withLock { _slowFirstCall } }
            set { lock.withLock { _slowFirstCall = newValue } }
        }
        var rows: [String: Row] { lock.withLock { _rows } }
        /// Stop ids saved on each night.
        var stops: [String: [String]] { lock.withLock { _stops } }
        /// Ids of rows created (not updated) by a save.
        var inserts: [String] { lock.withLock { _inserts } }
        /// Every `syncNight`, with the account signed in when it was sent.
        var calls: [(id: String, account: String?)] { lock.withLock { _calls } }
        var rankWrites: [[String]] { lock.withLock { _rankWrites } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            let me = SupabaseAPI.shared.userId
            let slow = lock.withLock { () -> Bool in
                let slow = _slowFirstCall && _calls.isEmpty
                _calls.append((id, me))
                return slow
            }
            if slow { try? await Task.sleep(nanoseconds: 500_000_000) }
            if offline { throw URLError(.notConnectedToInternet) }
            let lost = lock.withLock { () -> Bool in
                if _rows[id] == nil { _inserts.append(id) }
                _rows[id] = Row(title: title, person: person, ownerId: me)
                if _rowOnlyNextSave {
                    _rowOnlyNextSave = false
                    return true
                }
                let saved = _stops[id] ?? []
                _stops[id] = saved + stops.map(\.id).filter { !saved.contains($0) }
                let lost = _loseNextReply
                _loseNextReply = false
                return lost
            }
            if lost { throw URLError(.networkConnectionLost) }
            return []
        }
        func deleteNight(id: String) async throws {
            if offline { throw URLError(.notConnectedToInternet) }
            lock.withLock { _ = _rows.removeValue(forKey: id) }
        }
        func removeDeletedNightFiles() async {}
        func leaveNight(id: String) async throws {}
        func rejoinNight(id: String) async throws -> Bool { false }
        func leftNights() async throws -> [LeftNightRow] { [] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            if offline { throw URLError(.notConnectedToInternet) }
            lock.withLock { _rankWrites.append(nights.sorted { $0.rankIndex < $1.rankIndex }.map(\.id)) }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let accountA = "77777777-7777-4777-8777-777777777777"
    private let accountB = "88888888-8888-4888-8888-888888888888"
    private let old = "11111111-1111-4111-8111-111111111111"
    private let night = "33333333-3333-4333-8333-333333333333"
    private let stop = "44444444-4444-4444-8444-444444444444"
    private let friend = "55555555-5555-4555-8555-555555555555"
    private var folder: URL!
    private var store: UnsentNightStore!

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        signIn(accountA)
        UserDefaults.standard.set("tester", forKey: "sb.username")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnsentNightDurabilityTests-\(UUID().uuidString)", isDirectory: true)
        store = UnsentNightStore(folder: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        try? FileManager.default.removeItem(at: folder)
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func signIn(_ uid: String) { UserDefaults.standard.set(uid, forKey: "sb.uid") }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// The server's library: one older night, already saved.
    private func serverLibrary(including extra: Bool = false) -> MyLibrary {
        var db = emptyDatabase()
        db.evenings[old] = Evening(id: old, title: "Tacos night", person: "Sam", date: "2026-12-01", stopIds: [])
        db.eveningRank = [old]
        db.eveningBucket = [old: .fine]
        if extra {
            db.evenings[night] = Evening(id: night, title: "Offline night", person: "", date: "2026-12-09", stopIds: [])
            db.eveningRank.insert(night, at: 0)
            db.eveningBucket[night] = .loved
        }
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    /// A launch: a new model on the same folder, with the server's library loaded.
    private func launch(_ server: TableServer, library: MyLibrary? = nil) -> AppModel {
        let m = AppModel(unsentStore: store)
        m.editNightServer = server
        m.finishLoad(library ?? serverLibrary(), editsAtStart: 0)
        return m
    }

    /// Logs a new night (loved, ranked #1, one stop) on `m`.
    private func logNight(_ m: AppModel, photos: [UIImage] = []) {
        var db = m.db
        db.items[stop] = Venue(id: stop, name: "Dante", category: .drinks, eveningId: night,
                               bucket: .loved, timeMinutes: 20 * 60)
        db.catRanks[.drinks, default: []].insert(stop, at: 0)
        db.evenings[night] = Evening(id: night, title: "Offline night", person: "", date: "2026-12-09", stopIds: [stop])
        db.eveningRank.insert(night, at: 0)
        db.eveningBucket[night] = .loved
        m.commit(db, addedId: night, pendingPhotos: photos)
    }

    private func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    // MARK: Offline, relaunch, online

    func testANightLoggedOfflineReachesTheServerOnceAfterARelaunch() async {
        let server = TableServer()
        server.offline = true
        let first = launch(server)
        logNight(first)
        await waitUntil { first.syncMessage != nil }
        XCTAssertEqual(first.unsavedNights, [night])
        XCTAssertEqual(store.nights(for: accountA).map(\.nightId), [night], "kept on disk")
        XCTAssertTrue(server.rows.isEmpty)

        // The app is closed. Next launch, back online.
        server.offline = false
        let second = launch(server)
        XCTAssertNotNil(second.db.evenings[night], "the night is back in your nights straight away")
        XCTAssertEqual(second.db.eveningRank, [night, old], "in the place it was ranked")
        XCTAssertEqual(second.db.catRanks[.drinks], [stop])
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }

        XCTAssertEqual(Array(server.rows.keys), [night], "exactly one night on the server")
        XCTAssertEqual(server.inserts, [night])
        XCTAssertEqual(server.rows[night]?.title, "Offline night")
        XCTAssertEqual(server.rankWrites.last, [night, old], "the other nights' places follow")

        // More triggers, and another launch: nothing is sent again.
        second.connectionCameBack()
        second.retryUnsavedNightsQuietly()
        second.retryUnsavedNights()
        await second.serverWritesDone()
        let third = launch(server, library: serverLibrary(including: true))
        await third.serverWritesDone()
        XCTAssertEqual(server.calls.count, 2, "the offline try and the one that landed")
        XCTAssertEqual(server.rows.count, 1)
        XCTAssertEqual(third.db.eveningRank, [night, old])
    }

    /// Still offline at the next launch: the night stays kept, with Try again on the banner.
    func testStillOfflineAfterARelaunchKeepsTheNight() async {
        let server = TableServer()
        server.offline = true
        let first = launch(server)
        logNight(first)
        await waitUntil { first.syncMessage != nil }

        let second = launch(server)
        await second.serverWritesDone()
        await waitUntil { second.bannerRetriesNights }
        XCTAssertEqual(second.unsavedNights, [night])
        XCTAssertEqual(store.nights(for: accountA).count, 1)

        server.offline = false
        second.retryUnsavedNights()
        await waitUntil { second.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.inserts, [night])
    }

    // MARK: Without a tap

    func testReconnectSendsTheNightAndClearsTheBanner() async {
        let server = TableServer()
        server.offline = true
        let m = launch(server)
        logNight(m)
        await waitUntil { m.bannerRetriesNights }

        server.offline = false
        m.connectionCameBack()
        await waitUntil { m.unsavedNights.isEmpty }
        XCTAssertEqual(server.inserts, [night])
        XCTAssertNil(m.syncMessage, "the night landed, so its banner goes")
        XCTAssertTrue(store.nights(for: accountA).isEmpty)
    }

    func testComingToTheForegroundSendsTheNight() async {
        let server = TableServer()
        server.offline = true
        let m = launch(server)
        logNight(m)
        await waitUntil { m.bannerRetriesNights }
        m.syncMessage = nil

        // Still offline: a quiet try that fails puts nothing back on the dismissed banner.
        m.retryUnsavedNightsQuietly()
        await m.serverWritesDone()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(m.syncMessage)
        XCTAssertEqual(m.unsavedNights, [night])

        server.offline = false
        m.retryUnsavedNightsQuietly()
        await waitUntil { m.unsavedNights.isEmpty }
        XCTAssertEqual(server.inserts, [night])
    }

    // MARK: Never twice

    /// Every trigger fires while the first save is still on its way: none sends it again.
    func testTriggersDuringASlowSaveSendNothingTwice() async {
        let server = TableServer()
        server.slowFirstCall = true
        let m = launch(server)
        logNight(m)
        await waitUntil { server.calls.count == 1 }
        m.retryUnsavedNights()
        m.retryUnsavedNightsQuietly()
        m.connectionCameBack()
        await m.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.calls.count, 1)
        XCTAssertEqual(server.rows.count, 1)
        XCTAssertTrue(m.unsavedNights.isEmpty)
    }

    /// The save landed but its reply was lost. The try again finds the night there (an update,
    /// not a second night), and a relaunch whose library has it sends nothing.
    func testALostReplyNeverMakesASecondNight() async {
        let server = TableServer()
        server.loseNextReply = true
        let m = launch(server)
        logNight(m)
        await waitUntil { m.bannerRetriesNights }
        XCTAssertEqual(m.unsavedNights, [night])

        m.connectionCameBack()
        await waitUntil { m.unsavedNights.isEmpty }
        XCTAssertEqual(server.inserts, [night], "one insert; the second try updated it")
        XCTAssertEqual(server.rows.count, 1)

        let next = launch(server, library: serverLibrary(including: true))
        await next.serverWritesDone()
        XCTAssertEqual(server.calls.count, 2)
    }

    /// The app was closed after the save landed but before the phone heard: the next launch's
    /// library has the night. The library can't show whether all of it landed, so the kept copy
    /// is sent again in full, as an update (it used to be dropped unsent: review of #252, finding 1).
    func testAKeptNightTheServerAlreadyHasIsSentAgainAsAnUpdate() async {
        let server = TableServer()
        server.loseNextReply = true
        let first = launch(server)
        logNight(first)
        await waitUntil { first.bannerRetriesNights }
        XCTAssertEqual(store.nights(for: accountA).count, 1)

        let second = launch(server, library: serverLibrary(including: true))
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.calls.count, 2)
        XCTAssertEqual(server.inserts, [night], "an update, not a second night")
        XCTAssertEqual(server.rows.count, 1)
        XCTAssertEqual(server.stops[night], [stop], "the stop isn't saved twice")
        XCTAssertEqual(second.db.eveningRank, [night, old], "listed once")
    }

    /// Regression (review of #252, finding 1): the night row landed, then the connection dropped
    /// before its stops were saved, and the app was closed. The next launch's library has the
    /// night with no stops. The kept record used to be dropped there, and the stops with it; now
    /// the night is sent again through `syncNight`, and its stops reach the server.
    func testANightRowSavedWithoutItsStopsGetsThemAfterARelaunch() async {
        let server = TableServer()
        server.rowOnlyNextSave = true
        let first = launch(server)
        logNight(first)
        await waitUntil { first.bannerRetriesNights }
        XCTAssertNotNil(server.rows[night], "the night row landed")
        XCTAssertNil(server.stops[night], "its stop didn't")

        // Closed before anything sent it again. The library has the row, with no stops.
        let second = launch(server, library: serverLibrary(including: true))
        XCTAssertEqual(second.db.evenings[night]?.stopIds, [stop], "the kept stop is back in the night")
        XCTAssertEqual(second.db.catRanks[.drinks], [stop])
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }

        XCTAssertEqual(server.stops[night], [stop], "the stop reached the server")
        XCTAssertEqual(server.calls.count, 2)
        XCTAssertEqual(server.inserts, [night], "an update, not a second night")
        XCTAssertEqual(second.db.eveningRank, [night, old], "listed once")
    }

    // MARK: Accounts

    func testAnotherAccountNeverSendsIt() async {
        let server = TableServer()
        server.offline = true
        let a = launch(server)
        logNight(a)
        await waitUntil { a.bannerRetriesNights }

        // B signs in on this phone, online.
        signIn(accountB)
        server.offline = false
        a.connectionCameBack()
        a.retryUnsavedNights()
        await a.serverWritesDone()
        let b = launch(server)
        await b.serverWritesDone()
        XCTAssertNil(b.db.evenings[night], "B never sees A's night")
        XCTAssertTrue(b.unsavedNights.isEmpty)
        XCTAssertEqual(server.calls.count, 1, "only A's offline try")
        XCTAssertEqual(store.nights(for: accountA).count, 1, "still kept for A")
        XCTAssertTrue(store.nights(for: accountB).isEmpty)

        // A signs back in: the night goes, under A.
        signIn(accountA)
        let again = launch(server)
        await again.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.calls.map(\.account), [accountA, accountA])
        XCTAssertEqual(server.rows[night]?.ownerId, accountA)
    }

    func testDeleteAccountsRecordsOnlyGoWithIt() {
        let a = unsentNight(serverLibrary(including: true).db, nightId: night, ownerId: accountA,
                            taggedFromNightId: nil, tags: [], photoFiles: [])!
        let b = UnsentNight(version: a.version, ownerId: accountB, evening: a.evening, stops: a.stops,
                            highlights: a.highlights, bucket: a.bucket, rankIndex: a.rankIndex,
                            stopRanks: a.stopRanks, taggedFromNightId: nil, tags: [], photoFiles: [],
                            savedAt: a.savedAt)
        XCTAssertTrue(store.save(a))
        XCTAssertTrue(store.save(b))
        store.removeAll(ownerId: accountA)
        XCTAssertTrue(store.nights(for: accountA).isEmpty)
        XCTAssertEqual(store.nights(for: accountB).count, 1)
    }

    // MARK: What follows the night

    func testPhotosFollowTheNightAfterARelaunch() async {
        let server = TableServer()
        server.offline = true
        let first = launch(server)
        logNight(first, photos: [photo(), photo()])
        await waitUntil { first.bannerRetriesNights }
        XCTAssertEqual(store.nights(for: accountA).first?.photoFiles.count, 2)
        XCTAssertFalse(StubNetwork.requests.contains { $0.path.hasPrefix("/storage/") },
                       "no photo goes before its night")

        server.offline = false
        let second = launch(server)
        await second.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasPrefix("/storage/v1/object/night-photos/") }.count, 2)
        let left = (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []
        XCTAssertTrue(left.filter { $0.hasSuffix(".jpg") }.isEmpty, "the photo files go with the record: \(left)")
    }

    /// The kept record as it was on disk when a request went out: what a relaunch would find if
    /// the app were closed right then.
    private final class RecordAtRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var _seen: [(path: String, method: String, record: UnsentNight?)] = []
        func add(_ path: String, _ method: String, _ record: UnsentNight?) {
            lock.withLock { _seen.append((path, method, record)) }
        }
        var seen: [(path: String, method: String, record: UnsentNight?)] { lock.withLock { _seen } }
    }

    /// Regression (review of #252, finding 2): the night's photos went up, then "who was there"
    /// ran, and only then did the record go. Closed anywhere in between, even partway through the
    /// photos, the next launch uploaded every photo again (each upload adds a `night_photos` row,
    /// so the night showed them twice). Now each photo leaves the record as soon as it lands.
    func testAPhotoThatLandedIsNeverSentAgainAfterARelaunch() async {
        let store = self.store!
        let nightId = night
        let owner = accountA
        let snapshots = RecordAtRequest()
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/storage/v1/object/night-photos/") || path == "/rest/v1/nights" {
                snapshots.add(path, rq.httpMethod ?? "", store.night(nightId, ownerId: owner))
            }
            return (200, "[]")
        }
        let server = TableServer()
        let first = launch(server)
        logNight(first, photos: [photo(), photo()])
        // Who was there waits for the night's save, so it runs after the photos.
        first.addPeople(nightId: night, person: "Maya", friends: [])
        await first.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }

        let uploads = snapshots.seen.filter { $0.path.hasPrefix("/storage/") }
        XCTAssertEqual(uploads.count, 2)
        XCTAssertEqual(uploads.map { $0.record?.photoFiles.count }, [2, 1],
                       "the first photo left the record as soon as it landed")
        let whoWasThere = snapshots.seen.first { $0.path == "/rest/v1/nights" && $0.method == "PATCH" }
        let keptThen = try? XCTUnwrap(whoWasThere?.record, "the record is still kept while who was there saves")
        XCTAssertEqual(keptThen?.photoFiles, [], "every photo is up, so none is left to send")

        // The app is closed right then: the next launch finds the record as it was.
        guard let keptThen else { return }
        XCTAssertTrue(store.save(keptThen))
        let second = launch(server, library: serverLibrary(including: true))
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty && store.nights(for: accountA).isEmpty }
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasPrefix("/storage/v1/object/night-photos/") }.count, 2,
                       "no photo is uploaded twice")
        XCTAssertEqual(server.inserts, [night])
        XCTAssertEqual(server.rows[night]?.person, "Maya")
    }

    /// Delete night (#243) on a night whose first save failed: it goes from the phone, its kept
    /// record and photos with it, and nothing sends it again (reconnect, foreground, Try again or
    /// the next launch). Without this, the night came back on the server after it was deleted.
    func testADeletedNightThatNeverSavedIsNotSentAgain() async {
        let server = TableServer()
        server.offline = true
        let m = launch(server)
        m.nightExitServer = server
        logNight(m, photos: [photo()])
        await waitUntil { m.bannerRetriesNights }
        XCTAssertEqual(store.nights(for: accountA).count, 1)

        let failure = await m.deleteNight(night)
        XCTAssertNil(failure)
        XCTAssertNil(m.db.evenings[night])
        XCTAssertTrue(store.nights(for: accountA).isEmpty, "the kept record goes with the night")
        let left = (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []
        XCTAssertTrue(left.filter { $0.hasSuffix(".jpg") }.isEmpty, "and its photos: \(left)")

        server.offline = false
        m.connectionCameBack()
        m.retryUnsavedNightsQuietly()
        m.retryUnsavedNights()
        await m.serverWritesDone()
        let next = launch(server)
        await next.serverWritesDone()
        XCTAssertNil(next.db.evenings[night])
        XCTAssertEqual(server.calls.count, 1, "only the offline try")
        XCTAssertTrue(server.rows.isEmpty)
    }

    /// Friends tagged in the add flow, and who was there, are kept with the night.
    func testTagsAndWhoWasThereAreKept() async {
        let server = TableServer()
        server.offline = true
        let m = launch(server)
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: nil)], nightId: night)
        logNight(m)
        await waitUntil { m.bannerRetriesNights }
        m.addPeople(nightId: night, person: "Maya", friends: [])
        let kept = store.nights(for: accountA).first
        XCTAssertEqual(kept?.evening.person, "Maya")
        XCTAssertEqual(kept?.tags, [PendingNightTag(taggedUserId: friend, stopIndex: nil)])

        _ = NightTagQueue.shared.take(nightId: night)
        server.offline = false
        let next = launch(server)
        XCTAssertEqual(NightTagQueue.shared.peek(nightId: night).isEmpty, false,
                       "staged again for the night's save")
        await next.serverWritesDone()
        await waitUntil { store.nights(for: accountA).isEmpty }
        XCTAssertEqual(server.rows[night]?.person, "Maya")
    }

    // MARK: Back online

    func testConnectionWatchPostsOnceWhenTheServerAnswersAgain() {
        var posts = 0
        let watch = ConnectionWatch(post: { posts += 1 })
        watch.requestAnswered()
        XCTAssertEqual(posts, 0, "never offline")
        watch.requestFailed(URLError(.badServerResponse))
        watch.requestAnswered()
        XCTAssertEqual(posts, 0, "not a connection error")
        watch.requestFailed(URLError(.notConnectedToInternet))
        watch.requestFailed(URLError(.timedOut))
        watch.requestAnswered()
        watch.requestAnswered()
        XCTAssertEqual(posts, 1)
        watch.pathChanged(satisfied: false)
        watch.pathChanged(satisfied: true)
        XCTAssertEqual(posts, 2)
    }
}
