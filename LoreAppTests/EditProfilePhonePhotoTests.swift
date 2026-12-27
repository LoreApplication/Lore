import XCTest
import LoreCore
@testable import LoreApp

/// Edit profile: your phone number after sign-up, and taking your photo off. Neither could be done
/// (Dec 27 audit, B2 and C1). Offline: `StubNetwork` or the fake server.
@MainActor
final class EditProfilePhonePhotoTests: XCTestCase {
    private var session: TestSession!
    private let uid = "55555555-5555-4555-8555-555555555555"
    private let setPath = "/rest/v1/rpc/set_my_phone"

    override func setUp() async throws { session = .signedIn(uid) }

    override func tearDown() async throws {
        StubNetwork.stop()
        FakeServer.uninstall()
        session.end()
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    // MARK: Phone

    private func servePhone(mine: (Int, String), set: (Int, String) = (200, #""saved""#)) {
        let setPath = self.setPath
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/rpc/my_phone" { return mine }
            if rq.url?.path == setPath { return set }
            return (204, "")
        }
    }

    /// Until the migration is applied there is no Phone field, and Save asks for nothing new.
    func testNothingShowsWhileTheFunctionIsMissing() async {
        servePhone(mine: (404, #"{"code":"PGRST202","message":"Could not find the function"}"#))
        let phone = MyPhoneModel()
        await phone.load()
        XCTAssertFalse(phone.isOffered)
        let line = await phone.save()
        XCTAssertNil(line)
        XCTAssertEqual(sent("POST", setPath).count, 0)
    }

    func testAddingANumber() async {
        servePhone(mine: (200, "null"))
        let phone = MyPhoneModel()
        await phone.load()
        XCTAssertTrue(phone.isOffered)
        XCTAssertEqual(phone.text, "")
        phone.text = "212 555 0101"
        let line = await phone.save()
        XCTAssertNil(line)
        XCTAssertEqual((sent("POST", setPath).first?.json as? [String: Any])?["p_phone"] as? String, "+12125550101")
        XCTAssertEqual(phone.text, "(212) 555-0101")
        _ = await phone.save()
        XCTAssertEqual(sent("POST", setPath).count, 1, "nothing changed since")
    }

    func testClearingTheFieldRemovesIt() async {
        servePhone(mine: (200, #""+12125550101""#))
        let phone = MyPhoneModel()
        await phone.load()
        XCTAssertEqual(phone.text, "(212) 555-0101")
        phone.text = ""
        let line = await phone.save()
        XCTAssertNil(line)
        XCTAssertTrue((sent("POST", setPath).first?.json as? [String: Any])?["p_phone"] is NSNull)
    }

    func testARefusedNumberSaysWhyAndCanBeTriedAgain() async {
        servePhone(mine: (200, "null"), set: (200, #""taken""#))
        let phone = MyPhoneModel()
        await phone.load()
        phone.text = "2125550101"
        let taken = await phone.save()
        XCTAssertEqual(taken, MyPhone.Answer.taken.problem)
        XCTAssertEqual(phone.text, "2125550101", "what they typed stays")
        servePhone(mine: (200, "null"), set: (500, "{}"))
        let failed = await phone.save()
        XCTAssertEqual(failed, MyPhone.failed)
        phone.text = "555"
        let short = await phone.save()
        XCTAssertNotNil(short)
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
