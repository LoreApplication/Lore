import XCTest
import LoreCore
@testable import LoreApp

/// Edit profile: taking your photo off, which couldn't be done (Dec 27 audit, C1). Offline: `StubNetwork` or the fake server.
@MainActor
final class EditProfilePhonePhotoTests: XCTestCase {
    private var session: TestSession!
    private let uid = "55555555-5555-4555-8555-555555555555"

    override func setUp() async throws { session = .signedIn(uid) }

    override func tearDown() async throws {
        StubNetwork.stop()
        FakeServer.uninstall()
        session.end()
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    // MARK: Photo

    private var photo: String { "\(SupabaseProject.url)/storage/v1/object/public/avatars/\(uid)/avatar_1.jpg" }

    private func loaded(users: Int = 204) async -> ProfileModel {
        let row = #"[{"id":"\#(uid)","username":"tester","display_name":"Maya","avatar_url":"\#(photo)"}]"#
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/users" else { return (200, "[]") }
            return rq.httpMethod == "GET" ? (200, row) : (users, users < 400 ? "" : "{}")
        }
        let m = ProfileModel()
        await m.load()
        m.beginEditing()
        return m
    }

    func testRemovingYourPhotoSavesNoneAndDeletesTheFile() async {
        let m = await loaded()
        XCTAssertEqual(m.avatarUrl, photo)
        m.removeAvatar()
        XCTAssertNil(m.avatarUrl)
        XCTAssertEqual(sent("PATCH", "/rest/v1/users").count, 0, "nothing goes before Save")
        let problem = await m.save()
        XCTAssertNil(problem)
        m.endEditing()
        XCTAssertTrue((sent("PATCH", "/rest/v1/users").first?.json as? [String: Any])?["avatar_url"] is NSNull)
        for _ in 0..<100 where sent("DELETE", "/storage/v1/object/avatars").isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let deleted = sent("DELETE", "/storage/v1/object/avatars").first?.json as? [String: Any]
        XCTAssertEqual(deleted?["prefixes"] as? [String], ["\(uid)/avatar_1.jpg"])
    }

    func testCancelPutsThePhotoBackAndAFailedSaveCanBeTriedAgain() async {
        let m = await loaded(users: 500)
        m.removeAvatar()
        let problem = await m.save()
        XCTAssertNotNil(problem)
        XCTAssertNil(m.avatarUrl, "still off, for the next try")
        _ = await m.save()
        XCTAssertEqual(sent("PATCH", "/rest/v1/users").filter { ($0.json as? [String: Any])?["avatar_url"] is NSNull }.count, 2)
        XCTAssertEqual(sent("DELETE", "/storage/v1/object/avatars").count, 0, "the file stays while the profile has it")
        m.cancelEditing()
        XCTAssertEqual(m.avatarUrl, photo)
    }

    /// A Save that has nothing to do with the photo never clears it.
    func testAnOrdinarySaveLeavesThePhoto() async {
        let m = await loaded()
        m.avatarUrl = nil
        let problem = await m.save()
        XCTAssertNil(problem)
        let body = sent("PATCH", "/rest/v1/users").first?.json as? [String: Any]
        XCTAssertNotNil(body)
        XCTAssertNil(body?["avatar_url"])
    }

    func testOnlyYourOwnFileIsEverDeleted() async {
        _ = await loaded()
        await SupabaseAPI.shared.deleteAvatarFile("\(SupabaseProject.url)/storage/v1/object/public/avatars/someone-else/a.jpg")
        await SupabaseAPI.shared.deleteAvatarFile("https://example.com/a.jpg")
        XCTAssertEqual(sent("DELETE", "/storage/v1/object/avatars").count, 0)
    }
}
