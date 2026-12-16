import XCTest
import UIKit
@testable import LoreApp

/// Change photo from the profile photo viewer (or a tap on the letter avatar): the new photo
/// shows at once, uploads like Edit profile's, then saves only `avatar_url`. A failed upload or
/// save puts the old photo back with a short message. These run against `StubNetwork`
/// (SessionExpiryTests.swift); nothing leaves the test.
@MainActor
final class AvatarChangeTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "55555555-5555-4555-8555-555555555555"
    private let oldPhoto = "https://example.com/storage/v1/object/public/avatars/old.jpg"

    /// What reached the server: method, path and (for the users table) the JSON body's keys.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [(method: String, path: String, keys: [String])] = []
        func add(_ method: String, _ path: String, _ keys: [String]) {
            lock.withLock { list.append((method, path, keys)) }
        }
        var all: [(method: String, path: String, keys: [String])] { lock.withLock { list } }
    }

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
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

    /// Storage answers `storage`, the users table `users`; anything else (error reports) 204.
    private func stub(storage: Int, users: Int, log: Log) {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            let method = rq.httpMethod ?? "GET"
            if path.hasPrefix("/storage/v1/object/avatars/") {
                log.add(method, path, [])
                return (storage, storage < 400 ? #"{"Key":"avatars/x.jpg"}"# : #"{"message":"nope"}"#)
            }
            if path == "/rest/v1/users" {
                log.add(method, path, Self.bodyKeys(rq))
                return (users, users < 400 ? "" : #"{"message":"upstream unavailable"}"#)
            }
            return (204, "")
        }
    }

    nonisolated private static func bodyKeys(_ rq: URLRequest) -> [String] {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            stream.open()
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&chunk, maxLength: chunk.count)
                if n <= 0 { break }
                buffer.append(chunk, count: n)
            }
            stream.close()
            data = buffer
        }
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return json.keys.sorted()
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testASavedChangeShowsTheNewPhotoAndSavesOnlyTheAvatar() async {
        let log = Log()
        stub(storage: 200, users: 204, log: log)
        let model = ProfileModel()
        model.avatarUrl = oldPhoto
        model.displayName = "Typed into a cancelled Edit profile"

        await model.changeAvatar(image())

        XCTAssertNotNil(model.avatarUrl)
        XCTAssertNotEqual(model.avatarUrl, oldPhoto)
        XCTAssertTrue(model.avatarUrl?.contains("/storage/v1/object/public/avatars/\(uid)/") == true)
        XCTAssertNil(model.pendingAvatar, "The picked photo stops standing in once the real one is saved.")
        XCTAssertNil(model.avatarChangeError)
        let users = log.all.filter { $0.path == "/rest/v1/users" }
        XCTAssertEqual(users.map { $0.method }, ["PATCH"])
        XCTAssertEqual(users.first?.keys, ["avatar_url"], "Only the photo is saved, not the other fields.")
        XCTAssertEqual(log.all.filter { $0.path.hasPrefix("/storage/") }.count, 1)
    }

    func testAFailedUploadPutsTheOldPhotoBack() async {
        let log = Log()
        stub(storage: 500, users: 204, log: log)
        let model = ProfileModel()
        model.avatarUrl = oldPhoto

        await model.changeAvatar(image())

        XCTAssertEqual(model.avatarUrl, oldPhoto)
        XCTAssertNil(model.pendingAvatar)
        XCTAssertNotNil(model.avatarChangeError)
        XCTAssertTrue(log.all.filter { $0.path == "/rest/v1/users" }.isEmpty,
                      "Nothing is saved when the upload failed.")
    }

    func testAFailedSavePutsTheOldPhotoBack() async {
        let log = Log()
        stub(storage: 200, users: 503, log: log)
        let model = ProfileModel()
        model.avatarUrl = nil

        await model.changeAvatar(image())

        XCTAssertNil(model.avatarUrl, "No photo before, so the letter avatar comes back.")
        XCTAssertNil(model.pendingAvatar)
        XCTAssertNotNil(model.avatarChangeError)
    }
}
