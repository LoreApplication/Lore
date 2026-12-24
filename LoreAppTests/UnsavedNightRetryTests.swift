import XCTest
import LoreCore
@testable import LoreApp

/// Regression: a new night whose first save failed was never sent again. The banner said "Try
/// again" with nothing to tap, and the night was gone after a relaunch. Now the banner has a Try
/// again button that sends the night the same way as the first time.
/// The server is a fake, and the few direct calls go to `StubNetwork`: nothing leaves the phone.
@MainActor
final class UnsavedNightRetryTests: XCTestCase {

    private final class FakeServer: EditNightServer, @unchecked Sendable {
        struct Saved { let id: String; let title: String; let rankIndex: Int?; let stops: [String] }
        private let lock = NSLock()
        private var _error: Error? = URLError(.notConnectedToInternet)
        private var _rankError: Error?
        private var _tries: [Saved] = []
        private var _rankWrites: [[String]] = []

        var error: Error? {
            get { lock.withLock { _error } }
            set { lock.withLock { _error = newValue } }
        }
        var rankError: Error? {
            get { lock.withLock { _rankError } }
            set { lock.withLock { _rankError = newValue } }
        }
        /// Every `syncNight`, whether or not it failed.
        var tries: [Saved] { lock.withLock { _tries } }
        /// Night ids in each `syncRankPositions`, in rank order.
        var rankWrites: [[String]] { lock.withLock { _rankWrites } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            lock.withLock { _tries.append(Saved(id: id, title: title, rankIndex: rankIndex, stops: stops.map(\.id))) }
            if let error { throw error }
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            lock.withLock { _rankWrites.append(nights.sorted { $0.rankIndex < $1.rankIndex }.map(\.id)) }
            if let rankError { throw rankError }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private var session: TestSession!
    private let old = "11111111-1111-4111-8111-111111111111"
    private let night = "33333333-3333-4333-8333-333333333333"
    private let stop = "44444444-4444-4444-8444-444444444444"
    private let friend = "55555555-5555-4555-8555-555555555555"
    private let offline = "Your night didn't save to the server. No connection. Try again."

    override func setUp() async throws {
        session = .signedIn("77777777-7777-4777-8777-777777777777", access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// A model with one saved night, and a new one whose first save has just failed offline.
    private func modelWithUnsavedNight(_ server: FakeServer) async -> AppModel {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[old] = Evening(id: old, title: "Tacos night", person: "Sam", date: "2026-12-01", stopIds: [])
        db.eveningRank = [old]
        db.eveningBucket = [old: .loved]
        m.db = db
        m.editNightServer = server
        db.items[stop] = Venue(id: stop, name: "Dante", category: .drinks, eveningId: night,
                               bucket: .loved, timeMinutes: 20 * 60)
        db.catRanks[.drinks, default: []].insert(stop, at: 0)
        db.evenings[night] = Evening(id: night, title: "New night", person: "", date: "2026-12-09", stopIds: [stop])
        db.eveningRank.insert(night, at: 0)
        db.eveningBucket[night] = .loved
        m.commit(db, addedId: night)
        await waitUntil { m.syncMessage != nil }
        return m
    }

    /// Logged, even if it hasn't reached the server: its morning draft has nothing left to keep.
    func testLoggingANightClearsItsMorningDraftsChanges() async {
        let store = NightDraftEditStore(userId: { "user-a" })
        defer { store.clear() }
        store.save(NightDraftEdits(ownerId: "user-a", date: "2026-12-08", title: "Monday"))
        _ = await modelWithUnsavedNight(FakeServer())
        XCTAssertNotNil(store.load("2026-12-08"), "another night's stay")
        store.save(NightDraftEdits(ownerId: "user-a", date: "2026-12-09", title: "Tuesday"))
        _ = await modelWithUnsavedNight(FakeServer())
        XCTAssertNil(store.load("2026-12-09"))
    }

    func testTryAgainSavesTheNightAsItStandsNow() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        XCTAssertEqual(m.syncMessage, offline)
        XCTAssertTrue(m.bannerRetriesNights)
        XCTAssertEqual(m.unsavedNights, [night])
        XCTAssertEqual(server.rankWrites.count, 0)

        // Changed on the phone since the first try.
        m.db.evenings[night]?.title = "Birthday"
        m.db.eveningRank = [old, night]
        server.error = nil
        m.retryUnsavedNights()
        XCTAssertNil(m.syncMessage, "the banner goes as soon as it's tapped")
        XCTAssertFalse(m.bannerRetriesNights)
        await waitUntil { m.unsavedNights.isEmpty }

        XCTAssertEqual(server.tries.map(\.id), [night, night], "the same id, so it can't make a second night")
        XCTAssertEqual(server.tries.last?.title, "Birthday")
        XCTAssertEqual(server.tries.last?.rankIndex, 1)
        XCTAssertEqual(server.tries.last?.stops, [stop])
        XCTAssertEqual(server.rankWrites, [[old, night]], "the other nights' places follow")
        XCTAssertNil(m.syncMessage)
    }

    func testStillOfflineBringsTheBannerBackWithItsButton() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        m.retryUnsavedNights()
        await waitUntil { m.syncMessage != nil }
        XCTAssertEqual(m.syncMessage, offline)
        XCTAssertTrue(m.bannerRetriesNights)
        XCTAssertEqual(m.unsavedNights, [night])
        XCTAssertEqual(server.tries.count, 2)
    }

    func testASecondTapSendsNothingTwice() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        server.error = nil
        m.retryUnsavedNights()
        m.retryUnsavedNights()
        await m.serverWritesDone()
        await waitUntil { m.unsavedNights.isEmpty }
        XCTAssertEqual(server.tries.count, 2, "the first try and one more")
    }

    func testNothingIsSentAfterTheAccountChanges() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        session.signIn("88888888-8888-4888-8888-888888888888")
        server.error = nil
        m.retryUnsavedNights()
        await m.serverWritesDone()
        XCTAssertEqual(server.tries.count, 1)
    }

    /// "Who was there?" answered after the save failed waits for the night, then goes with it.
    func testWhoWasThereGoesWithTryAgain() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        m.addPeople(nightId: night, person: "Maya", friends: [])
        await waitUntil { m.syncMessage?.contains("Who was there") == true }
        XCTAssertTrue(m.bannerRetriesNights)
        // Only this night's writes count. `StubNetwork` sees every request in the test process,
        // and work still running from an earlier test (seen on CI: a GET /rest/v1/users with this
        // test's made-up token) can land in it. Who was there goes as a PATCH of the night
        // (`updateNightPerson`) and a POST of its tags, both naming the night.
        let forThisNight = StubNetwork.requests.filter { rq in
            rq.method != "GET" && (rq.query.values.contains { $0.contains(night) }
                || (rq.body.map { String(decoding: $0, as: UTF8.self).contains(night) } ?? false))
        }
        XCTAssertTrue(forThisNight.isEmpty, "there's no night on the server to write to yet: "
                      + forThisNight.map { "\($0.method) \($0.path)" }.joined(separator: ", "))
        XCTAssertFalse(StubNetwork.requests.contains { $0.method != "GET" && $0.path.hasPrefix("/rest/v1/night") },
                       "nothing is written to nights or their tags before Try again")

        server.error = nil
        m.retryUnsavedNights()
        await waitUntil { StubNetwork.requests.contains { $0.path == "/rest/v1/nights" } }
        XCTAssertTrue(m.unsavedNights.isEmpty)
    }

    /// Another failed write joins the banner. Replacing it would take away the only Try again.
    func testAnotherMessageKeepsTheButton() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        server.rankError = URLError(.notConnectedToInternet)
        var ranked = m.db
        ranked.eveningRank = [old, night]
        m.applyRerank(ranked)
        await m.serverWritesDone()
        XCTAssertEqual(m.syncMessage, offline + "\nCouldn't save your rankings. No connection. Try again.")
        XCTAssertTrue(m.bannerRetriesNights)
    }

    /// The same for a library load that fails after the night did.
    func testAFailedLoadKeepsTheButton() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        m.isSignedIn = { true }
        m.fetchLibrary = { throw URLError(.notConnectedToInternet) }
        m.loadFromServer()
        await m.libraryLoadTask?.value
        XCTAssertEqual(m.syncMessage?.hasPrefix(offline + "\nCouldn't load your nights."), true)
        XCTAssertTrue(m.bannerRetriesNights)
    }

    /// Only a night that can be sent again gets the button.
    func testOtherBannersHaveNoButton() async {
        let server = FakeServer()
        let m = await modelWithUnsavedNight(server)
        m.syncMessage = nil
        XCTAssertFalse(m.bannerRetriesNights, "dismissed")
        server.rankError = URLError(.notConnectedToInternet)
        var ranked = m.db
        ranked.eveningRank = [old, night]
        m.applyRerank(ranked)
        await m.serverWritesDone()
        XCTAssertNotNil(m.syncMessage)
        XCTAssertFalse(m.bannerRetriesNights)
    }

    func testBannerTextLeavesTryAgainToTheButton() {
        XCTAssertEqual(SyncBanner.text(offline, hasRetry: true),
                       "Your night didn't save to the server. No connection.")
        XCTAssertEqual(SyncBanner.text("Your night didn't save to the server. Try again.", hasRetry: true),
                       "Your night didn't save to the server.")
        XCTAssertEqual(SyncBanner.text(offline, hasRetry: false), offline)
        let rank = "Couldn't save your rankings. Try again."
        XCTAssertEqual(SyncBanner.text(offline + "\n" + rank, hasRetry: true),
                       "Your night didn't save to the server. No connection.\n" + rank)
    }

    // MARK: The night's insert, sent twice

    private func sendNight() async throws {
        _ = try await SupabaseAPI.shared.syncNight(id: night, title: "New night", person: "", date: "2026-12-09",
                                                   score: nil, bucket: .loved, rankIndex: 0, stops: [])
    }

    /// The first try reached the server but its reply didn't arrive: the second finds the night
    /// there, and that counts as saved once the row has any edits made since (a PATCH).
    func testANightAlreadyOnTheServerCountsAsSaved() async throws {
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/nights" && rq.httpMethod == "POST"
                ? (409, #"{"code":"23505","message":"duplicate key value violates unique constraint \"nights_pkey\""}"#)
                : (200, "[]")
        }
        try await sendNight()
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.count, 2,
                       "the insert, then the night's name, person and date as they are now")
    }

    /// Friends tagged in the add flow were dropped with the first failed try.
    func testTagsWaitForTheNightToBeSentAgain() async throws {
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: nil)], nightId: night)
        StubNetwork.start { _ in (500, "") }
        do {
            try await sendNight()
            XCTFail("the save should fail")
        } catch {}
        StubNetwork.start { _ in (200, "[]") }
        try await sendNight()
        XCTAssertTrue(StubNetwork.requests.contains { $0.path == "/rest/v1/night_tags" })
        XCTAssertTrue(NightTagQueue.shared.take(nightId: night).isEmpty)
    }

    /// Regression (#304's smoke run, OfflineMidLogTests): closing the add flow went to Profile's
    /// top, and with Profile v2 that is the People tab, where the night logged offline was
    /// nowhere next to the "didn't save" banner. The night was read from `justAdded`, whose
    /// highlight is over 2.6 s after the save, while the reveal and "Who was there?" are still up.
    func testClosingTheAddFlowShowsTheNightJustLoggedAfterItsHighlightFades() async {
        let m = await modelWithUnsavedNight(FakeServer())
        m.justAdded = nil
        let shown = m.takeLoggedNightToShow()
        XCTAssertEqual(shown, night, "The night logged offline, kept on the phone")
        XCTAssertEqual(TabNavigation.afterLoggingNight(shown, from: TabNavigation(tab: .feed)).scrollTarget,
                       .night(night), "Profile opens on that night (v2: the Nights tab)")
        XCTAssertNil(m.takeLoggedNightToShow(), "Only for the flow that logged it")
    }

    /// A night logged and then gone from the phone isn't looked for.
    func testANightNoLongerOnThePhoneIsNotShownAfterLogging() async {
        let m = await modelWithUnsavedNight(FakeServer())
        m.db.evenings[night] = nil
        XCTAssertNil(m.takeLoggedNightToShow())
    }
}
