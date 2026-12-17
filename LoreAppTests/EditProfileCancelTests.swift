import XCTest
@testable import LoreApp

/// Bug bash (Dec 16): Edit profile's fields write straight into `ProfileModel`, and Cancel (or a
/// swipe down) only closed the sheet. A cancelled name, bio or tag change then showed on the
/// Profile header and went out with the next Save. Cancel now puts back what the sheet opened
/// with. Offline: the one load test answers through `StubNetwork` (SessionExpiryTests.swift).
@MainActor
final class EditProfileCancelTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "55555555-5555-4555-8555-555555555555"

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

    private func model(name: String = "Real Name", bio: String = "Real bio",
                       tags: [String] = ["Rooftops"], avatar: String? = "https://example.com/a.jpg") -> ProfileModel {
        let m = ProfileModel()
        m.displayName = name
        m.bio = bio
        m.tasteTags = tags
        m.avatarUrl = avatar
        return m
    }

    func testCancelPutsBackTheNameBioAndTags() {
        let m = model()
        m.beginEditing()
        m.displayName = ""
        m.bio = "Typed, then cancelled"
        m.tasteTags.append("Dive bars")

        m.cancelEditing()

        XCTAssertEqual(m.displayName, "Real Name")
        XCTAssertEqual(m.bio, "Real bio")
        XCTAssertEqual(m.tasteTags, ["Rooftops"])
    }

    func testSaveKeepsTheEditsAndALaterDismissChangesNothing() {
        let m = model()
        m.beginEditing()
        m.displayName = "New Name"
        m.endEditing()          // Save succeeded
        m.cancelEditing()       // the sheet's onDismiss still runs

        XCTAssertEqual(m.displayName, "New Name")
    }

    func testCancelWithoutAnOpenEditChangesNothing() {
        let m = model()
        m.displayName = "Changed elsewhere"
        m.cancelEditing()
        XCTAssertEqual(m.displayName, "Changed elsewhere")
    }

    /// A photo changed from the photo viewer while Edit profile was open is saved on its own;
    /// Cancel in Edit profile doesn't take it back.
    func testCancelKeepsAPhotoChangedFromTheViewer() {
        let m = model()
        m.beginEditing()
        m.avatarUrl = "https://example.com/from-viewer.jpg"
        m.cancelEditing()
        XCTAssertEqual(m.avatarUrl, "https://example.com/from-viewer.jpg")
    }

    /// Opened before the profile loaded (offline at first): Cancel goes back to the loaded
    /// profile, not the blank fields the sheet opened with.
    func testCancelAfterALateLoadGoesBackToTheLoadedProfile() async {
        let row = #"[{"id":"\#(uid)","username":"tester","display_name":"Loaded Name","bio":"Loaded bio","taste_tags":["Brunch"]}]"#
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/users" ? (200, row) : (500, "")
        }
        let m = ProfileModel()
        m.beginEditing()
        await m.load()
        XCTAssertTrue(m.loaded)
        m.displayName = "Typed, then cancelled"

        m.cancelEditing()

        XCTAssertEqual(m.displayName, "Loaded Name")
        XCTAssertEqual(m.bio, "Loaded bio")
        XCTAssertEqual(m.tasteTags, ["Brunch"])
    }
}
