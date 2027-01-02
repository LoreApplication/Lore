import XCTest
import LoreCore
@testable import LoreApp

/// Saving your rankings sends only the rows that changed, and the server still ends up with the
/// phone's order after a lost reply, a re-rank made offline, a relaunch or another account signing in.
/// The real `SupabaseAPI` against `RankServer`, through `StubNetwork`: nothing leaves the test.
@MainActor
final class RankDiffTests: XCTestCase {

    /// `nights` and `stops`, as far as rankings go. Like PostgREST, a PATCH of a row that isn't there
    /// is a success that changes nothing.
    private final class RankServer: @unchecked Sendable {
        private let lock = NSLock()
        private var nights: [String: [String: Any]] = [:]
        private var stops: [String: [String: Any]] = [:]
        private var _patched: [String] = []
        private var _reads = 0
        private var _offline = false
        private var _losesReplyFor: String?
        private var _refuses: String?

        /// Rows whose rank was written, in order, since `forgetRequests`.
        var patched: [String] { lock.withLock { _patched } }
        /// Times your nights were read.
        var reads: Int { lock.withLock { _reads } }
        func forgetRequests() { lock.withLock { _patched = []; _reads = 0 } }

        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        /// This row's next write lands, and its reply never arrives.
        func loseReply(for id: String) { lock.withLock { _losesReplyFor = id } }
        /// Every rank written to this row is refused.
        var refuses: String? {
            get { lock.withLock { _refuses } }
            set { lock.withLock { _refuses = newValue } }
        }

        /// The library `db` on the server, as its own saves would have left it.
        func fill(_ db: AppDatabase, owner: String) {
            let scores = eveningScoresFor(db, config: .standard)
            lock.withLock {
                for (i, id) in db.eveningRank.enumerated() {
                    guard let ev = db.evenings[id] else { continue }
                    nights[id] = ["id": id, "user_id": owner, "title": ev.title, "person": "", "date": ev.date,
                                  "created_at": "2026-12-01T00:00:00Z", "bucket": db.eveningBucket[id]!.rawValue,
                                  "rank_index": i, "score": scores[id]!]
                }
                for (category, ids) in db.catRanks {
                    for (i, id) in ids.enumerated() {
                        guard let v = db.items[id] else { continue }
                        stops[id] = ["id": id, "night_id": v.eveningId, "name": v.name, "category": category.rawValue,
                                     "highlight": false, "sort_order": 0, "bucket": v.bucket!.rawValue, "category_rank": i]
                    }
                }
            }
        }

        /// Another phone's write.
        func set(night id: String, rank: Int) { lock.withLock { nights[id]?["rank_index"] = rank } }

        func rank(ofNight id: String) -> Int? { lock.withLock { nights[id]?["rank_index"] as? Int } }
        func rank(ofStop id: String) -> Int? { lock.withLock { stops[id]?["category_rank"] as? Int } }
        func bucket(ofNight id: String) -> String? { lock.withLock { nights[id]?["bucket"] as? String } }
        func score(ofNight id: String) -> Double? { lock.withLock { nights[id]?["score"] as? Double } }

        func answer(_ rq: URLRequest) -> (Int, String) {
            lock.withLock {
                if _offline { return (-2, "") }
                let path = rq.url?.path ?? "", method = rq.httpMethod ?? "GET"
                let sent = StubNetwork.bodyData(rq).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                let body = sent as? [String: Any] ?? [:]
                switch (method, path) {
                case ("GET", "/rest/v1/nights"):
                    _reads += 1
                    return (200, json(nights.values.map { night in
                        var row = night
                        row["stops"] = stops.values.filter { $0["night_id"] as? String == night["id"] as? String }
                        return row
                    }))
                case ("GET", "/rest/v1/stops"):
                    let asked = StubNetwork.query(rq)["night_id"] ?? ""
                    return (200, json(stops.values.filter { asked.contains($0["night_id"] as? String ?? "-") }))
                case ("PATCH", "/rest/v1/nights"), ("PATCH", "/rest/v1/stops"):
                    return patch(path == "/rest/v1/nights", id: StubNetwork.query(rq)["id"] ?? "", body)
                case ("POST", "/rest/v1/nights"):
                    let id = body["id"] as? String ?? ""
                    guard nights[id] == nil else { return taken }
                    nights[id] = body.merging(["created_at": "2026-12-20T00:00:00Z"]) { mine, _ in mine }
                    return (201, "")
                case ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                    let id = body["p_stop_id"] as? String ?? ""
                    guard stops[id] == nil else { return taken }
                    var row: [String: Any] = ["id": id]
                    for key in ["night_id", "name", "category", "highlight", "sort_order", "bucket", "category_rank"] {
                        row[key] = body["p_" + key]
                    }
                    stops[id] = row
                    return (200, json([row]))
                default:
                    return (200, "[]")
                }
            }
        }

        private let taken = (409, #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#)

        private func patch(_ isNight: Bool, id filter: String, _ body: [String: Any]) -> (Int, String) {
            let id = filter.replacingOccurrences(of: "eq.", with: "")
            if body["bucket"] != nil {
                _patched.append(id)
                if _refuses == id { return (400, #"{"code":"23514","message":"violates check constraint"}"#) }
            }
            if isNight { nights[id]?.merge(body) { _, new in new } } else { stops[id]?.merge(body) { _, new in new } }
            if _losesReplyFor == id {
                _losesReplyFor = nil
                return (-2, "")
            }
            return (204, "")
        }

        private func json(_ rows: [[String: Any]]) -> String {
            (try? JSONSerialization.data(withJSONObject: rows)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        }
    }

    private let me = "77777777-7777-4777-8777-7777777777a9"
    private let other = "88888888-8888-4888-8888-8888888888a9"
    private let a = "11111111-1111-4111-8111-1111111111a1", b = "11111111-1111-4111-8111-1111111111a2"
    private let c = "11111111-1111-4111-8111-1111111111a3", d = "11111111-1111-4111-8111-1111111111a4"
    private let s1 = "22222222-2222-4222-8222-2222222222a1", s2 = "22222222-2222-4222-8222-2222222222a2"
    private let s3 = "22222222-2222-4222-8222-2222222222a3"

    private var session: TestSession!
    private var server: RankServer!
    private var folder: URL!

    override func setUp() async throws {
        session = .signedIn(me)
        let server = RankServer()
        self.server = server
        StubNetwork.start { server.answer($0) }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RankDiffTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SupabaseAPI.shared.rankRecordNow = { Date() }
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private var api: SupabaseAPI { .shared }

    private func nights(_ ids: [String]) -> [NightRankRow] {
        ids.enumerated().map { NightRankRow(id: $1, bucket: .loved, rankIndex: $0, score: 9.5 - Double($0) / 3) }
    }

    private func stops(_ ids: [String]) -> [StopRankRow] {
        ids.enumerated().map { StopRankRow(id: $1, bucket: .loved, categoryRank: $0) }
    }

    /// Nights a to d, best first, with bars s1 to s3 on a. All Loved.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        for id in [a, b, c, d] {
            db.evenings[id] = Evening(id: id, title: "Night", person: "", date: "2026-12-01",
                                      stopIds: id == a ? [s1, s2, s3] : [])
            db.eveningBucket[id] = .loved
        }
        for id in [s1, s2, s3] {
            db.items[id] = Venue(id: id, name: "Bar \(id.suffix(1))", category: .drinks, eveningId: a, bucket: .loved)
        }
        db.eveningRank = [a, b, c, d]
        db.catRanks[.drinks] = [s1, s2, s3]
        return db
    }

    /// Saves this order, and returns the rows that were sent for it.
    @discardableResult
    private func sync(_ nightIds: [String], _ stopIds: [String] = []) async throws -> [String] {
        server.forgetRequests()
        try await api.syncRankPositions(nights: nights(nightIds), stops: stops(stopIds))
        return server.patched
    }

    /// An app that has just loaded its nights from the server.
    private func launch() async throws -> AppModel {
        let m = AppModel(outbox: NightOutbox(root: folder))
        m.overlapLinkingOn = false
        m.finishLoad(try await api.fetchMyLibrary(), editsAtStart: 0)
        await m.serverWritesDone()
        return m
    }

    private func rerank(_ m: AppModel, _ change: (inout AppDatabase) -> Void) async {
        var next = m.db
        change(&next)
        m.applyRerank(next)
        await m.serverWritesDone()
    }

    private func assertServerMatches(_ m: AppModel, file: StaticString = #filePath, line: UInt = #line) {
        for (i, id) in m.db.eveningRank.enumerated() {
            XCTAssertEqual(server.rank(ofNight: id), i, "night \(id)", file: file, line: line)
            XCTAssertEqual(server.bucket(ofNight: id), m.db.eveningBucket[id]?.rawValue, file: file, line: line)
            XCTAssertEqual(server.score(ofNight: id) ?? -1, m.eveningScores[id] ?? -2, accuracy: 0.001, file: file, line: line)
        }
        for (i, id) in (m.db.catRanks[.drinks] ?? []).enumerated() {
            XCTAssertEqual(server.rank(ofStop: id), i, "stop \(id)", file: file, line: line)
        }
    }

    // MARK: Only what changed

    func testAnUnchangedOrderSendsNothing() async throws {
        let first = try await sync([a, b, c], [s1, s2])
        XCTAssertEqual(first, [a, b, c, s1, s2])
        let second = try await sync([a, b, c], [s1, s2])
        XCTAssertEqual(second, [])
        XCTAssertEqual(server.reads, 0)
    }

    func testOneMoveSendsOnlyTheNightsItMoved() async throws {
        server.fill(library(), owner: me)
        let m = try await launch()
        XCTAssertEqual(server.patched, [], "the library says what the server has")

        await rerank(m) { $0.eveningRank = [a, b, d, c] }
        XCTAssertEqual(server.patched, [d, c])
        assertServerMatches(m)

        server.forgetRequests()
        await rerank(m) { $0.catRanks[.drinks] = [s2, s1, s3] }
        XCTAssertEqual(server.patched, [s2, s1])
        assertServerMatches(m)
    }

    // MARK: Failures

    func testALostReplySendsTheWholeOrderNextTime() async throws {
        try await sync([a, b, c, d], [s1, s2])
        server.loseReply(for: c)
        do {
            try await sync([a, b, d, c], [s1, s2])
            XCTFail("the reply was lost")
        } catch {
            XCTAssertEqual(sendFailureKind(error), .passing)
        }
        XCTAssertEqual(server.patched, [d, c], "a dead connection still ends it there")

        let next = try await sync([a, b, d, c], [s1, s2])
        XCTAssertEqual(next, [a, b, d, c, s1, s2])
        let after = try await sync([a, b, d, c], [s1, s2])
        XCTAssertEqual(after, [])
    }

    func testARefusedRowIsTriedAgainAndTheOthersArent() async throws {
        server.refuses = b
        do {
            try await sync([a, b, c], [s1])
            XCTFail("b was refused")
        } catch {
            XCTAssertEqual(sendFailureKind(error), .refused)
        }
        XCTAssertEqual(server.patched, [a, b, c, s1])
        server.refuses = nil
        let next = try await sync([a, b, c], [s1])
        XCTAssertEqual(next, [b])
    }

    func testAReRankMadeOfflineLandsOnceBackOnline() async throws {
        server.fill(library(), owner: me)
        let m = try await launch()
        server.offline = true
        await rerank(m) { $0.eveningRank = [d, a, b, c] }
        await rerank(m) { $0.catRanks[.drinks] = [s3, s1, s2] }
        XCTAssertEqual(server.rank(ofNight: a), 0, "nothing has reached it")

        server.offline = false
        m.retryUnsavedNightsQuietly()
        await m.serverWritesDone()
        assertServerMatches(m)
        XCTAssertEqual(Set(server.patched), [a, b, c, d, s1, s2, s3], "after a dead connection, all of it")

        server.forgetRequests()
        await rerank(m) { $0.eveningRank = [d, a, c, b] }
        XCTAssertEqual(server.patched, [c, b])
        assertServerMatches(m)
    }

    /// Closed before it got back online. The library that loads says what the server still has.
    func testAReRankMadeOfflineLandsAfterARelaunch() async throws {
        server.fill(library(), owner: me)
        let before = try await launch()
        server.offline = true
        await rerank(before) { $0.eveningRank = [a, b, d, c] }

        server.offline = false
        api.rankRecord = RankRecord()   // a new run of the app remembers nothing
        server.forgetRequests()
        let m = try await launch()
        XCTAssertEqual(m.db.eveningRank, [a, b, d, c])
        XCTAssertEqual(server.patched, [d, c])
        assertServerMatches(m)
    }

    // MARK: Nights and stops that come and go

    /// The rank written before the night was there changed nothing, and its save then brought an older one.
    func testANightIsSentAfterItsFirstSave() async throws {
        server.fill(library(), owner: me)
        let new = "33333333-3333-4333-8333-3333333333a1", bar = "44444444-4444-4444-8444-4444444444a1"
        let order = [a, new, b, c, d]
        try await sync(order, [s1, s2, s3, bar])
        XCTAssertNil(server.rank(ofNight: new))

        let stop = SyncStop(id: bar, name: "Dante", category: .drinks, subtype: nil, area: nil, highlight: false,
                            bucket: .loved, categoryRank: 0, timeMinutes: nil, latitude: nil, longitude: nil)
        try await api.syncNight(id: new, title: "New", person: "", date: "2026-12-20", score: 9, bucket: .loved,
                                rankIndex: 0, stops: [stop])
        XCTAssertEqual(server.rank(ofNight: new), 0)
        let sent = try await sync(order, [s1, s2, s3, bar])
        XCTAssertEqual(sent, [new, bar])
        XCTAssertEqual(server.rank(ofNight: new), 1)
        XCTAssertEqual(server.rank(ofStop: bar), 3)
    }

    /// A night waiting for its first save is left out of the order, and isn't taken for saved.
    func testRowsLeftOutGoWithALaterOrder() async throws {
        let first = try await sync([a, b], [s1])
        XCTAssertEqual(first, [a, b, s1])
        let withNew = try await sync([a, b, c], [s1, s2])
        XCTAssertEqual(withNew, [c, s2])
        let withoutThem = try await sync([a, b], [s1])
        XCTAssertEqual(withoutThem, [])
        let back = try await sync([a, b, c], [s1, s2])
        XCTAssertEqual(back, [c, s2])
    }

    /// Edit night puts stops in with the rank they had when it was saved, and a stop ranked afterwards
    /// is saved in a call of its own.
    func testStopsAnotherSaveWroteAreSentAgain() async throws {
        server.fill(library(), owner: me)
        try await sync([a, b], [s1, s2, s3])
        func stop(_ id: String) -> SyncStop {
            SyncStop(id: id, name: "Bar \(id.suffix(1))", category: .drinks, subtype: nil, area: nil, highlight: false,
                     bucket: .loved, categoryRank: 0, timeMinutes: nil, latitude: nil, longitude: nil)
        }
        try await api.saveEditedStops(nightId: a, ordered: [stop(s1), stop(s2)], removed: [])
        let afterEdit = try await sync([a, b], [s1, s2, s3])
        XCTAssertEqual(afterEdit, [s1, s2])

        try? await api.saveRankedNewStop(AddStopWithRankParams(
            nightId: a, stopId: s3, name: "Bar 3", category: .drinks, subtype: nil, area: nil, highlight: false,
            sortOrder: 2, timeMinutes: nil, latitude: nil, longitude: nil, bucket: .loved, categoryRank: 0))
        let afterStop = try await sync([a, b], [s1, s2, s3])
        XCTAssertEqual(afterStop, [s3])
    }

    // MARK: Another phone, another account

    /// Another phone (Lore 1.0 rewrites everything) changed the order an hour ago.
    func testAnOldRecordIsCheckedFirst() async throws {
        server.fill(library(), owner: me)
        try await sync([a, b, c, d], [s1, s2, s3])
        server.set(night: b, rank: 3)
        api.rankRecordNow = { Date().addingTimeInterval(3600) }
        let sent = try await sync([a, b, c, d], [s1, s2, s3])
        XCTAssertEqual(server.reads, 1)
        XCTAssertEqual(sent, [b])
        XCTAssertEqual(server.rank(ofNight: b), 1)
    }

    func testSigningOutClearsIt() async throws {
        try await sync([a, b], [s1])
        api.clearSession()
        session.signIn(me)
        let again = try await sync([a, b], [s1])
        XCTAssertEqual(again, [a, b, s1], "even for the same account")

        api.clearSession()
        session.signIn(other)
        let next = try await sync([a, b], [s1])
        XCTAssertEqual(next, [a, b, s1])
    }

    /// Signed in over another account, without a log out between.
    func testSwitchingAccountsClearsIt() async throws {
        try await sync([a, b], [s1])
        session.signIn(other)
        let theirs = try await sync([a, b], [s1])
        XCTAssertEqual(theirs, [a, b, s1])
    }
}
