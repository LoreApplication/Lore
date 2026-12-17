import XCTest
@testable import LoreApp

/// Offline stand-in for the network that can hold a reply back, and logs when each request
/// starts, finishes or is cancelled, in order. Never reaches a real server.
final class SlowStubNetwork: URLProtocol {
    struct Reply {
        var status: Int
        var body: String = ""
        var delay: TimeInterval = 0
    }
    struct Seen {
        let method: String; let path: String; let query: String; let auth: String?
        var apikey: String? = nil
        /// The JSON body as sent, or "" when there was none.
        var body: String = ""
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) -> Reply)?
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ handler: @escaping (URLRequest) -> Reply) {
        lock.withLock { self.handler = handler; log = []; seen = [] }
        URLProtocol.registerClass(SlowStubNetwork.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(SlowStubNetwork.self)
        lock.withLock { handler = nil; log = []; seen = [] }
    }

    /// "start POST /rest/v1/rpc/register_device_token", "finish …", "cancel …", in order.
    static var events: [String] { lock.withLock { log } }
    static var requests: [Seen] { lock.withLock { seen } }

    /// URLProtocol usually gets the body as a stream, not `httpBody`.
    private static func bodyText(_ rq: URLRequest) -> String {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&chunk, maxLength: chunk.count)
                if n <= 0 { break }
                buffer.append(chunk, count: n)
            }
            data = buffer
        }
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Guarded by `lock`.
    private var done = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private var name: String { "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")" }

    override func startLoading() {
        let rq = request
        let name = self.name
        let reply = Self.lock.withLock { () -> Reply in
            Self.log.append("start \(name)")
            Self.seen.append(Seen(method: rq.httpMethod ?? "GET", path: rq.url?.path ?? "",
                                  query: rq.url?.query ?? "",
                                  auth: rq.value(forHTTPHeaderField: "Authorization"),
                                  apikey: rq.value(forHTTPHeaderField: "apikey"),
                                  body: Self.bodyText(rq)))
            return Self.handler?(rq) ?? Reply(status: 500)
        }
        let deliver = { [weak self] in
            guard let self else { return }
            let go = Self.lock.withLock { () -> Bool in
                guard !self.done else { return false }
                self.done = true
                Self.log.append("finish \(name)")
                return true
            }
            guard go else { return }
            let response = HTTPURLResponse(url: rq.url!, statusCode: reply.status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: deliver)
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        let name = self.name
        Self.lock.withLock {
            guard !done else { return }
            done = true
            Self.log.append("cancel \(name)")
        }
    }
}

/// BB-38: log out could leave this phone's row in `device_tokens`, so it kept getting the old
/// account's pushes. The delete went out with the stored access token and no refresh on 401,
/// without being awaited, after which log out cleared the session at once; and a token upload
/// still in flight could land after the delete and put the row back.
@MainActor
final class PushLogOutTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit", "push.pendingDelete"]
    private var saved: [String: Any] = [:]
    private var savedGrace: TimeInterval = 0
    private var savedDeleteTimeout: TimeInterval = 0
    private let uid = "11111111-1111-4111-8111-111111111111"

    private static let rpc = "POST /rest/v1/rpc/register_device_token"
    private static let delete = "DELETE /rest/v1/device_tokens"
    private static let expired = #"{"code":"PGRST303","message":"JWT expired"}"#
    private var freshSession: String {
        #"{"access_token":"new-access","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
    }

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        UserDefaults.standard.removeObject(forKey: "push.pendingDelete")
        savedGrace = PushManager.uploadGrace
        savedDeleteTimeout = PushManager.deleteTimeout
        // Signed in: uploads are allowed again after an earlier test's log out.
        PushManager.shared.sessionDidStart()
    }

    override func tearDown() async throws {
        SlowStubNetwork.stop()
        PushManager.uploadGrace = savedGrace
        PushManager.deleteTimeout = savedDeleteTimeout
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func waitUntil(_ condition: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func deletes() -> [SlowStubNetwork.Seen] {
        SlowStubNetwork.requests.filter { $0.method == "DELETE" && $0.path == "/rest/v1/device_tokens" }
    }

    private func index(_ event: String) -> Int? { SlowStubNetwork.events.firstIndex(of: event) }

    // MARK: Expired session

    /// The access token had lapsed: the delete got a 401 and the row stayed. Now it refreshes
    /// the held session and deletes again. Log out waits for that, but the session is already off
    /// the phone during both deletes (a force-quit there must open signed out), and the refreshed
    /// one is never stored.
    func testLogOutRefreshesAnExpiredSessionToDeleteThePushToken() async {
        let fresh = freshSession
        let expired = Self.expired
        let storedDuringDeletes = Recorder()
        SlowStubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/token" { return .init(status: 200, body: fresh) }
            if path == "/rest/v1/device_tokens" {
                storedDuringDeletes.add(UserDefaults.standard.string(forKey: "sb.access"))
                return rq.value(forHTTPHeaderField: "Authorization") == "Bearer new-access"
                    ? .init(status: 204) : .init(status: 401, body: expired)
            }
            return .init(status: 500)
        }
        let auth = AuthModel()

        await auth.logOut()

        // Both tries already happened when log out returned: it waited for them.
        XCTAssertEqual(deletes().map(\.auth), ["Bearer old-access", "Bearer new-access"])
        XCTAssertEqual(deletes().first?.query, "token=eq.device-token")
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/auth/v1/token" }.count, 1)
        // The session was already off the phone when the deletes went out (a force-quit then
        // must not open signed in): they used the session log out held in memory.
        XCTAssertEqual(storedDuringDeletes.values, [nil, nil],
                       "The session is cleared before the delete, not after.")
        // Then the session, refreshed one included, is gone.
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.access"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "push.deviceToken"))
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(auth.isLoggedIn)
    }

    // MARK: Never hangs

    func testLogOutDoesNotHangOnASlowDelete() async {
        PushManager.deleteTimeout = 0.3
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204, delay: 10) : .init(status: 500)
        }
        let auth = AuthModel()
        let started = Date()

        await auth.logOut()

        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        XCTAssertEqual(deletes().count, 1)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        await waitUntil { self.index("cancel \(Self.delete)") != nil }
    }

    /// Log out gave up on the delete while its token refresh was still out. The refresh coming
    /// back afterwards must not store a session again: the next launch would be signed in.
    /// (Since log out holds the session in memory, giving up cancels that refresh, so it ends
    /// with "cancel" rather than "finish". Either way nothing may be stored.)
    ///
    /// #298-22: no timing budget to miss. On a slow runner the refresh may not have started when
    /// log out gave up (the delete task is cancelled first, so it never starts after); when it
    /// did start, the test waits for it to end. The assertions hold either way.
    func testRefreshThatReturnsAfterLogOutDoesNotRestoreTheSession() async {
        PushManager.deleteTimeout = 1
        let fresh = freshSession
        let expired = Self.expired
        SlowStubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            // Far longer than log out waits: log out always gives up while it is out.
            if path == "/auth/v1/token" { return .init(status: 200, body: fresh, delay: 30) }
            if path == "/rest/v1/device_tokens" { return .init(status: 401, body: expired) }
            return .init(status: 500)
        }
        let auth = AuthModel()

        await auth.logOut()
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        if index("start POST /auth/v1/token") != nil {
            await waitUntil { self.index("finish POST /auth/v1/token") != nil
                || self.index("cancel POST /auth/v1/token") != nil }
        }

        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.access"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.uid"))
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertEqual(deletes().count, 1, "No retry after the session was cleared.")
    }

    // MARK: Upload in flight

    /// A token upload already sent when log out starts is let finish first, so the delete is
    /// the last write and the row stays gone.
    func testUploadInFlightFinishesBeforeTheDelete() async {
        PushManager.uploadGrace = 3
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/rest/v1/rpc/register_device_token": return .init(status: 200, delay: 0.3)
            case "/rest/v1/device_tokens": return .init(status: 204)
            default: return .init(status: 500)
            }
        }
        PushManager.shared.didRegister(deviceToken: Data([0xAB, 0xCD]))
        await waitUntil { self.index("start \(Self.rpc)") != nil }

        await AuthModel().logOut()

        guard let finished = index("finish \(Self.rpc)"), let deleted = index("start \(Self.delete)") else {
            return XCTFail("events: \(SlowStubNetwork.events)")
        }
        XCTAssertLessThan(finished, deleted, "events: \(SlowStubNetwork.events)")
        XCTAssertEqual(deletes().first?.query, "token=eq.abcd")
        XCTAssertEqual(SlowStubNetwork.events.filter { $0 == "start \(Self.rpc)" }.count, 1)
    }

    /// An upload too slow to wait for is cancelled before the delete goes out, so its reply
    /// can never be the last word.
    func testSlowUploadIsCancelledAndNeverLandsAfterTheDelete() async {
        PushManager.uploadGrace = 0.2
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/rest/v1/rpc/register_device_token": return .init(status: 200, delay: 10)
            case "/rest/v1/device_tokens": return .init(status: 204)
            default: return .init(status: 500)
            }
        }
        PushManager.shared.didRegister(deviceToken: Data([0xAB, 0xCD]))
        await waitUntil { self.index("start \(Self.rpc)") != nil }

        await AuthModel().logOut()

        await waitUntil { self.index("cancel \(Self.rpc)") != nil }
        XCTAssertNil(index("finish \(Self.rpc)"), "events: \(SlowStubNetwork.events)")
        XCTAssertNotNil(index("start \(Self.delete)"))
        XCTAssertEqual(SlowStubNetwork.events.filter { $0 == "start \(Self.rpc)" }.count, 1,
                       "The cancelled upload is not retried.")
    }

    /// An upload that was queued but hadn't been sent when log out started is never sent.
    func testUploadQueuedBeforeLogOutIsNeverSent() async {
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204) : .init(status: 200)
        }
        PushManager.shared.didRegister(deviceToken: Data([0xAB, 0xCD]))

        await AuthModel().logOut()
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertNil(index("start \(Self.rpc)"), "events: \(SlowStubNetwork.events)")
        XCTAssertEqual(deletes().map(\.query), ["token=eq.abcd"])
    }

    /// Log out blocks uploads until the next sign-in; signing in lets them through again.
    func testSignInAfterLogOutUploadsAgain() async {
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/device_tokens" ? .init(status: 204) : .init(status: 200)
        }
        await AuthModel().logOut()
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set(uid, forKey: "sb.uid")

        PushManager.shared.sessionDidStart()
        PushManager.shared.didRegister(deviceToken: Data([0x01]))

        await waitUntil { self.index("finish \(Self.rpc)") != nil }
        XCTAssertEqual(SlowStubNetwork.requests.filter { $0.path == "/rest/v1/rpc/register_device_token" }
            .map(\.auth), ["Bearer old-access"])
    }
}

/// Values a stub handler saw, read back by the test.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String?] = []
    func add(_ value: String?) { lock.withLock { seen.append(value) } }
    var values: [String?] { lock.withLock { seen } }
}
