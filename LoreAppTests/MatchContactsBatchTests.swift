import XCTest
@testable import LoreApp

/// `match_contacts` only reads the first 300 numbers, so `SupabaseAPI.matchContacts` sends a
/// long address book in batches of 300 (BB-16 follow-up). These tests pin the batching, the
/// merge of the batches' answers, and that a friend found in a later batch is still left out
/// of the invite list. Offline: the RPC is answered from memory.
final class MatchContactsStub: URLProtocol {
    final class Server: @unchecked Sendable {
        /// Phones sent per request, in order.
        var sentBatches: [[String]] = []
        /// Answers each request: the phones sent in that batch -> profiles to return.
        var answer: ([String]) -> [[String: Any]] = { _ in [] }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        NoNetwork.on
        URLProtocol.registerClass(MatchContactsStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(MatchContactsStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var reply = "[]"
        if request.url?.path == "/rest/v1/rpc/match_contacts" {
            let body = Self.bodyData(request)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let phones = body["phones"] as? [String] ?? []
            Self.lock.withLock {
                guard let s = Self.server else { return }
                s.sentBatches.append(phones)
                let rows = s.answer(phones)
                reply = String(data: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8),
                               encoding: .utf8) ?? "[]"
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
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

@MainActor
final class MatchContactsBatchTests: XCTestCase {

    private var session: TestSession!
    private let uid = "41414141-4141-4141-8141-414141414141"
    private let api = SupabaseAPI.shared
    private var server = MatchContactsStub.Server()

    override func setUp() async throws {
        session = TestSession.signedIn(uid, access: "test-access", refresh: "test-refresh")
        server = MatchContactsStub.Server()
        MatchContactsStub.start(server)
    }

    override func tearDown() async throws {
        MatchContactsStub.stop()
        session.end()
    }

    private func phones(_ count: Int) -> [String] {
        (0..<count).map { "+1415555\(String(format: "%04d", $0))" }
    }

    private func profile(_ id: String, matched: String?) -> [String: Any] {
        var row: [String: Any] = ["id": id, "username": "user_\(id)"]
        if let matched { row["matched_phone"] = matched }
        return row
    }

    // MARK: Batching

    func testNoNumbersSendsNothing() async throws {
        let found = try await api.matchContacts(phones: [])
        XCTAssertTrue(found.isEmpty)
        XCTAssertTrue(server.sentBatches.isEmpty, "an empty address book makes no request")
    }

    func testSmallAddressBookIsOneRequest() async throws {
        let list = phones(300)
        _ = try await api.matchContacts(phones: list)
        XCTAssertEqual(server.sentBatches.count, 1)
        XCTAssertEqual(server.sentBatches.first, list, "exactly 300 still fits one batch")
    }

    func testLongAddressBookGoesInBatchesOf300InOrder() async throws {
        let list = phones(650)
        _ = try await api.matchContacts(phones: list)
        XCTAssertEqual(server.sentBatches.map(\.count), [300, 300, 50])
        XCTAssertEqual(server.sentBatches.flatMap { $0 }, list, "every number is sent once, in order")
    }

    func testOneOverTheLimitSendsASecondBatchOfOne() async throws {
        let list = phones(301)
        _ = try await api.matchContacts(phones: list)
        XCTAssertEqual(server.sentBatches.map(\.count), [300, 1])
    }

    // MARK: Merging the answers

    func testMatchesFromEveryBatchAreKept() async throws {
        let list = phones(650)
        server.answer = { [self] batch in
            // One friend per batch, matched by the first number sent in that batch.
            [profile("friend-\(batch[0])", matched: batch[0])]
        }
        let found = try await api.matchContacts(phones: list)
        XCTAssertEqual(found.count, 3)
        XCTAssertEqual(found.compactMap(\.matchedPhone), [list[0], list[300], list[600]])
    }

    func testAFriendReturnedByTwoBatchesIsListedOnce() async throws {
        let list = phones(650)
        server.answer = { [self] batch in
            // The same account is on two cards, one number in each batch.
            [profile("shared-friend", matched: batch[0])]
        }
        let found = try await api.matchContacts(phones: list)
        XCTAssertEqual(found.map(\.id), ["shared-friend"])
        XCTAssertEqual(found.first?.matchedPhone, list[0], "the first batch's answer is the one kept")
    }

    func testBlockedAccountsAreDroppedFromEveryBatch() async throws {
        UserDefaults.standard.set(["blocked-one"], forKey: "sb.blocked")
        let list = phones(650)
        server.answer = { [self] batch in
            [profile("blocked-one", matched: batch[0]), profile("ok-\(batch[0])", matched: batch[1])]
        }
        let found = try await api.matchContacts(phones: list)
        XCTAssertFalse(found.contains { $0.id == "blocked-one" })
        XCTAssertEqual(found.count, 3, "the unblocked friend from each batch stays")
    }

    // MARK: Repeats (the daily cap counts every number sent)

    func testCheckingTheSameAddressBookAgainSendsNothingAndKeepsTheFriends() async throws {
        let list = phones(650)
        server.answer = { [self] batch in
            batch.contains(list[620]) ? [profile("friend", matched: list[620])] : []
        }
        _ = try await api.matchContacts(phones: list)
        XCTAssertEqual(server.sentBatches.count, 3)
        let again = try await api.matchContacts(phones: list)
        XCTAssertEqual(server.sentBatches.count, 3, "a repeat check (Feed reappearing) spends none of the cap")
        XCTAssertEqual(again.map(\.id), ["friend"])
        _ = try await api.matchContacts(phones: list + ["+14155559999"])
        XCTAssertEqual(server.sentBatches.last, ["+14155559999"], "only a new number is sent")
    }

    // MARK: Invite list after a long address book

    func testFriendFoundInALaterBatchIsNotOfferedAnInvite() async throws {
        let list = phones(650)
        let friendNumber = list[620]          // lives in the third batch
        server.answer = { [self] batch in
            batch.contains(friendNumber) ? [profile("friend", matched: friendNumber)] : []
        }
        let contacts = list.enumerated().map { i, p in
            DeviceContact(id: "c\(i)", name: "Contact \(i)", phone: p, allPhones: [p])
        }
        let matches = try await api.matchContacts(phones: list)
        let invitable = ContactSync.invitableContacts(contacts, matches: matches)
        XCTAssertEqual(invitable.count, 649)
        XCTAssertFalse(invitable.contains { $0.phone == friendNumber })
    }
}
