import XCTest
@testable import LoreApp

/// BB-31: Want to Try matched rows by name only. Saving a second, different night with the
/// same title handed back the first night as "already open", and logging a stop named like a
/// saved night's title ticked that night off. Saved nights now match by `source_night_id`,
/// places by name, and stops only ever tick off places.
final class WantToTryMatchingTests: XCTestCase {

    private func place(_ id: String, _ name: String, placeId: String? = nil, done: Bool = false) -> SBWantToTry {
        SBWantToTry(id: id, userId: "u", placeName: name, placeId: placeId, lat: nil, lng: nil, note: nil,
                    sourceNightId: nil, createdAt: "2026-12-01T10:00:00Z",
                    doneAt: done ? "2026-12-02T10:00:00Z" : nil)
    }

    private func night(_ id: String, _ title: String, _ nightId: String) -> SBWantToTry {
        SBWantToTry(id: id, userId: "u", placeName: title, placeId: nil, lat: nil, lng: nil, note: nil,
                    sourceNightId: nightId, createdAt: "2026-12-01T10:00:00Z", doneAt: nil)
    }

    // MARK: Duplicate check

    func testADifferentNightWithTheSameTitleIsNotADuplicate() {
        let open = [night("r1", "Date night", "n1")]
        XCTAssertNil(wantToTryDuplicate(placeName: "Date night", sourceNightId: "n2", in: open))
    }

    func testTheSameNightIsADuplicateEvenUnderANewTitle() {
        let open = [night("r1", "Date night", "n1")]
        XCTAssertEqual(wantToTryDuplicate(placeName: "Date night", sourceNightId: "n1", in: open)?.id, "r1")
        XCTAssertEqual(wantToTryDuplicate(placeName: "Renamed", sourceNightId: "n1", in: open)?.id, "r1")
    }

    func testAPlaceWithTheSameNameIsADuplicate() {
        let open = [place("p1", "Trick Dog")]
        XCTAssertEqual(wantToTryDuplicate(placeName: "  trick   DOG ", sourceNightId: nil, in: open)?.id, "p1")
    }

    func testAPlaceAndANightWithTheSameNameDontMatch() {
        XCTAssertNil(wantToTryDuplicate(placeName: "Date night", sourceNightId: nil,
                                        in: [night("r1", "Date night", "n1")]),
                     "a place is not a duplicate of a night titled the same")
        XCTAssertNil(wantToTryDuplicate(placeName: "Date night", sourceNightId: "n1",
                                        in: [place("p1", "Date night")]),
                     "a night is not a duplicate of a place named the same")
    }

    func testABlankNightIdSavesAPlace() {
        XCTAssertNil(wantToTryNightId("   "))
        XCTAssertNil(wantToTryNightId(nil))
        XCTAssertEqual(wantToTryNightId(" n1 "), "n1")
        XCTAssertEqual(wantToTryDuplicate(placeName: "Trick Dog", sourceNightId: "  ",
                                          in: [place("p1", "Trick Dog")])?.id, "p1")
    }

    // MARK: Ticking off

    func testALoggedStopNeverTicksOffASavedNight() {
        let open = [night("r1", "Date night", "n1"), place("p1", "Date night")]
        XCTAssertEqual(wantToTryRowsDone(by: [(name: "date night", placeId: nil)], in: open).map(\.id), ["p1"])
        XCTAssertTrue(wantToTryRowsDone(by: [(name: "Date night", placeId: nil)],
                                        in: [night("r1", "Date night", "n1")]).isEmpty)
    }

    func testALoggedStopStillTicksOffAPlace() {
        let open = [place("p1", "Trick Dog"), place("p2", "Zuni"), place("p3", "Tartine", placeId: "g1")]
        let done = wantToTryRowsDone(by: [(name: "TRICK DOG", placeId: nil), (name: "Tartine", placeId: "g2"),
                                          (name: "  ", placeId: nil)], in: open)
        XCTAssertEqual(done.map(\.id), ["p1"], "same name ticks off; a different place id doesn't")
        XCTAssertEqual(wantToTryRowsDone(by: [(name: "Tartine", placeId: "g1")], in: open).map(\.id), ["p3"])
        XCTAssertTrue(wantToTryRowsDone(by: [(name: "Trick Dog", placeId: nil)],
                                        in: [place("p1", "Trick Dog", done: true)]).isEmpty)
    }
}

/// Offline stand-in for `want_to_do` through PostgREST. Every request is answered from memory
/// and recorded. `oldIndex` plays the database before 20261211210000_want_to_do_dedupe.sql
/// (one open row per name); otherwise it plays the two indexes that file makes.
final class WantToTryStub: URLProtocol {
    struct Seen { let method: String; let query: [String: String]; let body: [String: Any] }

    final class Server: @unchecked Sendable {
        var rows: [SBWantToTry] = []
        var oldIndex = false
        /// Inserted just before the next POST is checked: another device's save that won a race.
        var racedRow: SBWantToTry? = nil
        var nextId = 1

        func handle(_ s: Seen) -> (Int, String) {
            switch s.method {
            case "GET":
                let open = s.query["done_at"] == "is.null"
                return (200, encode(rows.filter { !open || $0.doneAt == nil }))
            case "POST":
                if let r = racedRow { rows.append(r); racedRow = nil }
                let name = s.body["place_name"] as? String ?? ""
                let nightId = s.body["source_night_id"] as? String
                let clash = rows.contains { r in
                    guard r.doneAt == nil else { return false }
                    if oldIndex { return normalizedPlaceName(r.placeName) == normalizedPlaceName(name) }
                    if let n = nightId { return r.sourceNightId == n }
                    return r.sourceNightId == nil && normalizedPlaceName(r.placeName) == normalizedPlaceName(name)
                }
                if clash {
                    return (409, #"{"code":"23505","message":"duplicate key value violates unique constraint \"want_to_do_open_name_key\""}"#)
                }
                let row = SBWantToTry(id: "new\(nextId)", userId: s.body["user_id"] as? String ?? "",
                                      placeName: name, placeId: s.body["place_id"] as? String, lat: nil, lng: nil,
                                      note: nil, sourceNightId: nightId, createdAt: "2026-12-11T10:00:00Z", doneAt: nil)
                nextId += 1
                rows.append(row)
                return (201, encode([row]))
            case "PATCH":
                return (204, "")
            default:
                return (200, "[]")
            }
        }

        private func encode(_ rows: [SBWantToTry]) -> String {
            String(data: (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ server: Server) {
        lock.withLock { self.server = server; seen = [] }
        URLProtocol.registerClass(WantToTryStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(WantToTryStub.self)
        lock.withLock { server = nil; seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var query: [String: String] = [:]
        for item in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        let body = Self.bodyData(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let s = Seen(method: request.httpMethod ?? "GET", query: query, body: body)
        let isWantToDo = request.url?.path == "/rest/v1/want_to_do"
        let reply = Self.lock.withLock { () -> (Int, String) in
            guard isWantToDo else { return (200, "[]") }   // error reports and the like
            Self.seen.append(s)
            return Self.server?.handle(s) ?? (500, "")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

/// The two BB-31 scenarios end to end through `SupabaseAPI`, against the database both
/// before and after the migration.
@MainActor
final class WantToTryDedupeFlowTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "31313131-3131-4131-8131-313131313131"
    private let api = SupabaseAPI.shared
    private var server = WantToTryStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        server = WantToTryStub.Server()
        WantToTryStub.start(server)
    }

    override func tearDown() async throws {
        WantToTryStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func requests(_ method: String) -> [WantToTryStub.Seen] {
        WantToTryStub.requests.filter { $0.method == method }
    }

    // MARK: Scenario 1: two different nights titled "Date night"

    func testSecondNightWithTheSameTitleIsSavedAsItsOwnRow() async throws {
        let first = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        let second = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n2")
        XCTAssertTrue(first.created)
        XCTAssertTrue(second.created, "a different night is not 'already open'")
        XCTAssertNotEqual(second.row.id, first.row.id)
        XCTAssertEqual(second.row.sourceNightId, "n2")
        XCTAssertEqual(requests("POST").count, 2)
    }

    func testSavingTheSameNightAgainReturnsTheOpenRow() async throws {
        let first = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        let again = try await api.addWantToTry(placeName: "Renamed night", sourceNightId: "n1")
        XCTAssertFalse(again.created)
        XCTAssertEqual(again.row.id, first.row.id)
        XCTAssertEqual(requests("POST").count, 1, "no second insert")
    }

    func testAPlaceNamedLikeASavedNightIsSaved() async throws {
        _ = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        let place = try await api.addWantToTry(placeName: "Date night")
        XCTAssertTrue(place.created)
        XCTAssertNil(place.row.sourceNightId)
        XCTAssertNil(requests("POST").last?.body["source_night_id"], "a place sends no night id")
    }

    func testTheSamePlaceTwiceIsStillAlreadyOpen() async throws {
        let first = try await api.addWantToTry(placeName: "Trick Dog")
        let again = try await api.addWantToTry(placeName: "  trick  dog ")
        XCTAssertFalse(again.created)
        XCTAssertEqual(again.row.id, first.row.id)
        XCTAssertEqual(requests("POST").count, 1)
    }

    func testARaceLostToTheSameNightReturnsTheWinner() async throws {
        server.racedRow = SBWantToTry(id: "winner", userId: uid, placeName: "Date night", placeId: nil,
                                      lat: nil, lng: nil, note: nil, sourceNightId: "n1",
                                      createdAt: "2026-12-11T09:00:00Z", doneAt: nil)
        let r = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        XCTAssertFalse(r.created)
        XCTAssertEqual(r.row.id, "winner")
    }

    func testARaceLostToADifferentNightIsNotReturnedAsThisOne() async throws {
        server.oldIndex = true
        server.racedRow = SBWantToTry(id: "other", userId: uid, placeName: "Date night", placeId: nil,
                                      lat: nil, lng: nil, note: nil, sourceNightId: "n1",
                                      createdAt: "2026-12-11T09:00:00Z", doneAt: nil)
        do {
            _ = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n2")
            XCTFail("the old index refuses it; it must not come back as night n1")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already on your list"), error.localizedDescription)
        }
    }

    // MARK: Before the migration (old name-only index)

    func testBeforeTheMigrationASecondNightSaysWhyInsteadOfReturningTheFirst() async throws {
        server.oldIndex = true
        _ = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        do {
            let r = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n2")
            XCTFail("expected a clear error, got row \(r.row.id) created=\(r.created)")
        } catch {
            XCTAssertEqual(error.localizedDescription,
                           "Something called \u{201C}Date night\u{201D} is already on your list. Tick it off or remove it, then save this one.")
        }
        XCTAssertEqual(server.rows.count, 1, "nothing else was written")
    }

    func testBeforeTheMigrationTheSameNightIsStillAlreadyOpen() async throws {
        server.oldIndex = true
        let first = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        let again = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        XCTAssertFalse(again.created)
        XCTAssertEqual(again.row.id, first.row.id)
    }

    // MARK: Scenario 2: a logged stop named like a saved night

    func testLoggingAStopNamedLikeASavedNightLeavesTheNightOpen() async throws {
        _ = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        try await api.markWantToTryDone(matching: [(name: "Date night", placeId: nil)])
        XCTAssertTrue(requests("PATCH").isEmpty, "no saved place matched, so nothing is ticked off")
    }

    func testLoggingAStopTicksOffOnlyThePlace() async throws {
        let n = try await api.addWantToTry(placeName: "Date night", sourceNightId: "n1")
        let p = try await api.addWantToTry(placeName: "Date night")
        try await api.markWantToTryDone(matching: [(name: "date  night", placeId: nil)])
        let patch = try XCTUnwrap(requests("PATCH").first)
        XCTAssertEqual(patch.query["id"], "in.(\(p.row.id))")
        XCTAssertFalse(patch.query["id"]?.contains(n.row.id) ?? true)
        XCTAssertEqual(patch.query["source_night_id"], "is.null", "the server also leaves nights alone")
        XCTAssertEqual(patch.query["done_at"], "is.null")
        XCTAssertEqual(patch.query["user_id"], "eq.\(uid)")
    }
}
