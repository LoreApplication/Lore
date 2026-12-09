import XCTest
@testable import LoreApp

/// Edit profile used to save blanks over the real profile when Profile had opened offline:
/// a failed load still set `loaded`, so Save sent display_name and bio as null and the tags
/// as []. These run against `StubNetwork` (SessionExpiryTests.swift); nothing leaves the test.
@MainActor
final class ProfileSaveGuardTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "44444444-4444-4444-8444-444444444444"

    /// Methods of the requests sent to the users table, in order.
    private final class Methods: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ m: String) { lock.withLock { list.append(m) } }
        var all: [String] { lock.withLock { list } }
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

    /// Answers the users table with `profileReply` for reads and 204 for writes.
    private func stub(profileReply: (Int, String), methods: Methods) {
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/users" else { return (500, "") }
            let method = rq.httpMethod ?? "GET"
            methods.add(method)
            return method == "GET" ? profileReply : (204, "")
        }
    }

    func testFailedLoadBlocksSaveAndSendsNothing() async {
        let methods = Methods()
        stub(profileReply: (503, #"{"message":"upstream unavailable"}"#), methods: methods)
        let model = ProfileModel()

        await model.load()
        XCTAssertFalse(model.loaded, "A failed load must not count as loaded.")

        model.displayName = "Typed into a blank form"
        let error = await model.save()

        XCTAssertEqual(error, ProfileModel.notLoadedMessage)
        XCTAssertEqual(methods.all, ["GET"], "Save must not PATCH the profile when it never loaded.")
    }

    func testLoadRetriesAfterAFailure() async {
        let methods = Methods()
        stub(profileReply: (503, ""), methods: methods)
        let model = ProfileModel()
        await model.load()
        XCTAssertFalse(model.loaded)

        StubNetwork.stop()
        let row = #"[{"id":"\#(uid)","username":"tester","display_name":"Real Name","bio":"Real bio","taste_tags":["Rooftops"]}]"#
        stub(profileReply: (200, row), methods: methods)
        await model.load()

        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.displayName, "Real Name")
        XCTAssertEqual(model.bio, "Real bio")
        XCTAssertEqual(model.tasteTags, ["Rooftops"])
    }

    func testSaveAfterASuccessfulLoadStillWrites() async {
        let methods = Methods()
        let row = #"[{"id":"\#(uid)","username":"tester","display_name":"Real Name","bio":null,"taste_tags":[]}]"#
        stub(profileReply: (200, row), methods: methods)
        let model = ProfileModel()

        await model.load()
        model.bio = "New bio"
        let error = await model.save()

        XCTAssertNil(error)
        XCTAssertEqual(methods.all, ["GET", "PATCH"])
    }
}
