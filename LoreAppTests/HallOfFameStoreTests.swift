import XCTest
import LoreCore
@testable import LoreApp

/// Hall of Fame on the phone: `HallOfFameStore` keeps your marks per account, honours the yearly
/// limit before asking the server, keeps a mark made before the night reached the server (or
/// while offline) and sends it later, and undoes one only when the server says the year is full.
/// Offline: the server is stand-in closures.
@MainActor
final class HallOfFameStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "HallOfFameStoreTests"
    private let noah = "0de00000-0000-4000-8000-0000000000a1"
    private let ben = "0de00000-0000-4000-8000-0000000000a2"
    private let night = "0de00000-0000-4000-8000-0000000000b1"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private struct Offline: Error {}

    private final class Server {
        var marks: [HallOfFameMark]? = nil
        var answer: HallOfFameWrite = .saved
        var fails = false
        var writes: [(String, Bool)] = []
    }

    private func store(user: String? = nil, _ server: Server, limit: Int = 5) -> HallOfFameStore {
        let s = HallOfFameStore(defaults: defaults)
        let who = user ?? noah
        s.currentUser = { who }
        s.fetch = { server.marks }
        s.write = { id, on in
            server.writes.append((id, on))
            if server.fails { throw Offline() }
            // A saved write is on the server from then on, as it would be.
            if server.answer == .saved, server.marks != nil {
                server.marks = (server.marks ?? []).filter { $0.nightId != id }
                if on { server.marks?.append(HallOfFameMark(nightId: id, day: "2026-12-18")) }
            }
            return server.answer
        }
        s.limit = limit
        return s
    }

    func testMarkingSavesAndShows() async {
        let server = Server()
        let s = store(server)
        XCTAssertEqual(s.ask(nightId: night, day: "2026-12-18"), .ask)
        let ok = await s.mark(nightId: night, day: "2026-12-18")
        XCTAssertTrue(ok)
        XCTAssertTrue(s.isMarked(night.uppercased()), "ids match any case")
        XCTAssertEqual(server.writes.map(\.1), [true])
        await s.unmark(nightId: night)
        XCTAssertFalse(s.isMarked(night))
        XCTAssertEqual(server.writes.map(\.1), [true, false])
    }

    func testTheLimitIsCheckedBeforeTheServerIsAsked() async {
        let server = Server()
        let s = store(server, limit: 2)
        await s.mark(nightId: "a", day: "2026-01-01")
        await s.mark(nightId: "b", day: "2026-02-01")
        let third = await s.mark(nightId: "c", day: "2026-03-01")
        XCTAssertFalse(third, "a full year: the caller offers the swap")
        XCTAssertFalse(s.isMarked("c"))
        XCTAssertEqual(server.writes.count, 2, "nothing sent for the refused one")
        let swapped = await s.swap(out: "a", for: "c", day: "2026-03-01")
        XCTAssertTrue(swapped)
        XCTAssertEqual(s.marks.map(\.nightId).sorted(), ["b", "c"])
    }

    func testAMarkBeforeTheNightReachesTheServerWaitsAndGoesUpLater() async {
        let server = Server()
        server.answer = .notOnServer
        let s = store(server)
        await s.mark(nightId: night, day: "2026-12-18")
        XCTAssertTrue(s.isMarked(night), "shown at once")
        // Next launch: the night has synced, the server has no mark yet; the waiting one goes up.
        server.answer = .saved
        server.marks = []
        let again = store(server)
        await again.load()
        XCTAssertTrue(again.isMarked(night), "kept on the phone, sent, and now on the server")
        XCTAssertEqual(server.writes.last.map { $0.0 }, night)
        XCTAssertEqual(server.marks?.map(\.nightId), [night])
        XCTAssertEqual(again.marks.map(\.nightId), [night], "the server's list is the truth once it has it")
    }

    func testOfflineKeepsTheMark() async {
        let server = Server()
        server.fails = true
        let s = store(server)
        let ok = await s.mark(nightId: night, day: "2026-12-18")
        XCTAssertTrue(ok)
        XCTAssertTrue(s.isMarked(night), "nothing tapped is lost")
    }

    func testTheServerSayingFullUndoesIt() async {
        let server = Server()
        server.answer = .full
        let s = store(server)
        let ok = await s.mark(nightId: night, day: "2026-12-18")
        XCTAssertFalse(ok)
        XCTAssertFalse(s.isMarked(night))
    }

    func testEachAccountHasItsOwn() async {
        let server = Server()
        var user = noah
        let s = HallOfFameStore(defaults: defaults)
        s.currentUser = { user }
        s.fetch = { server.marks }
        s.write = { _, _ in .saved }
        await s.mark(nightId: night, day: "2026-12-18")
        user = ben
        XCTAssertFalse(s.isMarked(night), "Ben doesn't see Noah's marks")
        user = noah
        XCTAssertTrue(s.isMarked(night), "and Noah's come back from the phone")
    }

    func testTheServerListReplacesTheCopy() async {
        let server = Server()
        server.marks = [HallOfFameMark(nightId: "x", day: "2026-05-01")]
        let s = store(server)
        await s.load()
        XCTAssertEqual(s.marks.map(\.nightId), ["x"])
        server.marks = nil
        await s.load()
        XCTAssertEqual(s.marks.map(\.nightId), ["x"], "no answer (column not there yet): the copy stays")
    }

    /// The older card's stub is drawn only for a Hall of Fame night.
    func testTheShareCardCarriesTheMark() {
        var data = ShareCardData(title: "WV Holiday Bar Crawl", person: "Ben, Jake", score: 9.6, dateLabel: "Dec 18, 2026",
                                 venues: [], photoURLs: [])
        XCTAssertFalse(data.hallOfFame, "off by default")
        data.hallOfFame = true
        XCTAssertTrue(data.hallOfFame)
    }
}
