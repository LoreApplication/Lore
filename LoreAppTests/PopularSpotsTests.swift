import XCTest
import LoreCore
@testable import LoreApp

/// Answers `popular_spots` from memory and remembers what was sent. Offline.
final class PopularSpotsStub: URLProtocol {
    final class Server: @unchecked Sendable {
        var status = 200
        var reply = "[]"
        /// Path and JSON body of each request, in order.
        var requests: [(path: String, body: [String: Any])] = []
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        URLProtocol.registerClass(PopularSpotsStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(PopularSpotsStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var status = 200
        var reply = "[]"
        // Error reports and anything else the host app sends get an empty answer.
        if let path = request.url?.path, path.hasSuffix("/popular_spots") {
            let body = Self.bodyData(request)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            Self.lock.withLock {
                guard let s = Self.server else { return }
                s.requests.append((path, body))
                status = s.status
                reply = s.reply
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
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

/// `SupabaseAPI.fetchPopularSpots`, for the first-run "Been to any of these?" grid.
@MainActor
final class PopularSpotsTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let api = SupabaseAPI.shared
    private var server = PopularSpotsStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set("51515151-5151-4151-8151-515151515151", forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        server = PopularSpotsStub.Server()
        PopularSpotsStub.start(server)
    }

    override func tearDown() async throws {
        PopularSpotsStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    func testRowsBecomeSpotsInServerOrder() async throws {
        server.reply = """
        [{"name": "Westlight", "area": "Brooklyn, NY", "category": "Drinks", "latitude": 40.7223, "longitude": -73.9577},
         {"name": "Smalls", "area": null, "category": "Jazz", "latitude": 40.7344, "longitude": -74.0028},
         {"name": "WESTLIGHT", "area": null, "category": "Drinks", "latitude": 40.7223, "longitude": -73.9577},
         {"name": " ", "area": null, "category": null, "latitude": 40.73, "longitude": -74.0}]
        """
        let spots = try await api.fetchPopularSpots(latitude: 40.72, longitude: -73.96)
        XCTAssertEqual(spots.map(\.name), ["Westlight", "Smalls"], "no blank card and no place twice")
        XCTAssertEqual(spots.map(\.category), [.drinks, .other])
        XCTAssertEqual(spots.map(\.area), ["Brooklyn, NY", nil])
    }

    func testSendsACoarseLocationAndNothingElse() async throws {
        _ = try await api.fetchPopularSpots(latitude: 40.722345, longitude: -73.957712, limit: 9)
        XCTAssertEqual(server.requests.map(\.path), ["/rest/v1/rpc/popular_spots"])
        let body = try XCTUnwrap(server.requests.first?.body)
        XCTAssertEqual(Set(body.keys), ["p_lat", "p_lng", "p_limit"])
        XCTAssertEqual(try XCTUnwrap(body["p_lat"] as? Double), 40.72, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(body["p_lng"] as? Double), -73.96, accuracy: 1e-9)
        XCTAssertEqual(body["p_limit"] as? Int, 9)
    }

    func testEmptyUntilTheMigrationIsApplied() async throws {
        server.status = 404
        server.reply = #"{"code": "PGRST202", "message": "Could not find the function public.popular_spots"}"#
        let spots = try await api.fetchPopularSpots(latitude: 40.72, longitude: -73.96)
        XCTAssertTrue(spots.isEmpty)
    }

    func testAnyOtherFailureIsThrown() async {
        server.status = 500
        server.reply = #"{"code": "XX000", "message": "Something broke"}"#
        do {
            _ = try await api.fetchPopularSpots(latitude: 40.72, longitude: -73.96)
            XCTFail("a server error should not look like an empty list")
        } catch {}
    }

    func testLoggedOutSendsNothing() async throws {
        UserDefaults.standard.removeObject(forKey: "sb.access")
        let spots = try await api.fetchPopularSpots(latitude: 40.72, longitude: -73.96)
        XCTAssertTrue(spots.isEmpty)
        XCTAssertTrue(server.requests.isEmpty)
    }
}
