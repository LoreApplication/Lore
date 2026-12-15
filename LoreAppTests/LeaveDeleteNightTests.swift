import XCTest
import LoreCore
@testable import LoreApp

private let nightA = "a1a1a1a1-1111-4111-8111-111111111111"
private let nightB = "b2b2b2b2-2222-4222-8222-222222222222"
private let stopA = "a1a1a1a1-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
private let stopB = "b2b2b2b2-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
private let friendsNight = "c3c3c3c3-3333-4333-8333-333333333333"

/// Delete night in `AppModel`: the night leaves the phone only once the server has deleted it.
/// The servers are fakes, so nothing goes over the network.
@MainActor
final class DeleteNightModelTests: XCTestCase {

    /// Both servers in one, so the order of their calls shows.
    private final class FakeServer: EditNightServer, NightExitServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        private var _rankedNights: [[String: Int]] = []
        var deleteError: Error? = nil
        var saveError: Error? = nil

        var calls: [String] { lock.withLock { _calls } }
        var rankedNights: [[String: Int]] { lock.withLock { _rankedNights } }
        private func log(_ call: String) { lock.withLock { _calls.append(call) } }

        func deleteNight(id: String) async throws {
            log("deleteNight \(id)")
            if let deleteError { throw deleteError }
        }
        func removeDeletedNightFiles() async { log("removeFiles") }
        func leaveNight(id: String) async throws { log("leaveNight \(id)") }
        func rejoinNight(id: String) async throws -> Bool { log("rejoinNight \(id)"); return true }
        func leftNights() async throws -> [LeftNightRow] { [] }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            log("syncNight \(id)")
            if let saveError { throw saveError }
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            log("updateNight \(id)")
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { log("saveEditedStops") }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            log("ranks")
            lock.withLock {
                _rankedNights.append(Dictionary(uniqueKeysWithValues: nights.map { ($0.id, $0.rankIndex) }))
            }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { log("saveRankedNewStop") }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private var savedCopies: [String: String] = [:]

    override func setUp() async throws {
        savedCopies = RankedCopies.all
        RankedCopies.all = [:]
    }

    override func tearDown() async throws { RankedCopies.all = savedCopies }

    private func database(_ ids: [(night: String, stop: String)]) -> AppDatabase {
        var db = emptyDatabase()
        for (night, stop) in ids {
            db.items[stop] = Venue(id: stop, name: "Stop", category: .dinner, eveningId: night, bucket: .loved)
            db.evenings[night] = Evening(id: night, title: "Night", person: "", date: "2026-12-01", stopIds: [stop])
            db.catRanks[.dinner, default: []].append(stop)
            db.eveningRank.append(night)
            db.eveningBucket[night] = .loved
        }
        return db
    }

    private func model(_ server: FakeServer) -> AppModel {
        let m = AppModel()
        m.db = database([(nightA, stopA), (nightB, stopB)])
        m.editNightServer = server
        m.nightExitServer = server
        return m
    }

    func testDeletedNightLeavesThePhoneThenRanksThenFiles() async {
        let server = FakeServer()
        let m = model(server)
        RankedCopies.record(source: friendsNight, copy: nightA)

        let failure = await m.deleteNight(nightA)
        XCTAssertNil(failure)
        XCTAssertNil(m.db.evenings[nightA])
        XCTAssertNil(m.db.items[stopA])
        XCTAssertEqual(m.db.eveningRank, [nightB])
        XCTAssertNil(RankedCopies.copy(of: friendsNight), "a deleted copy can't be compared")

        await m.serverWritesDone()
        XCTAssertEqual(server.calls, ["deleteNight \(nightA)", "ranks", "removeFiles"])
        XCTAssertEqual(server.rankedNights.last, [nightB: 0], "the night below moves up")
    }

    func testFailedDeleteKeepsTheNightAndSaysSo() async {
        let server = FakeServer()
        server.deleteError = URLError(.notConnectedToInternet)
        let m = model(server)
        RankedCopies.record(source: friendsNight, copy: nightA)

        let failure = await m.deleteNight(nightA)
        XCTAssertEqual(failure, "No connection. Try again.")
        XCTAssertNotNil(m.db.evenings[nightA])
        XCTAssertNotNil(m.db.items[stopA])
        XCTAssertEqual(m.db.eveningRank, [nightA, nightB])
        XCTAssertNotNil(RankedCopies.copy(of: friendsNight))

        await m.serverWritesDone()
        XCTAssertEqual(server.calls, ["deleteNight \(nightA)"], "no ranks or files are touched")
    }

    func testDeleteWaitsForAnEarlierEdit() async {
        let server = FakeServer()
        let m = model(server)
        m.updateNight(eveningId: nightA, title: "Renamed", person: "", date: "2026-12-01", stops: [])
        _ = await m.deleteNight(nightA)
        let calls = server.calls
        XCTAssertEqual(calls.first, "updateNight \(nightA)")
        XCTAssertLessThan(calls.firstIndex(of: "ranks") ?? .max,
                          calls.firstIndex(of: "deleteNight \(nightA)") ?? -1)
    }

    func testNightWithALocalIdGoesWithoutTheServer() async {
        let server = FakeServer()
        let m = model(server)
        m.db = database([("id1001", "id1002"), (nightB, stopB)])
        let failure = await m.deleteNight("id1001")
        XCTAssertNil(failure)
        XCTAssertEqual(m.db.eveningRank, [nightB])
        await m.serverWritesDone()
        XCTAssertEqual(server.calls, [])
    }

    /// Its first save failed, so it is only on this phone. The delete works offline too.
    func testNightThatNeverSavedGoesEvenOffline() async {
        let server = FakeServer()
        server.saveError = URLError(.notConnectedToInternet)
        server.deleteError = URLError(.notConnectedToInternet)
        let m = AppModel()
        m.editNightServer = server
        m.nightExitServer = server
        m.commit(database([(nightA, stopA)]), addedId: nightA)

        let early = await m.deleteNight(nightA)
        XCTAssertEqual(early, "This night is still saving. Give it a moment, then try again.")
        XCTAssertNotNil(m.db.evenings[nightA])

        await m.serverWritesDone()
        // The save's last part runs after its queue turn; it ends by showing the banner.
        let deadline = Date().addingTimeInterval(5)
        while m.syncMessage == nil && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }

        let failure = await m.deleteNight(nightA)
        XCTAssertNil(failure)
        XCTAssertNil(m.db.evenings[nightA])
    }
}

/// The requests `delete_night` and `leave_night` make, against `StubNetwork`.
@MainActor
final class LeaveDeleteNightAPITests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private let uid = "d4d4d4d4-4444-4444-8444-444444444444"
    private var leftKey: String { "lore.deletedNightFiles.\(uid)" }
    private var saved: [String: Any] = [:]
    private var savedCopies: [String: String] = [:]

    /// The fake server's Storage, and what was asked of it.
    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var _files: [String]
        private var _requests: [String] = []
        private var _refuses: Bool
        init(files: [String], refuses: Bool = false) { _files = files; _refuses = refuses }

        var files: [String] { lock.withLock { _files } }
        var requests: [String] { lock.withLock { _requests } }
        func accept() { lock.withLock { _refuses = false } }

        func answer(_ rq: URLRequest) -> (Int, String) {
            let path = rq.url?.path ?? ""
            let method = rq.httpMethod ?? "GET"
            return lock.withLock {
                if path == "/rest/v1/rpc/delete_night" {
                    _requests.append("rpc")
                    let rows = _files.map { #"{"bucket_id":"night-photos","name":"\#($0)"}"# }
                    return (200, "[\(rows.joined(separator: ","))]")
                }
                if method == "DELETE", path == "/storage/v1/object/night-photos" {
                    _requests.append("files")
                    if _refuses { return (500, #"{"message":"boom"}"#) }
                    _files = []
                    return (200, "[]")
                }
                return (200, "[]")   // error reports
            }
        }
    }

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        savedCopies = RankedCopies.all
        RankedCopies.all = [:]
        LeftNightsStore.shared.removeAll()
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        UserDefaults.standard.removeObject(forKey: leftKey)
        RankedCopies.all = savedCopies
        LeftNightsStore.shared.removeAll()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    func testFilesAreRemovedAndTheNightComesOffTheList() async throws {
        let storage = Storage(files: ["\(uid)/\(nightA)/p1.jpg", "\(uid)/\(nightA)/\(stopA)/p2.jpg"])
        StubNetwork.start { storage.answer($0) }

        try await SupabaseAPI.shared.deleteNight(id: nightA)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: leftKey), [nightA],
                       "remembered before any file is touched, in case the app closes")

        await SupabaseAPI.shared.removeDeletedNightFiles()
        XCTAssertEqual(storage.files, [])
        XCTAssertEqual(storage.requests, ["rpc", "rpc", "files", "rpc"], "checked again after removing")
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: leftKey))
    }

    func testFilesThatFailAreTriedAgainLater() async throws {
        let storage = Storage(files: ["\(uid)/\(nightA)/p1.jpg"], refuses: true)
        StubNetwork.start { storage.answer($0) }

        try await SupabaseAPI.shared.deleteNight(id: nightA)
        await SupabaseAPI.shared.removeDeletedNightFiles()
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: leftKey), [nightA])

        storage.accept()
        await SupabaseAPI.shared.removeDeletedNightFiles()
        XCTAssertEqual(storage.files, [])
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: leftKey))
    }

    /// The cleanup calls `delete_night`, so a night whose delete failed must never be on its list.
    func testFailedDeleteIsNotRetriedByTheCleanup() async {
        StubNetwork.start { _ in (500, #"{"code":"XX000","message":"boom"}"#) }
        do {
            try await SupabaseAPI.shared.deleteNight(id: nightA)
            XCTFail("expected an error")
        } catch {}
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: leftKey))
    }

    func testLeavingUnlinksTheCopyOnlyOnceTheServerHasDoneIt() async {
        RankedCopies.record(source: friendsNight, copy: nightA)
        StubNetwork.start { _ in (404, #"{"code":"PGRST202","message":"no function"}"#) }
        let off = await leaveFriendsNight(id: friendsNight)
        XCTAssertEqual(off, "Leaving nights isn't switched on yet.")
        XCTAssertNotNil(RankedCopies.copy(of: friendsNight))
        XCTAssertTrue(LeftNightsStore.shared.nights.isEmpty, "no way back is offered from a night you're still on")
        StubNetwork.stop()

        StubNetwork.start { _ in (204, "") }
        let failure = await leaveFriendsNight(id: friendsNight)
        XCTAssertNil(failure)
        // Filtered: the first try's error report may go out meanwhile.
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/rpc/leave_night" }.count, 1)
        XCTAssertNil(RankedCopies.copy(of: friendsNight))
        XCTAssertEqual(LeftNightsStore.shared.nights.left(friendsNight)?.actionTitle, "Undo")
        XCTAssertEqual(LeftNightsStore.shared.nights.left(copy: nightA)?.nightId, friendsNight)
    }

    // MARK: Rejoin

    func testUndoPutsYouBackAndLinksYourCopyAgain() async {
        RankedCopies.record(source: friendsNight, copy: nightA)
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/rpc/rejoin_night" ? (200, "true") : (204, "")
        }
        _ = await leaveFriendsNight(id: friendsNight)
        let failure = await rejoinFriendsNight(id: friendsNight)
        XCTAssertNil(failure)
        XCTAssertTrue(LeftNightsStore.shared.nights.isEmpty)
        XCTAssertEqual(RankedCopies.copy(of: friendsNight), nightA, "the two can be compared again")
    }

    /// The server answers false without saying why (gone, private, blocked).
    func testARefusedOrFailedRejoinKeepsTheWayBack() async {
        LeftNightsStore.shared.left(friendsNight, copy: nightA)
        StubNetwork.start { _ in (200, "false") }
        let refused = await rejoinFriendsNight(id: friendsNight)
        XCTAssertEqual(refused, "You can't rejoin this night right now.")
        StubNetwork.stop()

        StubNetwork.start { _ in (404, #"{"code":"PGRST202","message":"no function"}"#) }
        let off = await rejoinFriendsNight(id: friendsNight)
        XCTAssertEqual(off, "Rejoining nights isn't switched on yet.")
        XCTAssertNotNil(LeftNightsStore.shared.nights.left(friendsNight))
        XCTAssertNil(RankedCopies.copy(of: friendsNight))
    }

    /// After a relaunch, or on another phone, the server's list brings Rejoin back.
    func testTheListFromTheServerOffersRejoin() async {
        let rows = #"[{"night_id":"\#(friendsNight)","copy_id":"\#(nightA)"},{"night_id":"\#(nightB)","copy_id":null}]"#
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/rpc/my_left_nights" ? (200, rows) : (200, "true")
        }
        await LeftNightsStore.shared.refresh()
        XCTAssertEqual(LeftNightsStore.shared.nights.left(friendsNight)?.actionTitle, "Rejoin")
        XCTAssertEqual(LeftNightsStore.shared.nights.left(nightB)?.copyIds, [])

        let failure = await rejoinFriendsNight(id: friendsNight)
        XCTAssertNil(failure)
        XCTAssertEqual(RankedCopies.copy(of: friendsNight), nightA)
        XCTAssertNil(LeftNightsStore.shared.nights.left(friendsNight))
        XCTAssertNotNil(LeftNightsStore.shared.nights.left(nightB))
    }

    func testAFailedRefreshKeepsWhatIsThere() async {
        LeftNightsStore.shared.left(friendsNight, copy: nil)
        StubNetwork.start { _ in (404, #"{"code":"PGRST202","message":"no function"}"#) }
        await LeftNightsStore.shared.refresh()
        XCTAssertEqual(LeftNightsStore.shared.nights.left(friendsNight)?.actionTitle, "Undo")
    }

    /// A list asked for before you left a night answers without it. It must not take Undo away.
    func testAListAskedForBeforeLeavingIsDropped() async {
        final class SlowServer: NightExitServer, @unchecked Sendable {
            func deleteNight(id: String) async throws {}
            func removeDeletedNightFiles() async {}
            func leaveNight(id: String) async throws {}
            func rejoinNight(id: String) async throws -> Bool { true }
            func leftNights() async throws -> [LeftNightRow] {
                await MainActor.run { LeftNightsStore.shared.left(friendsNight, copy: nil) }
                return []
            }
        }
        await LeftNightsStore.shared.refresh(server: SlowServer())
        XCTAssertNotNil(LeftNightsStore.shared.nights.left(friendsNight))
    }

    func testTheCardsTaggedFriendsFollowLeaveAndUndo() {
        let sam = FeedTaggedFriend(id: "friend-1", username: "sam", avatarURL: nil)
        let me = FeedTaggedFriend(id: uid.uppercased(), username: "tester", avatarURL: "https://example.test/a.jpg")
        let left = taggedFriends([me, sam], me: uid, username: "tester", on: false)
        XCTAssertEqual(left.map(\.username), ["sam"])
        let back = taggedFriends(left, me: uid, username: "tester", on: true)
        XCTAssertEqual(back.map(\.username), ["sam", "tester"])
        XCTAssertEqual(back.last?.id, uid)
        XCTAssertEqual(taggedFriends(back, me: uid, username: "tester", on: true).count, 2, "never twice")
    }

    func testFailureLinesArePlain() {
        let missing = SupabaseAPI.Err.http(status: 404, code: "PGRST202", message: "raw")
        let raw = SupabaseAPI.Err.http(status: 500, code: "XX000", message: "raw")
        XCTAssertEqual(nightExitFailureMessage(missing, .delete), "Deleting nights isn't switched on yet.")
        XCTAssertEqual(nightExitFailureMessage(raw, .delete), "Couldn't delete this night. Try again.")
        XCTAssertEqual(nightExitFailureMessage(raw, .leave), "Couldn't leave this night. Try again.")
        XCTAssertEqual(nightExitFailureMessage(raw, .rejoin), "Couldn't rejoin this night. Try again.")
        XCTAssertEqual(nightExitFailureMessage(URLError(.timedOut), .leave), "No connection. Try again.")
    }
}
