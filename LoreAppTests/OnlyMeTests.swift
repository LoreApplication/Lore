import XCTest
import LoreCore
@testable import LoreApp

/// "Only me" on a night. The bug that must never happen: a night shared on the server while the app
/// shows it as private. So: a night chosen private is private from its first write, nothing falls back
/// to a shared save, and only the server's word draws the lock. Nothing here leaves the phone.
@MainActor
final class OnlyMeTests: XCTestCase {

    /// Keeps who can see each night, as the server does.
    private final class Server: EditNightServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _private: [String: Bool] = [:]
        private var _saves: [Bool] = []
        private var _offline = false
        private var _refuses = false
        private var _losesReplies = false
        private var _dropsSwitches = false

        /// Each night on the server, and whether it is private.
        var nights: [String: Bool] {
            get { lock.withLock { _private } }
            set { lock.withLock { _private = newValue } }
        }
        /// What each first save asked for.
        var saves: [Bool] { lock.withLock { _saves } }
        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        var refuses: Bool {
            get { lock.withLock { _refuses } }
            set { lock.withLock { _refuses = newValue } }
        }
        /// Writes land, but their answers never come back.
        var losesReplies: Bool {
            get { lock.withLock { _losesReplies } }
            set { lock.withLock { _losesReplies = newValue } }
        }
        /// A switch times out before it lands. Reads still work.
        var dropsSwitches: Bool {
            get { lock.withLock { _dropsSwitches } }
            set { lock.withLock { _dropsSwitches = newValue } }
        }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                                rankIndex: rankIndex, stops: stops, taggedFromNightId: taggedFromNightId, onlyMe: false)
        }
        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?, onlyMe: Bool) async throws -> [String] {
            lock.withLock { _saves.append(onlyMe) }
            if offline { throw URLError(.notConnectedToInternet) }
            lock.withLock {
                // As `SupabaseAPI.syncNight`: a night already there is only ever made private.
                if _private[id] == nil || onlyMe { _private[id] = onlyMe }
            }
            if losesReplies { throw URLError(.timedOut) }
            return []
        }
        func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws {
            if offline { throw URLError(.notConnectedToInternet) }
            if refuses { throw SupabaseAPI.Err.http(status: 400, code: "23514", message: "No.") }
            if dropsSwitches { throw URLError(.timedOut) }
            lock.withLock { _private[nightId] = isPrivate }
            if losesReplies { throw URLError(.timedOut) }
        }
        func nightIsPrivate(nightId: String) async -> Bool? { offline ? nil : nights[nightId] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private let me = "77777777-7777-4777-8777-7777777777d1"
    private let old = "11111111-1111-4111-8111-1111111111d1"
    private let new = "33333333-3333-4333-8333-3333333333d1"
    private let source = "66666666-6666-4666-8666-6666666666d1"
    private let friend = "55555555-5555-4555-8555-5555555555d1"
    private var session: TestSession!
    private var folder: URL!
    private var store: NightOutbox!

    override func setUp() async throws {
        session = .signedIn(me, access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OnlyMeTests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder.appendingPathComponent("outbox", isDirectory: true))
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: new)
        _ = NightTagQueue.shared.takeLeft(nightId: new)
        OwnNightVisibility.shared.setForTesting([:])
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// The library with one saved night, private or not.
    private func library(_ privacy: NightPrivacy? = nil, id: String? = nil) -> MyLibrary {
        let night = id ?? old
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-12", stopIds: [],
                                     privacy: privacy)
        db.eveningRank = [night]
        db.eveningBucket = [night: .loved]
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    private func launch(_ server: Server, _ loaded: MyLibrary? = nil) -> AppModel {
        let m = AppModel(outbox: store)
        m.editNightServer = server
        m.visibility = OwnNightVisibility()
        m.overlapLinkingOn = false
        m.finishLoad(loaded ?? library(), editsAtStart: 0)
        return m
    }

    private func log(_ m: AppModel, onlyMe: Bool) {
        var flow = FlowState()
        flow.date = "2026-12-19"
        flow.title = "Smalls"
        flow.onlyMe = onlyMe
        var db = RankSession(flow: flow, db: m.db).work
        // The session names the night; the tests name it themselves.
        for (id, night) in db.evenings where id != old {
            db.evenings[id] = nil
            db.evenings[new] = Evening(id: new, title: night.title, person: "", date: night.date, stopIds: [],
                                       privacy: night.privacy)
        }
        db.eveningRank.insert(new, at: 0)
        db.eveningBucket[new] = .loved
        m.commit(db, addedId: new)
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    private func body(_ request: StubNetwork.Seen?) -> [String: Any] { request?.json as? [String: Any] ?? [:] }

    // MARK: The first write

    private func save(onlyMe: Bool, from source: String? = nil) async throws {
        _ = try await SupabaseAPI.shared.syncNight(id: new, title: "Smalls", person: "", date: "2026-12-19", score: 9,
                                                   bucket: .loved, rankIndex: 0, stops: [], taggedFromNightId: source,
                                                   onlyMe: onlyMe)
    }

    func testTheInsertItselfSaysPrivate() async throws {
        try await save(onlyMe: true)
        let inserts = sent("POST", "/rest/v1/nights")
        XCTAssertEqual(inserts.count, 1)
        XCTAssertEqual(body(inserts.first)["visibility"] as? String, "private")
    }

    func testASharedNightSavesAsItAlwaysHas() async throws {
        try await save(onlyMe: false)
        XCTAssertNil(body(sent("POST", "/rest/v1/nights").first)["visibility"])
    }

    /// `save_ranked_copy` can't say private: it would have saved the copy shared.
    func testAnOnlyMeCopyNeverGoesThroughTheSharedFunction() async throws {
        try await save(onlyMe: true, from: source)
        XCTAssertTrue(sent("POST", "/rest/v1/rpc/save_ranked_copy").isEmpty)
        let row = body(sent("POST", "/rest/v1/nights").first)
        XCTAssertEqual(row["visibility"] as? String, "private")
        XCTAssertEqual(row["tagged_from_night_id"] as? String, source)
    }

    func testAServerThatCantKeepItPrivateNeverGetsItShared() async {
        let missing = #"{"code":"PGRST204","message":"Could not find the 'visibility' column of 'nights' in the schema cache"}"#
        StubNetwork.start { $0.url?.path == "/rest/v1/nights" ? (400, missing) : (200, "[]") }
        do {
            try await save(onlyMe: true)
            XCTFail("saved without saying private")
        } catch {}
        for request in sent("POST", "/rest/v1/nights") {
            XCTAssertEqual(body(request)["visibility"] as? String, "private", "sent again without it")
        }
    }

    /// An earlier try landed shared, with its reply lost. It is made private before anything else goes on it.
    func testANightAlreadyThereIsMadePrivateFirst() async throws {
        let duplicate = #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/nights" else { return (200, "[]") }
            if rq.httpMethod == "POST" { return (409, duplicate) }
            let isSwitch = String(data: StubNetwork.bodyData(rq) ?? Data(), encoding: .utf8)?.contains("visibility") == true
            return (200, isSwitch ? #"[{"visibility":"private"}]"# : "[]")
        }
        try await save(onlyMe: true)
        let patches = sent("PATCH", "/rest/v1/nights")
        XCTAssertEqual(body(patches.first)["visibility"] as? String, "private")
    }

    func testANightThatCantBeMadePrivateIsNotCalledSaved() async {
        let duplicate = #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#
        // The switch changes no row.
        StubNetwork.start { $0.httpMethod == "POST" && $0.url?.path == "/rest/v1/nights" ? (409, duplicate) : (200, "[]") }
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: friend, stopIndex: nil)], nightId: new)
        do {
            try await save(onlyMe: true)
            XCTFail("the night counts as saved while it may be shared")
        } catch {}
        XCTAssertTrue(sent("POST", "/rest/v1/night_tags").isEmpty, "someone was tagged on it")
    }

    // MARK: Logging one

    func testANightLoggedOnlyMeIsPrivateFromTheStart() async {
        let server = Server()
        let m = launch(server)
        log(m, onlyMe: true)
        XCTAssertEqual(m.visibility.mark(new), .onlyMe, "it has never been sent any other way")
        await m.serverWritesDone()
        XCTAssertEqual(server.saves, [true])
        XCTAssertEqual(server.nights[new], true)
        await waitUntil { store.nights(for: me).isEmpty }
        XCTAssertEqual(m.visibility.mark(new), .onlyMe)
    }

    func testTheDefaultIsShared() async {
        XCTAssertFalse(FlowState().onlyMe)
        let server = Server()
        let m = launch(server)
        log(m, onlyMe: false)
        await m.serverWritesDone()
        XCTAssertEqual(server.saves, [false])
        XCTAssertEqual(m.visibility.isPrivate(new), false)
    }

    func testTheOutboxSendsItPrivateAfterARelaunch() async {
        let server = Server()
        server.offline = true
        let first = launch(server)
        log(first, onlyMe: true)
        await first.serverWritesDone()
        await waitUntil { store.night(new, ownerId: me)?.attempts == 1 }

        server.offline = false
        let second = launch(server)
        XCTAssertEqual(second.visibility.mark(new), .onlyMe)
        await second.serverWritesDone()
        XCTAssertEqual(server.saves, [true, true], "every try says private")
        XCTAssertEqual(server.nights[new], true)
    }

    // MARK: A night still waiting to save

    /// The first try landed shared and only its reply was lost: nothing says private until it is.
    func testAskedForLateItIsNotShownPrivateUntilTheServerHasIt() async {
        let server = Server()
        server.losesReplies = true
        let m = launch(server)
        log(m, onlyMe: false)
        await m.serverWritesDone()
        await waitUntil { m.unsavedNights.contains(new) }
        XCTAssertEqual(server.nights[new], false, "it is there, shared")

        let line = await m.setOnlyMe(new, true)
        XCTAssertNil(line)
        XCTAssertEqual(m.visibility.mark(new), .waiting)
        XCTAssertTrue(m.visibility.hidesSharing(new))
        XCTAssertNil(m.visibility.isPrivate(new))
        XCTAssertEqual(store.night(new, ownerId: me)?.evening.privacy, .onlyMePending)

        server.losesReplies = false
        m.retryUnsavedNightsQuietly()
        await m.serverWritesDone()
        XCTAssertEqual(server.nights[new], true)
        await waitUntil { m.visibility.mark(new) == .onlyMe }
        XCTAssertEqual(m.db.evenings[new]?.privacy, .onlyMe)
    }

    func testAWaitingNightCantBeSharedUntilItHasSaved() async {
        let server = Server()
        server.offline = true
        let m = launch(server)
        log(m, onlyMe: true)
        await m.serverWritesDone()
        await waitUntil { m.unsavedNights.contains(new) }
        let line = await m.setOnlyMe(new, false)
        XCTAssertEqual(line, OnlyMeCopy.shareOnceSaved)
        XCTAssertEqual(m.visibility.mark(new), .onlyMe)
    }

    // MARK: The line that says who can see it

    func testTheLineFollowsTheNight() async {
        let server = Server()
        server.nights = [old: false]
        let m = launch(server)
        XCTAssertEqual(m.nightStanding(old), .shared(saved: true))
        XCTAssertNil(m.nightStanding("someone-elses"), "not one of yours: nothing to say")
        m.visibility.beginSwitch(old)
        XCTAssertEqual(m.nightStanding(old), .switching)
        m.visibility.endSwitch(old)
        _ = await m.setOnlyMe(old, true)
        XCTAssertEqual(m.nightStanding(old), .onlyMe)
    }

    /// Offline, a new night isn't said to be on anyone's screen yet.
    func testTheLineOnANightWaitingToSave() async {
        let server = Server()
        server.offline = true
        let m = launch(server)
        log(m, onlyMe: false)
        await m.serverWritesDone()
        await waitUntil { m.unsavedNights.contains(new) }
        XCTAssertEqual(m.nightStanding(new), .shared(saved: false))
        _ = await m.setOnlyMe(new, true)
        XCTAssertEqual(m.nightStanding(new), .onlyMeWaiting, "it may have landed shared: never said to be private")
    }

    // MARK: Switching a saved night

    func testSwitchingThereAndBack() async {
        let server = Server()
        server.nights = [old: false]
        let m = launch(server)
        var line = await m.setOnlyMe(old, true)
        XCTAssertNil(line)
        XCTAssertEqual(server.nights[old], true)
        XCTAssertEqual(m.visibility.mark(old), .onlyMe)
        line = await m.setOnlyMe(old, false)
        XCTAssertNil(line)
        XCTAssertEqual(server.nights[old], false)
        XCTAssertEqual(m.visibility.isPrivate(old), false, "sharing is back")
        XCTAssertFalse(m.visibility.hidesSharing(old))
    }

    func testOfflineOrRefusedItStaysShared() async {
        for offline in [true, false] {
            let server = Server()
            server.nights = [old: false]
            server.offline = offline
            server.refuses = !offline
            let m = launch(server)
            let line = await m.setOnlyMe(old, true)
            XCTAssertNotNil(line, "it has to say so")
            XCTAssertEqual(m.visibility.mark(old), .none, "shown as private while it is shared")
            XCTAssertNil(m.db.evenings[old]?.privacy)
        }
    }

    func testALostReplyIsCheckedWithTheServer() async {
        let server = Server()
        server.nights = [old: false]
        server.losesReplies = true
        let m = launch(server)
        let line = await m.setOnlyMe(old, true)
        XCTAssertNil(line, "it landed")
        XCTAssertEqual(m.visibility.mark(old), .onlyMe)
    }

    func testRefusedItStaysPrivate() async {
        let server = Server()
        server.nights = [old: true]
        server.refuses = true
        let m = launch(server, library(.onlyMe))
        let line = await m.setOnlyMe(old, false)
        XCTAssertEqual(line, OnlyMeCopy.unchanged(toOnlyMe: false))
        XCTAssertEqual(m.visibility.mark(old), .onlyMe)
    }

    /// Sharing timed out: it can still land. The lock must not stay up on a guess.
    func testSharingThatTimedOutIsNeverShownPrivate() async {
        for (offline, drops) in [(true, false), (false, true)] {
            let server = Server()
            server.nights = [old: true]
            server.offline = offline
            server.dropsSwitches = drops
            let m = launch(server, library(.onlyMe))
            let line = await m.setOnlyMe(old, false)
            XCTAssertEqual(line, OnlyMeCopy.unsure(toOnlyMe: false))
            XCTAssertEqual(m.visibility.mark(old), .none)
        }
    }

    // MARK: An older answer

    func testAnAnswerAskedForBeforeASwitchDoesntUndoIt() async {
        let visibility = OwnNightVisibility()
        let night = old
        visibility.fetch = { _ in
            // Shared again while the old answer was on its way.
            visibility.follow(night, nil)
            return [night: true]
        }
        await visibility.load([night])
        XCTAssertEqual(visibility.isPrivate(night), false)
    }

    /// Kept on this phone as private, shared since on another one.
    func testTheLibraryWinsOverAnOlderRecord() throws {
        var kept = try XCTUnwrap(OutboxNight(nightId: old, in: library(.onlyMe).db, ownerId: me, createdAt: Date()))
        kept.markNightSaved(tagsLeft: [OutboxTag(taggedUserId: friend, stopId: nil)])
        store.save(kept)
        let m = launch(Server(), library(nil))
        XCTAssertNil(m.db.evenings[old]?.privacy)
        XCTAssertEqual(m.visibility.mark(old), .none)
    }

    // MARK: Your nights, loaded

    private func row(_ visibility: String?) -> String {
        let seen = visibility.map { #""visibility":"\#($0)","# } ?? ""
        return #"[{\#(seen)"id":"\#(old)","user_id":"\#(me)","title":"Smalls","person":"","date":"2026-12-12","#
            + #""created_at":"2026-12-13T00:00:00Z","tagged_from_night_id":"\#(source)","stops":[]}]"#
    }

    func testTheLibrarySaysWhichNightsArePrivate() async throws {
        let answer = row("private")
        StubNetwork.start { _ in (200, answer) }
        let loaded = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(loaded.db.evenings[old]?.privacy, .onlyMe)
    }

    /// Before the private nights migration only `visibility` is left out: the copy links still load.
    func testAnOlderDatabaseLosesOnlyThat() async throws {
        let answer = row(nil)
        let missing = #"{"code":"42703","message":"column nights.visibility does not exist"}"#
        StubNetwork.start { rq in
            let select = StubNetwork.query(rq)["select"] ?? ""
            return select.contains("visibility") ? (400, missing) : (200, answer)
        }
        let loaded = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertNil(loaded.db.evenings[old]?.privacy)
        XCTAssertTrue(loaded.rankingColumnsAvailable)
        XCTAssertEqual(loaded.copyLinks?.first?.taggedFromNightId, source)
    }

    // MARK: Drafts

    func testADraftAndTheMorningDraftKeepIt() throws {
        let drafts = LogDraftStore(folder: folder.appendingPathComponent("draft", isDirectory: true), ownerId: { "me" })
        var flow = FlowState()
        flow.title = "Smalls"
        flow.date = "2026-12-19"
        flow.onlyMe = true
        XCTAssertTrue(drafts.save(flow))
        XCTAssertEqual(drafts.load()?.onlyMe, true)

        // New night out puts it back, and turning it off is an edit that is saved.
        let draft = LogDraftSession(store: drafts)
        var opened = FlowState()
        draft.begin(&opened, prefillDate: nil)
        XCTAssertTrue(opened.onlyMe)
        opened.onlyMe = false
        draft.flowChanged(opened)
        XCTAssertEqual(drafts.load()?.onlyMe, false)

        // The same night, opened from the morning's draft instead: still Only me. Another night isn't.
        let typed = LogDraft(ownerId: "me", title: "Smalls", date: "2026-12-19", stops: [], onlyMe: true)
        var morning = FlowState()
        morning.date = "2026-12-19"
        XCTAssertTrue(AddFlowView.keepsOnlyMe(morning, typed: typed))
        morning.date = "2026-12-20"
        XCTAssertFalse(AddFlowView.keepsOnlyMe(morning, typed: typed))
        XCTAssertFalse(AddFlowView.keepsOnlyMe(morning, typed: nil))
    }

    // MARK: What it hides

    func testLoggingOneAsksNobody() {
        var flow = FlowState()
        XCTAssertTrue(AddFlowView.asksWhoWasThere(flow))
        flow.onlyMe = true
        XCTAssertFalse(AddFlowView.asksWhoWasThere(flow))
    }

    func testNoInviteIsMadeForOne() async {
        OwnNightVisibility.shared.setForTesting([old: true])
        do {
            _ = try await SupabaseAPI.shared.createPendingNightTag(nightId: old, displayName: "Theo", phoneHash: nil)
            XCTFail("an invite was made")
        } catch {}
        XCTAssertTrue(StubNetwork.requests.isEmpty)
    }

    // MARK: "Text the link"

    func testASavedNightOffersItsLinkAndAnOnlyMeNightNever() {
        XCTAssertEqual(launch(Server(), library()).textLinkNightId(old), old)
        XCTAssertNil(launch(Server(), library(.onlyMe)).textLinkNightId(old))
        XCTAssertNil(launch(Server(), library(id: "local-1")).textLinkNightId("local-1"), "not a server night")
        XCTAssertNil(launch(Server(), library()).textLinkNightId(source), "not one of your nights")

        let switching = launch(Server(), library())
        switching.visibility.beginSwitch(old)
        XCTAssertNil(switching.textLinkNightId(old), "on its way to Only me")
    }

    func testACopyOfAFriendsNightNeverOffersTheLink() {
        let before = RankedCopies.all
        defer { RankedCopies.all = before }
        let m = launch(Server())
        RankedCopies.record(source: source, copy: old)
        XCTAssertNil(m.textLinkNightId(old))
    }

    func testANightStillWaitingToSaveOffersNoLinkUntilItHas() async {
        let server = Server()
        server.offline = true
        let m = launch(server)
        log(m, onlyMe: false)
        XCTAssertNil(m.textLinkNightId(new), "still being sent")
        await m.serverWritesDone()
        await waitUntil { m.unsavedNights.contains(new) }
        XCTAssertNil(m.textLinkNightId(new), "the save failed")
        XCTAssertEqual(m.textLinkNightId(old), old, "a saved night still does")
    }

    func testANightThatJustSavedOffersItsLink() async {
        let m = launch(Server())
        log(m, onlyMe: false)
        await m.serverWritesDone()
        await waitUntil { m.textLinkNightId(new) == new }
    }

    func testOnlyYourOwnPostOffersItsLink() throws {
        func post(_ owner: String, _ visibility: String) throws -> FeedPost {
            let json = #"{"id":"\#(old)","user_id":"\#(owner)","title":"Smalls","person":"","date":"2026-12-12","#
                + #""created_at":"2026-12-13T00:00:00Z","visibility":"\#(visibility)"}"#
            return try JSONDecoder().decode(SBNight.self, from: Data(json.utf8)).toFeedPost()
        }
        XCTAssertEqual(FeedPostCard.textLinkNightId(try post(me, "public")), old)
        XCTAssertNil(FeedPostCard.textLinkNightId(try post(friend, "public")))
        XCTAssertNil(FeedPostCard.textLinkNightId(try post(me, "private")))
    }

    func testOnlyYourOwnNightEverHidesOrShowsIt() throws {
        func post(_ owner: String, _ id: String, _ visibility: String) throws -> FeedPost {
            let json = #"{"id":"\#(id)","user_id":"\#(owner)","title":"Smalls","person":"","date":"2026-12-12","#
                + #""created_at":"2026-12-13T00:00:00Z","visibility":"\#(visibility)"}"#
            return try JSONDecoder().decode(SBNight.self, from: Data(json.utf8)).toFeedPost()
        }
        // Before your nights load, the feed's own word hides Share.
        XCTAssertTrue(FeedPostCard.hidesSharing(try post(me, old, "private")))
        XCTAssertFalse(FeedPostCard.hidesSharing(try post(me, old, "public")))
        // Switched back since the feed loaded.
        OwnNightVisibility.shared.setForTesting([old: false])
        XCTAssertFalse(FeedPostCard.hidesSharing(try post(me, old, "private")))
        XCTAssertFalse(FeedPostCard.hidesSharing(try post(friend, new, "public")))
        XCTAssertEqual(OwnNightVisibility.shared.mark(new), .none)
    }

    func testTheRecapSharesNothingOfIt() {
        let m = AppModel()
        m.db = library(.onlyMe).db
        XCTAssertNotNil(m.lastWeekRecap(today: "2026-12-16"), "you still see your week")
        XCTAssertNil(m.recapToShare(today: "2026-12-16"))
        m.db = library(nil).db
        XCTAssertNotNil(m.recapToShare(today: "2026-12-16"))
    }
}
