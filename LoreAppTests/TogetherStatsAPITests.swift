import XCTest
import LoreCore
@testable import LoreApp

/// `SupabaseAPI.fetchTogetherStats` calls `together_stats` with `other_user` and reads its one
/// row. Offline: every request is answered from memory by this stub, never by Supabase. Every
/// reply is a 200, so nothing here queues an error report. Only RPC calls are recorded, so an
/// error report another test queued, sent while this stub is up, can't change the counts. (Telling "function missing" apart is
/// `Err.isMissingFunction`, covered in FriendProfilesTests.)
final class TogetherStatsStub: URLProtocol {
    final class Server: @unchecked Sendable {
        /// Path and JSON body of each request, in order.
        var requests: [(path: String, body: [String: Any])] = []
        var reply = "[]"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        URLProtocol.registerClass(TogetherStatsStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(TogetherStatsStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var reply = "[]"
        let path = request.url?.path ?? ""
        let body = Self.bodyData(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        Self.lock.withLock {
            guard let s = Self.server else { return }
            // Only RPC calls are recorded and given the scripted reply. ErrorReporter can send a
            // report queued by an earlier test (POST /rest/v1/app_errors) while this stub is up;
            // that is background traffic, not a request from fetchTogetherStats.
            if path.hasPrefix("/rest/v1/rpc/") {
                s.requests.append((path, body))
                reply = s.reply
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
final class TogetherStatsAPITests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "41414141-4141-4141-8141-414141414141"
    private let friend = "42424242-4242-4242-8242-424242424242"
    private let api = SupabaseAPI.shared
    private var server = TogetherStatsStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        server = TogetherStatsStub.Server()
        TogetherStatsStub.start(server)
    }

    override func tearDown() async throws {
        TogetherStatsStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    func testCallsTheRPCWithOtherUser() async throws {
        server.reply = #"[{"nights_together":5,"matched_spots":4,"same_band_spots":3,"loved_together":["Cafe Rose","Trick Dog"]}]"#
        let stats = try await api.fetchTogetherStats(otherUser: friend)
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertEqual(server.requests.first?.path, "/rest/v1/rpc/together_stats")
        XCTAssertEqual(server.requests.first?.body["other_user"] as? String, friend)
        XCTAssertEqual(server.requests.first?.body.count, 1, "only other_user is sent; the caller comes from the token")
        XCTAssertEqual(stats, TogetherStatsRow(nightsTogether: 5, matchedSpots: 4, sameBandSpots: 3,
                                            lovedTogether: ["Cafe Rose", "Trick Dog"]))
        XCTAssertEqual(try XCTUnwrap(stats.tasteMatch), 0.75, accuracy: 1e-9)
    }

    func testZerosRowReadsAsEmpty() async throws {
        server.reply = #"[{"nights_together":0,"matched_spots":0,"same_band_spots":0,"loved_together":[]}]"#
        let stats = try await api.fetchTogetherStats(otherUser: friend)
        XCTAssertEqual(stats, TogetherStatsRow.empty)
        XCTAssertNil(stats.tasteMatch)
    }

    func testSampleProfileIdMakesNoRequest() async throws {
        let stats = try await api.fetchTogetherStats(otherUser: "sample-friend")
        XCTAssertEqual(stats, TogetherStatsRow.empty)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testUnreadableReplyThrows() async {
        server.reply = #"[{"nights":5}]"#
        do {
            _ = try await api.fetchTogetherStats(otherUser: friend)
            XCTFail("a reply of the wrong shape must not read as zeros")
        } catch {}
    }

    func testSignedOutMakesNoRequest() async {
        UserDefaults.standard.removeObject(forKey: "sb.access")
        UserDefaults.standard.removeObject(forKey: "sb.uid")
        do {
            _ = try await api.fetchTogetherStats(otherUser: friend)
            XCTFail("expected a signed-out error")
        } catch {}
        XCTAssertTrue(server.requests.isEmpty)
    }
}
