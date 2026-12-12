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
        let reply = Self.lock.withLock { () -> (Int, String) in
            Self.seen.append(Seen(path: request.url?.path ?? "",
                                  auth: request.value(forHTTPHeaderField: "Authorization"),
                                  method: request.httpMethod ?? "GET",
                                  query: Self.query(request),
                                  body: body))
            return Self.handler?(rq) ?? (500, "")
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
