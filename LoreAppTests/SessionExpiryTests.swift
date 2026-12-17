import XCTest
@testable import LoreApp

/// Which replies make `send` refresh the session and retry once.
final class SessionExpiryTests: XCTestCase {

    private func reply(_ status: Int, _ body: String = "") -> (Data, URLResponse) {
        let url = URL(string: "https://example.supabase.co/rest/v1/nights")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(body.utf8), response)
    }

    func test401IsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(401)))
    }

    func testJWTExpiredMessageIsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(400, #"{"message":"jwt expired"}"#)))
    }

    func testStorageExpClaimFailureIsExpired() {
        let body = #"{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed"}"#
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(403, body)))
    }

    func testPostgRESTJWTCodeIsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(400, #"{"code":"PGRST301","message":"JWSError"}"#)))
    }

    func testSuccessIsNotExpired() {
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(200, #"{"message":"jwt expired"}"#)))
    }

    func testOtherErrorsAreNotExpired() {
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(404, #"{"code":"PGRST205","message":"no such table"}"#)))
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(500, "upstream error")))
    }
}

/// Offline stand-in for the network: answers every request from `handler` and records them.
final class StubNetwork: URLProtocol {
    struct Seen {
        let path: String
        let auth: String?
        var method: String = "GET"
        var query: [String: String] = [:]
        var body: Data? = nil
        /// The JSON body, when there is one.
        var json: Any? { body.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
    }

    /// A request's body. URLSession hands it to a URLProtocol as a stream more often than not.
    static func bodyData(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    /// A request's query items by name.
    static func query(_ request: URLRequest) -> [String: String] {
        guard let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return [:] }
        var out: [String: String] = [:]
        for item in items { out[item.name] = item.value ?? "" }
        return out
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ handler: @escaping (URLRequest) -> (Int, String)) {
        lock.withLock { self.handler = handler; seen = [] }
        URLProtocol.registerClass(StubNetwork.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(StubNetwork.self)
        lock.withLock { handler = nil; seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // Read the body once, so the handler gets it too even when it came as a stream.
        var rq = request
        let body = Self.bodyData(request)
        if rq.httpBody == nil, let body { rq.httpBody = body }
        // The handler runs outside the lock: a handler that sleeps to simulate a slow server must
        // not block `requests`, or a test can't see the request while it is still in flight.
        let handler = Self.lock.withLock { () -> ((URLRequest) -> (Int, String))? in
            Self.seen.append(Seen(path: request.url?.path ?? "",
                                  auth: request.value(forHTTPHeaderField: "Authorization"),
                                  method: request.httpMethod ?? "GET",
                                  query: Self.query(request),
                                  body: body))
            return Self.handler
        }
        let reply = handler?(rq) ?? (500, "")
        // Status -2 stands for a request that timed out with no reply.
        if reply.0 == -2 {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Stop-photo uploads go through `send`, so an expired login is refreshed and the upload retried once.
@MainActor
final class StopPhotoExpiryTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "22222222-2222-4222-8222-222222222222"
    private let stopId = "33333333-3333-4333-8333-333333333333"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        StopPhotoUploads.shared.discard(nightId: nightId)
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// Storage's expired-token reply, as in `testStorageExpClaimFailureIsExpired`.
    private static let expiredStorage =
        #"{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed"}"#
    private var freshSession: String {
        #"{"access_token":"new-access","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
    }

    private func stageOnePhoto() -> [PendingStopPhoto] {
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-1", stopName: "Bar",
                                                      sortOrder: 0, stopId: stopId,
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: nightId)
        return StopPhotoUploads.shared.pending(for: nightId)
    }

    private func storageUploads() -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.path.hasPrefix("/storage/v1/object/night-photos/") }
    }

    func testExpiredStopPhotoUploadRefreshesAndRetriesOnce() async {
        let expired = Self.expiredStorage
        let fresh = freshSession
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") { return (200, fresh) }
            if path.hasPrefix("/storage/v1/object/night-photos/") {
                let auth = rq.value(forHTTPHeaderField: "Authorization")
                return auth == "Bearer new-access" ? (200, #"{"Key":"ok"}"#) : (403, expired)
            }
            return (201, "")
        }
        let batch = stageOnePhoto()
        XCTAssertEqual(batch.count, 1)

        await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)

        let uploads = storageUploads()
        XCTAssertEqual(uploads.map(\.auth), ["Bearer old-access", "Bearer new-access"])
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.count, 1)
        XCTAssertTrue(StopPhotoUploads.shared.pending(for: nightId).isEmpty,
                      "The photo should have landed after the retry.")
    }

    func testStopPhotoUploadThatKeepsFailingIsNotRetriedForever() async {
        let expired = Self.expiredStorage
        let fresh = freshSession
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") { return (200, fresh) }
            if path.hasPrefix("/storage/v1/object/night-photos/") { return (403, expired) }
            return (201, "")
        }
        let batch = stageOnePhoto()

        await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)

        XCTAssertEqual(storageUploads().map(\.auth), ["Bearer old-access", "Bearer new-access"])
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: nightId).count, 1,
                       "A photo that still fails stays queued for a later retry.")
    }
}

/// Refreshing a token before it runs out, so the first request doesn't have to fail.
final class SessionRenewalTests: XCTestCase {

    /// A token-shaped string with the given expiry (no signature: only the claims are read).
    static func jwt(exp: Date) -> String {
        func b64(_ s: String) -> String {
            Data(s.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(b64(#"{"alg":"none"}"#)).\(b64(#"{"exp":\#(Int(exp.timeIntervalSince1970))}"#)).sig"
    }

    func testReadsExpiry() {
        let exp = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(SupabaseAPI.tokenExpiry(Self.jwt(exp: exp)), exp)
    }

    func testUnreadableTokenHasNoExpiry() {
        XCTAssertNil(SupabaseAPI.tokenExpiry("not-a-token"))
        XCTAssertNil(SupabaseAPI.tokenExpiry("a.b.c"))
    }

    func testTokenNearExpiryIsRenewed() {
        let now = Date()
        XCTAssertTrue(SupabaseAPI.isExpiringSoon(Self.jwt(exp: now.addingTimeInterval(120)), now: now))
    }

    func testAlreadyExpiredTokenIsRenewed() {
        let now = Date()
        XCTAssertTrue(SupabaseAPI.isExpiringSoon(Self.jwt(exp: now.addingTimeInterval(-3600)), now: now))
    }

    func testFreshTokenIsLeftAlone() {
        let now = Date()
        XCTAssertFalse(SupabaseAPI.isExpiringSoon(Self.jwt(exp: now.addingTimeInterval(3000)), now: now))
    }

    func testUnreadableTokenIsLeftToThe401Path() {
        XCTAssertFalse(SupabaseAPI.isExpiringSoon("opaque-token"))
    }
}

/// A stored token that is about to expire is swapped before the request goes out, and the request
/// is sent once, with the new token.
@MainActor
final class SilentRefreshBeforeRequestTests: XCTestCase {
    /// A refused refresh also writes the unfinished-sign-out marker; it mustn't leak into other tests.
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "push.pendingDelete",
                        SupabaseAPI.signOutUnfinishedKey]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set(SessionRenewalTests.jwt(exp: Date().addingTimeInterval(-60)), forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    func testExpiredTokenIsRefreshedBeforeTheRequestAndSentOnce() async throws {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        let session = #"{"access_token":"\#(fresh)","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/auth/v1/token") { return (200, session) }
            let ok = rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(fresh)"
            return ok ? (200, "[]") : (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
        }
        _ = try await SupabaseAPI.shared.fetchMyNights()
        let nights = StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }
        XCTAssertEqual(nights.count, 1, "no failed first try")
        XCTAssertEqual(nights.first?.auth, "Bearer \(fresh)")
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.count, 1,
                       "exactly one refresh")
    }

    func testFailedRefreshStillGetsTheNormalErrorPath() async {
        StubNetwork.start { rq in
            (rq.url?.path ?? "").hasPrefix("/auth/v1/token")
                ? (400, #"{"error_code":"refresh_token_not_found"}"#)
                : (401, #"{"code":"PGRST301","message":"JWT expired"}"#)
        }
        do { _ = try await SupabaseAPI.shared.fetchMyNights(); XCTFail("should throw") }
        catch { /* sign-in is the caller's job; no crash, no loop */ }
        // Changed in #298 (Ben's decision): this asserted "stored session untouched", but the
        // refused session is revoked on the server, so leaving it stored let other requests keep
        // using it. A refused refresh token now takes the session off the phone at once.
        XCTAssertNil(UserDefaults.standard.string(forKey: "sb.refresh"), "the refused session is gone")
        XCTAssertNil(SupabaseAPI.shared.accessToken)
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/v1/token") }.count, 1,
                       "one refresh try, no loop")
        // Changed in #298 too: this was 1 (the request went out once, with the refused token).
        // The refusal takes the session off the phone before the waiting request goes out, and
        // early renewal doesn't send a request whose session is gone, so the revoked access token
        // never leaves the phone (ea8a83d). Still never retried.
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.count, 0,
                       "not sent with the revoked session, and not retried")
    }
}
