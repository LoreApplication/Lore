import XCTest
import LoreCore
@testable import LoreApp

/// Regression tests for BB-5: a new night's first save (`AppModel.commit`) ran on its own task
/// with rank rows taken when the night was logged, outside the queue (`rankWrites`) that keeps
/// re-ranks and Edit Night saves in order. While the night was still saving (its stop photos
/// upload before `syncNight` returns):
/// - a re-rank made meanwhile was overwritten by the save's older rows, which landed last;
/// - an Edit Night save of the new night ran before its insert and matched nothing;
/// - two nights logged back to back each sent rows that didn't know about the other, so the
///   server ended up with two nights (or stops) at the same rank_index (category_rank).
/// Now the save waits its turn in the queue and builds its rows from the database when it runs.
///
/// The server is a fake that keeps a small model of the `nights` and `stops` rank columns, so
/// nothing goes over the network. Its new-night save can be held until a test releases it, like a
/// save waiting on photo uploads. A new night goes through the pending queue (`NightSyncServer`),
/// each send taking its turn in the same `rankWrites` queue as Edit Night and re-ranks; it is
/// recorded as "syncNight", the call `SupabaseAPI.savePendingNight` makes.
final class NewNightSaveOrderTests: XCTestCase {

    private var savedUid: Any?

    override func setUp() {
        super.setUp()
        // A night is only sent for the account that logged it, so someone is signed in.
        savedUid = UserDefaults.standard.object(forKey: "sb.uid")
        UserDefaults.standard.set("77777777-7777-4777-8777-777777777777", forKey: "sb.uid")
    }

    override func tearDown() {
        if let savedUid { UserDefaults.standard.set(savedUid, forKey: "sb.uid") }
        else { UserDefaults.standard.removeObject(forKey: "sb.uid") }
        super.tearDown()
    }

    /// Opens once; every wait before or after that returns.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.lock()
                if isOpen {
                    lock.unlock()
                    c.resume()
                } else {
                    waiters.append(c)
                    lock.unlock()
                }
            }
        }

        func open() {
            lock.lock()
            isOpen = true
            let waiting = waiters
            waiters = []
            lock.unlock()
            waiting.forEach { $0.resume() }
        }
    }

    /// Records the server writes in the order they land, and applies them to a model of the
    /// rank columns: an insert adds a row, a PATCH changes only rows that are already there.
    private final class FakeServer: EditNightServer, NightSyncServer, @unchecked Sendable {
        /// Whoever is signed in now, as in the app.
        var userId: String? { SupabaseAPI.shared.userId }
        private let lock = NSLock()
        private var _calls: [String] = []
        private var _started: Set<String> = []
        private var _nightRankWrites: [[String: Int]] = []
        private var _stopRankWrites: [[String: Int]] = []
        private var _nightRanks: [String: Int] = [:]
        private var _stopRanks: [String: Int] = [:]
        private var _titles: [String: String] = [:]
        private var gates: [String: Gate] = [:]

        var calls: [String] { lock.withLock { _calls } }
        /// Night id → rank_index, one entry per `syncRankPositions` call.
        var nightRankWrites: [[String: Int]] { lock.withLock { _nightRankWrites } }
        /// Stop id → category_rank, one entry per `syncRankPositions` call.
        var stopRankWrites: [[String: Int]] { lock.withLock { _stopRankWrites } }
        /// The server's rank_index of every night it has.
        var nightRanks: [String: Int] { lock.withLock { _nightRanks } }
        /// The server's category_rank of every stop it has.
        var stopRanks: [String: Int] { lock.withLock { _stopRanks } }
        var titles: [String: String] { lock.withLock { _titles } }
        func started(_ id: String) -> Bool { lock.withLock { _started.contains(id) } }

        func seed(nights: [String: Int], stops: [String: Int], titles: [String: String]) {
            lock.withLock {
                _nightRanks = nights
                _stopRanks = stops
                _titles = titles
            }
        }

        /// The save of new night `id` waits until the returned gate opens.
        func hold(_ id: String) -> Gate {
            let g = Gate()
            lock.withLock { gates[id] = g }
            return g
        }

        func fetchMyLibrary() async throws -> MyLibrary {
            MyLibrary(db: emptyDatabase(), rankingColumnsAvailable: true)
        }

        func savePendingNight(_ night: PendingNight) async throws -> [String] {
            let gate: Gate? = lock.withLock {
                _started.insert(night.id)
                return gates[night.id]
            }
            if let gate { await gate.wait() }
            lock.withLock {
                _calls.append("syncNight \(night.id)")
                _titles[night.id] = night.title
                if let r = night.rankIndex { _nightRanks[night.id] = r }
                for s in night.stops { if let r = s.categoryRank { _stopRanks[s.id] = r } }
            }
            return []
        }

        /// An edit made while the save was out. The real one PATCHes the night, as Edit Night does.
        func updateSavedNight(_ night: PendingNight, newTags: [PendingTag]) async throws -> [String] {
            try await updateNight(id: night.id, title: night.title, person: night.person, date: night.date)
            return []
        }

        func putNightPhoto(_ jpeg: Data, id: String, nightId: String) async throws -> String { "" }
        func attachNightPhoto(url: String, nightId: String, mayBeThere: Bool) async throws {}

        func updateNight(id: String, title: String, person: String, date: String) async throws {
            lock.withLock {
                _calls.append("updateNight \(id)")
                if _titles[id] != nil { _titles[id] = title }   // PATCH: only an existing row
            }
        }

        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            lock.withLock { _calls.append("saveEditedStops \(nightId)") }
        }

        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            lock.withLock {
                _calls.append("syncRankPositions")
                _nightRankWrites.append(Dictionary(uniqueKeysWithValues: nights.map { ($0.id, $0.rankIndex) }))
                _stopRankWrites.append(Dictionary(uniqueKeysWithValues: stops.map { ($0.id, $0.categoryRank) }))
                for n in nights where _nightRanks[n.id] != nil { _nightRanks[n.id] = n.rankIndex }
                for s in stops where _stopRanks[s.id] != nil { _stopRanks[s.id] = s.categoryRank }
            }
        }

        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {
            lock.withLock { _calls.append("saveRankedNewStop") }
        }

        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    // Two nights already on the server, each with a Dinner stop.
    private let n1 = "11111111-1111-4111-8111-111111111111"
    private let n2 = "22222222-2222-4222-8222-222222222222"
    private let s1 = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let s2 = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    // Nights logged in the tests, each with one Dinner stop.
    private let nightA = "33333333-3333-4333-8333-333333333333"
    private let nightB = "44444444-4444-4444-8444-444444444444"
    private let stopA = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
    private let stopB = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"

    private func database() -> AppDatabase {
        var db = emptyDatabase()
        db.items[s1] = Venue(id: s1, name: "Tacos", category: .dinner, eveningId: n1,
                             bucket: .loved, timeMinutes: 19 * 60)
        db.items[s2] = Venue(id: s2, name: "Ramen", category: .dinner, eveningId: n2,
                             bucket: .loved, timeMinutes: 19 * 60)
        db.catRanks[.dinner] = [s1, s2]
        db.evenings[n1] = Evening(id: n1, title: "Tacos night", person: "Sam",
                                  date: "2026-12-01", stopIds: [s1])
        db.evenings[n2] = Evening(id: n2, title: "Ramen night", person: "Jo",
                                  date: "2026-11-01", stopIds: [s2])
        db.eveningRank = [n1, n2]
        db.eveningBucket = [n1: .loved, n2: .loved]
        return db
    }

    /// The history is loaded (new nights are only sent then), and waiting nights stay in memory.
    @MainActor
    private func model() -> (AppModel, FakeServer) {
        let server = FakeServer()
        let m = AppModel(server: server, store: PendingWriteStore(directory: nil, ownerId: server.userId ?? ""))
        m.finishLoad(MyLibrary(db: database(), rankingColumnsAvailable: true), editsAtStart: 0)
        server.seed(nights: [n1: 0, n2: 1], stops: [s1: 0, s2: 1],
                    titles: [n1: "Tacos night", n2: "Ramen night"])
        m.editNightServer = server
        return (m, server)
    }

    /// `d` with a newly logged night: ranked at `nightIndex`, its stop first among Dinner stops,
    /// as the add flow's rank step leaves it before calling `commit`.
    private func adding(_ night: String, stop: String, at nightIndex: Int,
                        to d: AppDatabase) -> AppDatabase {
        var next = d
        next.items[stop] = Venue(id: stop, name: "Stop \(stop.prefix(4))", category: .dinner,
                                 eveningId: night, bucket: .loved, timeMinutes: 20 * 60)
        next.catRanks[.dinner, default: []].insert(stop, at: 0)
        next.evenings[night] = Evening(id: night, title: "New night", person: "",
                                       date: "2026-12-09", stopIds: [stop])
        next.eveningRank.insert(night, at: nightIndex)
        next.eveningBucket[night] = .loved
        return next
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath,
                           line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// Gives any write that isn't waiting its turn time to run.
    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func assertUnique(_ ranks: [String: Int], _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(ranks.values).count, ranks.count, "duplicate \(what): \(ranks)",
                       file: file, line: line)
    }

    // MARK: (a) a re-rank made while the night saves

    @MainActor
    func testReRankMadeWhileANewNightSavesLandsLast() async {
        let (m, server) = model()
        let insert = server.hold(nightA)
        m.commit(adding(nightA, stop: stopA, at: 1, to: m.db), addedId: nightA)   // [n1, A, n2]
        await waitUntil { server.started(nightA) }

        // Re-rank another night while the new one is still saving: Ramen night to the top.
        var ranked = m.db
        ranked.eveningRank = [n2, n1, nightA]
        m.applyRerank(ranked)
        await settle()
        XCTAssertEqual(server.nightRankWrites.count, 0,
                       "the re-rank waits for the new night's insert")

        insert.open()
        await m.serverWritesDone()

        XCTAssertEqual(server.calls, ["syncNight \(nightA)", "syncRankPositions", "syncRankPositions"])
        // The last rank write carries the re-ranked order and the new night.
        XCTAssertEqual(server.nightRankWrites.last, [n2: 0, n1: 1, nightA: 2])
        // So the server ends where the phone is.
        XCTAssertEqual(server.nightRanks, [n2: 0, n1: 1, nightA: 2])
        XCTAssertEqual(server.stopRanks, [stopA: 0, s1: 1, s2: 2])
    }

    // MARK: (b) an Edit Night save of the night while it saves

    @MainActor
    func testEditNightSaveOfANewNightRunsAfterItsInsert() async {
        let (m, server) = model()
        let insert = server.hold(nightA)
        m.commit(adding(nightA, stop: stopA, at: 0, to: m.db), addedId: nightA)
        await waitUntil { server.started(nightA) }

        m.updateNight(eveningId: nightA, title: "Birthday", person: "", date: "2026-12-09",
                      stops: [StopDraft(tmpId: stopA, name: "Stop cccc", category: .dinner,
                                        timeMinutes: 20 * 60)])
        await settle()
        XCTAssertFalse(server.calls.contains("updateNight \(nightA)"),
                       "the edit waits for the night to exist on the server")

        insert.open()
        await m.serverWritesDone()

        let calls = server.calls
        let inserted = calls.firstIndex(of: "syncNight \(nightA)")
        let edited = calls.firstIndex(of: "updateNight \(nightA)")
        XCTAssertNotNil(inserted)
        XCTAssertNotNil(edited)
        if let inserted, let edited { XCTAssertLessThan(inserted, edited) }
        XCTAssertEqual(server.titles[nightA], "Birthday", "the edit isn't lost")
    }

    // MARK: (c) two nights logged back to back

    @MainActor
    func testTwoNightsLoggedBackToBackEndWithUniqueRanks() async {
        let (m, server) = model()
        let insertA = server.hold(nightA)
        let insertB = server.hold(nightB)
        m.commit(adding(nightA, stop: stopA, at: 0, to: m.db), addedId: nightA)   // [A, n1, n2]
        m.commit(adding(nightB, stop: stopB, at: 0, to: m.db), addedId: nightB)   // [B, A, n1, n2]

        // The second save finishing first (the first is still uploading photos) is the order
        // that left stale rows last.
        insertB.open()
        await settle()
        insertA.open()
        // The second night joins the queue once the first is done, so wait for both.
        await m.syncIdle()

        XCTAssertEqual(server.calls, ["syncNight \(nightA)", "syncRankPositions",
                                      "syncNight \(nightB)", "syncRankPositions"])
        for (nights, stops) in zip(server.nightRankWrites, server.stopRankWrites) {
            assertUnique(nights, "rank_index in one write")
            assertUnique(stops, "category_rank in one write")
        }
        let last = server.nightRankWrites.last ?? [:]
        assertUnique(last, "rank_index in the last write")
        XCTAssertEqual(last, [nightB: 0, nightA: 1, n1: 2, n2: 3])
        assertUnique(server.nightRanks, "rank_index on the server")
        assertUnique(server.stopRanks, "category_rank on the server")
        XCTAssertEqual(server.nightRanks, [nightB: 0, nightA: 1, n1: 2, n2: 3])
        XCTAssertEqual(server.stopRanks, [stopB: 0, stopA: 1, s1: 2, s2: 3])
    }

    // MARK: (d) the account changes while saves wait in the queue (BB-12)

    /// Regression: a queued save read the signed-in account when it ran, not when the night was
    /// logged, so after A logged out and B signed in, A's night was inserted into B's account.
    /// Now each queued job checks the account first and sends nothing for a signed-out one.
    @MainActor
    func testQueuedSavesSendNothingAfterTheAccountChanges() async {
        let accountA = "77777777-7777-4777-8777-777777777777"
        let accountB = "88888888-8888-4888-8888-888888888888"
        let savedUid = UserDefaults.standard.object(forKey: "sb.uid")
        defer {
            if let savedUid { UserDefaults.standard.set(savedUid, forKey: "sb.uid") }
            else { UserDefaults.standard.removeObject(forKey: "sb.uid") }
        }
        UserDefaults.standard.set(accountA, forKey: "sb.uid")
        let (m, server) = model()
        let insertA = server.hold(nightA)
        m.commit(adding(nightA, stop: stopA, at: 0, to: m.db), addedId: nightA)
        await waitUntil { server.started(nightA) }
        // Queued behind the first save: a second night and a re-rank.
        m.commit(adding(nightB, stop: stopB, at: 0, to: m.db), addedId: nightB)
        var ranked = m.db
        ranked.eveningRank = [n2, n1, nightA, nightB]
        m.applyRerank(ranked)

        // A logs out and B signs in while A's first save is still on its way.
        UserDefaults.standard.set(accountB, forKey: "sb.uid")
        insertA.open()
        await m.serverWritesDone()
        await settle()

        XCTAssertFalse(server.started(nightB), "A's queued night must not reach B's account")
        XCTAssertEqual(server.calls, ["syncNight \(nightA)"],
                       "only the save already under way when A signed out")
    }
}
