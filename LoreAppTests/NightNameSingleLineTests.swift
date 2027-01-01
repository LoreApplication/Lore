import XCTest
import LoreCore
@testable import LoreApp

/// Regression tests for #107: the night-name field wraps (vertical axis) at XL text, and Return
/// then typed a newline into it. A night's name and who it was with are one-line values, so
/// the save path flattens them (`singleLineText`): the app's database and the server never get
/// a newline, whatever the field let in.
final class NightNameSingleLineTests: XCTestCase {

    /// Records what Edit Night's Save sends to the server.
    private final class FakeServer: EditNightServer {
        var sent: [(title: String, person: String)] = []
        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { [] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            sent.append((title, person))
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private let night = "11111111-1111-1111-1111-111111111111"

    func testEditNightSaveFlattensTitleAndPerson() async {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: "Tacos night", person: "Sam",
                                     date: "2026-12-01", stopIds: [])
        db.eveningRank = [night]
        db.eveningBucket = [night: .loved]
        m.db = db
        let server = FakeServer()
        m.editNightServer = server

        m.updateNight(eveningId: night, title: "  WV Holiday\nBar\r\nCrawl\n", person: "Sam\rand Jo ",
                      date: "2026-12-01", stops: [])
        await m.serverWritesDone()

        XCTAssertEqual(m.db.evenings[night]?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(m.db.evenings[night]?.person, "Sam and Jo")
        XCTAssertEqual(server.sent.map { $0.title }, ["WV Holiday Bar Crawl"])
        XCTAssertEqual(server.sent.map { $0.person }, ["Sam and Jo"])
    }
}

/// The server writes themselves flatten the title and person, so no caller can send a newline.
final class NightNameRequestBodyTests: XCTestCase {

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [[String: Any]] = []
        func add(_ b: [String: Any]) { lock.withLock { bodies.append(b) } }
        var all: [[String: Any]] { lock.withLock { bodies } }
    }

    private let night = "22222222-2222-4222-8222-222222222222"

    /// A write goes out only for a signed-in account.
    private var session: TestSession!

    override func setUp() {
        super.setUp()
        session = .signedIn("11111111-1111-4111-8111-111111111111")
    }

    override func tearDown() {
        StubNetwork.stop()
        session.end()
        super.tearDown()
    }

    /// URLProtocol usually sees the body as a stream, not `httpBody`.
    private static func body(of rq: URLRequest) -> [String: Any]? {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            var out = Data()
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                out.append(buf, count: n)
            }
            data = out
        }
        guard let d = data else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private func captureNightWrites() -> Box {
        let box = Box()
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/nights", let b = Self.body(of: rq) { box.add(b) }
            return (204, "")
        }
        return box
    }

    func testUpdateNightSendsNoNewline() async throws {
        let box = captureNightWrites()
        try await SupabaseAPI.shared.updateNight(id: night, title: "WV Holiday\nBar\r\nCrawl",
                                                 person: "\nSam\r", date: "2026-12-01")
        let b = try XCTUnwrap(box.all.first)
        XCTAssertEqual(b["title"] as? String, "WV Holiday Bar Crawl")
        XCTAssertEqual(b["person"] as? String, "Sam")
    }

    func testUpdateNightPersonSendsNoNewline() async throws {
        let box = captureNightWrites()
        try await SupabaseAPI.shared.updateNightPerson(id: night, person: "Sam\nand Jo\n")
        let b = try XCTUnwrap(box.all.first)
        XCTAssertEqual(b["person"] as? String, "Sam and Jo")
    }
}
