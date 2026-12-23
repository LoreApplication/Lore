import XCTest
import LoreCore
@testable import LoreApp

/// A bar with no signal, in the app: an Edit Night that couldn't be sent is kept and sent later, a
/// reply that never arrives doesn't make anything twice, switches flipped quickly end up on the
/// server as they are on screen, and nothing of one account's goes out or shows under the next.
///
/// Servers are stand-ins and direct calls go to `StubNetwork`: nothing leaves the test.
@MainActor
final class OfflineResilienceTests: XCTestCase {

    /// Takes edits of nights by id. Offline, every write fails the way a dropped connection does.
    private final class EditServer: EditNightServer, NightExitServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _offline = false
        private var _titles: [String: String] = [:]
        private var _tries = 0
        private var _created: [String] = []
        private var _rankWrites = 0
        private var _ranksStarted = 0
        private var _holdRanks = false
        private var _failNextRanks = false
        private var _saveNotes: [String] = []

        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        /// The title each night has on the server, for the nights edited.
        var titles: [String: String] { lock.withLock { _titles } }
        /// Edits tried, landed or not.
        var tries: Int { lock.withLock { _tries } }
        /// Nights sent as new ones.
        var created: [String] { lock.withLock { _created } }
        /// Rankings saved.
        var rankWrites: Int { lock.withLock { _rankWrites } }
        /// Rankings tried, saved or not.
        var ranksStarted: Int { lock.withLock { _ranksStarted } }
        /// While on, a write of the rankings stays out. Its answer is the one for when it was sent.
        var holdRanks: Bool {
            get { lock.withLock { _holdRanks } }
            set { lock.withLock { _holdRanks = newValue } }
        }
        /// The next write of the rankings loses the connection.
        func failNextRanks() { lock.withLock { _failNextRanks = true } }
        /// Lines a new night's save comes back with.
        var saveNotes: [String] {
            get { lock.withLock { _saveNotes } }
            set { lock.withLock { _saveNotes = newValue } }
        }

        private func connect() throws {
            if offline { throw URLError(.notConnectedToInternet) }
        }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            try connect()
            return lock.withLock {
                _created.append(id)
                return _saveNotes
            }
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            lock.withLock { _tries += 1 }
            try connect()
            lock.withLock { _titles[id] = title }
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { try connect() }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            let fails = lock.withLock {
                _ranksStarted += 1
                defer { _failNextRanks = false }
                return _offline || _failNextRanks
            }
            while holdRanks { try? await Task.sleep(nanoseconds: 2_000_000) }
            if fails { throw URLError(.notConnectedToInternet) }
            lock.withLock { _rankWrites += 1 }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { try connect() }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
        func deleteNight(id: String) async throws { try connect() }
        func removeDeletedNightFiles() async {}
        func leaveNight(id: String) async throws {}
        func rejoinNight(id: String) async throws -> Bool { false }
        func leftNights() async throws -> [LeftNightRow] { [] }
    }

    /// Holds who was at each stop until it is let go.
    private final class HeldStopPeople: OverlapService, @unchecked Sendable {
        private let lock = NSLock()
        private var _held = true
        private var _started = false
        var started: Bool { lock.withLock { _started } }
        func letGo() { lock.withLock { _held = false } }

        func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
            lock.withLock { _started = true }
            while lock.withLock({ _held }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        }
        func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight { throw Offline() }
        func fetchSharedNight(nightId: String) async throws -> OverlapNight? { nil }
        func linkMyNight(nightId: String) async -> Int { 0 }
        func leaveSharedNight(nightId: String) async throws -> Int { 0 }
    }

    private struct Offline: Error {}

    private var session: TestSession!
    private let me = "77777777-7777-4777-8777-7777777777d1"
    private let other = "88888888-8888-4888-8888-8888888888d1"
    private let night = "11111111-1111-4111-8111-1111111111d1"
    private let suite = "OfflineResilienceTests"
    private var defaults: UserDefaults!
    private var folder: URL!
    private var store: NightOutbox!

    override func setUp() async throws {
        session = .signedIn(me, access: "old-access", refresh: "refresh-1")
        StubNetwork.start { _ in (200, "[]") }
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineResilienceTests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func library(title: String = "Older night") -> MyLibrary {
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: title, person: "", date: "2026-12-01", stopIds: [])
        db.eveningRank = [night]
        db.eveningBucket = [night: .fine]
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    private func launch(_ server: EditServer) -> AppModel {
        let m = AppModel(outbox: store)
        m.editNightServer = server
        m.nightExitServer = server
        m.finishLoad(library(), editsAtStart: 0)
        return m
    }

    private func rename(_ m: AppModel, to title: String) {
        m.updateNight(eveningId: night, title: title, person: "", date: "2026-12-01", stops: [])
    }

    // MARK: Edit Night with no signal

    /// The bug: the banner said the changes didn't save, and nothing ever sent them. The next load
    /// put the old night back.
    func testAnEditMadeOfflineIsKeptAndGoesOnReconnect() async {
        let server = EditServer()
        server.offline = true
        let m = launch(server)
        rename(m, to: "Dante, then the ferry")
        await waitUntil { m.bannerRetriesNights }
        XCTAssertEqual(store.night(night, ownerId: me)?.unsentEdits, 1)
        XCTAssertEqual(m.syncMessage?.contains(AppModel.editSaveLead), true)

        server.offline = false
        m.connectionCameBack()
        await waitUntil { store.nights(for: me).isEmpty }
        XCTAssertEqual(server.titles[night], "Dante, then the ferry")
        XCTAssertTrue(server.created.isEmpty, "an edit is never sent as a new night")
        await waitUntil { m.syncMessage == nil }
    }

    func testAnEditMadeOfflineSurvivesARelaunch() async {
        let server = EditServer()
        server.offline = true
        let first = launch(server)
        rename(first, to: "Dante, then the ferry")
        await waitUntil { first.bannerRetriesNights }

        server.offline = false
        let second = launch(server)
        XCTAssertEqual(second.db.evenings[night]?.title, "Dante, then the ferry",
                       "the library that loaded still has the old title")
        await waitUntil { store.nights(for: me).isEmpty }
        XCTAssertEqual(server.titles[night], "Dante, then the ferry")
    }

    func testTwoEditsOfflineSendTheLastOne() async {
        let server = EditServer()
        server.offline = true
        let m = launch(server)
        rename(m, to: "First try")
        rename(m, to: "Second try")
        await m.serverWritesDone()
        XCTAssertEqual(store.night(night, ownerId: me)?.unsentEdits, 2)

        server.offline = false
        m.connectionCameBack()
        await waitUntil { store.nights(for: me).isEmpty }
        XCTAssertEqual(server.titles[night], "Second try")
    }

    func testAnEditThatLandsLeavesNothingBehind() async {
        let server = EditServer()
        let m = launch(server)
        rename(m, to: "Dante, then the ferry")
        await m.serverWritesDone()
        await waitUntil { store.nights(for: me).isEmpty }
        XCTAssertEqual(server.tries, 1)
        XCTAssertNil(m.syncMessage)
    }

    /// The bug: rankings that didn't save were never sent again.
    func testRankingsThatDidNotSaveGoAgainOnReconnect() async {
        let server = EditServer()
        server.offline = true
        let m = launch(server)
        rename(m, to: "Dante, then the ferry")
        await waitUntil { m.syncMessage?.contains(AppModel.rankSaveLead) == true }
        XCTAssertEqual(server.rankWrites, 0)

        server.offline = false
        m.connectionCameBack()
        await waitUntil { server.rankWrites > 0 }
        await waitUntil { m.syncMessage == nil }
    }

    /// The bug: rankings sent with no signal, whose failure only came after the connection was
    /// back, were never sent again, and "Couldn't save your rankings." stayed up.
    func testRankingsThatFailJustAfterReconnectGoAgain() async {
        let server = EditServer()
        server.offline = true
        server.holdRanks = true
        let m = launch(server)
        rename(m, to: "Dante, then the ferry")
        await waitUntil { m.bannerRetriesNights && server.ranksStarted == 1 }

        server.offline = false
        m.connectionCameBack()
        server.holdRanks = false
        await waitUntil { store.nights(for: me).isEmpty }
        await m.serverWritesDone()
        XCTAssertEqual(server.titles[night], "Dante, then the ferry")
        XCTAssertEqual(server.rankWrites, 1)
        XCTAssertNil(m.syncMessage)
        XCTAssertNil(store.ranks(for: me), "nothing left to send on the next launch")
    }

    /// The bug: the line stayed up after a later save got the rankings through.
    func testALaterSaveOfTheRankingsTakesTheirLineDown() async {
        let server = EditServer()
        server.offline = true
        let m = launch(server)
        rename(m, to: "First try")
        await waitUntil { m.syncMessage?.contains(AppModel.rankSaveLead) == true }

        server.offline = false
        rename(m, to: "Second try")
        await m.serverWritesDone()
        XCTAssertEqual(server.titles[night], "Second try")
        XCTAssertEqual(server.rankWrites, 1)
        XCTAssertNil(m.syncMessage)
    }

    /// A new night says what didn't save only once all of it was tried. Rankings that went through
    /// in the meantime aren't in it.
    func testANewNightDoesNotReportRankingsThatHaveSavedSince() async {
        let server = EditServer()
        server.saveNotes = ["A photo didn't upload."]
        server.holdRanks = true
        let m = AppModel()
        m.editNightServer = server
        m.finishLoad(library(), editsAtStart: 0)
        let new = "33333333-3333-4333-8333-3333333333d1"
        var next = m.db
        next.evenings[new] = Evening(id: new, title: "New night", person: "", date: "2026-12-09", stopIds: [])
        next.eveningRank.append(new)
        next.eveningBucket[new] = .fine
        let people = HeldStopPeople()
        m.commit(next, addedId: new)
        m.setStopPeople(nightId: new, writes: [StopPeopleWrite(sortOrder: 0, userIds: [other])], service: people)
        // The night lands, then the connection goes with its rankings on their way.
        server.failNextRanks()
        await waitUntil { server.ranksStarted == 1 }
        m.connectionCameBack()
        server.holdRanks = false
        await waitUntil { people.started }
        await m.serverWritesDone()
        XCTAssertEqual(server.rankWrites, 1)

        people.letGo()
        await waitUntil { m.syncMessage != nil }
        XCTAssertEqual(m.syncMessage, "A photo didn't upload.")
    }

    /// The server couldn't be asked when the night was deleted here, so it is asked again later.
    func testADeleteTheServerWasNeverAskedAboutIsSentLater() async {
        let api = SupabaseAPI.shared
        api.deleteNightLater(id: night)
        api.deleteNightLater(id: night)
        await api.removeDeletedNightFiles()
        let asked = StubNetwork.requests.filter { $0.path == "/rest/v1/rpc/delete_night" }
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual((asked.first?.json as? [String: Any])?["p_night_id"] as? String, night)
        await api.removeDeletedNightFiles()
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/rpc/delete_night" }.count, 1,
                       "off the list once it is gone")
    }

    // MARK: An expired session

    /// The bug: a request answered 401 after another one had already renewed the session gave up,
    /// though the new token was right there.
    func testA401AfterAnotherRequestRenewedTheSessionGoesAgainWithTheNewToken() async throws {
        let uid = me
        StubNetwork.start { rq in
            if rq.value(forHTTPHeaderField: "Authorization") == "Bearer old-access" {
                // Another request's renewal lands while this one is out.
                SupabaseAPI.shared.vault.save(.init(access: "new-access", refresh: "refresh-2", userId: uid))
                return (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
            }
            return (200, "[]")
        }
        _ = try await SupabaseAPI.shared.fetchMyNights()
        let nights = StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }
        XCTAssertEqual(nights.map(\.auth), ["Bearer old-access", "Bearer new-access"])
        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.isEmpty,
                      "the refresh token was spent already: it isn't sent again")
    }

    /// The account changed while the request was out: it never goes again as someone else.
    func testA401AfterTheAccountChangedIsNotSentAgain() async {
        let next = other
        StubNetwork.start { _ in
            SupabaseAPI.shared.vault.save(.init(access: "their-access", refresh: "refresh-9", userId: next))
            return (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
        }
        _ = try? await SupabaseAPI.shared.fetchMyNights()
        let nights = StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }
        XCTAssertEqual(nights.map(\.auth), ["Bearer old-access"])
    }

    // MARK: Replies that never arrived

    /// The bug: the first try deleted the comment, only its reply was lost, and Try again said it
    /// couldn't be deleted.
    func testDeletingACommentThatIsAlreadyGoneIsNotAFailure() async throws {
        try await SupabaseAPI.shared.deleteComment(id: "22222222-2222-4222-8222-2222222222d1")
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/night_comments" }.map(\.method),
                       ["DELETE", "GET"])
    }

    func testDeletingACommentThatStaysStillFails() async {
        StubNetwork.start { rq in
            rq.httpMethod == "GET" ? (200, #"[{"id":"22222222-2222-4222-8222-2222222222d1"}]"#) : (200, "[]")
        }
        do {
            try await SupabaseAPI.shared.deleteComment(id: "22222222-2222-4222-8222-2222222222d1")
            XCTFail("the comment is still there")
        } catch {}
    }

    /// The bug: asking for an invite link again after a lost reply added the person twice.
    func testAnInviteAskedForAgainUsesTheRowTheFirstTryMade() async {
        var made = 0
        let maker = PendingTokenMaker(nightId: night) { _, _, _ in
            made += 1
            throw URLError(.networkConnectionLost)
        }
        var looked = 0
        maker.find = { _, _ in
            looked += 1
            return "0123456789abcdef0123456789abcdef"
        }
        let person = PendingPerson(name: "Nia")
        let first = await maker.token(for: person)
        XCTAssertNil(first)
        XCTAssertEqual(looked, 0, "nothing to look for the first time")
        let second = await maker.token(for: person)
        XCTAssertEqual(second, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(made, 1)
    }

    /// The bug: a link opened while an earlier one was being claimed had its token wiped.
    func testClaimingOneLinkKeepsANewerOne() async {
        let claims = PendingClaimStore(defaults: defaults)
        claims.save("0123456789abcdef0123456789abcdef")
        _ = await NightClaimRunner.run(store: claims) { _ in
            claims.save("fedcba9876543210fedcba9876543210")
            return .refused
        }
        XCTAssertEqual(claims.current(), "fedcba9876543210fedcba9876543210")
    }

    // MARK: Hall of Fame and the #1 night

    /// The bug: a swap made offline sent the new night first, the server said the year was full,
    /// and the new one was taken back off.
    func testAHallOfFameSwapMadeOfflineSendsTheRemovalFirst() async {
        var onServer = [HallOfFameMark(nightId: "z-old", day: "2026-01-01")]
        var offline = true
        var writes: [String] = []
        let user = me
        let s = HallOfFameStore(defaults: defaults)
        s.limit = 1
        s.currentUser = { user }
        s.fetch = { offline ? nil : onServer }
        s.write = { id, on in
            if offline { throw Offline() }
            writes.append("\(on ? "+" : "-")\(id)")
            if on {
                if onServer.count >= 1 { return .full }
                onServer.append(HallOfFameMark(nightId: id, day: "2026-12-18"))
            } else {
                onServer.removeAll { $0.nightId == id }
            }
            return .saved
        }
        offline = false
        await s.load()
        offline = true
        let swapped = await s.swap(out: "z-old", for: "a-new", day: "2026-12-18")
        XCTAssertTrue(swapped)
        XCTAssertEqual(s.marks.map(\.nightId), ["a-new"])

        offline = false
        await s.load()
        XCTAssertEqual(writes, ["-z-old", "+a-new"])
        XCTAssertEqual(s.marks.map(\.nightId), ["a-new"])
    }

    /// The bug: Hide then Show, quickly, were two requests that could land in either order.
    func testTheTopNightFlippedTwiceQuicklySavesOneAtATimeAndEndsOnTheLast() async {
        var saves: [Bool] = []
        var release: CheckedContinuation<Void, Never>?
        let user = me
        let s = TopNightVisibilityStore(defaults: defaults)
        s.currentUser = { user }
        s.fetch = { true }
        s.write = { value in
            saves.append(value)
            if saves.count == 1 { await withCheckedContinuation { release = $0 } }
            return true
        }
        let hide = Task { await s.set(false) }
        await waitUntil { release != nil }
        let show = await s.set(true)
        XCTAssertNil(show)
        XCTAssertTrue(s.shown)
        XCTAssertEqual(saves, [false], "the second waits for the first")
        release?.resume()
        let problem = await hide.value
        XCTAssertNil(problem)
        XCTAssertEqual(saves, [false, true])
        XCTAssertTrue(s.shown)
    }

    // MARK: The next account

    /// The bug: Activity kept the last account's rows, and an answer still on its way landed in
    /// the next account's.
    func testActivityAskedForBeforeLogOutNeverShowsAfterIt() async {
        let activity = ActivityModel()
        let event = ActivityEvent(id: "like:1", kind: .like, createdAt: Date(), actorId: "u-nia",
                                  actorUsername: "niabrooks", actorDisplayName: "Nia Brooks",
                                  nightId: "n1", nightTitle: "Birthday that ended on a ferry")
        var release: CheckedContinuation<Void, Never>?
        activity.fetch = { _ in
            await withCheckedContinuation { release = $0 }
            return ActivityPage(events: [event])
        }
        let loading = Task { await activity.refresh() }
        await waitUntil { release != nil }
        activity.reset()
        release?.resume()
        await loading.value
        XCTAssertTrue(activity.events.isEmpty)
        XCTAssertFalse(activity.hasUnread)

        activity.fetch = { _ in ActivityPage(events: [event]) }
        await activity.refresh()
        XCTAssertEqual(activity.events.map(\.id), ["like:1"], "the next account's own load still runs")
    }

    /// The bug: an add waiting for its quiet retries went out as whoever had signed in meanwhile.
    func testAStopAddNeverGoesOutAsAnotherAccount() async {
        let service = FakeOverlapService()
        let outbox = OverlapAddOutbox(store: PendingStopAddStore(folder: folder), isSignedIn: { _ in false })
        let add = PendingStopAdd(ownerId: me, sourceNightId: OverlapDemo.samsNight.nightId, stopId: "s-pisellino",
                                 placeName: "Bar Pisellino")
        outbox.hold(add)
        do {
            _ = try await outbox.send(add, service: service, retryDelays: [1, 1])
            XCTFail("sent as another account")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(service.added.isEmpty)
        XCTAssertFalse(outbox.hasFailures, "not on the next account's banner")
        XCTAssertEqual(outbox.store?.adds(for: me).map(\.stopId), ["s-pisellino"], "kept for its own account")
    }
}
